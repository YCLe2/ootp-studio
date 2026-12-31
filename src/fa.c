// Game side of fa.h (27.6.90). A foreigner is one to the game's own rule for my club (PERSON::is_foreigner(league, team)).
// LEAGUE: most foreigners +0x274 (0 no limit, -1 none), pitchers +0x260, hitters +0x262; the most a foreigner may be paid +0x2c4, for how many years +0x2c8 (LEAGUE::check_foreign_contract).
// PLAYER::refuses_foreign_league and ::would_play_for_team answer the same every time they ask: his personality numbers decide.
#include "fa.h"
#include "core/membership.h"
#include "rules.h"
#include "dice.h"
#include "rosterplan.h"
#include "stove.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
enum { LG_FOREIGN = 0x274, LG_FOREIGN_PITCHERS = 0x260, LG_FOREIGN_HITTERS = 0x262, LG_FOREIGN_SALARY = 0x2c4, LG_FOREIGN_YEARS = 0x2c8, LG_PHASE = 0x4640,
       P_RETIRED = 0x40, P_NATION = 0x6c, T_ACTIVE = 0x2aa0, T_IL = 0x30e0, LIST_MAX = 200, WORLD_RANDOMNESS = 0x480 };
static uint8_t (*foreigner_fn)(const void *p, int league, int team), (*may_sign_fn)(void *p, int league), (*refuses_fn)(void *p, int league), (*would_play_fn)(void *p, int team, uint8_t always);
static int (*pitchers_fn)(const void *team), (*hitters_fn)(const void *team);
static uint8_t (*contract_fn)(const void *lg, void *p, int *salary, uint8_t *years, int team);
static int (*injury_left_fn)(void *p, void *injury), (*injury_length_fn)(void *p);   // days; 1000 left: his career is over
static const uint8_t *(*nation_fn)(const void *world, int id);   // PISD_STRING *, text at +8
void fa_init(void) {
    foreigner_fn = (void *)sym("__ZNK6PERSON12is_foreignerEii"); may_sign_fn = (void *)sym("__ZN6PLAYER20may_sign_with_leagueEi");
    refuses_fn = (void *)sym("__ZN6PLAYER22refuses_foreign_leagueEi"); would_play_fn = (void *)sym("__ZN6PLAYER19would_play_for_teamEih");
    pitchers_fn = (void *)sym("__ZNK4TEAM22get_foreign_pitcher_nrEv"); hitters_fn = (void *)sym("__ZNK4TEAM21get_foreign_hitter_nrEv");
    injury_left_fn = (void *)sym("__ZN6PLAYER15get_injury_leftEP13PLAYER_INJURY"); injury_length_fn = (void *)sym("__ZN6PLAYER26get_injury_original_lengthEv");
    contract_fn = (void *)sym("__ZNK6LEAGUE22check_foreign_contractEP6PLAYERRiRhi"); nation_fn = (void *)sym("__ZN5WORLD23get_nation_name_from_idEi");
}
const char *fa_self_test(void) {
    if (!foreigner_fn || !may_sign_fn || !refuses_fn || !would_play_fn || !pitchers_fn || !hitters_fn || !contract_fn || !nation_fn || !injury_left_fn || !injury_length_fn) return "외국인 선수 규칙 함수를 이 게임 빌드에서 찾지 못했어요";
    static uint8_t lg[0x5000]; wr16(lg, LG_FOREIGN, 3); wr32(lg, LG_FOREIGN_SALARY, 1000000); lg[LG_FOREIGN_YEARS] = 2;
    int pay = 900000; uint8_t y = 1; if (!contract_fn(lg, NULL, &pay, &y, 0) || pay != 900000 || y != 1) return "외국인 계약 한도 위치가 이 게임 빌드와 달라요";   // within both limits: he is never looked at
    return NULL;
}
static bool ready(void) { return g_solo_db() && g_owner_thread() && !fa_self_test() && g_team(g_my_team()); }
static void nation_of(const uint8_t *p, char *out, size_t cap) {
    const uint8_t *s = nation_fn(rdptr(g_db(), DB_WORLD), rd32(p, P_NATION)); const char *t = s ? rdptr(s, 8) : NULL; out[0] = 0; if (t && *t) g_decode(t, out, cap);
}
static void name_of(uint8_t *p, char *out, size_t cap) { if (!g_player_name(p, out, cap)) snprintf(out, cap, "선수 %d", rd32(p, P_ID)); }
// A forecast of n men with its lists; free with drop().
static bool forecast(uint8_t **who, int n, const double *steps, int years, StoveForecast *f) {
    size_t m = (size_t)n * (size_t)years + 1; *f = (StoveForecast){ .spot = calloc((size_t)n + 1, sizeof(int)), .at = calloc(m, sizeof(float)), .sd = calloc(m, sizeof(float)), .war = calloc(m, sizeof(float)) };
    return f->spot && f->at && f->sd && f->war && stove_forecast(who, n, steps, years, f);
}
static void drop(StoveForecast *f) { free(f->spot); free(f->at); free(f->sd); free(f->war); }
static int better(const void *a, const void *b) {
    const FaMan *x = a, *y = b; int rx = x->place.rank, ry = y->place.rank;
    if (rx != ry) return !rx ? 1 : !ry ? -1 : rx - ry;
    return x->ovr != y->ovr ? y->ovr - x->ovr : x->pot != y->pot ? y->pot - x->pot : x->id - y->id;
}
static bool foreigner_in(void *p, int league, int my) { return foreigner_fn && foreigner_fn(p, league, my) != 0; }
static int why_shut(void *p, int league, int my) { return !may_sign_fn(p, league) ? SHUT_RULES : refuses_fn(p, league) ? SHUT_LEAGUE : !would_play_fn(p, my, 0) ? SHUT_CLUB : SHUTS; }
bool foreigner_here(void *p) { int my = g_my_team(); return p && foreigner_in(p, rd32(g_team(my), TEAM_LEAGUE), my); }
bool foreigner_open(void *p) { return foreigner_here(p) && !((uint8_t *)p)[P_RETIRED] && is_free_agent(p) && !g_mine(p) && !fa_self_test() && why_shut(p, rd32(g_team(g_my_team()), TEAM_LEAGUE), g_my_team()) == SHUTS; }
// A foreigner on the injured list is still one of mine: his place is his again when he is back, though the game counts only the active roster.
static int hurt_foreigners(const uint8_t *team, int league, int my, int *out, FaInfo *info) {
    int n = 0;
    for (int i = 0; i < LIST_MAX; i++) {
        int id = rd32(team, (size_t)T_IL + 4 * (size_t)i); uint8_t *p = id > 0 ? g_player(id) : NULL; bool active = false;
        for (int k = 0; k < LIST_MAX && !active; k++) active = rd32(team, (size_t)T_ACTIVE + 4 * (size_t)k) == id;
        if (!p || active || !g_mine(p) || !foreigner_in(p, league, my)) continue;
        out[n++] = id; info->hurt++; if (p[P_POSITION] == 1) info->pitchers++; else info->hitters++;
    }
    return n;
}
bool foreigner_seated(void *p) {
    if (!p || !foreigner_here(p) || !g_mine(p)) return false;
    const uint8_t *team = g_team(g_my_team()); int id = rd32(p, P_ID);
    return list_has(team + T_ACTIVE, id) || list_has(team + T_IL, id);
}
void foreigners_seated(bool pitchers, int *all, int *same) {
    const uint8_t *team = g_team(g_my_team()); int ids[LIST_MAX * 2], n; *all = *same = 0; if (!team) return;
    n = list_members(team + T_ACTIVE, ids); int active = n; n += list_members(team + T_IL, ids + n);
    for (int i = 0; i < n; i++) {
        uint8_t *p = i >= active && list_has(team + T_ACTIVE, ids[i]) ? NULL : g_player(ids[i]);   // a man on both lists counts once
        if (p && foreigner_seated(p)) { (*all)++; *same += (p[P_POSITION] == 1) == pitchers; }
    }
}
static void league_limits(const uint8_t *lg, int most[3]) {
    static const int at[3] = { LG_FOREIGN, LG_FOREIGN_PITCHERS, LG_FOREIGN_HITTERS };
    for (int i = 0; i < 3; i++) most[i] = lg && !fa_self_test() ? (int16_t)rd16(lg, at[i]) : 0;
}
bool foreigner_fits(const void *club, void *player, const void *leaving) {
    const uint8_t *team = club; if (!team || !player) return false;
    int league = rd32(team, TEAM_LEAGUE), id = rd32(team, TEAM_ID), most[3], ids[LIST_MAX], all = 0, same = 0; if (!foreigner_in(player, league, id)) return true;
    bool pit = ((uint8_t *)player)[P_POSITION] == 1; league_limits(g_league(league), most);
    for (int i = 0, n = list_members(team + T_ACTIVE, ids); i < n; i++) {
        uint8_t *p = g_player(ids[i]); if (!p || p == player || p == leaving || !foreigner_in(p, league, id)) continue;
        all++; same += (p[P_POSITION] == 1) == pit;
    }
    return foreign_room(all, most[0], same, most[pit ? 1 : 2]) != 0;
}
void foreign_limits(int most[3]) {
    const uint8_t *lg = g_league(rd32(g_team(g_my_team()), TEAM_LEAGUE)); league_limits(lg, most);
    if (lg && g_league_editor() == LEAGUE_EDITOR_KBO) foreign_mix(most);
}
// Foreigners whose place is gone unless one of mine makes room: what each brings then, and for whom.
static void swap_gains(FaMan *men, const int *index, int *target, int nt, const int *ids, int na, FaInfo *info, int league, int my) {
    enum { MOST = 16 }; int mine[MOST], n = 0; bool pit[MOST]; double *in[MOST], was[MOST], price;
    for (int i = 0; i < na && n < MOST; i++) { uint8_t *p = g_player(ids[i]); if (p && foreigner_in(p, league, my)) { mine[n] = ids[i]; pit[n++] = p[P_POSITION] == 1; } }
    for (int f = 0; f < n; f++) {
        int rest[LIST_MAX], k = 0; for (int i = 0; i < na; i++) if (ids[i] != mine[f]) rest[k++] = ids[i];
        in[f] = calloc((size_t)nt + 1, sizeof(double)); target[nt] = mine[f];
        if (!in[f] || !k || !stove_additions(rest, k, target, nt + 1, in[f], &price)) { was[f] = NAN; continue; }
        was[f] = in[f][nt];
    }
    for (int i = 0; i < nt; i++) {
        FaMan *o = &men[index[i]]; bool pitcher = o->pos == 1; int all = info->pitchers + info->hitters, same = pitcher ? info->pitchers : info->hitters, most = pitcher ? info->pitcher_limit : info->hitter_limit;
        if (foreign_room(all, info->limit, same, most) != 0) continue;
        double a[MOST], b[MOST]; int at; for (int f = 0; f < n; f++) { bool frees = in[f] && foreign_room(all - 1, info->limit, same - (pit[f] == pitcher), most) != 0; a[f] = frees ? in[f][i] : NAN; b[f] = was[f]; }
        o->gain = foreign_swap(a, b, n, &at); if (at >= 0) { uint8_t *p = g_player(mine[at]); o->out = mine[at]; o->out_pitches = pit[at]; info->out = true; if (p) name_of(p, o->out_name, sizeof o->out_name); }
    }
    for (int f = 0; f < n; f++) free(in[f]);
}
bool foreign_terms(void *p, int pay, int years) {
    int my = g_my_team(), league = rd32(g_team(my), TEAM_LEAGUE); uint8_t *lg = g_league(league); if (!lg || !foreigner_fn || !contract_fn || !foreigner_fn(p, league, my)) return true;
    uint8_t y = (uint8_t)years; return contract_fn(lg, p, &pay, &y, my) != 0;
}
// His place is free while he is out: he leaves the lists and the counts, and the men looked at are of his kind.
static int long_hurt(int *hurt, int n, FaInfo *info, StandIns *o) {
    int kept = 0, y, m, d; g_date(&y, &m, &d); SeasonSpan season = stove_season();
    for (int i = 0; i < n; i++) {
        uint8_t *p = g_player(hurt[i]); int left = p ? injury_left_fn(p, NULL) : 0, length = p ? injury_length_fn(p) : 0; if (length < left) length = left;
        if (!p || o->n >= HURT_MEN || !needs_stand_in(length, left)) { hurt[kept++] = hurt[i]; continue; }
        bool pitcher = p[P_POSITION] == 1; info->hurt--; if (pitcher) info->pitchers--; else info->hitters--;
        HurtMan *h = &o->man[o->n++]; *h = (HurtMan){ .id = hurt[i], .pos = p[P_POSITION], .spot = !pitcher ? p[P_POSITION] : p[0xcb1] == 11 ? 11 : 12, .ovr = g_ovr(p, 0), .length = length, .left = left, .career = left >= 1000, .share = stand_in_share(left, season) };
        struct tm t = { .tm_year = y - 1900, .tm_mon = m - 1, .tm_mday = d + left, .tm_hour = 12 }; time_t at = timegm(&t); gmtime_r(&at, &t); h->back[0] = t.tm_year + 1900; h->back[1] = t.tm_mon + 1; h->back[2] = t.tm_mday;
        name_of(p, h->name, sizeof h->name);
    }
    return kept;
}
static int market(bool foreign, FaMan *out, int cap, FaInfo *info, StandIns *stand) {
    *info = (FaInfo){ 0 }; if (!ready()) return 0;
    int my = g_my_team(), league = rd32(g_team(my), TEAM_LEAGUE), all = g_player_count(), n = 0, na = 0; uint8_t *team = g_team(my), *lg = g_league(league); if (!lg || all <= 0) return 0;
    int now = g_league_season(league); SeasonPlan plan = season_plan(lg[LG_PHASE], now); int off = plan.last_done >= now; info->first = now + off;
    info->pitchers = pitchers_fn(team); info->hitters = hitters_fn(team);
    int hurt[LIST_MAX], nh = 0; if (foreign) nh = hurt_foreigners(team, league, my, hurt, info);
    int most[3]; foreign_limits(most); info->limit = most[0]; info->pitcher_limit = most[1]; info->hitter_limit = most[2];
    bool wanted[2] = { true, true };   // hitters, pitchers
    if (stand) {
        nh = long_hurt(hurt, nh, info, stand); stand->funds = g_club_funds(team); stand->salary_cap = most[0] > 0 ? rd32(lg, LG_FOREIGN_SALARY) : 0; if (!stand->n) return 0;
        // a club with other than two pitchers and a hitter still gets a man of the kind it lost, as far as the league itself allows
        info->pitcher_limit = (int16_t)rd16(lg, LG_FOREIGN_PITCHERS); info->hitter_limit = (int16_t)rd16(lg, LG_FOREIGN_HITTERS); wanted[0] = wanted[1] = false;
        for (int i = 0; i < stand->n; i++) { HurtMan *h = &stand->man[i]; bool pit = h->pos == 1; wanted[pit] = true; h->seat = foreign_room(info->pitchers + info->hitters, info->limit, pit ? info->pitchers : info->hitters, pit ? info->pitcher_limit : info->hitter_limit) != 0; }
    }
    info->salary_cap = info->limit > 0 ? rd32(lg, LG_FOREIGN_SALARY) : 0; info->years_cap = info->limit > 0 ? lg[LG_FOREIGN_YEARS] : 0; info->funds = g_club_funds(team);
    uint8_t **who = malloc((size_t)all * sizeof *who); FaMan *men = NULL; FaMerit *merit = NULL; int *target = NULL, *index = NULL; double *gain = NULL; FaPlace *place = NULL; StoveForecast f = { 0 };
    if (!who) return 0;
    for (int i = 0; i < all; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_RETIRED] || !is_free_agent(p) || (foreigner_fn(p, league, my) != 0) != foreign || g_mine(p)) continue;
        if (stand && (!wanted[p[P_POSITION] == 1] || injury_left_fn(p, NULL) > 0)) continue;
        info->all++;
        if (foreign) { int why = why_shut(p, league, my); if (why < SHUTS) { info->shut[why]++; continue; } }
        who[n++] = p;
    }
    double steps[FA_YEARS]; for (int k = 0; k < FA_YEARS; k++) steps[k] = off + k;
    bool rated = forecast(who, n, steps, FA_YEARS, &f); memcpy(info->level, f.level, sizeof info->level); info->price = f.price; info->minimum = f.minimum; if (stand) stand->rated = rated;
    men = calloc((size_t)n + 1, sizeof *men); merit = calloc((size_t)n + 1, sizeof *merit); place = calloc((size_t)n + 1, sizeof *place); target = calloc((size_t)n + 1, sizeof *target); index = calloc((size_t)n + 1, sizeof *index); gain = calloc((size_t)n + 1, sizeof *gain);
    int kept = 0;
    if (men && merit && place && target && index && gain) {
        int m = 0, nt = 0, ids[LIST_MAX]; double price = 0;
        for (int i = 0; i < n; i++) {
            uint8_t *p = who[i]; FaMan *o = &men[m]; *o = (FaMan){ .id = rd32(p, P_ID), .pos = p[P_POSITION], .role = p[0xcb1], .age = rd16(p, P_AGE), .gain = NAN, .surplus = NAN };
            o->open = foreign || (may_sign_fn(p, league) && would_play_fn(p, my, 0)); o->war = rated ? f.war[i * FA_YEARS] : 0;
            // only a man worth more than a free replacement is asked what he wants: the ranking needs no other
            if (o->open && o->war > 0 && stove_ask(p, &o->years, &o->ask)) {
                o->surplus = o->war * f.price - o->ask; int pay = o->ask; uint8_t y = 1;
                if (foreign && !contract_fn(lg, p, &pay, &y, my)) { info->shut[SHUT_MONEY]++; continue; }
            }
            o->ovr = g_ovr(p, 0); o->pot = g_pot(p, 0); o->spot = rated && f.spot[i] ? f.spot[i] : o->pos != 1 ? o->pos : o->role == 11 ? 11 : 12;
            for (int k = 0; k < FA_YEARS; k++) o->at[k] = rated ? f.at[i * FA_YEARS + k] : -1;
            name_of(p, o->name, sizeof o->name); nation_of(p, o->nation, sizeof o->nation);
            if (o->open && o->war > 0) { target[nt] = o->id; index[nt++] = m; }
            m++;
        }
        for (int i = 0; i < LIST_MAX; i++) { int id = rd32(team, (size_t)T_ACTIVE + 4 * (size_t)i); if (id > 0) ids[na++] = id; }
        for (int i = 0; i < nh && na < LIST_MAX; i++) ids[na++] = hurt[i];
        if (nt && na && stove_additions(ids, na, target, nt, gain, &price)) for (int i = 0; i < nt; i++) men[index[i]].gain = gain[i];
        if (foreign && nt && na) swap_gains(men, index, target, nt, ids, na, info, league, my);
        for (int i = 0; i < m; i++) merit[i] = (FaMerit){ men[i].war, men[i].gain, men[i].surplus, men[i].at[0] - f.level[1][men[i].spot], !men[i].open };
        fa_rank(merit, m, place); for (int i = 0; i < m; i++) men[i].place = place[i];
        qsort(men, (size_t)m, sizeof *men, better);
        kept = m < cap ? m : cap; memcpy(out, men, (size_t)kept * sizeof *men);
    }
    drop(&f); free(who); free(men); free(merit); free(place); free(target); free(index); free(gain); return kept;
}
int fa_market(bool foreign, FaMan *out, int cap, FaInfo *info) { return market(foreign, out, cap, info, NULL); }
static int most_help(const void *a, const void *b) { const FaMan *x = a, *y = b; return x->gain != y->gain ? x->gain < y->gain ? 1 : -1 : x->ask != y->ask ? x->ask - y->ask : x->id - y->id; }
int fa_stand_ins(FaMan *out, int cap, StandIns *o) {
    *o = (StandIns){ 0 }; FaInfo info; int n = market(true, out, cap, &info, o), k = 0;
    for (int i = 0; i < n; i++) { bool fits = false; for (int h = 0; h < o->n; h++) fits = fits || stands_in(o->man[h].spot, out[i].spot); if (fits && out[i].ask > 0 && out[i].gain > 0) out[k++] = out[i]; }
    qsort(out, (size_t)k, sizeof *out, most_help); return k;
}
int tcr_men(TcrMan *out, int cap, TcrInfo *info) {
    *info = (TcrInfo){ 0 }; if (!ready()) return 0;
    uint8_t *who[TCR_MEN]; int n = 0; double steps[TCR_YEARS + 1]; for (int k = 0; k <= TCR_YEARS; k++) steps[k] = k;
    for (int i = 0, all = g_player_count(); i < all && n < cap && n < TCR_MEN; i++) { uint8_t *p = g_player_at(i); if (p && !p[P_RETIRED] && rd32(p, P_TEAM) > 0 && g_mine(p)) who[n++] = p; }
    const uint8_t *world = rdptr(g_db(), DB_WORLD); info->season = g_league_season(rd32(g_team(g_my_team()), TEAM_LEAGUE)); info->randomness = world ? world[WORLD_RANDOMNESS] : 0;
    StoveForecast f; bool rated = forecast(who, n, steps, TCR_YEARS + 1, &f); info->learned = f.learned; memcpy(info->level, f.level, sizeof info->level);
    for (int i = 0; i < n; i++) {
        uint8_t *p = who[i], *t = g_team(rd32(p, P_TEAM)); TcrMan *o = &out[i];
        *o = (TcrMan){ .id = rd32(p, P_ID), .pos = p[P_POSITION], .role = p[0xcb1], .age = rd16(p, P_AGE), .ovr = g_ovr(p, 0), .pot = g_pot(p, 0), .rung = 10, .spot = rated ? f.spot[i] : 0 };
        name_of(p, o->name, sizeof o->name); if (t) o->rung = g_league_rung(rd32(t, TEAM_LEAGUE), o->lvl, sizeof o->lvl);
        for (int k = 0; k <= TCR_YEARS; k++) { o->at[k] = rated ? f.at[i * (TCR_YEARS + 1) + k] : -1; o->sd[k] = rated ? f.sd[i * (TCR_YEARS + 1) + k] : 0; }
    }
    drop(&f); return n;
}
