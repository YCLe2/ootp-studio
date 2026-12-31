// Role and strategy recommendations from my team's active roster.
//
// Game layout (27.6.89):
//   TEAM+0x2aa0  int[200]  active roster player ids (TEAM::get_active_players)
//   TEAM+0x18b4  team strategy grid: 3 x 5 situations (stride 0xd8 / 0x18), signed -5..5 sliders
//   PLAYER::get_strategy(int team) returns the player's strategy (created on demand); +0xc is
//   "adjust to team" (0) or "override" (1); the sliders after it are signed -5..5.
#import <Foundation/Foundation.h>
#include "club.h"
#include "league_now.h"
#include "roles.h"
#include "features.h"
#include "core.h"
#include "game.h"
#include "core/snapshot.h"
#include "store.h"
#include "statline.h"
#include "stove.h"
#include <stdio.h>
#include <stdlib.h>
#include <pthread.h>
#include <string.h>
#include <math.h>

enum { TEAM_ACTIVE = 0x2aa0, ACTIVE_MAX = 200, TEAM_STRAT = 0x18b4, STRAT_T = 0xd8, STRAT_S = 0x18,
       PS_MODE = 0xc,
       P_ROLE = 0xcb1, FIELDING = 0xc16, POS_PLAYABLE = 100 };
static const unsigned short ts_off[TS_COUNT] = {
    0x18b4, 0x18b5, 0x18b6, 0x18b7, 0x18b8, 0x18b9, 0x18ba, 0x18be, 0x18bf, 0x18c0,
    0x18c2, 0x18c3, 0x18c4, 0x18c5, 0x18c6, 0x18c7, 0x18c8, 0x18c9, 0x18ca, 0x18cb };
#include "roster/strategy.h"
#include "roster/lineup.h"
#include "evaluation/nine.h"
static const unsigned char bat_off[RB_COUNT] = { 0xd, 0xe, 0xf, 0x10, 0x11, 0x32, 0x33 };
static const unsigned char pit_off[RP_COUNT] = { 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x1a, 0x18, 0x19, 0x1c, 0x1b };

// rating_defs indices
enum { R_POW = 0, R_GAP = 1, R_EYE = 2, R_AVK = 3, R_BABIP = 4, R_CTL = 10, R_MOV = 11, R_PITCH = 16, PITCH_KINDS = 12,
       R_STM = 42, R_HOLD = 43, R_IFR = 44, R_IFE = 45, R_IFA = 46, R_DP = 47, R_OFR = 48, R_OFE = 49, R_OFA = 50,
       R_CA = 51, R_CB = 52, R_CF = 53, R_SPD = 54, R_STL = 55, R_BR = 56 };

static uint8_t (*fatigue_fn)(const void *,int,uint8_t);
static uint8_t *(*strategy_fn)(void *player, int team);
static uint8_t (*no_dh_fn)(const void *team);                       // TEAM::is_no_dh
static short (*posr_fn)(void *player, short pos, uint8_t a, uint8_t b, const void *fielding, uint8_t c, short d);
static uint8_t (*available_fn)(void *team, int player);             // TEAM::is_player_available_for_lineup
static void (*sync_depth_fn)(void *team, int lineup);               // TEAM::sync_lineup_to_depth
static bool lineups_ok, depth_ok, staff_ok, rest_ok;
// Pitching staff (27.6.88): TEAM+0x1894 int[6] the rotation in order, +0x18ac (byte) how many of those
// slots are used, +0x18ad (byte) the slot that starts next (TEAM::get_staff_spot, GAME::get_pitcher_by_role).
// Bullpen roles live in each player's strategy: +0x24 primary role, the game's menu: 8 closer, 7 stopper,
// 6 setup, 3 specialist, 5 middle relief, 4 long relief, 2 emergency starter, 0 none (TEAM::get_staff_spot
// takes 2-8; GAME::insert_closer looks for 8 first; no mop-up as a primary role), +0x25 secondary role:
// the same codes plus 9 high leverage, 10 opener, 11 follower, 12 mop-up (TEAM::make_pitching_staff gives
// 12 to weak or usage-3 relievers; GAME::insert_closer turns to secondary 8, 6, 7, 9 when the closer
// cannot go), +0x26 usage option for the primary role (make_pitching_staff writes all three as bytes).
// The staff page's settings: +0x18ae rotation mode (TEAM_PAGE::get_rotation_settings: 1 strict order, 2 strict but on
// occasion the highest rested, 0 always the highest rested), +0x18af starters may relieve, +0x18b0 only in crucial situations.
enum { MODE_STRICT_RESTED = 2 };
enum { TEAM_STAFF = 0x1894, STAFF_SLOTS = 6, STAFF_SIZE = 0x18, STAFF_NEXT = 0x19, STAFF_MODE = 0x1a, STAFF_RELIEF = 0x1b, STAFF_CRUCIAL = 0x1c, PS_ROLE = 0x24, PS_ROLE2 = 0x25, PS_USAGE = 0x26 };

bool roles_init(void) {
    fatigue_fn = (void *)sym("__ZNK6PLAYER8is_tiredEih");
    strategy_fn = (void *)sym("__ZN6PLAYER12get_strategyEi");
    no_dh_fn = (void *)sym("__ZNK4TEAM8is_no_dhEv");
    posr_fn = (void *)sym("__ZNK6PLAYER19get_position_ratingEshhRK16FIELDING_RATINGShs");
    if (!no_dh_fn) ed_log("roles", "지명타자 규칙 함수를 못 찾아 지명타자가 있는 리그로 봐요");
    available_fn = (void *)sym("__ZN4TEAM30is_player_available_for_lineupEi");
    sync_depth_fn = (void *)sym("__ZN4TEAM20sync_lineup_to_depthEi");
    {   // the four default lineups at TEAM+0x13e4 (immediate in TEAM::get_lineup and sync_lineup_to_depth)
        static const uint8_t lim[] = { 0xe4, 0x13, 0x00, 0x00 };
        const uint8_t *g = (const uint8_t *)sym("__ZN4TEAM10get_lineupEih"), *d = (const uint8_t *)sync_depth_fn;
        bool a = false, b = false;
        for (int i = 0; g && i < 0x40 && !a; i++) a = !memcmp(g + i, lim, 4);
        for (int i = 0; d && i < 0x60 && !b; i++) b = !memcmp(d + i, lim, 4);
        lineups_ok = a && b && available_fn;
        if (!lineups_ok) ed_log("roles", "라인업 위치 확인 실패 — 라인업 적용만 꺼요");
    }
    static const char *const insert = "__ZN4TEAM15insert_to_depthEiiiih";
    depth_ok = find_in_function(insert, "48 69 c0 d4 01 00 00", NULL) > 0 && find_in_function(insert, "48 81 c2 94 0c 00 00", NULL) > 0 &&   // the charts' size and place
               find_in_function(insert, "44 89 74 d0 fc c6 04 d0 01", NULL) > 0 && find_in_function(insert, "44 89 74 d0 04", NULL) > 0;          // a substitute with his start option; a pinch man
    if (!depth_ok) ed_log("roles", "뎁스 차트 위치 확인 실패 — 뎁스 차트 적용만 꺼요");
    staff_ok = find_in_function("__ZNK4TEAM14get_staff_spotEP6PLAYERPK12STAFF_STRUCTih", "48 8d 87 94 18 00 00", NULL) > 0 &&
               find_in_function("__ZN4GAME13insert_closerEih", "80 78 24 08", NULL) > 0 &&
               find_in_function("__ZN4GAME19get_pitcher_by_roleEii", "41 0f b6 86 ad 18 00 00 31 c9 41 3a 86 ac 18 00 00", NULL) > 0;
    if (!staff_ok) ed_log("roles", "투수진 위치 확인 실패 — 투수진 적용만 꺼요");
    static const char *const avail = "__ZN4GAME19is_player_availableEiih";
    rest_ok = find_in_function("__ZN4TEAM24make_next_rested_starterEih", "80 bf ae 18 00 00 01", NULL) > 0 &&
              find_in_function(avail, "80 bb af 18 00 00 00", NULL) > 0 && find_in_function(avail, "80 bb b0 18 00 00 00", NULL) > 0;
    if (!rest_ok) ed_log("roles", "로테이션 설정 위치 확인 실패 — 로테이션 모드·구원 등판 설정만 꺼요");
    // The active roster array offset is an immediate in TEAM::get_active_players.
    const uint8_t *f = (const uint8_t *)sym("__ZNK4TEAM18get_active_playersER6OARRAYI6PLAYEREh");
    static const uint8_t imm[] = { 0xa0, 0x2a, 0x00, 0x00 };
    bool roster = false;
    for (int i = 0; f && i < 0xa0 && !roster; i++) roster = !memcmp(f + i, imm, 4);
    if (!roster) ed_log("roles", "액티브 로스터 위치 확인 실패");
    return strategy_fn && roster;
}

// ---- ratings on the 20-80 scale --------------------------------------------------------
static int raw(const uint8_t *p, int i) { return rating_defs[i].wide ? rd16(p, rating_defs[i].off) : p[rating_defs[i].off]; }
static StaminaScale role_scale;
static double league_mean[57], league_sd[57];

