// Game side of office.h (27.6.90). PLAYER::get_future_salary(season from now, league, minimum?, arbitration?, option, free agent?, contract runs?):
// a season counts when he is no free agent by then or goes to arbitration, as TEAM::get_future_player_payroll adds it up.
// LEAGUE: luxury tax on +0x2de, line in % of the average club +0x2df, share taken +0x2e1 (TEAM::set_tax_sharing); the averages of a season closed: +0x28c4 players, +0x28c8 staff.
// PLAYER morale: +0xe00 ... by PLAYER::get_morale(26 moves, 27 club results, 28 his own, 29 role, 30 chemistry, 31 all), 0 worst ... 6 best.
#include "office.h"
#include "league_now.h"
#include "core.h"
#include "dice.h"
#include "evaluation/office.h"
#include "game.h"
#include "core/membership.h"
#include "rosterplan.h"
#include "stove.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { LG_TAXED = 0x2de, LG_TAX_CAP = 0x2df, LG_TAX_RATE = 0x2e1, LG_MINIMUM = 0x278, LG_AVG_PLAYERS = 0x28c4, LG_AVG_STAFF = 0x28c8, LG_PHASE = 0x4640, STAFF_FIGURE = 13,
       P_NO_TRADE = 0x8d1, P_BLOCKED = 0x888, ON_BLOCK = 2, P_RETIRED = 0x40, T_ACTIVE = 0x2aa0, T_FORTY = 0x2dc0, LIST_MAX = 200, CAPTAIN = 1 };
static int (*future_fn)(const void *p, int year, void *lg, uint8_t *minimum, uint8_t *arb, int *option, uint8_t *free_agent, uint8_t *runs);
static int (*payroll_fn)(const void *team, int year, int *fixed, int *option, int *arb, int *offers);
static int (*staff_fn)(const void *team, int year), (*avg_fn)(void *lg), (*figure_fn)(void *lg, int what, uint8_t high);
static int (*class_fn)(const void *p, uint8_t young); static int16_t (*morale_fn)(const void *p, int16_t part);

void office_init(void) {
    future_fn = (void *)sym("__ZNK6PLAYER17get_future_salaryEiP6LEAGUERhS2_R21CONTRACT_OPTION_TYPESS2_S2_"); payroll_fn = (void *)sym("__ZNK4TEAM25get_future_player_payrollEiRiS0_S0_S0_");
    staff_fn = (void *)sym("__ZNK4TEAM17get_staff_payrollEi"); avg_fn = (void *)sym("__ZN6LEAGUE24get_average_team_payrollEv"); figure_fn = (void *)sym("__ZN6LEAGUE30get_projected_financial_figureEih");
    class_fn = (void *)sym("__ZNK6PLAYER21get_personality_classEh"); morale_fn = (void *)sym("__ZNK6PLAYER10get_moraleEs");
}
const char *office_self_test(void) { return future_fn && payroll_fn && staff_fn && avg_fn && figure_fn && class_fn && morale_fn ? NULL : "연봉 전망·사치세·클럽하우스 함수를 이 게임 빌드에서 찾지 못했어요"; }
static bool ready(void) { return g_solo_db() && g_owner_thread() && !office_self_test() && g_team(g_my_team()); }
static bool in_list(const uint8_t *t, int off, int id) { return list_has(t + off, id); }
// The five seasons: this one while it is being played, the next once it is over. Returns how many seasons away the first is.
static int seasons(uint8_t *lg, int league, int *first) { int now = g_league_season(league); SeasonPlan p = season_plan(lg[LG_PHASE], now); int off = p.last_done >= now; *first = now + off; return off; }

