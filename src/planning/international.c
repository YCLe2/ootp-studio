#include "international.h"
#include "../finance/dollars.h"
#include "layout.h"
#include "../features.h"
#include "../game.h"
#include "../core.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

static bool ok_rating(int v) { return v>0 && v<=100; }
static int cmp_desc_f(const void *a,const void *b) {
    float x=*(const float *)a,y=*(const float *)b;
    return (x<y)-(x>y);
}
// ---- international amateur free agents ------------------------------------------------------
// TEAM: international bonus pool +0x25d0, spent so far +0x3c68 (TEAM::sign_free_agent adds each
// bonus there); LEAGUE +0x317 international FA on, +0x32c hard cap (TEAM::can_sign_international_fa);
// PLAYER +0xdfb international amateur, +0xdee already in a club's complex.
enum { TM_IAFA_POOL = 0x25d0, TM_IAFA_SPENT = 0x3c68, LG_IAFA_ON = 0x317, LG_IAFA_HARD = 0x32c,
       P_IAFA = 0xdfb, P_IAFA_COMPLEX = 0xdee, PO_LIST = 0x1768, PO_COUNT = 0x1774,
       OF_BONUS = 0x24, OF_TEAM = 0x28, OF_DISC = 0xb0, OF_SUBMITTED = 0xb2, OF_STATUS = 0xb6, OF_EXT = 0xd8, OF_DELETED = 0xe0 };
static uint8_t (*iafa_elig_fn)(void *p, const void *lg);
static int (*iafa_demand_fn)(void *p, uint8_t h, const void *team);
static int (*iafa_offers_fn)(const void *team, uint8_t over);
static uint8_t (*iafa_neg_fn)(void *lg);
static void (*co_ctor)(void *o), (*co_dtor)(void *o), (*co_init)(void *o, int player, int team, uint8_t ext, uint8_t minor);
static void (*co_compare)(const void *mine, const void *other, void *status);   // CONTRACT_OFFER::compare_contract: no randomness, writes only status
static int iafa_layout = -1;   // 1 offsets confirmed in this build
bool iafa_check(void) {
    if (iafa_layout >= 0) return iafa_layout;
    iafa_elig_fn = (void *)sym("__ZN6PLAYER19is_intl_fa_eligibleEPK6LEAGUE");
    iafa_demand_fn = (void *)sym("__ZN6PLAYER38get_international_signing_bonus_demandEhPK4TEAM");
    iafa_offers_fn = (void *)sym("__ZNK4TEAM30get_international_offers_totalEh");
    iafa_neg_fn = (void *)sym("__ZN6LEAGUE22is_intl_fa_negotiationEv");
    co_ctor = (void *)sym("__ZN14CONTRACT_OFFERC2Ev"); co_dtor = (void *)sym("__ZN14CONTRACT_OFFERD1Ev");
    co_init = (void *)sym("__ZN14CONTRACT_OFFER4initEiihh"); co_compare = (void *)sym("__ZNK14CONTRACT_OFFER16compare_contractEPKS_R21CONTRACT_OFFER_STATUS");
    uintptr_t s, e, f; bool ok = iafa_elig_fn && iafa_demand_fn && iafa_offers_fn && iafa_neg_fn;
    if (ok && sym_range("__ZN4TEAM25can_sign_international_faEii", &s, &e))
        ok = find_pattern(s, e, "41 8b 86 68 3c 00 00", &f) >= 1 && find_pattern(s, e, "41 3b 86 d0 25 00 00", &f) >= 1 &&
             find_pattern(s, e, "80 b8 17 03 00 00 00", &f) >= 1;
    else ok = false;
    if (ok && sym_range("__ZN6PLAYER19is_intl_fa_eligibleEPK6LEAGUE", &s, &e)) ok = find_pattern(s, e, "41 80 be fb 0d 00 00 00", &f) >= 1;
    else ok = false;
    iafa_layout = ok;
    if (!ok) ed_log("stove", "국제 아마추어 데이터 위치가 이 게임 빌드와 달라 추천을 끕니다");
    return ok;
}
// The bonus that takes him from the club holding his best offer, as PLAYER::react_to_offers decides: my offer (his best
// offer's terms, LEAGUE::check_free_agent_movements copies them so, with my bonus) must come out of
// CONTRACT_OFFER::compare_contract against it as better (status 1; a tie goes to his loyalty and sympathy). PLAYER
// +0x1788 his best offer's id, in the database's offer table (db +0x1e8, +0x1f4 of them). 0: none to beat; -1: no bonus
// up to `hi` does it.
enum { P_BEST_OFFER = 0x1788, DB_OFFERS = 0x1e8, DB_NOFFERS = 0x1f4, OF_ID = 0xdc, CO_BODY = 0x8c, BID_STEP = 10000 };
static int iafa_bid_to_win(uint8_t *p, int my, int lo, int hi) {
    if (!co_ctor || !co_dtor || !co_init || !co_compare || !g_owner_thread()) return 0;
    const uint8_t *db = g_db(); int id = rd32(p, P_BEST_OFFER), n = rd32(db, DB_NOFFERS); uint8_t **tab = rdptr(db, DB_OFFERS);
    if (id <= 0 || id > n || !tab || !tab[id - 1]) return 0;
    const uint8_t *best = tab[id - 1]; if (rd32(best, OF_TEAM) == my || rd32(best, OF_ID) != id) return 0;
    _Alignas(16) uint8_t o[0x400]; memset(o, 0, sizeof o); co_ctor(o);
    memcpy(o + 8, best + 8, CO_BODY); co_init(o, rd32(p, P_ID), my, 0, 0);
    #define WINS(b) ({ uint8_t _st[16] = { 0 }; wr32(o, OF_BONUS, (b)); co_compare(o, best, _st); rd16(_st, 6) == 1; })
    int a = lo < BID_STEP ? BID_STEP : (lo + BID_STEP - 1) / BID_STEP * BID_STEP, z = hi / BID_STEP * BID_STEP, got = -1;
    if (a <= z && WINS(z)) { got = z; while (a < z) { int m = (a + z) / 2 / BID_STEP * BID_STEP; if (m < a) m = a; if (WINS(m)) z = got = m; else a = m + BID_STEP; } got = z; }
    #undef WINS
    co_dtor(o); return got;
}

