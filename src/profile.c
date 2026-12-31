// Player profile data. Field offsets are the ones the game's own database export writes by name
// (PLAYER::sqldb_copy_values_into_table_object, BASIC_BATTING_STATS / BASIC_PITCHING_STATS::sqldb_copy_values...,
// 27.6.89): bats +0x7e, throws +0x7f, weight +0x80 (lb), height +0x82 (cm), uniform +0x86, nation +0x6c,
// personality greed +0xa6, loyalty +0xa7, play for winner +0xa9, work ethic +0xab, intelligence +0xad,
// leader +0xaf, injury proneness +0x804, options used +0x892, service +0x86c, no-trade +0x8d1.
// Rating blocks: batting 0xa84 (vs R 0xa92, vs L 0xaa0, potential 0xabc) as contact, power, gap, eye, avoid K,
// BABIP; pitching 0xb1a (vs R 0xb26, vs L 0xb32, potential 0xb4a) as stuff, control, raw movement, BABIP, shorts.
#include "profile.h"
#include "evaluation/runs.h"
#include "advstats.h"
#include "club.h"
#include "core.h"
#include "core/calendar.h"
#include "evaluation/league.h"
#include "evaluation/ratings.h"
#include "game.h"
#include "record.h"
#include "statline.h"
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

enum { P_NATION = 0x6c, P_BATS = 0x7e, P_THROWS = 0x7f, P_WEIGHT = 0x80, P_HEIGHT = 0x82, P_NUMBER = 0x86,
       P_PRONE = 0x804, P_SERVICE = 0x86c, P_OPTIONS = 0x892, P_NO_TRADE = 0x8d1, P_HAS_CONTRACT = 0x8d0, P_OPT_TYPE = 0x8d6,
       P_EXT_OPT_TYPE = 0x986, P_CONTRACT_YEARS = 0x93c, P_ROLE = 0xcb1, P_EXPERIENCE = 0xc20, EXPERIENCED = 150,
       TEAM_ACTIVE = 0x2aa0, ACTIVE_MAX = 200, BAT = 0xa84, BAT_R = 0xa92, BAT_L = 0xaa0, BAT_POT = 0xabc,
       PIT = 0xb1a, PIT_R = 0xb26, PIT_L = 0xb32, PIT_POT = 0xb4a, PITCHES = 0xb86, PITCHES_POT = 0xbb6, NPITCH = 12, GLOVE = 0xc16, LEAGUE_MAX = 1500 };
static const int persona_off[PF_PERSONA] = { 0xaf, 0xab, 0xad, 0xa7, 0xa9, 0xa6 };
int profile_trait(const uint8_t *p, int i) { return p[persona_off[i]]; }
static const char *const pitch_name[NPITCH] = { "포심", "슬라이더", "커브", "스크루볼", "포크", "체인지업", "싱커", "스플리터", "너클볼", "커터", "서클체인지", "너클커브" };

// What the game shows as "Movement" and "HRA" is not the raw +4 rating: PLAYER::get_view_movement first turns it into home runs
// allowed with his ground-ball share (+0xc07), then blends in pBABIP (+6; 0 leaves the home-run part alone).
enum { MOVEMENT = 0x10000, HOMERS = 0x20000, KIND = 0xffff, P_GROUND = 0xc07 };   // added to a pitching block's offset
static int (*view_movement)(short raw, uint8_t ground, short babip, uint8_t pt);
static const int arm_at[] = { 0, 2, MOVEMENT, HOMERS, 6 };
static const uint8_t *(*nation_fn)(const void *world, int id);   // PISD_STRING *, text at +8
void profile_init(void) {
    view_movement = (void *)sym("__ZN6PLAYER17get_view_movementEshsh");
    if (!view_movement) ed_log("profile", "무브먼트 변환 함수를 찾지 못해 무브먼트는 원래 값으로 보여요");
    nation_fn = (void *)sym("__ZN5WORLD23get_nation_name_from_idEi");
    if (!nation_fn) ed_log("profile", "국적 이름 함수를 찾지 못해 국적은 비워 둬요");
}