static float levels[2][13];
static int fill(OfficeMan *out, uint8_t **who, int n, uint8_t *lg, int league) {
    int first, off = seasons(lg, league, &first), *spot = calloc((size_t)n + 1, sizeof *spot); float *at = calloc((size_t)n * OFFICE_YEARS + 1, sizeof *at);
    double steps[OFFICE_YEARS]; for (int k = 0; k < OFFICE_YEARS; k++) steps[k] = off + k;
    StoveForecast f = { .spot = spot, .at = at }; bool rated = spot && at && stove_forecast(who, n, steps, OFFICE_YEARS, &f); if (rated) memcpy(levels, f.level, sizeof levels);
    Dice dice; dice_hold(&dice, (uint32_t)g_my_team());
    for (int i = 0; i < n; i++) {
        uint8_t *p = who[i], *t = rd32(p, P_TEAM) > 0 ? g_team(rd32(p, P_TEAM)) : NULL; int id = rd32(p, P_ID), club = rd32(p, P_ORG) > 0 ? rd32(p, P_ORG) : rd32(p, P_TEAM); uint8_t *org = club > 0 ? g_team(club) : NULL;
        OfficeMan *m = &out[i]; *m = (OfficeMan){ .id = id, .pos = p[P_POSITION], .role = p[0xcb1], .age = rd16(p, P_AGE), .ovr = g_ovr(p, 0), .pot = g_pot(p, 0), .club = club, .no_trade = p[P_NO_TRADE] != 0,
            .active = org && in_list(org, T_ACTIVE, id), .forty = org && in_list(org, T_FORTY, id), .spot = rated && spot[i] ? spot[i] : p[P_POSITION] != 1 ? p[P_POSITION] : p[0xcb1] == 11 ? 11 : 12 };
        if (!g_player_name(p, m->name, sizeof m->name)) snprintf(m->name, sizeof m->name, "선수 %d", id);
        if (t) { m->rung = g_league_rung(rd32(t, TEAM_LEAGUE), m->lvl, sizeof m->lvl); club_abbr(club, m->abbr, sizeof m->abbr); } else { m->rung = 10; strlcpy(m->lvl, "FA", sizeof m->lvl); strlcpy(m->abbr, "FA", sizeof m->abbr); }
        for (int k = 0; k < OFFICE_YEARS; k++) {
            m->at[k] = rated ? at[i * OFFICE_YEARS + k] : -1; if (!t) { m->kind[k] = PAY_FREE; continue; }
            uint8_t low = 0, arb = 0, gone = 0, runs = 0; int option = 0, pay = future_fn(p, off + k, lg, &low, &arb, &option, &gone, &runs);
            if (gone && !arb) { m->kind[k] = PAY_FREE; continue; }
            m->pay[k] = pay > 0 ? pay : 0; m->kind[k] = pay <= 0 ? PAY_NONE : arb ? PAY_ARBITRATION : option ? PAY_OPTION : low && pay <= rd32(lg, LG_MINIMUM) ? PAY_MINIMUM : PAY_CONTRACT;
        }
        for (int k = 1; k < OFFICE_YEARS; k++) if (m->kind[k - 1] == PAY_FREE) { m->kind[k] = PAY_FREE; m->pay[k] = 0; }   // gone is gone
    }
    dice_give(&dice); free(spot); free(at); return n;
}
static uint8_t *my_league(int *league) { *league = rd32(g_team(g_my_team()), TEAM_LEAGUE); return g_league(*league); }
int office_men(OfficeMan *out, int cap) {
    int league, n = 0; uint8_t *lg, *who[OFFICE_MEN]; if (!ready() || !(lg = my_league(&league))) return 0;
    for (int i = 0, all = g_player_count(); i < all && n < cap && n < OFFICE_MEN; i++) { uint8_t *p = g_player_at(i); if (p && !p[P_RETIRED] && rd32(p, P_TEAM) > 0 && g_mine(p)) who[n++] = p; }
    return fill(out, who, n, lg, league);
}
static int by_rating(const void *a, const void *b) { const OfficeMan *x = a, *y = b; return x->ovr != y->ovr ? y->ovr - x->ovr : x->id - y->id; }
int office_market(OfficeMan *out, int cap) {
    int league, n = 0; uint8_t *lg; if (!ready() || !(lg = my_league(&league))) return 0;
    int all = g_player_count(); uint8_t **who = malloc((size_t)all * sizeof *who); OfficeMan *men = NULL; if (!who) return 0;
    for (int i = 0; i < all; i++) {
        uint8_t *p = g_player_at(i), *t; if (!p || p[P_RETIRED] || g_mine(p)) continue;
        if (is_free_agent(p) || (rd32(p, P_TEAM) > 0 && (t = g_team(rd32(p, P_TEAM))) && rd32(t, TEAM_LEAGUE) == league)) who[n++] = p;
    }
    men = calloc((size_t)n + 1, sizeof *men); int kept = 0;
    if (men) {
        fill(men, who, n, lg, league); qsort(men, (size_t)n, sizeof *men, by_rating);
        for (int i = 0; i < n && kept < cap; i++) if (men[i].kind[OFFICE_YEARS - 1] == PAY_FREE && men[i].ovr >= levels[1][men[i].spot]) out[kept++] = men[i];   // nobody plans on men a free replacement matches
    }
    free(men); free(who); return kept;
}
bool office_money(OfficeMoney *o) {
    int league; uint8_t *lg, *t; *o = (OfficeMoney){ 0 }; if (!ready() || !(lg = my_league(&league))) return false; t = g_team(g_my_team());
    Dice dice; dice_hold(&dice, (uint32_t)g_my_team()); int off = seasons(lg, league, &o->first); o->season = o->first - off;
    o->taxed = lg[LG_TAXED] != 0; o->cap = lg[LG_TAX_CAP]; o->rate = lg[LG_TAX_RATE]; o->minimum = rd32(lg, LG_MINIMUM); o->funds = g_club_funds(t); o->my_staff = staff_fn(t, 0);
    bool closed = rd32(lg, LG_AVG_PLAYERS) > 0; o->players = closed ? rd32(lg, LG_AVG_PLAYERS) : avg_fn(lg); o->staff = closed ? rd32(lg, LG_AVG_STAFF) : figure_fn(lg, STAFF_FIGURE, 0);
    if (o->taxed) { o->line = luxury_line(o->players, o->staff, o->cap); o->tax_now = luxury_tax((double)g_payroll(t) + o->my_staff, o->line, o->rate); }
    for (int k = 0; k < OFFICE_YEARS; k++) { int v[4] = { 0 }; o->total[k] = payroll_fn(t, off + k, &v[0], &v[1], &v[2], &v[3]); for (int j = 0; j < 4; j++) o->part[k][j] = v[j]; }
    dice_give(&dice); memcpy(o->level, levels, sizeof levels); return true;
}