// ---- this season's stats -----------------------------------------------------------------
// PLAYER+0x1348/+0x1354: batting stat lines, +0x1448/+0x1454: pitching lines. Each line: +0x20
// year (short), +0x2c league, +0x31 split (1 all, 2 vs LHP, 3 vs RHP).
// Batting: AB 0x38, H 0x3c, 2B 0x44, 3B 0x48, HR 0x4c, BB 0x60, IBB 0x64, HP 0x68, SF 0x70.
// Pitching: IP 0x38 + outs 0x68, K 0x48, BB 0x50, IBB 0xa0, HR 0x94, HP 0xa8.
typedef struct { double ab, h, d, t, hr, bb, ibb, hp, sf; } BatTot;
typedef struct { double ip, k, bb, ibb, hp, hr, er; } PitTot;
static int cur_season, cur_league;
static BatTot lg_bat[4];   // by split
static PitTot lg_pit;
_Static_assert(sizeof(BatTot) == sizeof(StatBat) && sizeof(PitTot) == sizeof(StatPit), "same field order as statline.h");
static void bat_tot(const uint8_t *p, int split, BatTot *o) { sl_bat(p, cur_season, cur_league, split, 0, (StatBat *)o); }
static void pit_tot(const uint8_t *p, PitTot *o) { sl_pit(p, cur_season, cur_league, 0, (StatPit *)o); }
static void bat_add(BatTot *a, const BatTot *b) { double *x = (double *)a; const double *y = (const double *)b; for (unsigned i = 0; i < sizeof *a / sizeof(double); i++) x[i] += y[i]; }
static double tot_pa(const BatTot *b) { return b->ab + b->bb + b->hp + b->sf; }
static double tot_obp(const BatTot *b) { double d = tot_pa(b); return d > 0 ? (b->h + b->bb + b->hp) / d : 0; }
static double tot_iso(const BatTot *b) { return b->ab > 0 ? (b->d + 2 * b->t + 3 * b->hr) / b->ab : 0; }
// FIP on the league's own scale: each event's runs against a ball in play, and the constant that makes the league's FIP its ERA.
static double fip_events(const PitTot *t) {
    const LeagueRuns *L = league_runs(); double play = L->rate[EV_OUT] + L->rate[EV_1B] + L->rate[EV_2B] + L->rate[EV_3B], k = lg_pit.k / fmax(1, lg_pit.ip * L->pa_game / 9), balls = fmax(.1, play - k);
    double hit = (L->weight[EV_1B] * L->rate[EV_1B] + L->weight[EV_2B] * L->rate[EV_2B] + L->weight[EV_3B] * L->rate[EV_3B]) / balls;
    return 9 / L->scale * ((L->weight[EV_HR] - hit) * t->hr + (L->weight[EV_WALK] - hit) * (t->bb + t->hp - t->ibb) - hit * t->k);
}
static double tot_fip(const PitTot *t) { return t->ip > 0 ? fip_events(t) / t->ip + (lg_pit.ip > 0 ? (9 * lg_pit.er - fip_events(&lg_pit)) / lg_pit.ip : 0) : 0; }

static int sc(const uint8_t *p, int i) {
    int v = raw(p, i); if (v <= 0) return 20;
    double z = (v - league_mean[i]) / league_sd[i];
    int s = (int)(50 + 10 * z + (z >= 0 ? 0.5 : -0.5));
    return s < 20 ? 20 : s > 80 ? 80 : s;
}

// Ratings are stored raw (batting/pitching 1-600, others 1-250). The game shows them relative to
// the league, so the scale here is too: league active-roster mean = 50, one standard deviation = 10.
static bool league_stats(int my_team) {
    enum { N = 57 };
    double sum[N] = { 0 }, sq[N] = { 0 }; int cnt[N] = { 0 };
    uint8_t *mine = g_team(my_team);
    int league = mine ? rd32(mine, TEAM_LEAGUE) : 0, teams = rd32(g_db(), DB_TEAM_COUNT);
    cur_league = league; cur_season = g_league_season(league);
    for (int pass = 0; pass < 2; pass++) {
        memset(lg_bat, 0, sizeof lg_bat); memset(&lg_pit, 0, sizeof lg_pit);
        for (int t = 1; t <= teams; t++) {
            uint8_t *tm = g_team(t);
            if (!tm || (pass == 0 && !g_club_in(league, t))) continue;
            for (int k = 0; k < ACTIVE_MAX; k++) {
                int id = rd32(tm, TEAM_ACTIVE + k * 4);
                uint8_t *p = id > 0 ? g_player(id) : NULL;
                if (!p) continue;
                bool pitcher = p[P_POSITION] == 1;
                if (pitcher) { PitTot pt; pit_tot(p, &pt); double *x = (double *)&lg_pit, *y = (double *)&pt; for (int q = 0; q < 7; q++) x[q] += y[q]; }
                else for (int sp = 1; sp <= 3; sp++) { BatTot bt; bat_tot(p, sp, &bt); bat_add(&lg_bat[sp], &bt); }
                for (int i = 0; i < N; i++) {
                    int g = rating_defs[i].group;
                    bool pitch_rating = g == RG_PIT || g == RG_PIT_POT || g == RG_PITCH || g == RG_PITCH_POT || g == RG_PMISC;
                    if (pitch_rating != pitcher) continue;
                    int v = raw(p, i); if (v <= 0) continue;
                    sum[i] += v; sq[i] += (double)v * v; cnt[i]++;
                }
            }
        }
        if (cnt[R_POW] >= 100 || pass == 1) break;
        memset(sum, 0, sizeof sum); memset(sq, 0, sizeof sq); memset(cnt, 0, sizeof cnt);
    }
    if (cnt[R_POW] < 20) return false;
    for (int i = 0; i < N; i++) {
        if (cnt[i] < 5) { league_mean[i] = 125; league_sd[i] = 25; continue; }
        league_mean[i] = sum[i] / cnt[i];
        double var = sq[i] / cnt[i] - league_mean[i] * league_mean[i];
        league_sd[i] = var > 1 ? sqrt(var) : 1;
    }
    return true;
}

typedef struct {
    uint8_t *p; int idx;  // into recs
    const StoveSlot *sv;  // ratings at each position today (stats worked in) and a season's WAR there
    // hitters
    int contact, pow, gap, eye, avk, babip, spd, stl, br, def;
    double val;           // batting rating today (lineup order); bat: the same on the league's 20-80 scale
    double bat;
    double xobp, xiso;    // expected on-base pct and isolated power (which batting spot suits him)
    double pa, s_obp, s_iso, wt;  // this season, weight given to it
    // pitchers
    int ctl, mov, stm, hold, best, best2, best_kind, kinds; double q;
    double ip, fip, pwt;
    int field, spot;      // starting hitters: his lineup position and batting spot
    double hand;          // batting against the pitcher hand being planned for, over his overall (rating points)
} Eval;

static int def_score(const uint8_t *p, int pos, const char **what) {
    switch (pos) {
        case 2: *what = "포수 수비"; return (sc(p, R_CA) + sc(p, R_CB) + sc(p, R_CF)) / 3;
        case 4: case 6: *what = "내야 수비"; return (sc(p, R_IFR) + sc(p, R_IFE) + sc(p, R_IFA) + sc(p, R_DP)) / 4;
        case 3: case 5: *what = "내야 수비"; return (sc(p, R_IFR) + sc(p, R_IFE) + sc(p, R_IFA)) / 3;
        case 7: case 8: case 9: *what = "외야 수비"; return (sc(p, R_OFR) + sc(p, R_OFE) + sc(p, R_OFA)) / 3;
        default: *what = "수비"; return 35;
    }
}

// Batting ratings come in three 0xe-byte blocks: overall 0xa84, vs right-handed pitchers 0xa92,
// vs left-handed pitchers 0xaa0 (the game's CSV import reads batting_ratings_vsl into 0xaa0).
// Inside a block: +2 power, +4 gap, +6 eye, +8 avoid K, +0xa BABIP.
enum { BAT_OVERALL = 0xa84, BAT_VS_R = 0xa92, BAT_VS_L = 0xaa0 };
static int sc_at(const uint8_t *p, int off, int idx) {
    int v = rd16(p, off); if (v <= 0) return 20;
    double z = (v - league_mean[idx]) / league_sd[idx];
    int s = (int)(50 + 10 * z + (z >= 0 ? 0.5 : -0.5));
    return s < 20 ? 20 : s > 80 ? 80 : s;
}

// ---- the league's own profile of a hitter ------------------------------------------------------
// Among the league's regulars (nine a club, by PA), on-base pct is fitted on BABIP, avoid-K and eye,
// and isolated power on power and gap (least squares weighted by PA / AB). A player's own season
// moves him from there by n / (n + k): k is chance (per-PA / per-AB outcome variance) over the
// real spread left between the regulars' stats and the fit. Season played, else the one before.
typedef struct { bool ok; double bo[4], bi[3], k_obp, k_iso; int n, season; } LeagueFit;
static LeagueFit PF;
// Spread of the game's own ratings on my league's active rosters: batting (DH slot), SP, RP.
static double g_mean[13], g_sd[13];