// ---- the league a rating is measured against -----------------------------------------------------
typedef struct { int league, off; bool byte, pitcher; short v[LEAGUE_MAX]; int n; double mean, sd; } Scale;
static Scale scales[320]; static int nscale;
static pthread_mutex_t scale_lock = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;   // the pages ask on the main thread, the injured-list automation on the simulation's
#define LOCKED_SCALES(...) do { pthread_mutex_lock(&scale_lock); __VA_ARGS__; pthread_mutex_unlock(&scale_lock); } while (0)
static int scale_league;
void profile_scale(int league) { scale_league = league; }
static int raw_at(const uint8_t *p, int off, bool byte) {
    int at = off & KIND; if (byte) return p[at];
    if (at == off) return rd16(p, at);
    int raw = rd16(p, at + 4), babip = off & MOVEMENT ? rd16(p, at + 6) : 0;
    return view_movement && raw > 0 ? (int16_t)view_movement((short)raw, p[P_GROUND], (short)babip, 0) : raw;
}
int profile_arm(const uint8_t *p, int tool) { return profile_rating(p, PIT + arm_at[tool], false); }
const char *profile_self_test(void) {   // the game's numbers: weaker contact helps by a quarter, and a better raw rating never hurts
    if (!view_movement) return NULL;
    int hr = (int16_t)view_movement(100, 50, 0, 0), low = (int16_t)view_movement(80, 50, 0, 0), mix = (int16_t)view_movement(100, 50, 60, 0);
    return hr <= 0 || low > hr ? "피홈런 능력치가 이상함" : mix != (3 * hr + 60) / 4 ? "무브먼트 혼합 비율이 달라짐" : NULL;
}
static void scales_reset(void) {
    static uint8_t *db; static int day, team;
    int y, m, d; g_date(&y, &m, &d); int now = y * 400 + m * 32 + d;
    if (db != g_db() || team != g_my_team()) scale_league = 0;
    if (db != g_db() || day != now || team != g_my_team()) nscale = 0;
    db = g_db(); day = now; team = g_my_team();
}
static const Scale *scale_of(int off, bool byte, bool pitcher) {
    uint8_t *club = g_team(g_my_team()); int league = scale_league ? scale_league : club ? rd32(club, TEAM_LEAGUE) : 0;
    for (int i = 0; i < nscale; i++) if (scales[i].league == league && scales[i].off == off && scales[i].pitcher == pitcher) return &scales[i];
    if (nscale == (int)(sizeof scales / sizeof *scales)) return NULL;
    Scale *s = &scales[nscale++]; *s = (Scale){ .league = league, .off = off, .byte = byte, .pitcher = pitcher };
    int teams = rd32(g_db(), DB_TEAM_COUNT);
    double sum = 0, sq = 0;
    for (int t = 1; t <= teams; t++) {
        uint8_t *tm = g_team(t); if (!tm || rd32(tm, TEAM_LEAGUE) != league) continue;
        for (int k = 0; k < ACTIVE_MAX && s->n < LEAGUE_MAX; k++) {
            int id = rd32(tm, TEAM_ACTIVE + k * 4); const uint8_t *p = id > 0 ? g_player(id) : NULL;
            if (!p || (p[P_POSITION] == 1) != pitcher) continue;
            int v = raw_at(p, off, byte); if (v <= 0) continue;
            s->v[s->n++] = (short)v; sum += v; sq += (double)v * v;
        }
    }
    if (s->n >= 5) { s->mean = sum / s->n; s->sd = sqrt(fmax(0, sq / s->n - s->mean * s->mean)); }
    return s;
}
static ProfileGrade grade(const uint8_t *p, const char *name, int off, int pot, bool byte) {
    const Scale *s = scale_of(off, byte, p[P_POSITION] == 1); int v = raw_at(p, off, byte);
    ProfileGrade g = { 0 }; strlcpy(g.name, name, sizeof g.name); if (!s) return g;
    g = (ProfileGrade){ "", grade_score(v, s->mean, s->sd), pot ? grade_score(raw_at(p, pot, byte), s->mean, s->sd) : 0, grade_top(s->v, s->n, v), false };
    strlcpy(g.name, name, sizeof g.name); return g;
}
static int mean_grade(const uint8_t *p, int block, int base, const int *at, int n) {   // a split block on the overall block's scale
    int sum = 0, k = 0;
    for (int i = 0; i < n; i++) {
        const Scale *s = scale_of(base + at[i], false, p[P_POSITION] == 1);
        int g = s ? grade_score(raw_at(p, block + at[i], false), s->mean, s->sd) : 0;
        if (g) { sum += g; k++; }
    }
    return k ? (sum + k / 2) / k : 0;
}
static int glove_at(int pos, int *n) {   // which of the ten fielding ratings his position uses
    *n = pos == 4 || pos == 6 ? 4 : 3;
    return pos == 2 ? 7 : pos >= 7 ? 4 : 0;
}
static void bars(const uint8_t *p, ProfileBars *o) {
    *o = (ProfileBars){ { 0 } }; scales_reset();
    bool pit = p[P_POSITION] == 1; static const int bat[] = { 0, 2, 6 };
    for (int i = 0; i < 3; i++) {
        int at = pit ? PIT + arm_at[i] : BAT + bat[i], pot = pit ? PIT_POT + arm_at[i] : BAT_POT + bat[i];
        ProfileGrade g = grade(p, "", at, pot, false); o->cur[i] = g.cur; o->pot[i] = g.pot;
    }
    o->cur[3] = grade(p, "", pit ? 0xbff : 0xc2e, 0, true).cur;
    if (pit) {
        for (int i = 0; i < NPITCH; i++) {
            if (rd16(p, PITCHES + 2 * i) <= 0) continue;
            ProfileGrade g = grade(p, "", PITCHES + 2 * i, PITCHES_POT + 2 * i, false);
            if (g.cur > o->cur[4]) { o->cur[4] = g.cur; o->pot[4] = g.pot; }
        }
    } else if (p[P_POSITION] >= 2 && p[P_POSITION] <= 9) {
        int n, a = glove_at(p[P_POSITION], &n), sum = 0;
        for (int i = a; i < a + n; i++) sum += grade(p, "", GLOVE + i, 0, true).cur;
        o->cur[4] = (sum + n / 2) / n;
    }
}
void profile_bars(const uint8_t *p, ProfileBars *o) { LOCKED_SCALES(bars(p, o)); }
void profile_bars_in(const uint8_t *p, int league, ProfileBars *o) { LOCKED_SCALES(int was = scale_league; scales_reset(); scale_league = league; bars(p, o); scale_league = was); }
int profile_rating(const uint8_t *p, int off, bool byte) { int v; LOCKED_SCALES(scales_reset(); v = grade(p, "", off, 0, byte).cur); return v; }
static int glove(const uint8_t *p, int pos) {
    if (pos < 2 || pos > 9 || p[P_POSITION] == 1) return 0;
    int n, a = glove_at(pos, &n), sum = 0; scales_reset();
    for (int i = a; i < a + n; i++) sum += grade(p, "", GLOVE + i, 0, true).cur;
    return (sum + n / 2) / n;
}
int profile_glove(const uint8_t *p, int pos) { int v; LOCKED_SCALES(v = glove(p, pos)); return v; }
static void tools(ToolScale *o) {   // a lineup and what fielding is worth go by the club's own league, whichever one the pages show
    scales_reset(); int was = scale_league; scale_league = 0;
    for (int i = 0; i < 10; i++) { const Scale *s = scale_of(GLOVE + i, true, false); o->mean[i] = s ? s->mean : 0; o->sd[i] = s ? s->sd : 0; }
    scale_league = was;
}
void profile_tools(ToolScale *o) { LOCKED_SCALES(tools(o)); }
static double field(const uint8_t *p, int pos) {
    if (pos < 2 || pos > 9 || p[P_POSITION] == 1) return 0;
    ToolScale t; float raw[10]; tools(&t); for (int i = 0; i < 10; i++) raw[i] = p[GLOVE + i];
    return tools_field(&t, pos, raw);
}
double profile_field(const uint8_t *p, int pos) { double v; LOCKED_SCALES(v = field(p, pos)); return v; }
static double split_ops(const uint8_t *p, int season, int league, int split) {
    StatBat b; sl_bat(p, season, league, split, 0, &b);
    BatLine l = { (int)b.ab, (int)b.h, (int)b.d, (int)b.t, (int)b.hr, (int)b.bb, (int)b.hp, (int)b.sf, 0 };
    BatRate r = bat_rate(&l); return r.obp + r.slg;
}