int office_luck(OfficeLuck *out, int cap) {
    int league, n = 0; if (!ready() || !my_league(&league)) return 0;
    LeagueRuns now; league_now(&now); int season = club_viewed(), level = g_team_level(g_my_team()); double gap = 0; long long weight = 0;
    for (int i = 0, all = g_player_count(); i < all && n < cap; i++) {
        uint8_t *p = g_player_at(i), *t; if (!p || p[P_RETIRED] || rd32(p, P_TEAM) <= 0 || !(t = g_team(rd32(p, P_TEAM))) || rd32(t, TEAM_LEAGUE) != league) continue;
        bool pit = p[P_POSITION] == 1; ProfileSeason s; if (!season_total(p, season, level, 1, pit, &s) || (pit ? s.pit.outs <= 0 : s.pa <= 0)) continue;
        OfficeLuck x = { .id = rd32(p, P_ID), .pos = p[P_POSITION], .role = p[0xcb1], .age = rd16(p, P_AGE), .ovr = g_ovr(p, 0), .pot = g_pot(p, 0), .team = rd32(p, P_TEAM), .pa = s.pa, .outs = s.pit.outs, .hr = s.bat.hr, .mine = g_mine(p), .block = p[P_BLOCKED] == ON_BLOCK,
                         .salary = g_salary_now(p), .years_left = p[0x8d0] ? g_contract_years(p) - p[P_SALARY_YEAR] : 0 };
        if (pit) { GameAdv a; if (!g_season_adv(p, true, season, league, 0, level, &a) || isnan(a.fip)) continue; x.got = pit_rate(&s.pit).era; x.due = a.fip; x.luck = luck_pit(&s.pit, a.fip); }
        else {
            double due = 0; int seen = 0;   // against the hands he really saw
            for (int left = 0; left < 2; left++) { ProfileSeason h; double ob, sl, w; if (!season_total(p, season, level, left ? 2 : 3, false, &h) || h.pa <= 0 || !g_expected_line(p, left, &ob, &sl, &w)) continue; due += w * h.pa; seen += h.pa; }
            if (!seen) continue;
            x.got = woba_line(&s.bat, s.pa); x.due = due / seen; x.luck = luck_bat(&s.bat, s.pa, x.due); gap += (x.got - x.due) * s.pa; weight += s.pa;
        }
        if (!g_player_name(p, x.name, sizeof x.name)) snprintf(x.name, sizeof x.name, "선수 %d", x.id);
        club_abbr(x.team, x.abbr, sizeof x.abbr); out[n++] = x;
    }
    double off = weight ? gap / weight : 0;   // a league that hits more (or less) than the game's conversion says: nobody's luck
    for (int i = 0; i < n; i++) if (out[i].pos != 1) { OfficeLuck *x = &out[i]; ProfileSeason s; x->due += off; if (season_total(g_player(x->id), season, level, 1, false, &s)) x->luck = luck_bat(&s.bat, s.pa, x->due); }
    return n;
}

static int by_room(const void *a, const void *b) { const OfficeRoom *x = a, *y = b; return x->mine != y->mine ? y->mine - x->mine : x->mine && x->morale != y->morale ? x->morale - y->morale : y->ovr != x->ovr ? y->ovr - x->ovr : x->id - y->id; }
int office_room(OfficeRoom *out, int cap) {
    int n = 0, me = g_my_team(); if (!ready()) return 0; const uint8_t *club = g_team(me);
    for (int pass = 0; pass < 2; pass++) for (int i = 0, all = g_player_count(); i < all && n < cap; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_RETIRED] || (pass ? !is_free_agent(p) : rd32(p, P_TEAM) != me || !(in_list(club, T_ACTIVE, rd32(p, P_ID)) || in_list(club, T_FORTY, rd32(p, P_ID))))) continue;
        int kind = class_fn(p, 0); if (pass && kind != CAPTAIN) continue;
        static const int16_t part[5] = { 27, 28, 26, 29, 30 };
        OfficeRoom r = { .id = rd32(p, P_ID), .pos = p[P_POSITION], .role = p[0xcb1], .age = rd16(p, P_AGE), .ovr = g_ovr(p, 0), .kind = kind, .morale = morale_fn(p, 31), .salary = g_salary_now(p), .mine = !pass };
        for (int k = 0; k < 5; k++) r.part[k] = morale_fn(p, part[k]);
        if (!g_player_name(p, r.name, sizeof r.name)) snprintf(r.name, sizeof r.name, "선수 %d", r.id);
        out[n++] = r;
    }
    qsort(out, (size_t)n, sizeof *out, by_room); return n;
}