static bool wls(const double *X, int k, const double *y, const double *w, int n, double *beta) {
    double A[4][5] = { { 0 } };
    for (int i = 0; i < n; i++)
        for (int a = 0; a < k; a++) {
            for (int b = 0; b < k; b++) A[a][b] += w[i] * X[i * 4 + a] * X[i * 4 + b];
            A[a][k] += w[i] * X[i * 4 + a] * y[i];
        }
    for (int c = 0; c < k; c++) {
        int piv = c; for (int r = c + 1; r < k; r++) if (fabs(A[r][c]) > fabs(A[piv][c])) piv = r;
        if (fabs(A[piv][c]) < 1e-9) return false;
        for (int q = 0; q <= k; q++) { double t = A[c][q]; A[c][q] = A[piv][q]; A[piv][q] = t; }
        for (int r = 0; r < k; r++) if (r != c) { double f = A[r][c] / A[c][c]; for (int q = c; q <= k; q++) A[r][q] -= f * A[c][q]; }
    }
    for (int c = 0; c < k; c++) { beta[c] = A[c][k] / A[c][c]; if (!isfinite(beta[c])) return false; }
    return true;
}
typedef struct { double pa, ab, obp, iso, x[4], z[4]; } HitObs;
static int cmp_hobs(const void *a, const void *b) { double d = ((const HitObs *)b)->pa - ((const HitObs *)a)->pa; return d > 0 ? 1 : d < 0 ? -1 : 0; }
// k from the residuals of a fit: (outcome variance per trial) / (residual variance - chance part)
static double reliab(const double *res, const double *nn, int n, double v1) {
    double m = 0, s2 = 0, inv = 0;
    for (int i = 0; i < n; i++) m += res[i];
    m /= n;
    for (int i = 0; i < n; i++) { s2 += (res[i] - m) * (res[i] - m); inv += 1 / nn[i]; }
    double tv = s2 / n - v1 * inv / n;
    return tv > 0 ? v1 / tv : INFINITY;
}
static void profile_fit(int nteam) {
    PF = (LeagueFit){ 0 };
    for (int s = 0; s < 13; s++) { g_mean[s] = 0; g_sd[s] = 0; }
    int teams = rd32(g_db(), DB_TEAM_COUNT), cap = teams * ACTIVE_MAX;
    HitObs *H = malloc(sizeof *H * (size_t)(cap > 0 ? cap : 1));
    double *y = malloc(sizeof(double) * (size_t)(cap > 0 ? cap : 1) * 8);   // y, X (4 a row), w, res, nn
    if (!H || !y) { free(H); free(y); return; }
    double *X = y + cap, *w = X + 4 * (size_t)cap, *res = w + cap, *nn = res + cap;
    // rating spreads (no stats needed)
    double gs[13] = { 0 }, gq[13] = { 0 }; int gc[13] = { 0 };
    for (int t = 1; t <= teams; t++) {
        uint8_t *tm = g_team(t);
        if (!tm || rd32(tm, TEAM_LEAGUE) != cur_league) continue;
        for (int k = 0; k < ACTIVE_MAX; k++) {
            int id = rd32(tm, TEAM_ACTIVE + k * 4); uint8_t *p = id > 0 ? g_player(id) : NULL;
            if (!p) continue;
            int s = p[P_POSITION] != 1 ? 10 : p[P_ROLE] == 11 ? 11 : 12, v = g_ovr(p, s);
            if (v <= 0 || v > 100) continue;
            gs[s] += v; gq[s] += (double)v * v; gc[s]++;
        }
    }
    for (int s = 10; s <= 12; s++) if (gc[s] >= 5) {
        g_mean[s] = gs[s] / gc[s]; double var = gq[s] / gc[s] - g_mean[s] * g_mean[s]; g_sd[s] = var > 0.25 ? sqrt(var) : 0.5;
    }
    for (int season = cur_season; season >= cur_season - 1 && !PF.ok && season > 0; season--) {
        int n = 0; double tot[6] = { 0 };   // PA, on base, AB, 2B, 3B, HR
        for (int t = 1; t <= teams; t++) {
            uint8_t *tm = g_team(t);
            if (!tm || rd32(tm, TEAM_LEAGUE) != cur_league) continue;
            for (int k = 0; k < ACTIVE_MAX && n < cap; k++) {
                int id = rd32(tm, TEAM_ACTIVE + k * 4); uint8_t *p = id > 0 ? g_player(id) : NULL;
                if (!p || p[P_POSITION] == 1) continue;
                BatTot b; sl_bat(p, season, cur_league, 1, 0, (StatBat *)&b);
                double pa = tot_pa(&b); if (pa <= 0 || b.ab <= 0) continue;
                HitObs *o = &H[n++];
                o->pa = pa; o->ab = b.ab; o->obp = tot_obp(&b); o->iso = tot_iso(&b);
                o->x[0] = 1; o->x[1] = sc_at(p, BAT_OVERALL + 0xa, R_BABIP); o->x[2] = sc_at(p, BAT_OVERALL + 8, R_AVK); o->x[3] = sc_at(p, BAT_OVERALL + 6, R_EYE);
                o->z[0] = 1; o->z[1] = sc_at(p, BAT_OVERALL + 2, R_POW); o->z[2] = sc_at(p, BAT_OVERALL + 4, R_GAP); o->z[3] = 0;
                tot[0] += pa; tot[1] += b.h + b.bb + b.hp; tot[2] += b.ab; tot[3] += b.d; tot[4] += b.t; tot[5] += b.hr;
            }
        }
        qsort(H, n, sizeof *H, cmp_hobs);
        int nr = n < 9 * nteam ? n : 9 * nteam;
        if (nr < 30 || tot[0] <= 0 || tot[2] <= 0) continue;
        for (int i = 0; i < nr; i++) { memcpy(&X[i * 4], H[i].x, sizeof H[i].x); y[i] = H[i].obp; w[i] = H[i].pa; }
        if (!wls(X, 4, y, w, nr, PF.bo)) continue;
        for (int i = 0; i < nr; i++) { res[i] = H[i].obp - (PF.bo[0] + PF.bo[1] * H[i].x[1] + PF.bo[2] * H[i].x[2] + PF.bo[3] * H[i].x[3]); nn[i] = H[i].pa; }
        double p1 = tot[1] / tot[0];
        PF.k_obp = reliab(res, nn, nr, p1 * (1 - p1));
        for (int i = 0; i < nr; i++) { memcpy(&X[i * 4], H[i].z, sizeof H[i].z); y[i] = H[i].iso; w[i] = H[i].ab; }
        if (!wls(X, 3, y, w, nr, PF.bi)) continue;
        for (int i = 0; i < nr; i++) { res[i] = H[i].iso - (PF.bi[0] + PF.bi[1] * H[i].z[1] + PF.bi[2] * H[i].z[2]); nn[i] = H[i].ab; }
        double e1 = (tot[3] + 2 * tot[4] + 3 * tot[5]) / tot[2], e2 = (tot[3] + 4 * tot[4] + 9 * tot[5]) / tot[2];
        PF.k_iso = reliab(res, nn, nr, e2 - e1 * e1);
        PF.ok = true; PF.n = nr; PF.season = season;
        ed_log("roles", "%d 시즌 주전 %d명으로 타자 유형 회귀: 출루율 = %.3f + BABIP %.4f + 삼진회피 %.4f + 선구안 %.4f (절반 신뢰 %.0f타석) · "
               "순장타 = %.3f + 파워 %.4f + 갭 %.4f (절반 신뢰 %.0f타수)", season, nr, PF.bo[0], PF.bo[1], PF.bo[2], PF.bo[3], PF.k_obp,
               PF.bi[0], PF.bi[1], PF.bi[2], PF.k_iso);
    }
    if (!PF.ok) ed_log("roles", "주전 기록이 부족해 타자 유형은 레이팅 조합으로 봐요");
    free(H); free(y);
}
// League scale and batting profiles, kept for the rest of the game day: every button on the tab
// asks again, and only the date (stats) or a roster move across the league changes them noticeably.
static bool league_model(int team) {
    uint8_t *club = g_team(team);
    if (!club) return false;
    role_scale = g_stamina_scale(rd32(club, TEAM_LEAGUE)); LeagueRuns now; league_now(&now);
    static struct { uint8_t *db; int team, y, m, d; char save[512]; bool ok; } key;
    uint8_t *db = g_db(); const char *save = g_save_raw(); int y, m, d; g_date(&y, &m, &d);
    if (key.ok && key.db == db && key.team == team && key.y == y && key.m == m && key.d == d && save && !strcmp(key.save, save))
        return true;
    key.ok = false;
    if (!league_stats(team)) return false;
    int nteam = 0, teams = rd32(db, DB_TEAM_COUNT);
    for (int k = 1; k <= teams; k++) { if (g_club_in(cur_league, k)) nteam++; }
    profile_fit(nteam > 0 ? nteam : 1);
    key.db = db; key.team = team; key.y = y; key.m = m; key.d = d; strlcpy(key.save, save ? save : "", sizeof key.save); key.ok = true;
    return true;
}

static double z20(double v, int s) {
    if (g_sd[s] <= 0) return v;
    double r = 50 + 10 * (v - g_mean[s]) / g_sd[s];
    return r < 20 ? 20 : r > 80 ? 80 : r;
}