// ---- what an amateur becomes, read off the league's own age cohorts ------------------------------
// A prospect's potential is ranked among everyone aged 16-19 in the league's system (club
// organisations, the international pool, the draft pool); his rank per birth year r is the number of
// better prospects in one year's crop. At a later age A he is taken to be what the r-th best player
// of age A in the league's organisations is today. Players who never make it (released, retired,
// stuck below) drop out of the older cohorts, so a rank past a cohort's size is no player at all:
// success, failure, development and aging all come from the save, with no assumed rate.
enum { CO_YOUNG_LO = 16, CO_YOUNG_HI = 19, CO_AGE_HI = 40, CO_STEPS = 25,
       P_SIGNED_SEASON = 0x8c8 + 0x34 };   // the player's PLAYER_CONTRACT at +0x8c8 (years at +0x93c = +0x74)
typedef struct { float *r[2][CO_AGE_HI + 1]; int n[2][CO_AGE_HI + 1]; float *young[2]; int ny[2]; } Cohort;
bool org_in_league(const uint8_t *p, int league) {
    int org = rd32(p, P_ORG); if (org <= 0) org = rd32(p, P_TEAM);
    uint8_t *t = org > 0 ? g_team(org) : NULL;
    return t && rd32(t, TEAM_LEAGUE) == league;
}
static void cohort_free(Cohort *C) {
    for (int t = 0; t < 2; t++) { free(C->young[t]); for (int a = 0; a <= CO_AGE_HI; a++) free(C->r[t][a]); }
    memset(C, 0, sizeof *C);
}
static bool cohort_build(Cohort *C, int league) {
    memset(C, 0, sizeof *C);
    int count = g_player_count(); if (count <= 0) return false;
    for (int t = 0; t < 2; t++) {
        C->young[t] = calloc(count, sizeof(float));
        for (int a = CO_YOUNG_LO; a <= CO_AGE_HI; a++) C->r[t][a] = calloc(count / 8 + 64, sizeof(float));
    }
    int cap = count / 8 + 64;
    for (int i = 0; i < count; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_DELETED] || p[0x40]) continue;
        int age = rd16(p, P_AGE); if (age < CO_YOUNG_LO || age > CO_AGE_HI) continue;
        int t = p[P_POSITION] == 1; bool org = org_in_league(p, league);
        if (age <= CO_YOUNG_HI && (org || p[P_IAFA] || p[0xded])) {
            int pt = g_pot(p, 0); if (ok_rating(pt) && C->young[t]) C->young[t][C->ny[t]++] = pt;
        }
        if (org) {
            int o = g_ovr(p, 0); if (ok_rating(o) && C->r[t][age] && C->n[t][age] < cap) C->r[t][age][C->n[t][age]++] = o;
        }
    }
    for (int t = 0; t < 2; t++) {
        if (!C->young[t]) { cohort_free(C); return false; }
        qsort(C->young[t], C->ny[t], sizeof(float), cmp_desc_f);
        for (int a = CO_YOUNG_LO; a <= CO_AGE_HI; a++) if (C->r[t][a]) qsort(C->r[t][a], C->n[t][a], sizeof(float), cmp_desc_f);
    }
    return C->ny[0] > 0 && C->ny[1] > 0;
}
// better prospects per birth year than a potential of `pot`
static double cohort_rank(const Cohort *C, int t, double pot) {
    int above = 0, tie = 0;
    for (int i = 0; i < C->ny[t]; i++) { if (C->young[t][i] > pot) above++; else if (C->young[t][i] == pot) tie++; }
    return (above + tie * 0.5) / (CO_YOUNG_HI - CO_YOUNG_LO + 1);
}
// rating of the r-th best of age `age` today (interpolated); < 0 when the cohort has no such player
static double cohort_rating(const Cohort *C, int t, int age, double r) {
    if (age < CO_YOUNG_LO || age > CO_AGE_HI) return -1;
    int n = C->n[t][age]; if (n <= 0 || r >= n) return -1;
    int i = (int)r; double f = r - i;
    double a = C->r[t][age][i], b = i + 1 < n ? C->r[t][age][i + 1] : a;
    return a + (b - a) * f;
}