// ---- stat lines ------------------------------------------------------------------------------------
static int cmp_season(const void *a, const void *b) {
    const ProfileSeason *x = a, *y = b;
    return x->year != y->year ? y->year - x->year : x->level != y->level ? x->level - y->level : y->pitching - x->pitching;
}
static void add_line(ProfileSeason *s, const uint8_t *l, bool pit) {
    if (pit) {
        s->g += l[0x4f]; s->w += l[0x51]; s->l += l[0x52]; s->s += l[0x53];
        s->pit.outs += rd16(l, 0x34) * 3 + l[0x4e]; s->pit.h += rd16(l, 0x3a); s->pit.k += rd16(l, 0x3c); s->pit.bb += rd16(l, 0x42); s->pit.er += rd16(l, 0x46);
        s->hr += l[0x59];
    } else {
        s->g += rd16(l, 0x46); s->pa += rd16(l, 0x3a); s->rbi += rd16(l, 0x40); s->r += rd16(l, 0x3e); s->sb += rd16(l, 0x44);
        s->bat.ab += rd16(l, 0x34); s->bat.h += rd16(l, 0x36); s->bat.k += rd16(l, 0x38); s->bat.bb += rd16(l, 0x42);
        s->bat.d += l[0x4a]; s->bat.t += l[0x4b]; s->bat.hr += l[0x4c]; s->bat.sf += l[0x51]; s->bat.hp += l[0x52];
    }
}
static uint8_t **lines_of(const uint8_t *p, bool pit, int *n) {
    *n = rd32(p, pit ? 0x1454 : 0x1354); uint8_t **arr = rdptr(p, pit ? 0x1448 : 0x1348);
    if (!arr || *n <= 0 || *n > 5000) *n = 0;
    return arr;
}
bool season_total(const uint8_t *p, int year, int level, int split, bool pit, ProfileSeason *out) {
    int n, found = 0; uint8_t **arr = lines_of(p, pit, &n); *out = (ProfileSeason){ .year = year, .level = level, .pitching = pit, .war = NAN, .woba = NAN, .ops_plus = NAN, .wrc_plus = NAN, .fip = NAN, .era_plus = NAN };
    for (int i = 0; i < n; i++) {
        const uint8_t *l = arr[i];
        if (l && l[0x31] == split && rd32(l, 0x24) > 0 && l[0x30] == level && (year < 0 || rd16(l, 0x20) == year)) { add_line(out, l, pit); found++; }
    }
    return found > 0;
}
static void read_seasons(const uint8_t *p, Profile *o) {
    bool pit = o->pitcher; int n, teams[PF_SEASONS]; uint8_t **arr = lines_of(p, pit, &n);
    for (int i = n - 1; i >= 0; i--) {   // the newest lines are last
        const uint8_t *l = arr[i]; if (!l || l[0x31] != 1 || rd32(l, 0x24) <= 0 || rd16(l, 0x20) < 1800) continue;
        int year = rd16(l, 0x20), team = rd32(l, 0x24), level = l[0x30], k = 0;
        while (k < o->nseason && !(o->season[k].year == year && teams[k] == team && o->season[k].level == level)) k++;
        if (k == PF_SEASONS) break;
        ProfileSeason *s = &o->season[k];
        if (k == o->nseason) {
            *s = (ProfileSeason){ .year = year, .level = level, .pitching = pit, .team_id = team, .league_id = rd32(l, 0x2c), .woba = NAN, .ops_plus = NAN, .wrc_plus = NAN, .fip = NAN, .era_plus = NAN }; teams[k] = team; o->nseason++;
            g_team_name(team, s->team, sizeof s->team); g_league_name(rd32(l, 0x2c), s->league, sizeof s->league);
            s->war = record_war(p, year, level, team);
        }
        add_line(s, l, pit);
    }
    qsort(o->season, (size_t)o->nseason, sizeof *o->season, cmp_season);
    if (!o->nseason) return;
    static const int split[] = { 1, 3, 2 };
    for (int i = 0; i < 3; i++) season_total(p, o->season[0].year, o->season[0].level, split[i], pit, &o->split[i]);
}