static double split_bat(const uint8_t *p, int block) {
    return (sc_at(p, block + 2, R_POW) + sc_at(p, block + 4, R_GAP) + sc_at(p, block + 6, R_EYE) + sc_at(p, block + 8, R_AVK) + sc_at(p, block + 0xa, R_BABIP)) / 5.0;
}
// A hitter against a pitcher hand (block BAT_VS_L / BAT_VS_R) or overall: ratings of that block,
// stats of that split. hand: how much better (+) or worse he bats against that hand than overall,
// on the game's rating scale (the block's batting ratings against his overall ones).
static void eval_hitter(Eval *e, int block) {
    const uint8_t *p = e->p;
    e->pow = sc_at(p, block + 2, R_POW); e->gap = sc_at(p, block + 4, R_GAP); e->eye = sc_at(p, block + 6, R_EYE);
    e->avk = sc_at(p, block + 8, R_AVK); e->babip = sc_at(p, block + 0xa, R_BABIP);
    e->contact = (e->babip + e->avk) / 2;
    e->spd = sc(p, R_SPD); e->stl = sc(p, R_STL); e->br = sc(p, R_BR);
    int split = block == BAT_VS_L ? 2 : block == BAT_VS_R ? 3 : 1;
    BatTot bt; bat_tot(p, split, &bt);
    e->pa = tot_pa(&bt); e->s_obp = tot_obp(&bt); e->s_iso = tot_iso(&bt); e->wt = 0;
    if (PF.ok) {
        double po = PF.bo[0] + PF.bo[1] * e->babip + PF.bo[2] * e->avk + PF.bo[3] * e->eye;
        double pi = PF.bi[0] + PF.bi[1] * e->pow + PF.bi[2] * e->gap;
        double wo = e->pa > 0 && isfinite(PF.k_obp) ? e->pa / (e->pa + PF.k_obp) : 0;
        double wi = bt.ab > 0 && isfinite(PF.k_iso) ? bt.ab / (bt.ab + PF.k_iso) : 0;
        e->xobp = po + wo * (e->s_obp - po); e->xiso = pi + wi * (e->s_iso - pi); e->wt = wo;
    } else { e->xobp = 0.55 * e->contact + 0.45 * e->eye; e->xiso = 0.70 * e->pow + 0.30 * e->gap; }   // no league fit yet
    e->hand = block == BAT_OVERALL ? 0 : (split_bat(p, block) - split_bat(p, BAT_OVERALL)) * (g_sd[10] > 0 ? g_sd[10] / 10 : 1);
    e->val = (e->sv->now[10] > 0 ? e->sv->now[10] : g_ovr(p, 10)) + e->hand;
    e->bat = z20(e->val, 10);
}
static void eval_pitcher(Eval *e, double k_pit) {
    const uint8_t *p = e->p;
    e->ctl = sc(p, R_CTL); e->mov = sc(p, R_MOV); e->stm = g_stamina(p, role_scale); e->hold = sc(p, R_HOLD);
    e->best = e->best2 = 20; e->best_kind = -1; e->kinds = 0;
    for (int k = 0; k < PITCH_KINDS; k++) {
        if (raw(p, R_PITCH + k) <= 0) continue;
        int v = sc(p, R_PITCH + k);
        if (v >= 40) e->kinds++;
        if (v > e->best) { e->best2 = e->best; e->best = v; e->best_kind = k; }
        else if (v > e->best2) e->best2 = v;
    }
    PitTot pt; pit_tot(p, &pt);
    e->ip = pt.ip; e->fip = pt.ip > 0 ? tot_fip(&pt) : 0;
    e->pwt = pt.ip > 0 && isfinite(k_pit) ? pt.ip / (pt.ip + k_pit) : 0;   // how much the season moved his rating (shown)
    e->q = 50;   // set once his role is known (z20 of that slot's rating)
}
static double sv_now(const Eval *e, int s) { return e->sv->now[s]; }

static double zz(double r) { return (r - 50) / 10; }   // league-relative rating in standard deviations
static int rnd(double v) { return (int)lround(v); }
static int clamp5(int v) { return v < -5 ? -5 : v > 5 ? 5 : v; }

static void plan_compute(TeamPlan *plan, Eval **lineup, int nl, Eval **bench, int nb, Eval **rot, int nr, Eval **pen, int np,
                         const Eval *catcher, bool dh) {
    // roster: who is on the bench, how the staff stacks up, the defence behind it
    double lmin_spd = 99, worst = 0, ifd = 0, ctl = 0, rotq = 0, rotstm = 0, penq = 0; int nw = 0, ni = 0, pn = 0, good = 0;
    for (int i = 0; i < nl; i++) {
        Eval *e = lineup[i]; if (e->spd < lmin_spd) lmin_spd = e->spd;
        if (i >= nl - 3) { worst += e->bat; nw++; }
        if (e->field >= 3 && e->field <= 6) { ifd += (sc(e->p, R_IFR) + sc(e->p, R_IFA)) / 2.0; ni++; }
    }
    if (nw) worst /= nw;
    if (ni) ifd /= ni; else ifd = 50;
    double bspd = 0, bbat = 0;
    for (int i = 0; i < nb; i++) { if (bench[i]->spd > bspd) bspd = bench[i]->spd; if (bench[i]->bat > bbat) bbat = bench[i]->bat; }
    for (int i = 0; i < nr; i++) { rotq += rot[i]->q; rotstm += rot[i]->stm; ctl += rot[i]->ctl; }
    int rested=0;
    for (int i = 0; i < np; i++) {
        ctl+=pen[i]->ctl;
        if (fatigue_fn && fatigue_fn(pen[i]->p,12,0)) continue;
        rested++;
        if (pn<4) { penq+=pen[i]->q; pn++; }
        if (pen[i]->q>=50) good++;
    }
    if (nr) { rotq /= nr; rotstm /= nr; } else { rotq = rotstm = 50; }
    if (pn) penq /= pn; else penq = 50;
    if (nr + np) ctl /= nr + np; else ctl = 50;
    double carm = catcher ? sc(catcher->p, R_CA) : 50;

    double steal=0,running=0,speed=0,contact=0,power=0,outfield=0;
    int hitters=0,fielders=0;
    for (int i=0;i<nl;i++) {
        Eval *e=lineup[i];
        if (e->field>=7 && e->field<=9) { outfield+=sc(e->p,R_OFR); fielders++; }
        if (e->p[P_POSITION]==1) continue;
        steal+=e->stl; running+=e->br; speed+=e->spd;
        contact+=sc(e->p,R_AVK); power+=sc(e->p,R_POW); hitters++;
    }
    double h=hitters ? hitters : 1;
    strategy_compute(plan,(StrategyInput){
        .hitters=hitters,.outfielders=fielders,.outfield=fielders ? outfield/fielders : 50,
        .steal=steal/h,.running=running/h,.speed=speed/h,.contact=contact/h,.power=power/h,
        .nb=nb, .np=np, .good=good, .rested=rested, .bspd=bspd, .bbat=bbat, .lmin_spd=lmin_spd, .worst=worst,
        .penq=penq, .rotq=rotq, .rotstm=rotstm, .ctl=ctl, .carm=carm, .ifd=ifd, .dh=dh});
}

// ---- player strategies: each player's adjustment to the team's situational value ----------------
// Ability against the league (z = standard deviations), the way MLB clubs decide who gets the green
// light: a steal pays only above the break-even success rate (~70%), so below-average base stealers
// lose more than average ones gain (steeper slope under zero); power hitters don't give up swings to
// bunt or to protect a runner; weak bats are bunted and pinch-hit for, strong ones never; big
// platoon splits get platoon pinch hitters. Starters with stuff and stamina get a longer leash
// (the times-through-order penalty bites the weaker ones first); good-control pitchers can pitch
// around a hitter; good holders keep runners close.
static void sign_list(char *out, size_t cap, const char *const *names, const int *v, int n, const int *show, int ns) {
    size_t k = 0; out[0] = 0;
    for (int j = 0; j < ns && k < cap; j++) {
        int i = show[j], d = v[i] - 5; (void)n;
        k += snprintf(out + k, cap - k, "%s%s %s%d", j ? " · " : "", names[i], d > 0 ? "+" : "", d);
    }
}
static void hitter_strategy(Eval *e, RoleRec *r, bool dh) {
    (void)dh;
    int *b = r->bat;
    double st = zz((e->stl + e->spd) / 2.0), pw = fmax(0, zz(e->pow)), bt = zz(e->bat);
    b[RB_STEAL] = clamp5(st >= 0 ? rnd(2.5 * st) : rnd(4 * st));
    b[RB_RUN] = clamp5(rnd(2 * zz(e->br)));
    b[RB_BUNT_HIT] = clamp5(rnd(2 * zz(e->spd) - 3 * pw));
    b[RB_SAC] = clamp5(rnd(-3 * bt) - 1);
    b[RB_HIT_RUN] = clamp5(rnd(2 * zz(e->avk) - 2 * pw));
    double gap = fabs(split_bat(e->p, BAT_VS_L) - split_bat(e->p, BAT_VS_R));
    if (r->starter) {
        // premium glove at catcher, short or center: keep him in
        int prem = (r->field == 2 || r->field == 6 || r->field == 8) && e->def >= 60 ? 2 : 0;
        b[RB_PH_FOR] = clamp5(rnd(-3 * bt) - prem);
        b[RB_PH_PLATOON] = clamp5(rnd(gap / 5));
    } else { b[RB_PH_FOR] = 0; b[RB_PH_PLATOON] = 0; }
    for (int i = 0; i < RB_COUNT; i++) b[i] += 5;
    static const int show[] = { RB_STEAL, RB_RUN, RB_BUNT_HIT, RB_SAC, RB_HIT_RUN, RB_PH_FOR, RB_PH_PLATOON };
    char t[200]; sign_list(t, sizeof t, bat_strategy_names, b, RB_COUNT, show, 7);
    snprintf(r->plan, sizeof r->plan, "팀 대비 %s", t);
}
static void pitcher_strategy(Eval *e, RoleRec *r, bool starter, int pi, int longi, int npen, bool dh) {
    int *pp = r->pit;
    for (int q = 0; q < RP_COUNT; q++) pp[q] = 0;
    double qz = zz(e->q);
    if (starter) pp[RP_HOOK_SP] = clamp5(rnd(-1.5 * (qz + zz(e->stm))));
    else {
        // the closer finishes his inning; long men and mop-up arms eat innings; the rest by quality
        int role = pi == 0 ? -2 : pi == longi || (pi == npen - 1 && npen >= 5) ? -3 : 0;
        pp[RP_HOOK_RP] = clamp5(role - rnd(qz));
    }
    pp[RP_PITCH_AROUND] = clamp5(rnd(zz(e->ctl) - zz(e->best)));
    pp[RP_HOLD] = clamp5(rnd(1.5 * zz(e->hold)));
    for (int q = 0; q < RP_COUNT; q++) pp[q] += 5;
    int *b = r->bat;
    for (int i = 0; i < RB_COUNT; i++) b[i] = 5;
    if (!dh) { b[RB_SAC] = 10; b[RB_STEAL] = 0; b[RB_RUN] = 3; b[RB_HIT_RUN] = 2; }   // the pitcher bats: bunt him, don't run him
    const int sp_show[] = { RP_HOOK_SP, RP_PITCH_AROUND, RP_HOLD }, rp_show[] = { RP_HOOK_RP, RP_PITCH_AROUND, RP_HOLD };
    char t[200]; sign_list(t, sizeof t, pit_strategy_names, pp, RP_COUNT, starter ? sp_show : rp_show, 3);
    snprintf(r->plan, sizeof r->plan, "팀 대비 %s%s", t, !dh ? " · 타석: 희생 번트 +5" : "");
}