// International amateurs clubs in the league signed per season: undrafted players of the league's
// organisations whose contract was signed at 19 or younger, by season signed (last three seasons).
typedef struct { double mean; int max, seasons, teams; } IafaPace;
static IafaPace iafa_pace(int league, int season) {
    IafaPace P = { 0 };
    int teams = rd32(g_db(), DB_TEAM_COUNT); if (teams <= 0 || teams > 1000) return P;
    enum { SEAS = 3 };
    int *cnt = calloc((size_t)(teams + 1) * SEAS, sizeof(int)); if (!cnt) return P;
    int count = g_player_count();
    for (int i = 0; i < count; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_DELETED] || !p[P_HAS_CONTRACT]) continue;
        if ((uint16_t)rd16(p, P_DRAFT_YEAR) > 0 || p[P_DRAFT_ROUND] > 0) continue;
        int org = rd32(p, P_ORG); if (org <= 0) org = rd32(p, P_TEAM);
        if (org <= 0 || org > teams) continue;
        uint8_t *tm = g_team(org); if (!tm || rd32(tm, TEAM_LEAGUE) != league) continue;
        int signed_s = rd16(p, P_SIGNED_SEASON), back = season - signed_s;
        if (back < 0 || back >= SEAS) continue;
        if (rd16(p, P_AGE) - back > CO_YOUNG_HI) continue;
        cnt[org * SEAS + back]++;
    }
    long long sum = 0; int cells = 0, nteams = 0;
    for (int t = 1; t <= teams; t++) {
        uint8_t *tm = g_team(t); if (!tm || rd32(tm, TEAM_LEAGUE) != league) continue;
        nteams++;
        for (int b = 0; b < SEAS; b++) { int c = cnt[t * SEAS + b]; sum += c; cells++; if (c > P.max) P.max = c; }
    }
    free(cnt);
    P.teams = nteams; P.seasons = SEAS;
    P.mean = cells ? (double)sum / cells : 0;
    return P;
}