// ---- overall / potential over time: the editor's yearly rating notes, then today ------------------------
static void read_points(Profile *o, int season) {
    int y, m, d; g_date(&y, &m, &d);
    long today = days_from_civil(y, m, d);
    char path[1200]; ratings_file(path, sizeof path);
    // A long save's file holds over a million rows of everybody: hand only his to the reader.
    char *rows = NULL, line[512], want[16]; size_t size = 0; int len = snprintf(want, sizeof want, " %d ", o->id);
    FILE *all = path[0] ? fopen(path, "r") : NULL, *his = all ? open_memstream(&rows, &size) : NULL;
    while (his && fgets(line, sizeof line, all)) {
        const char *c = strchr(line, ' '); c = c ? strchr(c + 1, ' ') : NULL;   // season day id ...
        if (c && !strncmp(c, want, (size_t)len)) fputs(line, his);
    }
    if (all) fclose(all);
    if (his) fclose(his);
    FILE *f = size ? fmemopen(rows, size, "r") : NULL; Ratings h = { 0 };
    if (f && ratings_read(f, season, (int)today, &h))
        for (int i = 0; i < h.count && o->npoint < PF_POINTS - 1; i++) {
            const Snap *s = &h.rows[i]; if (s->id != o->id) continue;
            o->point[o->npoint++] = (ProfilePoint){ 1970 + s->day / 365.2425, s->age, s->ovr, s->pot };
        }
    if (f) fclose(f);
    free(rows); free(h.rows);
    double now = 1970 + today / 365.2425;
    if (o->npoint && now - o->point[o->npoint - 1].when < 1 / 365.0) o->npoint--;
    o->point[o->npoint++] = (ProfilePoint){ now, o->age, o->ovr, o->pot };
}

static void read_pay(const uint8_t *p, Profile *o, int season) {
    if (!p[P_HAS_CONTRACT]) return;
    int n = g_contract_years(p), own = p[P_CONTRACT_YEARS], now = p[P_SALARY_YEAR];
    for (int j = 0; j < n && o->npay < PF_PAY; j++) {
        bool ext = j >= own; int yrs = ext ? g_ext_years(p) : own, k = ext ? j - own : j, type = ext ? P_EXT_OPT_TYPE : P_OPT_TYPE;
        o->pay[o->npay++] = (ProfilePay){ season + j - now, g_contract_salary(p, j), k >= yrs - 2 ? p[type + k - (yrs - 2)] : 0, j == now, ext };
    }
    o->salary = g_salary_now(p); o->years_left = n - now;
}