// ---- position and batting-order locks (per save) ------------------------------------------------
// A position-locked hitter starts, at that position only; a spot-locked one starts and bats there.
// File: { "id": { "pos": 2-10 or 0, "spot": 1-9 or 0 } } (older files: { "id": pos }).
static int lock_id[ACTIVE_MAX * 4], lock_pos[ACTIVE_MAX * 4], lock_spot[ACTIVE_MAX * 4], nlock = -1; static char lock_save[600];
static NSString *lock_path(void) {
    const char *save = g_save_raw(); if (!save || !store_directory()) return nil;
    uint64_t h = 1469598103934665603ULL;
    for (const unsigned char *q = (const unsigned char *)save; *q; q++) { h ^= *q; h *= 1099511628211ULL; }
    NSString *d = [NSString stringWithFormat:@"%@/strategy", @(store_directory())];
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return [NSString stringWithFormat:@"%@/%016llx-locks.json", d, (unsigned long long)h];
}
static void locks_load(void) {
    const char *save = g_save_raw(); if (!save) { nlock = 0; return; }
    if (nlock >= 0 && !strcmp(lock_save, save)) return;
    snprintf(lock_save, sizeof lock_save, "%s", save); nlock = 0;
    NSString *path = lock_path(); NSData *d = path ? [NSData dataWithContentsOfFile:path] : nil;
    NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if (![j isKindOfClass:NSDictionary.class]) return;
    for (NSString *k in j) {
        int pid = k.intValue, pos = 0, spot = 0; NSObject *v = j[k];
        if ([v isKindOfClass:NSNumber.class]) pos = ((NSNumber *)v).intValue;
        else if ([v isKindOfClass:NSDictionary.class]) { NSDictionary *d = (NSDictionary *)v; pos = [d[@"pos"] intValue]; spot = [d[@"spot"] intValue]; }
        if (pos < 2 || pos > 10) pos = 0;
        if (spot < 1 || spot > 9) spot = 0;
        if (pid > 0 && (pos || spot) && nlock < (int)(sizeof lock_id / sizeof *lock_id)) { lock_id[nlock] = pid; lock_pos[nlock] = pos; lock_spot[nlock] = spot; nlock++; }
    }
}
int roles_lock_get(int id) {
    locks_load();
    for (int i = 0; i < nlock; i++) if (lock_id[i] == id) return lock_pos[i];
    return 0;
}
int roles_spot_get(int id) {
    locks_load();
    for (int i = 0; i < nlock; i++) if (lock_id[i] == id) return lock_spot[i];
    return 0;
}
static void locks_set(int id, int pos, int spot) {
    int i = 0; while (i < nlock && lock_id[i] != id) i++;
    if (pos || spot) {
        if (i == nlock) { if (nlock >= (int)(sizeof lock_id / sizeof *lock_id)) return; nlock++; }
        lock_id[i] = id; lock_pos[i] = pos; lock_spot[i] = spot;
    } else if (i < nlock) { nlock--; lock_id[i] = lock_id[nlock]; lock_pos[i] = lock_pos[nlock]; lock_spot[i] = lock_spot[nlock]; }
    NSMutableDictionary *j = [NSMutableDictionary dictionary];
    for (int k = 0; k < nlock; k++) j[[NSString stringWithFormat:@"%d", lock_id[k]]] = @{ @"pos": @(lock_pos[k]), @"spot": @(lock_spot[k]) };
    NSString *path = lock_path();
    if (path) [[NSJSONSerialization dataWithJSONObject:j options:0 error:nil] writeToFile:path atomically:YES];
}
void roles_lock_set(int id, int pos) {
    locks_load();
    if (pos < 2 || pos > 10) pos = 0;
    locks_set(id, pos, roles_spot_get(id));
    ed_log("roles", "포지션 고정: 선수 %d → %d", id, pos);
}
void roles_spot_set(int id, int spot) {
    locks_load();
    if (spot < 1 || spot > 9) spot = 0;
    locks_set(id, roles_lock_get(id), spot);
    ed_log("roles", "타순 고정: 선수 %d → %d번", id, spot);
}

static const char *const pos_kr[13] = { "", "투수", "포수", "1루수", "2루수", "3루수", "유격수", "좌익수", "중견수", "우익수", "지명타자", "선발", "불펜" };
static const char *pitch_name(int k) { return k >= 0 ? rating_defs[R_PITCH + k].name : "-"; }

// Without the stove model (its feature off or no data): the game's own ratings at each position he
// can play (his own, any he rates as playable, DH; starters and relievers on their own slots).
static void fallback_slots(uint8_t *p, StoveSlot *o) {
    for (int s = 0; s < 13; s++) o->now[s] = o->war[s] = -1;
    o->id = rd32(p, P_ID); o->inj = 0;
    bool pitcher = p[P_POSITION] == 1;
    for (int s = 2; s <= 12; s++) {
        if (pitcher != (s >= 11)) continue;
        if (s == 11 && p[P_ROLE] != 11) continue;
        if (!pitcher && s != 10 && s != p[P_POSITION] && !(posr_fn && posr_fn(p, (short)s, 0, 0, p + FIELDING, 0, (short)-2) >= POS_PLAYABLE)) continue;
        int v = g_ovr(p, s); if (v <= 0 || v > 100) continue;
        o->now[s] = o->war[s] = v;
    }
}