bool iafa_analyze(IafaReport *R,const IafaModel *model) {
    memset(R, 0, sizeof *R);
    if (!feature_state(F_STOVE)->ok) { snprintf(R->error, sizeof R->error, "%s", feature_state(F_STOVE)->why); return false; }
    if (!iafa_check()) { snprintf(R->error, sizeof R->error, "이 게임 빌드에서 국제 아마추어 정보를 읽지 못해요"); return false; }
    uint8_t *db = g_solo_db(); int my = g_my_team(); uint8_t *team = db ? g_team(my) : NULL;
    if (!team) { snprintf(R->error, sizeof R->error, "%s", g_context_problem() ?: "세이브를 읽지 못했어요"); return false; }
    uint8_t *lg = g_league(rd32(team, TEAM_LEAGUE));
    if (!lg) { snprintf(R->error, sizeof R->error, "내 리그 정보를 읽지 못했어요"); return false; }
    if (!lg[LG_IAFA_ON]) { snprintf(R->error, sizeof R->error, "이 리그는 국제 아마추어 FA를 쓰지 않아요"); return false; }
    R->hard_cap = lg[LG_IAFA_HARD] != 0;
    R->open = iafa_neg_fn(lg) != 0;
    R->pool = rd32(team, TM_IAFA_POOL); R->spent = rd32(team, TM_IAFA_SPENT); R->pending = iafa_offers_fn(team, 0);
    R->avail = R->pool - R->spent - R->pending; if (R->avail < 0) R->avail = 0;

    // the pool, as LEAGUE::get_international_free_agents builds it
    enum { CAP = 1500 };
    uint8_t **pl = calloc(CAP, sizeof *pl); int np = 0, count = g_player_count();
    if (!pl) { snprintf(R->error, sizeof R->error, "메모리가 부족해요"); return false; }
    for (int i = 0; i < count && np < CAP; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || !p[P_IAFA] || p[P_IAFA_COMPLEX] || rd16(p, P_AGE) > 19 || !iafa_elig_fn(p, lg)) continue;
        pl[np++] = p;
    }
    if (!np) { free(pl); snprintf(R->error, sizeof R->error, "지금 계약할 수 있는 국제 아마추어 FA가 없어요 (시장이 열리면 생겨요)"); return false; }
    typedef struct { uint8_t *p; int demand, rival, bid, mine, game; double v; char why[120]; } Opt;
    Opt *O = calloc(np, sizeof *O);
    if (!O) { free(pl); free(O); snprintf(R->error, sizeof R->error, "메모리가 부족해요"); return false; }
    for (int i = 0; i < np; i++) {
        uint8_t *p = pl[i]; Opt *o = &O[i]; o->p = p; o->v = -1;
        o->demand = iafa_demand_fn(p, 0, team); if (o->demand < 0) o->demand = 0;
        // open bonus offers on him: the best other club's, and mine
        int n = rd32(p, PO_COUNT); uint8_t **list = rdptr(p, PO_LIST);
        for (int k = 0; list && n > 0 && n < 5000 && k < n; k++) {
            const uint8_t *of = list[k];
            if (!of || of[OF_DELETED] || !of[OF_SUBMITTED] || of[OF_DISC] || of[OF_EXT] || rd16(of, OF_STATUS) == 15) continue;
            int b = rd32(of, OF_BONUS); if (b <= 0) continue;
            if (rd32(of, OF_TEAM) == my) { if (b > o->mine) o->mine = b; }
            else if (b > o->rival) o->rival = b;
        }
        // the price to sign him: his demand, and what beats his best offer in the game's own comparison
        int beat = o->rival ? iafa_bid_to_win(p, my, o->demand, (int)fmax(R->avail, o->demand)) : 0;
        long long need = o->demand > o->rival ? o->demand : o->rival + 1;
        o->bid = beat > 0 ? (beat > o->demand ? beat : o->demand) : beat < 0 ? 0 : (int)(((need + 49999) / 50000) * 50000);
        o->game = beat;
    }
    // value: WAR above what my organisation already has at his spot, season by season, from the
    // cohort model; picked one by one so a second prospect at a filled spot is worth less
    int league_id = rd32(team, TEAM_LEAGUE), season = g_league_season(league_id);
    int fa_years = (uint16_t)rd16(lg, LG_FA_YEARS); if (fa_years <= 0 || fa_years > 15) fa_years = 6;
    IafaPrices cal={0}; bool cal_ok = model->prices(league_id, fa_years, &cal);
    Cohort C = { 0 }; bool co_ok = cal_ok && cohort_build(&C, league_id);
    IafaPace pace = iafa_pace(league_id, season);
    int cap_n = pace.max;   // most a club in this league signed in one season (0 = could not tell: no cap)
    // depth at each spot: my organisation's WAR there by season, best first (d-th best is the one a
    // newcomer must beat: one per field spot, a rotation, a bullpen)
    enum { DEPTH_MAX = 16 };
    static float dep[SL_N][CO_STEPS][DEPTH_MAX]; static int dn[SL_N][CO_STEPS];
    memset(dn, 0, sizeof dn);
    #define DEPTH(s) ((s) == SL_SP ? ROT : (s) == SL_RP ? PEN : 1)
    #define DEP_ADD(s, k, w) do { int _n = dn[s][k]; if (_n < DEPTH_MAX) { dep[s][k][_n] = (float)(w); dn[s][k]++; } \
        else if ((w) > dep[s][k][DEPTH_MAX - 1]) dep[s][k][DEPTH_MAX - 1] = (float)(w); \
        qsort(dep[s][k], dn[s][k], sizeof(float), cmp_desc_f); } while (0)
    double *traj = calloc((size_t)np * CO_STEPS, sizeof(double)); int *slot_of = calloc(np, sizeof(int));
    double *rank = calloc(np, sizeof(double));
    if (!traj || !slot_of || !rank) {
        free(traj); free(slot_of); free(rank); cohort_free(&C); free(O); free(pl);
        snprintf(R->error,sizeof R->error,"국제 아마추어 분석 메모리 부족");
        return false;
    }
    if (co_ok) {
        int count = g_player_count(); Cand c;
        for (int i = 0; i < count; i++) {   // my organisation
            uint8_t *p = g_player_at(i); if (!p || p[P_DELETED] || !g_mine(p) || !model->player(&c, p, 1, 0)) continue;
            int s = c.bslot, ctl = model->control(&c, fa_years, 0), t = c.pitcher;
            double r = c.age <= CO_YOUNG_HI ? cohort_rank(&C, t, c.pot0) : -1;
            for (int k = 0; k < CO_STEPS && k <= ctl + (c.age <= CO_YOUNG_HI ? CO_STEPS : 0); k++) {
                double w;
                if (r >= 0) { double rt = cohort_rating(&C, t, c.age + k, r); w = rt < 0 ? 0 : war_of(model->scale(s), rt); }
                else w = model->war(&c, k);
                if (w > 0) DEP_ADD(s, k, w);
            }
        }
        for (int i = 0; i < np; i++) {   // the pool: his WAR by season from the cohort model
            Opt *o = &O[i]; if (!model->player(&c, o->p, 1, 0)) continue;
            int t = c.pitcher; slot_of[i] = c.bslot; rank[i] = cohort_rank(&C, t, c.pot0);
            for (int k = 0; k < CO_STEPS; k++) {
                double rt = cohort_rating(&C, t, c.age + k, rank[i]);
                traj[(size_t)i * CO_STEPS + k] = rt < 0 ? 0 : fmax(0, war_of(model->scale(c.bslot), rt));
            }
        }
    }
    // a prospect's worth given the depth: WAR above the d-th best at his spot, each season he is under
    // control (fa_years from his first season above replacement), at the market price less the minimum salary
    #define WORTH(i) ({ double _v = 0; int _s = slot_of[i], _d = DEPTH(_s), _start = -1; \
        for (int _k = 0; _k < CO_STEPS && (_start < 0 || _k < _start + fa_years); _k++) { \
            double _w = traj[(size_t)(i) * CO_STEPS + _k]; if (_start < 0 && _w > 0) _start = _k; if (_start < 0) continue; \
            double _inc = dn[_s][_k] >= _d ? dep[_s][_k][_d - 1] : 0; \
            _v += fmax(0, (_w - _inc) * cal.dpw - cal.min_sal); } _v; })
    long long left = R->avail; int nsigned = 0, have = 0;
    for (int i = 0; i < np; i++) if (O[i].mine) have++;   // my open offers count toward the season's signings
    if (co_ok && traj) {
        for (int i = 0; i < np; i++) O[i].v = WORTH(i);   // alone, before any pick
        for (;;) {
            if (cap_n > 0 && nsigned + have >= cap_n) break;
            int best = -1; double bg = 0;
            for (int i = 0; i < np; i++) {
                if (O[i].mine || O[i].bid <= 0 || O[i].bid > left) continue;
                double g = WORTH(i) - O[i].bid;
                if (g > bg) { bg = g; best = i; }
            }
            if (best < 0) break;
            O[best].v = WORTH(best); O[best].mine = -1; left -= O[best].bid; nsigned++;
            for (int k = 0; k < CO_STEPS; k++) { double w = traj[(size_t)best * CO_STEPS + k]; if (w > 0) DEP_ADD(slot_of[best], k, w); }
        }
    }
    #undef WORTH
    #undef DEP_ADD
    #undef DEPTH
    if (co_ok) {
        ed_log("stove", "국제 아마추어 모델: 16~19세 유망주 타자 %d명·투수 %d명 · 27세 리그 조직 타자 %d명·투수 %d명 · "
                        "구단당 시즌 영입 평균 %.1f명 최다 %d명 (%d팀·%d시즌)%s",
               C.ny[0], C.ny[1], C.n[0][27], C.n[1][27], pace.mean, pace.max, pace.teams, pace.seasons, cap_n ? "" : " · 영입 기록을 못 찾아 인원 제한 없음");
        for (int i = 0; i < np && i < 400; i++) if (O[i].mine == -1) {
            Cand c; if (!model->player(&c, O[i].p, 1, 0)) continue;
            double r27 = cohort_rating(&C, c.pitcher, 27, rank[i]);
            snprintf(O[i].why, sizeof O[i].why, "같은 나이대 상위 %.1f번째(한 해 기준) · 27세 예상 레이팅 %s", rank[i] + 1,
                     r27 < 0 ? "리그 조직에 남기 어려움" : "");
            if (r27 >= 0) { size_t l = strlen(O[i].why); snprintf(O[i].why + l, sizeof O[i].why - l, "%.0f", r27); }
        }
    } else ed_log("stove", "국제 아마추어 모델: 리그 연령대 자료를 만들지 못했어요");
    free(traj); free(slot_of); free(rank); cohort_free(&C);
    // list: chosen first (by surplus), then my open offers, then the rest by value
    int ord[CAP]; for (int i = 0; i < np; i++) ord[i] = i;
    #define RANK(o) ((o).mine == -1 ? 2e12 + (o).v - (o).bid : (o).mine > 0 ? 1e12 + (o).v : (o).v)
    for (int i = 1; i < np; i++) { int t = ord[i], j = i - 1; while (j >= 0 && RANK(O[ord[j]]) < RANK(O[t])) { ord[j + 1] = ord[j]; j--; } ord[j + 1] = t; }
    for (int r = 0; r < np && R->n < (int)(sizeof R->r / sizeof R->r[0]); r++) {
        const Opt *o = &O[ord[r]]; IafaRec *x = &R->r[R->n++];
        x->id = rd32(o->p, P_ID); if (!g_player_name(o->p, x->name, sizeof x->name)) snprintf(x->name, sizeof x->name, "#%d", x->id);
        Cand c; if (model->player(&c, o->p, 1, 0)) model->position(&c, x->pos, sizeof x->pos); else snprintf(x->pos, sizeof x->pos, "?");
        x->age = rd16(o->p, P_AGE); x->ovr = g_ovr(o->p, 0); x->pot = g_pot(o->p, 0);
        x->demand = o->demand; x->rival = o->rival; x->bid = o->bid; x->value = o->v;
        x->chosen = o->mine == -1; x->offered = o->mine > 0; x->my_offer = o->mine > 0 ? o->mine : 0;
        if (x->chosen) { R->nchosen++; R->value_total += o->v; R->cost_total += o->bid; }
        if (x->offered) snprintf(x->note, sizeof x->note, "이미 %s 제안 중%s", money_text(x->my_offer, 2), o->rival >= x->my_offer ? " · 다른 팀이 더 높거나 같아요" : "");
        else if (x->chosen) snprintf(x->note, sizeof x->note, "%s · %s", o->game > 0 ? "게임 비교로 다른 팀 제안을 이기는 최소 금액" : o->rival ? "다른 팀 제안보다 높게" : "요구액 그대로", o->why);
        else if (o->game < 0) snprintf(x->note, sizeof x->note, "남은 한도 안에서는 다른 팀 제안을 이길 수 없어요 (게임 비교)");
        else if (o->v < 0) snprintf(x->note, sizeof x->note, "가치를 계산하지 못했어요");
        else if (o->v <= o->bid) snprintf(x->note, sizeof x->note, "우리 조직 대비 가치가 계약금보다 낮아요");
        else if (o->bid > R->avail) snprintf(x->note, sizeof x->note, "남은 한도를 넘어요");
        else if (cap_n > 0 && nsigned + have >= cap_n) snprintf(x->note, sizeof x->note, "구단당 한 시즌 영입 인원(리그 최다 %d명)을 채웠어요", cap_n);
        else snprintf(x->note, sizeof x->note, "같은 자리에 더 나은 선택이 있어요 (뽑힌 선수들 뒤로는 가치가 줄어요)");
    }
    #undef RANK
    free(O); free(pl);
    snprintf(R->summary, sizeof R->summary,
             "국제 계약금 한도 %s · 사용 %s · 진행 중인 내 제안 %s → 쓸 수 있는 돈 %s (%s). 시장 %s · 대상 %d명. "
             "추천 %d명: 계약금 합계 %s, 보유 기간 가치 합계 %s. 가치는 같은 나이대 순위로 본 리그 실제 성공·탈락 비율과 우리 조직의 같은 자리 선수를 넘는 만큼만 쳐요. 가격은 선수 요구액이나 다른 팀 최고 제안을 넘는 금액이에요 "
             "(무조건 수락 옵션은 계산에 넣지 않았어요). 다른 팀이 나중에 더 높게 부를 수 있어요.",
             money_text(R->pool, 2), money_text(R->spent, 2), money_text(R->pending, 2), money_text(R->avail, 2), R->hard_cap ? "하드캡" : "초과 시 페널티",
             R->open ? "열림" : "닫힘(지금은 제안 불가)", np, R->nchosen, money_text(R->cost_total, 2), money_text(R->value_total, 1));
    ed_log("stove", "국제 아마추어: 한도 %lld 사용 %lld 제안중 %lld 남은 %lld · 대상 %d명 · 추천 %d명 (%s, 가치 %s)",
           R->pool, R->spent, R->pending, R->avail, np, R->nchosen, money_text(R->cost_total, 2), money_text(R->value_total, 1));
    return true;
}