static bool brief(int id, Profile *o) {
    memset(o, 0, sizeof *o);
    uint8_t *p = g_solo_db() ? g_player(id) : NULL, *club = g_team(g_my_team());
    if (!p || !club) return false;
    scales_reset();
    int league = rd32(club, TEAM_LEAGUE), season = g_league_season(league);
    o->id = id; o->pos = p[P_POSITION]; o->role = p[P_ROLE]; o->pitcher = o->pos == 1; o->mine = g_mine(p);
    o->age = rd16(p, P_AGE); o->number = p[P_NUMBER]; o->height = rd16(p, P_HEIGHT); o->weight = (int)lround(rd16(p, P_WEIGHT) * 0.45359237);   // the game keeps pounds
   
    o->bats = p[P_BATS]; o->throws_ = p[P_THROWS]; o->ovr = g_ovr(p, 0); o->pot = g_pot(p, 0);
    g_player_name(p, o->name, sizeof o->name);
    if (!g_team_name(rd32(p, P_TEAM), o->team, sizeof o->team)) snprintf(o->team, sizeof o->team, "자유계약");
    g_decode(g_save_raw(), o->save, sizeof o->save);
    if (nation_fn && g_owner_thread()) {
        const uint8_t *s = nation_fn(rdptr(g_db(), DB_WORLD), rd32(p, P_NATION)); const char *t = s ? rdptr(s, 8) : NULL;
        if (t && *t) g_decode(t, o->nation, sizeof o->nation);
    }
    static const int bat_at[] = { 0, 2, 4, 6, 8, 0xa }, pit_at[] = { 0, 2, MOVEMENT };
    if (o->pitcher) {
        static const char *const nm[] = { "구위", "제구", "무브먼트", "피홈런 억제", "피BABIP" };
        for (int i = 0; i < 5; i++) o->main[o->nmain++] = grade(p, nm[i], PIT + arm_at[i], PIT_POT + arm_at[i], false);
        ProfileGrade best = { 0 };
        for (int i = 0; i < NPITCH; i++) {
            if (rd16(p, PITCHES + 2 * i) <= 0) continue;
            ProfileGrade g = grade(p, pitch_name[i], PITCHES + 2 * i, PITCHES_POT + 2 * i, false);
            o->side[o->nside++] = g; if (g.cur > best.cur) best = g;
        }
        o->body[o->nbody++] = grade(p, "체력", 0xbff, 0, true); o->body[o->nbody++] = grade(p, "구속", 0xbfe, 0xc03, true);
        o->body[o->nbody++] = grade(p, "주자 견제", 0xc01, 0, true);
        for (int i = 0; i < 3; i++) o->radar[i] = o->main[i];
        o->radar[3] = o->body[0]; o->radar[4] = best; if (best.name[0]) strlcpy(o->radar[4].name, "주무기", sizeof best.name);
        o->radar[5] = o->body[1];
        o->vs_r = mean_grade(p, PIT_R, PIT, pit_at, 3); o->vs_l = mean_grade(p, PIT_L, PIT, pit_at, 3); o->ops_r = o->ops_l = NAN;
        for (int s = 11; s <= 12; s++) { o->at[s] = g_ovr(p, s); o->trained[s] = true; }
    } else {
        static const char *const nm[] = { "컨택", "파워", "갭 파워", "선구안", "삼진 회피", "BABIP" };
        static const int show[] = { 0, 4, 5, 2, 1, 3 };
        for (int i = 0; i < 6; i++) o->main[o->nmain++] = grade(p, nm[show[i]], BAT + 2 * show[i], BAT_POT + 2 * show[i], false);
        static const struct { const char *n; int off; } f[] = {
            { "내야 범위", 0xc16 }, { "내야 실책 억제", 0xc17 }, { "내야 송구", 0xc18 }, { "병살 처리", 0xc19 }, { "외야 범위", 0xc1a },
            { "외야 실책 억제", 0xc1b }, { "외야 송구", 0xc1c }, { "포수 송구", 0xc1d }, { "포수 블로킹", 0xc1e }, { "포수 프레이밍", 0xc1f } };
        for (int i = 0; i < 10; i++) o->side[o->nside++] = grade(p, f[i].n, f[i].off, 0, true);
        o->body[o->nbody++] = grade(p, "주력", 0xc2e, 0, true); o->body[o->nbody++] = grade(p, "도루 능력", 0xc2f, 0, true);
        o->body[o->nbody++] = grade(p, "주루 센스", 0xc31, 0, true);
        o->radar[0] = o->main[0]; o->radar[1] = o->main[4]; o->radar[2] = o->main[5]; o->radar[3] = o->main[3]; o->radar[5] = o->body[0];
        int n, a = glove_at(o->pos, &n), sum = 0;
        bool field = o->pos >= 2 && o->pos <= 9;
        for (int i = 0; i < o->nside; i++) { bool use = field && i >= a && i < a + n; o->side[i].idle = !use; if (use) sum += o->side[i].cur; }
        o->radar[4] = (ProfileGrade){ .name = "수비", .cur = field ? (sum + n / 2) / n : 0 };
        o->vs_r = mean_grade(p, BAT_R, BAT, bat_at, 6); o->vs_l = mean_grade(p, BAT_L, BAT, bat_at, 6);
        o->ops_r = split_ops(p, season, league, 3); o->ops_l = split_ops(p, season, league, 2);
        for (int s = 2; s <= 9; s++) { o->at[s] = g_ovr(p, s); o->trained[s] = s == o->pos || p[P_EXPERIENCE + s] >= EXPERIENCED; }
        o->at[10] = g_ovr(p, 10); o->trained[10] = o->pos == 10;
    }
    for (int i = 0; i < PF_PERSONA; i++) o->persona[i] = p[persona_off[i]];
    o->mood = -1; o->raa = o->xobp[0] = o->xobp[1] = o->xslg[0] = o->xslg[1] = NAN;
    o->prone = p[P_PRONE]; o->service = p[P_SERVICE]; o->options = p[P_OPTIONS]; o->no_trade = p[P_NO_TRADE];
    read_seasons(p, o); read_pay(p, o, season);
    return true;
}
bool profile_brief(int id, Profile *o) { bool ok; LOCKED_SCALES(ok = brief(id, o)); return ok; }
static void read_records(const uint8_t *p, Profile *o) {
    for (int i = 0; i < o->nseason; i++) {
        ProfileSeason *s = &o->season[i]; GameAdv a;
        if (g_season_adv(p, s->pitching, s->year, s->league_id, s->team_id, s->level, &a)) { s->woba = a.woba; s->ops_plus = a.ops_plus; s->wrc_plus = a.wrc_plus; s->fip = a.fip; s->era_plus = a.era_plus; }
    }
    AdvKey k[PF_FIELD]; int n = adv_fld_keys(p, k, PF_FIELD);
    for (int i = 0; i < n; i++) {
        AdvFldLine f; if (!adv_fld_season(p, k[i].year, k[i].league, k[i].pos, k[i].team, &f)) continue;
        ProfileField *x = &o->field[o->nfield++]; GameZr z; bool ok = g_season_zr(p, k[i].year, k[i].league, k[i].team, k[i].pos, &z), c = k[i].pos == 2, of = k[i].pos >= 7 && k[i].pos <= 9;
        *x = (ProfileField){ k[i].year, k[i].level, k[i].pos, (int)f.g, (int)f.gs, (int)f.po, (int)f.a, (int)f.e, (int)f.dp, f.ip, adv_fld_pct(&f), f.ip > 0 ? 9 * (f.po + f.a) / f.ip : NAN, c && f.sba > 0 ? 100 * f.rto / f.sba : NAN,
                             ok ? z.zr : NAN, c ? f.framing : NAN, of ? f.arm : NAN, ok ? z.zr + (c ? f.framing : 0) + (of ? f.arm : 0) : NAN };   // as the game's Fielding RV without the positional adjustment
        g_team_name(k[i].team, x->team, sizeof x->team); g_league_name(k[i].league, x->league, sizeof x->league);
    }
    o->raa = NAN; for (int i = 0; i < o->nfield && isnan(o->raa); i++) if (o->field[i].pos == o->pos) o->raa = o->field[i].runs;
    for (int i = 0; i < 2; i++) if (o->pitcher || !g_expected_bat(p, i, &o->xobp[i], &o->xslg[i])) o->xobp[i] = o->xslg[i] = NAN;
    GameWords w; g_player_words(p, &w); o->mood = w.mood; snprintf(o->morale, sizeof o->morale, "%s", w.morale); snprintf(o->balls_word, sizeof o->balls_word, "%s", w.balls);
    snprintf(o->ground, sizeof o->ground, "%s", w.ground); snprintf(o->fly, sizeof o->fly, "%s", w.fly);
    bool pit = o->pitcher; o->kmh = g_speed_unit() != 0; double unit = o->kmh ? 1.609344 : 1;
    n = adv_sc_keys(p, pit ? P_BBD_PIT_LINES : P_BBD_BAT_LINES, pit ? P_BBD_PIT_COUNT : P_BBD_BAT_COUNT, k, PF_SEASONS);
    for (int i = 0; i < n; i++) {
        AdvBBD b; if (!adv_bbd_season(p, pit, k[i].year, k[i].league, k[i].team, &b) || b.bip <= 0) continue;
        ProfileBalls *x = &o->balls[o->nballs++]; double pc = 100 / b.bip;
        *x = (ProfileBalls){ k[i].year, k[i].level, (int)b.bip, adv_bbd_avg_ev(&b) * unit, b.ev_max * unit, adv_bbd_avg_la(&b), b.barrels * pc, b.hard * pc, b.gb * pc, (b.fb + b.iffb) * pc, b.ld * pc, b.pull * pc, b.xba, b.xslg, b.xwoba };
        g_team_name(k[i].team, x->team, sizeof x->team); g_league_name(k[i].league, x->league, sizeof x->league);
    }
    n = adv_sc_keys(p, pit ? P_PVD_PIT_LINES : P_PVD_BAT_LINES, pit ? P_PVD_PIT_COUNT : P_PVD_BAT_COUNT, k, PF_SEASONS);
    for (int i = 0; i < n; i++) {
        AdvPVD v; if (!adv_pvd_season(p, pit, k[i].year, k[i].league, k[i].team, &v) || v.pitches <= 0) continue;
        ProfilePitches *x = &o->pitches[o->npitches++]; double sign = pit ? 1 : -1;
        *x = (ProfilePitches){ k[i].year, k[i].level, (int)v.pitches, adv_pvd_velo(&v) * unit, adv_pvd_zone_pct(&v), 100 * v.swings / v.pitches, adv_pvd_whiff_pct(&v), adv_pvd_chase_pct(&v), sign * v.rv_fb, sign * v.rv_br, sign * v.rv_off, sign * v.rv };
        g_team_name(k[i].team, x->team, sizeof x->team); g_league_name(k[i].league, x->league, sizeof x->league);
    }
}
static void read_games(const uint8_t *p, Profile *o) {   // each game's own line, newest last; +0x28 is its place in the schedule
    enum { WORLD_GAMES = 0x280, WORLD_GAME_COUNT = 0x28c, DB_WORLD_AT = DB_WORLD };
    const uint8_t *world = rdptr(g_db(), DB_WORLD_AT); uint8_t **all = world ? rdptr(world, WORLD_GAMES) : NULL, **log = rdptr(p, o->pitcher ? 0x1488 : 0x1368);
    int games = all ? rd32(world, WORLD_GAME_COUNT) : 0, n = log ? rd32(p, o->pitcher ? 0x1494 : 0x1374) : 0; if (n > 5000) return;
    for (int i = n - 1; i >= 0 && o->ngame < PF_GAMES; i--) {
        const uint8_t *l = log[i]; int at = l ? rd32(l, 0x28) : 0, team = l ? rd32(l, 0x24) : 0; const uint8_t *g = at > 0 && at <= games ? all[at - 1] : NULL;
        if (!g || !g[0x2a] || rd16(g, 0x22) != rd16(l, 0x20)) continue;
        int home = rd32(g, 0x14), away = rd32(g, 0x18); if (team != home && team != away) continue;
        ProfileGame *x = &o->game[o->ngame++]; *x = (ProfileGame){ .year = rd16(g, 0x22), .month = g[0x21], .day = g[0x20], .home = team == home, .us = g[team == home ? 0x81 : 0x80], .them = g[team == home ? 0x80 : 0x81], .line = { .pitching = o->pitcher } };
        add_line(&x->line, l, o->pitcher); club_abbr(team, x->club, sizeof x->club); club_abbr(team == home ? away : home, x->foe, sizeof x->foe);
    }
}
void profile_records(Profile *o) { uint8_t *p = g_solo_db() ? g_player(o->id) : NULL; if (p && !o->nfield && !o->nballs) read_records(p, o); if (p && !o->ngame) read_games(p, o); }
bool profile_read(int id, Profile *o) {
    if (!profile_brief(id, o)) return false;
    profile_records(o);
    read_points(o, g_league_season(rd32(g_team(g_my_team()), TEAM_LEAGUE)));
    ed_log("profile", "#%d %s: 키 %dcm 몸무게 %dkg 타석 %d 투구 %d 번호 %d 국적 %s · OVR %d POT %d · 내구 %d 서비스 %d 옵션 %d · 시즌 %d줄 수비 %d줄 타구 %d줄 투구 %d줄 성장 %d점 계약 %d년",
           id, o->name, o->height, o->weight, o->bats, o->throws_, o->number, o->nation, o->ovr, o->pot, o->prone, o->service, o->options, o->nseason, o->nfield, o->nballs, o->npitches, o->npoint, o->npay);
    return true;
}