static void by_bat(Eval **v, int n) {   // the best bat first
    for (int i = 1; i < n; i++) { Eval *x = v[i]; int j = i - 1; while (j >= 0 && v[j]->val < x->val) { v[j + 1] = v[j]; j--; } v[j + 1] = x; }
}
static int roles_analyze_impl(RoleRec *out, int max, TeamPlan *plan) {
    memset(plan, 0, sizeof *plan);
    uint8_t *db = g_solo_db(); int team = g_my_team(); uint8_t *t = g_team(team);
    if (!db || !t || !g_owner_thread()) return 0;
    for (int a = 0; a < TS_INN; a++) for (int b = 0; b < TS_SCORE; b++) for (int i = 0; i < TS_COUNT; i++)
        plan->cur[a][b][i] = (int8_t)t[ts_off[i] + a * STRAT_T + b * STRAT_S] + 5;
    for (int i = 0; i < TS_COUNT; i++) plan->current[i] = plan->cur[0][2][i];
    if (!league_model(team)) { ed_log("roles", "리그 레이팅 분포를 읽지 못했어요"); return 0; }

    static StoveSlot sv[ACTIVE_MAX]; int ids[ACTIVE_MAX], nid = 0;
    ClubSnapshot club;
    if (!club_read(&club) || club.team!=team) return 0;
    for (int i=0;i<club.active_count && nid<max;i++)
        if (g_player(club.active[i])) ids[nid++]=club.active[i];
    StoveScale scale = { .k_bat = INFINITY, .k_pit = INFINITY };
    bool model = nid && stove_slot_values(ids, nid, sv, &scale) > 0;
    if (!model) {
        for (int i = 0; i < nid; i++) fallback_slots(g_player(ids[i]), &sv[i]);
        ed_log("roles", "스토브리그 모델 값을 못 받아 게임 레이팅만으로 정해요");
    }

    static Eval ev[ACTIVE_MAX]; Eval *hit[ACTIVE_MAX], *pit[ACTIVE_MAX]; int n = 0, nh = 0, np = 0;
    for (int i = 0; i < nid; i++) {
        uint8_t *p = g_player(ids[i]);
        RoleRec *r = &out[n]; memset(r, 0, sizeof *r);
        r->id = ids[i]; r->pos = p[P_POSITION]; r->pitcher = r->pos == 1;
        if (!g_player_name(p, r->name, sizeof r->name)) snprintf(r->name, sizeof r->name, "#%d", ids[i]);
        Eval *e = &ev[n]; memset(e, 0, sizeof *e); e->p = p; e->idx = n; e->sv = &sv[i];
        if (r->pitcher) { eval_pitcher(e, scale.k_pit); pit[np++] = e; } else { eval_hitter(e, BAT_OVERALL); hit[nh++] = e; }
        n++;
    }
    if (!n) return 0;

    // Hitters: the nine and the depth chart of the batting-order page, against right-handers.
    bool dh = !(no_dh_fn && no_dh_fn(t));
    SaveOptions opt = store_options(g_save_raw());
    static HubBat bats[HUB_BATS]; int nbats = hub_bats(0, bats, HUB_BATS, false);
    Nine nine = club_nine(bats, nbats, 0, opt.order_preset, dh); Depth depth = club_depth(bats, nbats, &nine, 0);
    if (!nine.ok) ed_log("roles", "출전할 수 있는 야수 %d명으로는 모든 자리를 채우지 못해요", nbats);
    Eval *lineup[9], *bench[ACTIVE_MAX]; int nl = 0, nb = 0;
    for (int i = 0; i < nh; i++) {
        hit[i]->field = hit[i]->spot = 0;
        for (int s = 0; s < 9 && nine.ok; s++) if (nine.man[s] >= 0 && bats[nine.man[s]].id == out[hit[i]->idx].id) { hit[i]->field = nine.field[s]; hit[i]->spot = s + 1; }
        if (hit[i]->field) lineup[nl++] = hit[i]; else bench[nb++] = hit[i];
    }
    by_bat(lineup, nl); by_bat(bench, nb);
    const Eval *catcher = NULL; for (int i = 0; i < nl; i++) if (lineup[i]->field == 2) catcher = lineup[i];
    for (int i = 0; i < nl; i++) { const char *w; lineup[i]->def = def_score(lineup[i]->p, lineup[i]->field == 10 ? out[lineup[i]->idx].pos : lineup[i]->field, &w); }

    // Recommend up to five starters with stamina of at least STARTER_STAMINA on the displayed 20–80 scale.
    // Value a rotation slot net of bullpen production lost.
    Eval *rot[5], *pen[ACTIVE_MAX]; int nr = 0, npen = 0;
    bool used[ACTIVE_MAX] = { 0 };
    while (nr < 5) {
        int best = -1;
        for (int i = 0; i < np; i++) {
            if (used[i] || !starter_ready(pit[i]->stm, sv_now(pit[i], 11))) continue;
            double value = model ? pit[i]->sv->war[11] - fmax(0,pit[i]->sv->war[12]) : sv_now(pit[i],11);
            double prev = best < 0 ? -INFINITY : model ? pit[best]->sv->war[11] - fmax(0,pit[best]->sv->war[12]) : sv_now(pit[best],11);
            if (value > prev || (value == prev && pit[i]->stm > pit[best]->stm)) best = i;
        }
        if (best < 0) break;
        used[best] = true; rot[nr++] = pit[best];
    }
    for (int i=1; i<nr; i++) {
        Eval *arm=rot[i]; int j=i;
        while (j>0 && sv_now(rot[j-1],11)<sv_now(arm,11)) { rot[j]=rot[j-1]; j--; }
        rot[j]=arm;
    }
    for (int i = 0; i < np; i++) if (!used[i]) pen[npen++] = pit[i];
    for (int i = 1; i < npen; i++) { Eval *x = pen[i]; int j = i - 1; while (j >= 0 && sv_now(pen[j], 12) < sv_now(x, 12)) { pen[j + 1] = pen[j]; j--; } pen[j + 1] = x; }
    for (int i = 0; i < nr; i++) rot[i]->q = z20(sv_now(rot[i], 11) > 0 ? sv_now(rot[i], 11) : g_ovr(rot[i]->p, 11), 11);
    for (int i = 0; i < npen; i++) pen[i]->q = z20(sv_now(pen[i], 12) > 0 ? sv_now(pen[i], 12) : g_ovr(pen[i]->p, 12), 12);
    // one long man: the bullpen arm (past the top three and the last) best able to start
    int longi = -1;
    for (int i = 3; i < npen - (npen >= 5 ? 1 : 0); i++) {
        if (!starter_ready(pen[i]->stm, sv_now(pen[i], 11))) continue;
        if (longi < 0 || sv_now(pen[i], 11) > sv_now(pen[longi], 11)) longi = i;
    }

    // Team plan: the situational grid, from today's roster.
    plan_compute(plan, lineup, nl, bench, nb, rot, nr, pen, npen, catcher, dh);
    for (int i = 0; i < TS_COUNT; i++) {
        plan->differs[i] = false;
        for (int a = 0; a < TS_INN; a++) for (int b = 0; b < TS_SCORE; b++) if (plan->grid[a][b][i] != plan->cur[a][b][i]) plan->differs[i] = true;
    }

    // Bench roles, as the depth chart has them: backup catcher, first pinch hitter, defensive replacement, first pinch runner.
    enum { B_NONE, B_C, B_PH, B_DEF, B_RUN };
    int brole[ACTIVE_MAX] = { 0 }, bpos[ACTIVE_MAX] = { 0 };
    for (int i = 0; i < nb; i++) {
        #define IS(m) ((m) >= 0 && bats[m].id == out[bench[i]->idx].id)
        if (IS(depth.back[2][0])) brole[i] = B_C;
        else if (IS(depth.hit[0])) brole[i] = B_PH;
        else {
            for (int s = 2; s <= 9 && !brole[i]; s++) if (IS(depth.sub[s])) { brole[i] = B_DEF; bpos[i] = s; }
            if (!brole[i] && IS(depth.run[0])) brole[i] = B_RUN;
        }
        #undef IS
    }

    // Hitter roles and strategies
    for (int i = 0; i < nh; i++) {
        Eval *e = hit[i]; RoleRec *r = &out[e->idx];
        int li = -1, bi = -1;
        for (int k = 0; k < nl; k++) if (lineup[k] == e) li = k;
        for (int k = 0; k < nb; k++) if (bench[k] == e) bi = k;
        for (int q = 0; q < RP_COUNT; q++) r->pit[q] = 5;
        int fp = li >= 0 ? e->field : r->pos;
        const char *dw; int def = def_score(e->p, fp == 10 ? r->pos : fp, &dw);
        e->def = def;
        int k = 0;
        if (li >= 0) {
            int s = e->spot; r->starter = true; r->order = s; r->field = fp;
            snprintf(r->role, sizeof r->role, "주전 %s%s · %d번 타자%s", pos_kr[fp], roles_lock_get(r->id) == fp ? "(고정)" : "", s, roles_spot_get(r->id) == s ? " (타순 고정)" : "");
            if (sv_now(e, fp) <= 0) k = snprintf(r->why, sizeof r->why, "%s 고정 (게임상 이 자리 미숙) · ", pos_kr[fp]);
            else {
                char war[64] = "";
                if (model) snprintf(war, sizeof war, " (한 시즌 WAR %.1f)", e->sv->war[fp]);
                bool moved = fp != r->pos && r->pos >= 2 && r->pos <= 10;
                k = snprintf(r->why, sizeof r->why, "%s 레이팅 %.0f%s%s%s · ", pos_kr[fp], sv_now(e, fp), war,
                             moved ? " · 원래 " : "", moved ? pos_kr[r->pos] : "");
            }
        } else {
            int b = bi >= 0 ? brole[bi] : B_NONE;
            if (b == B_C) snprintf(r->role, sizeof r->role, "벤치 · 백업 포수");
            else if (b == B_PH) snprintf(r->role, sizeof r->role, "벤치 · 대타 1순위");
            else if (b == B_DEF) snprintf(r->role, sizeof r->role, "벤치 · 대수비 (%s)", pos_kr[bpos[bi]]);
            else if (b == B_RUN) snprintf(r->role, sizeof r->role, "벤치 · 대주자 요원");
            else {
                char where[48] = ""; int w = 0, cnt = 0;
                for (int s = 2; s <= 9 && w < (int)sizeof where - 12; s++) if (sv_now(e, s) > 0) w += snprintf(where + w, sizeof where - w, "%s%s", cnt++ ? "/" : "", pos_kr[s]);
                snprintf(r->role, sizeof r->role, cnt ? "벤치 · 백업 (%s)" : "벤치 · 백업", where);
            }
        }
        if (k < 0 || k >= (int)sizeof r->why) k = 0;
        k += snprintf(r->why + k, sizeof r->why - k, "타격 %.0f · 컨택 %d · 파워 %d · 갭 %d · 선구안 %d · 스피드 %d · %s %d",
                      e->val, e->contact, e->pow, e->gap, e->eye, e->spd, dw, def);
        if (k < (int)sizeof r->why && PF.ok)
            k += snprintf(r->why + k, sizeof r->why - k, " · 예상 출루율 %.3f 순장타 %.3f", e->xobp, e->xiso);
        if (e->pa > 0 && k < (int)sizeof r->why)
            snprintf(r->why + k, sizeof r->why - k, " · 올해 %.0f타석 출루율 %.3f 순장타 %.3f (반영 %.0f%%)",
                     e->pa, e->s_obp, e->s_iso, e->wt * 100);

        hitter_strategy(e, r, dh);
    }

    // Pitcher roles and strategies
    for (int i = 0; i < np; i++) {
        Eval *e = pit[i]; RoleRec *r = &out[e->idx];
        int ri = -1, pi = -1;
        for (int k = 0; k < nr; k++) if (rot[k] == e) ri = k;
        for (int k = 0; k < npen; k++) if (pen[k] == e) pi = k;
        // bullpen role codes are the game's own (player strategy +0x25)
        if (ri >= 0) { r->starter = true; r->order = ri + 1; r->bp_role = 0; snprintf(r->role, sizeof r->role, "%d선발%s", ri + 1, ri == 0 ? " · 에이스" : ""); }
        // usage options (+0x26) by primary role: closer 2 = 9th or later; setup 2/1/0 = 8th/7th/6th or
        // later; middle 2 more often, 1 normal, 0 less often, 3 avoid high leverage; long 0 normal, 3 avoid high leverage
        // The stopper plan: the best arm whenever the game hangs on it, the next one closes.
        // Secondary roles are the backups the game turns to when the pitcher ahead cannot go
        // (GAME::insert_closer: secondary closer first, then setup, then stopper).
        else if (pi == 0 && opt.stopper_plan) { r->bp_role = 7; r->bp_usage = 2; r->bp_role2 = 8; snprintf(r->role, sizeof r->role, "스토퍼 · 승부처 우선 투입 · 2차 마무리"); }
        else if (pi == 1 && opt.stopper_plan) { r->bp_role = 8; r->bp_usage = 2; r->bp_role2 = 6; snprintf(r->role, sizeof r->role, "마무리 · 9회 이후 · 2차 셋업"); }
        else if (pi == 0) { r->bp_role = 8; r->bp_usage = 2; r->bp_role2 = 0; snprintf(r->role, sizeof r->role, "마무리 · 9회 이후"); }
        else if (pi == 1) { r->bp_role = 6; r->bp_usage = 2; r->bp_role2 = 8; snprintf(r->role, sizeof r->role, "필승조 셋업맨 · 8회 이후 · 2차 마무리"); }
        else if (pi == 2) { r->bp_role = 6; r->bp_usage = 1; r->bp_role2 = 7; snprintf(r->role, sizeof r->role, "필승조 셋업맨 · 7회 이후 · 2차 스토퍼"); }
        else if (pi == longi) { r->bp_role = 4; r->bp_usage = 0; r->bp_role2 = 2; snprintf(r->role, sizeof r->role, "롱릴리프 · 2차 임시 선발"); }
        else if (pi == npen - 1 && npen >= 5) { r->bp_role = 5; r->bp_usage = 3; r->bp_role2 = 12; snprintf(r->role, sizeof r->role, "추격조 (미들 릴리프, 접전 피함) · 2차 패전처리"); }
        else if (pi == 3 || (pi == 4 && longi == 3)) { r->bp_role = 5; r->bp_usage = 2; r->bp_role2 = 6; snprintf(r->role, sizeof r->role, "중간 계투 · 자주 등판 · 2차 셋업"); }
        else { r->bp_role = 5; r->bp_usage = 1; r->bp_role2 = e->stm >= 50 ? 4 : 0; snprintf(r->role, sizeof r->role, e->stm >= 50 ? "중간 계투 · 2차 롱" : "중간 계투"); }
        int k = 0;
        if (ri >= 0) {
            double rating = sv_now(e, 11);
            char war[64] = "";
            if (model && rating > 0) snprintf(war, sizeof war, " (한 시즌 WAR %.1f)", e->sv->war[11]);
            k = snprintf(r->why, sizeof r->why, "선발 레이팅 %.0f%s · ", fmax(0, rating), war);
        }
        else if (sv_now(e, 12) > 0) {
            int rank = pi + 1; double lev = pi >= 0 && pi < 8 ? scale.pen_lev[pi] : 0;
            k = snprintf(r->why, sizeof r->why, "불펜 레이팅 %.0f (불펜 %d순위%s", sv_now(e, 12), rank, lev > 0 ? " · 리그 이 순위 출전 비중 " : ")");
            if (lev > 0 && k < (int)sizeof r->why) k += snprintf(r->why + k, sizeof r->why - k, "%.2f) · ", lev);
            else if (k < (int)sizeof r->why) k += snprintf(r->why + k, sizeof r->why - k, " · ");
            if (pi == longi && k < (int)sizeof r->why) k += snprintf(r->why + k, sizeof r->why - k, "선발 레이팅 %.0f · ", sv_now(e, 11));
        }
        if (k < 0 || k >= (int)sizeof r->why) k = 0;
        k += snprintf(r->why + k, sizeof r->why - k, "제구 %d · 무브먼트 %d · 주무기 %s %d · 쓸 만한 구종 %d개 · 체력 %d",
                      e->ctl, e->mov, pitch_name(e->best_kind), e->best, e->kinds, e->stm);
        if (e->ip > 0 && k < (int)sizeof r->why)
            snprintf(r->why + k, sizeof r->why - k, " · 올해 %.1f이닝 FIP %.2f (반영 %.0f%%)", e->ip, e->fip, e->pwt * 100);

        pitcher_strategy(e, r, ri >= 0, pi, longi, npen, dh);
    }
    ed_log("roles", "역할 분석: 타자 %d명(주전 %d, %s) · 투수 %d명 · %s", nh, nl, dh ? "지명타자 있음" : "지명타자 없음", np, model ? "스토브리그 모델" : "게임 레이팅");
    return n;
}