void profile_sample(Profile *o, bool pitcher) {
    memset(o, 0, sizeof *o);
    *o = (Profile){ .id = 1, .pos = 7, .age = 29, .number = 35, .height = 188, .weight = 91, .bats = 2, .throws_ = 2, .ovr = 60, .pot = 62,
        .name = "예시 선수", .team = "샌디에이고 파드리스", .nation = "미국", .mine = true, .vs_r = 57, .vs_l = 49, .ops_r = .812, .ops_l = .664,
        .persona = { 100, 165, 170, 98, 60, 150 }, .prone = 24, .salary = 18500000, .years_left = 4, .service = 6,
        .main = { { "컨택", 60, 60, 14, false }, { "삼진 회피", 70, 70, 4, false }, { "BABIP", 50, 52, 50, false }, { "갭 파워", 49, 50, 55, false }, { "파워", 53, 55, 36, false }, { "선구안", 52, 52, 41, false } }, .nmain = 6,
        .side = { { "내야 범위", 50, 0, 48, false }, { "내야 실책 억제", 50, 0, 50, false }, { "내야 송구", 60, 0, 17, false }, { "병살 처리", 35, 0, 92, false }, { "외야 범위", 65, 0, 8, false },
                  { "외야 실책 억제", 60, 0, 15, false }, { "외야 송구", 60, 0, 16, false }, { "포수 송구", 20, 0, 100, false }, { "포수 블로킹", 20, 0, 100, false }, { "포수 프레이밍", 20, 0, 100, false } }, .nside = 10,
        .body = { { "주력", 60, 0, 25, false }, { "도루 능력", 70, 0, 3, false }, { "주루 센스", 60, 0, 18, false } }, .nbody = 3,
        .radar = { { "컨택", 60, 60, 0, false }, { "파워", 53, 55, 0, false }, { "선구안", 52, 52, 0, false }, { "갭", 49, 50, 0, false }, { "수비", 62, 0, 0, false }, { "주력", 60, 0, 0, false } } };
    o->at[3] = 52; o->at[7] = 60; o->at[8] = 55; o->at[9] = 59; o->at[10] = 54; o->trained[3] = o->trained[7] = o->trained[8] = o->trained[9] = true;
    for (int i = 0; i < 10; i++) o->side[i].idle = i < 4 || i > 6;
    for (int i = 0; i < 6; i++) {
        o->season[o->nseason++] = (ProfileSeason){ .year = 2030 - i, .level = 1, .g = 130 + i, .pa = 550 + i, .rbi = 70, .sb = 12, .team = "샌디에이고 파드리스", .league = "Major League Baseball",
            .bat = { .ab = 500, .h = 136 - i, .d = 28, .t = 2, .hr = 19, .bb = 42, .hp = 3, .sf = 5, .k = 88 }, .war = 3.1 - .3 * i };
        o->point[o->npoint++] = (ProfilePoint){ 2025.3 + i, 24 + i, 45 + 3 * i, 63 - i / 2 };
        if (i < 3) { o->split[i] = o->season[0]; if (i) { o->split[i].g = 120; o->split[i].bat = (BatLine){ .ab = i == 1 ? 340 : 160, .h = i == 1 ? 98 : 38, .d = i == 1 ? 21 : 7, .hr = i == 1 ? 15 : 4, .bb = i == 1 ? 30 : 12, .k = i == 1 ? 54 : 34, .sf = 3 }; } }
        if (i < 4) o->pay[o->npay++] = (ProfilePay){ 2030 + i, 18500000, i == 3 ? 2 : 0, i == 0, false };
    }
    for (int i = 0; i < 18; i++) {   // long enough to scroll
        if (i >= 6) { o->season[i] = o->season[i - 6]; o->season[i].year = 2030 - i; o->nseason++; }
        ProfileSeason *x = &o->season[i]; x->woba = .338; x->ops_plus = 118 - i; x->wrc_plus = 121 - i; x->fip = 3.41; x->era_plus = 124 - i;
        o->field[i] = (ProfileField){ 2030 - i, 1, pitcher ? 1 : 7, 130, 126, 238, 8, 3, 1, 1120 + 2 / 3.0, .988, 1.98, NAN, 6.4 - i, NAN, pitcher ? NAN : 1.8, pitcher ? 6.4 - i : 8.2 - i, "샌디에이고 파드리스", "Major League Baseball" }; o->nfield++;
        o->balls[i] = (ProfileBalls){ 2030 - i, 1, 412, 90.4, 113.2, 12.6, 9.8, 43.1, 41.2, 36.5, 22.3, 39.8, .271, .462, .344, "샌디에이고 파드리스", "Major League Baseball" }; o->nballs++;
        o->pitches[i] = (ProfilePitches){ 2030 - i, 1, 2410, 94.6, 48.2, 46.9, 22.7, 27.5, 6.1, -1.4, 2.2, 6.9, "샌디에이고 파드리스", "Major League Baseball" }; o->npitches++;
    }
    for (int i = 0; i < PF_GAMES; i++) {
        ProfileGame *x = &o->game[o->ngame++]; *x = (ProfileGame){ 2030, 9, 28 - i, 3 + i % 5, 2 + i % 4, i % 2 == 0, "SD", "LAD", { .pitching = pitcher, .g = 1, .pa = 4, .rbi = i % 3, .r = 1, .sb = i % 4 == 1,
            .w = i % 3 == 0, .l = i % 3 == 1, .hr = i % 2, .bat = { .ab = 4, .h = i % 4, .d = i % 2, .hr = i % 3 == 2, .bb = 1, .k = i % 3 }, .pit = { .outs = 18 + i % 4, .er = i % 4, .h = 5, .bb = 2, .k = 6 + i % 4 } } };
    }
    o->raa = 8.2; o->mood = 4; o->xobp[0] = .373; o->xobp[1] = .357; o->xslg[0] = .474; o->xslg[1] = .406;
    strlcpy(o->morale, "좋음", sizeof o->morale); strlcpy(o->balls_word, "땅볼", sizeof o->balls_word); strlcpy(o->ground, "당겨 치는 타자", sizeof o->ground); strlcpy(o->fly, "스프레이 타자", sizeof o->fly);
    if (!pitcher) return;
    o->pitcher = true; o->pos = 1; o->role = 11; o->nmain = 5; o->nside = 4; o->at[11] = 62; o->at[12] = 58; o->ops_r = o->ops_l = NAN;
    static const ProfileGrade m[] = { { "구위", 64, 66, 9, false }, { "제구", 55, 60, 33, false }, { "무브먼트", 58, 58, 22, false }, { "피홈런 억제", 62, 62, 14, false }, { "피BABIP", 47, 50, 61, false } },
        s[] = { { "포심", 62, 64, 12, false }, { "슬라이더", 66, 68, 6, false }, { "체인지업", 45, 55, 70, false }, { "커브", 38, 45, 88, false } },
        b[] = { { "체력", 61, 0, 15, false }, { "구속", 65, 0, 8, false }, { "주자 견제", 35, 0, 91, false } };
    memcpy(o->main, m, sizeof m); memcpy(o->side, s, sizeof s); memcpy(o->body, b, sizeof b);
    memcpy(o->radar, m, 3 * sizeof *m); o->radar[3] = b[0]; o->radar[4] = s[1]; strlcpy(o->radar[4].name, "주무기", sizeof o->radar[4].name); o->radar[5] = b[1];
    for (int i = 0; i < o->nseason; i++) { ProfileSeason *x = &o->season[i]; x->pitching = true; x->g = 31; x->w = 13; x->l = 8; x->pit = (PitLine){ .outs = 551, .er = 70, .h = 150, .bb = 48, .k = 205 }; }
    for (int i = 0; i < 3; i++) { o->split[i] = o->season[0]; if (i) o->split[i].pit = (PitLine){ .outs = i == 1 ? 310 : 241, .er = 35, .h = 75, .bb = 24, .k = 102 }; }
}