// ---- the lineups and depth charts into the game --------------------------------------------------
// TEAM+0x13e4: four default lineups of 0x48 bytes, nine slots { int player; uint8 position; pad }.
// 0-1 without the DH, 2-3 with it; even ones against right-handed starters, odd ones against
// left-handed. Without the DH the pitcher's turn is kept as the game stores it (position 1, or an
// empty slot), batting ninth. After each, TEAM::sync_lineup_to_depth puts the starters at the top
// of that depth chart.
// TEAM+0xc94: a depth chart per lineup, 0x1d4 bytes: 13 positions of 0x24, each { int starter; four of
// { int player; uint8 option; pad } } (TEAM::insert_to_depth). At positions 2-9 the four are backup 1,
// backup 2, the defensive sub and one unused; the option says when a backup starts (TEAM_PAGE::draw_depth:
// 0 never, 1 if the starter is tired, n every nth game). Position 11 lists the pinch hitters, 12 the pinch runners.
enum { TEAM_LINEUPS = 0x13e4, LINEUP_SIZE = 0x48, LINEUP_COUNT = 4,
       TEAM_DEPTH = 0xc94, DEPTH_SIZE = 0x1d4, DEPTH_ROW = 0x24, DEPTH_MEN = 4, PINCH_HITTERS = 11, PINCH_RUNNERS = 12 };
#define REP(...) do { if (report && w < cap) w += (size_t)snprintf(report + w, cap - w, __VA_ARGS__); } while (0)
bool roles_can_start(int id) { uint8_t *t = g_team(g_my_team()); return !available_fn || !t || available_fn(t, id); }
static void depth_man(uint8_t *row, int k, const HubBat *bats, int man, int option) { wr32(row, DEPTH_MEN + 8 * k, man < 0 ? 0 : bats[man].id); row[DEPTH_MEN + 8 * k + 4] = man < 0 ? 0 : (uint8_t)option; }
static void write_depth(uint8_t *chart, const HubBat *bats, const Depth *d) {
    for (int p = 2; p <= 9; p++) {
        uint8_t *row = chart + p * DEPTH_ROW;
        for (int r = 0; r < 2; r++) depth_man(row, r, bats, d->back[p][r], d->every[p][r]);
        depth_man(row, 2, bats, d->sub[p], START_TIRED);   // what the game itself writes for a sub
    }
    for (int k = 0; k < 4; k++) { depth_man(chart + PINCH_HITTERS * DEPTH_ROW, k, bats, d->hit[k], 0); depth_man(chart + PINCH_RUNNERS * DEPTH_ROW, k, bats, k < 2 ? d->run[k] : -1, 0); }
}
static int apply_lineups(char *report, size_t cap) {
    size_t w = 0; if (report && cap) report[0] = 0;
    uint8_t *t = g_team(g_my_team());
    if (!lineups_ok) { REP("이 게임 빌드에서 라인업 위치를 확인하지 못했어요."); return -1; }
    if (!t || !g_solo_db() || !g_owner_thread()) { REP("내 팀을 읽지 못했어요."); return -1; }
    static HubBat bats[HUB_BATS]; int nbats = hub_bats(0, bats, HUB_BATS, false), changed = 0, done = 0, preset = store_options(g_save_raw()).order_preset;
    Depth shown = { .hit = { -1, -1, -1, -1 }, .run = { -1, -1 } };
    for (int L = 0; L < LINEUP_COUNT; L++) {
        bool dh = L >= 2; int side = L & 1; const char *vs = side ? "좌투 상대" : "우투 상대", *rule = dh ? "DH" : "DH 없음";
        Nine q = club_nine(bats, nbats, side, preset, dh);
        if (!q.ok) { REP("%s · %s: 채우지 못한 자리가 있어 그대로 뒀어요\n", vs, rule); continue; }
        if (q.clash) { REP("%s · %s: 포지션·타순 고정이 서로 맞지 않아 그대로 뒀어요\n", vs, rule); continue; }
        uint8_t *lu = t + TEAM_LINEUPS + L * LINEUP_SIZE, *chart = t + TEAM_DEPTH + L * DEPTH_SIZE;
        uint8_t old[9][8], out[9][8], was[DEPTH_SIZE]; memcpy(old, lu, sizeof old); memcpy(was, chart, sizeof was); memset(out, 0, sizeof out);
        for (int s = 0; s < 9; s++) if (q.man[s] >= 0) { wr32(out[s], 0, bats[q.man[s]].id); out[s][4] = (uint8_t)q.field[s]; }
        if (!dh) for (int i = 0; i < 9; i++) if (old[i][4] == 1 || (old[i][4] == 0 && rd32(old[i], 0) <= 0)) { memcpy(out[8], old[i], 8); break; }   // the pitcher's turn, as the game keeps it
        if (memcmp(out, old, sizeof out)) { memcpy(lu, out, sizeof out); changed++; }
        if (sync_depth_fn) sync_depth_fn(t, L);
        Depth d = club_depth(bats, nbats, &q, side);
        if (depth_ok) { write_depth(chart, bats, &d); changed += memcmp(chart, was, sizeof was) != 0; }
        if (dh && !side) shown = d;
        done++;
    }
    if (done) REP("타순%s %d개 (우투·좌투 상대 × DH 유무)\n", depth_ok ? "·뎁스 차트" : "", done);
    if (!depth_ok) REP("이 게임 빌드에서 뎁스 차트 위치를 확인하지 못해 백업·대수비·대타·대주자는 그대로 뒀어요\n");
    else if (shown.hit[0] >= 0) {
        REP("우투 상대 대타: "); for (int k = 0; k < 4 && shown.hit[k] >= 0; k++) REP("%s%s", k ? ", " : "", bats[shown.hit[k]].name);
        if (shown.run[0] >= 0) REP(" · 대주자: "); for (int k = 0; k < 2 && shown.run[k] >= 0; k++) REP("%s%s", k ? ", " : "", bats[shown.run[k]].name);
        REP("\n");
    }
    ed_log("roles", "타순·뎁스 차트 적용: %d개 중 %d곳 바뀜", done, changed);
    return done ? changed : -1;
}

// ---- applying ---------------------------------------------------------------------------------
// The recommended rotation (in order) and bullpen roles into the game. The pitcher due to start next
// stays next. The rotation is as long as the recommendation (five), in order but watching fatigue, and its
// starters relieve only when the game hangs on it, as the staff page has it. Returns places changed, -1 if not possible.
static int apply_staff(const RoleRec *recs, int n, char *report, size_t cap) {
    size_t w = 0; if (report && cap) report[0] = 0;
    uint8_t *t = g_team(g_my_team());
    if (!staff_ok || !strategy_fn) { REP("이 게임 빌드에서 투수진 위치를 확인하지 못했어요."); return -1; }
    if (!t || !g_solo_db() || !g_owner_thread()) { REP("내 팀을 읽지 못했어요."); return -1; }
    int rot[5] = { 0 }, nr = 0, changed = 0;
    for (int i = 0; i < n; i++) if (recs[i].pitcher && recs[i].starter && recs[i].order >= 1 && recs[i].order <= 5) { rot[recs[i].order - 1] = recs[i].id; }
    for (int k = 0; k < 5; k++) if (rot[k]) nr = k + 1;
    if (nr < 1) { REP("추천 선발이 없어요."); return -1; }
    uint8_t *st = t + TEAM_STAFF;
    int size = 5, next = st[STAFF_NEXT];
    int old[STAFF_SLOTS], now[STAFF_SLOTS] = { 0 };
    for (int k = 0; k < STAFF_SLOTS; k++) old[k] = rd32(st, k * 4);
    for (int k = 0; k < nr; k++) now[k] = rot[k];
    int next_id = next < STAFF_SLOTS ? old[next] : 0;
    StaminaScale scale = g_stamina_scale(rd32(t, TEAM_LEAGUE));
    for (int k = 0; k < size; k++) {
        bool active = false;
        for (int j = 0; j < ACTIVE_MAX; j++) if (now[k] > 0 && rd32(t, TEAM_ACTIVE + j*4) == now[k]) active = true;
        uint8_t *p = active ? g_player(now[k]) : NULL;
        if ((k < 5 && !rot[k]) || !p || p[P_POSITION] != 1 || !starter_eligible(g_stamina(p, scale))) {
            REP("%d선발 공석 또는 체력 %d 미달로 적용 중단. 내부 콜업 후 다시 분석하세요.", k+1, STARTER_STAMINA);
            return -1;
        }
        for (int j = 0; j < k; j++) if (now[k] == now[j]) { REP("선발 중복으로 적용 중단"); return -1; }
    }
    for (int i = 0; i < n; i++) if (recs[i].pitcher && (recs[i].bp_role2 == 2 || recs[i].bp_role == 2) &&
        !starter_eligible(g_stamina(g_player(recs[i].id), scale))) { REP("임시 선발 체력 미달"); return -1; }
    if (memcmp(now, old, sizeof now)) { for (int k = 0; k < STAFF_SLOTS; k++) wr32(st, k * 4, now[k]); changed++; }
    if (st[STAFF_SIZE] != size) { st[STAFF_SIZE] = (uint8_t)size; changed++; }
    if (st[STAFF_NEXT] >= size) st[STAFF_NEXT] = 0;
    for (int k = 0; k < size; k++) if (next_id && now[k] == next_id) { st[STAFF_NEXT] = (uint8_t)k; break; }
    if (rest_ok && (st[STAFF_MODE] != MODE_STRICT_RESTED || st[STAFF_RELIEF] || st[STAFF_CRUCIAL] != 1)) { st[STAFF_MODE] = MODE_STRICT_RESTED; st[STAFF_RELIEF] = 0; st[STAFF_CRUCIAL] = 1; changed++; }
    REP("로테이션: ");
    for (int k = 0; k < size; k++) {
        uint8_t *p = now[k] > 0 ? g_player(now[k]) : NULL; char name[96] = "-";
        if (p && !g_player_name(p, name, sizeof name)) snprintf(name, sizeof name, "#%d", now[k]);
        REP("%d.%s%s ", k + 1, name, k == st[STAFF_NEXT] ? "(다음)" : "");
    }
    // bullpen roles; starters lose any bullpen role so the game never calls them in relief
    static const char *const role_kr[13] = { [2] = "임시 선발", [3] = "스페셜리스트", [4] = "롱", [5] = "미들", [6] = "셋업", [7] = "스토퍼", [8] = "마무리",
                                             [9] = "위기 때 등판", [10] = "오프너", [11] = "팔로워", [12] = "패전처리" };
    REP("\n불펜: ");
    for (int i = 0; i < n; i++) {
        if (!recs[i].pitcher) continue;
        uint8_t *p = g_player(recs[i].id); uint8_t *s = p && g_mine(p) ? strategy_fn(p, 0) : NULL;
        if (!s) continue;
        bool starts = false;
        for (int k = 0; k < size; k++) if (now[k] == recs[i].id) starts = true;
        int role = starts ? 0 : recs[i].bp_role, usage = starts ? 0 : recs[i].bp_usage;
        int role2 = starts ? 0 : recs[i].bp_role2;
        if (role != 0 && (role < 2 || role > 8)) continue;   // not a role the game knows: leave his as is
        if (role2 != 0 && (role2 < 2 || role2 > 12 || role2 == 10 || role2 == 11)) role2 = 0;   // opener / follower: not ours
        if (recs[i].starter && s[PS_ROLE] < 3) continue;   // none / rotation / emergency starter: fine as is
        if (s[PS_ROLE] != role || s[PS_ROLE2] != role2 || s[PS_USAGE] != usage) {
            s[PS_ROLE] = (uint8_t)role; s[PS_ROLE2] = (uint8_t)role2; s[PS_USAGE] = (uint8_t)usage; changed++;
        }
        if (!recs[i].starter && role_kr[role])
            REP("%s(%s%s%s%s) ", recs[i].name, role_kr[role], role == 5 && usage == 3 ? "·추격조" : "", role2 ? "/2차 " : "", role2 ? role_kr[role2] : "");
    }
    ed_log("roles", "투수진 적용: %d곳 바뀜", changed);
    return changed;
}

static int roles_apply_players_impl(const RoleRec *recs, int n) {
    if (!strategy_fn || !g_solo_db() || !g_owner_thread()) return 0;
    int done = 0;
    for (int i = 0; i < n; i++) {
        uint8_t *p = g_player(recs[i].id);
        if (!p || !g_mine(p)) continue;
        uint8_t *s = strategy_fn(p, 0);
        if (!s) continue;
        for (int k = 0; k < RB_COUNT; k++) s[bat_off[k]] = (uint8_t)(int8_t)(recs[i].bat[k] - 5);
        for (int k = 0; k < RP_COUNT; k++) s[pit_off[k]] = (uint8_t)(int8_t)(recs[i].pit[k] - 5);
        s[PS_MODE] = 0;  // adjust to team: the game adds these to the team's situational value
        done++;
    }
    ed_log("roles", "선수 전략 %d명 적용", done);
    return done;
}

static bool roles_apply_team_impl(const TeamPlan *plan) {
    uint8_t *t = g_team(g_my_team());
    if (!t || !g_solo_db() || !g_owner_thread()) return false;
    for (int a = 0; a < TS_INN; a++)
        for (int b = 0; b < TS_SCORE; b++)
            for (int i = 0; i < TS_COUNT; i++)
                t[ts_off[i] + a * STRAT_T + b * STRAT_S] = (uint8_t)(int8_t)(plan->grid[a][b][i] - 5);
    ed_log("roles", "팀 전략 적용 (이닝 3 × 점수 5 상황별)");
    return true;
}

static int roles_apply_club_impl(char *report, size_t cap) {
    static RoleRec recs[ACTIVE_MAX]; TeamPlan plan; char part[2][2000]; size_t w = 0; if (report && cap) report[0] = 0;
    if (!g_owner_thread() || !g_solo_db()) { REP("게임에서 세이브를 먼저 열어 주세요."); return -1; }
    int a = apply_lineups(part[0], sizeof part[0]), b = apply_staff(recs, roles_analyze(recs, ACTIVE_MAX, &plan), part[1], sizeof part[1]);
    REP("%s%s", part[0], part[1]);
    return a < 0 && b < 0 ? -1 : (a > 0 ? a : 0) + (b > 0 ? b : 0);
}


// One at a time: the tab's buttons (main thread) and the injured list automation (the game's
// simulation thread) share the analysis buffers above.
static pthread_mutex_t roles_lock = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;
int roles_analyze(RoleRec *out, int max, TeamPlan *plan) { pthread_mutex_lock(&roles_lock); int r = roles_analyze_impl(out, max, plan); pthread_mutex_unlock(&roles_lock); return r; }
int roles_apply_players(const RoleRec *recs, int n) { pthread_mutex_lock(&roles_lock); int r = roles_apply_players_impl(recs, n); pthread_mutex_unlock(&roles_lock); return r; }
bool roles_apply_team(const TeamPlan *plan) { pthread_mutex_lock(&roles_lock); bool r = roles_apply_team_impl(plan); pthread_mutex_unlock(&roles_lock); return r; }
int roles_apply_club(char *report, size_t cap) { pthread_mutex_lock(&roles_lock); int r = roles_apply_club_impl(report, cap); pthread_mutex_unlock(&roles_lock); return r; }

// Preflight.
const char *roles_self_test(void) {
    // Positions: never two players at one, and the best total - not the greedy one. Player 1 is the
    // best catcher, but the team is better with him at short and player 0 catching.
    {
        double v[4 * 9]; int slot[4];
        for (int i = 0; i < 4 * 9; i++) v[i] = NO_SLOT;
        v[0 * 9 + 0] = 5;                       // player 0: catcher only
        v[1 * 9 + 0] = 6; v[1 * 9 + 1] = 4;     // player 1: catcher or short
        v[2 * 9 + 1] = 2;                       // player 2: short only
        v[3 * 9 + 2] = 1;                       // player 3: third slot only
        pick_lineup(v, 4, 2, slot);
        if (slot[0] != 0 || slot[1] != 1 || slot[2] != -1 || slot[3] != -1) return "포지션 배치가 최선이 아님";
        pick_lineup(v, 4, 3, slot);
        bool used[3] = { 0 };
        for (int i = 0; i < 4; i++) if (slot[i] >= 0) { if (used[slot[i]]) return "한 포지션에 두 명이 배치됨"; used[slot[i]] = true; }
        if (!used[0] || !used[1] || !used[2]) return "채울 수 있는 포지션이 비어 있음";
    }
    // Situational tables: one-run plays only grow from the early innings to a late close game.
    return strategy_check();
}
