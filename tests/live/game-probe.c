// Test builds only, inside the game: prices for other clubs' men, what they leave behind in the players, and injuries on copies.
#include "core.h"
#include "game.h"
#include "asks.h"
#include "stove.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
void asks_exhaust(const TradeAsk *a, double seconds);   // asks-exhaust.c, added to the end of asks.c for the probe
enum { SEEN = 0x1800 };
static uint8_t *was; static int total;
static void look(void) { for (int i = 0; i < total; i++) { uint8_t *p = g_player_at(i); if (p) memcpy(was + (size_t)i * SEEN, p, SEEN); } }
static void changed(const char *by) {
    static int hit[SEEN]; memset(hit, 0, sizeof hit); int men = 0; char list[1200] = ""; size_t l = 0;
    for (int i = 0; i < total; i++) { uint8_t *p = g_player_at(i); bool any = false; if (p) for (int b = 0; b < SEEN; b++) if (p[b] != was[(size_t)i * SEEN + b]) { hit[b]++; any = true; } men += any; }
    for (int b = 0; b < SEEN; b++) if (hit[b] && (!b || !hit[b - 1])) { int e = b, most = 0; while (e < SEEN && hit[e]) { if (hit[e] > most) most = hit[e]; e++; } if (l < sizeof list && (men < 200 || most * 20 >= men)) l += (size_t)snprintf(list + l, sizeof list - l, " 0x%x-0x%x:%d", b, e - 1, most); }
    ed_log("probe", "PROBE left by %s: %d players,%s", by, men, list); look();
}
static void org_of_changes(int from, int to) {   // of the men whose bytes moved: in my organization, in another club's, in none
    int me = 0, other = 0, none = 0; for (int i = 0; i < total; i++) { uint8_t *p = g_player_at(i); if (!p || !memcmp(p + from, was + (size_t)i * SEEN + from, (size_t)(to - from))) continue; int o = rd32(p, P_ORG); if (o == g_my_team()) me++; else if (o > 0) other++; else none++; }
    ed_log("probe", "PROBE   0x%x-0x%x: %d mine, %d other clubs, %d no club", from, to, me, other, none);
}
static int someone(TradeAsk *a, int from) {   // three men each from eight clubs of the league
    int n = 0, at = 0;
    for (int t = 1; t < 400 && at < 8; t++) { if (t == g_my_team() || !g_team(t) || g_team_level(t) != 1) continue; at++; int got = 0;
        for (int k = from; k < 200 && got < 3; k += 7) { int id = rd32(g_team(t), 0x2aa0 + 4 * k); if (id > 0 && g_player(id)) { a[n++] = (TradeAsk){ .id = id }; got++; } } }
    return n;
}
#include "hub.h"
static void miles_probe(void) {   // career totals against a sum over this league's lines alone, and what the marks are
    static HubMile m[HUB_MILES]; uint8_t *t = g_team(g_my_team()), *lg = g_league(rd32(t, TEAM_LEAGUE)); int id = rd32(t, TEAM_LEAGUE), n = hub_milestones(m, HUB_MILES), kinds[MS_KINDS] = { 0 }, near = 0, soon = 0, big = 0;
    ed_log("probe", "PROBE marks H %d HR %d R/BB %d RBI %d SB %d W %d SV %d K %d; phase %d season %d games %d", rd16(lg, 0xce6), rd16(lg, 0xcd4), rd16(lg, 0xce0), rd16(lg, 0xcdc), rd16(lg, 0xcea), rd16(lg, 0xcd8), rd16(lg, 0xce2), rd16(lg, 0xce4), lg[0x4640], g_league_season(id), rd16(lg, 0x3dc));
    for (int i = 0; i < n; i++) { const HubMile *x = &m[i]; kinds[x->kind]++; near += x->next.near; soon += x->soon; big += x->next.big;
        uint8_t *p = g_player(x->id); bool pit = x->kind >= MS_WINS; int c = rd32(p, pit ? 0x1454 : 0x1354), sum = 0, other = 0; uint8_t **a = rdptr(p, pit ? 0x1448 : 0x1348);
        for (int j = 0; a && j < c; j++) { const uint8_t *l = a[j]; if (!l || l[0x30] != g_team_level(g_my_team()) || l[0x31] > 1) continue;
            int v = 0; switch (x->kind) { case MS_HITS: v = rd16(l, 0x36); break; case MS_HOMERS: v = l[0x4c]; break; case MS_RUNS: v = rd16(l, 0x3e); break; case MS_RBI: v = rd16(l, 0x40); break; case MS_STEALS: v = rd16(l, 0x44); break; case MS_WALKS: v = rd16(l, 0x42); break; case MS_WINS: v = l[0x51]; break; case MS_SAVES: v = l[0x53]; break; default: v = rd16(l, 0x3c); }
            if (rd32(l, 0x2c) == id) sum += v; else other += v; }
        if (sum != x->career) ed_log("probe", "PROBE FAIL mile %s kind %d: %d shown, %d in this league, %d elsewhere", x->name, x->kind, x->career, sum, other);
        if (i < 25 || (x->next.big && x->career > x->mark)) ed_log("probe", "PROBE mile %s %s %d age %d kind %d career %d next %d left %d pace %.1f now %d -> %d game %d%s%s", x->name, x->abbr, x->pos, x->age, x->kind, x->career, x->next.next, x->next.left, x->pace, x->now, x->season, x->game, x->next.near ? " near" : "", x->next.big ? " big" : ""); }
    ed_log("probe", "PROBE miles %d: near %d soon %d big %d; by kind %d %d %d %d %d %d %d %d %d", n, near, soon, big, kinds[0], kinds[1], kinds[2], kinds[3], kinds[4], kinds[5], kinds[6], kinds[7], kinds[8]);
}
static int option_check(const char *who, const char *offer, int least) {   // the offer as shown: a team option names a buyout the offer screen takes
    int bad = 0;
    for (const char *o = strstr(offer, "년차 팀 옵션"); o; o = strstr(o + 1, "년차 팀 옵션")) {
        const char *y = o; while (y > offer && y[-1] >= '0' && y[-1] <= '9') y--;
        char key[24]; snprintf(key, sizeof key, "%d년차 $", atoi(y)); const char *s = strstr(offer, key), *b = strstr(o, "바이아웃 $");
        double sal = s ? atof(s + strlen(key)) : 0, buy = b ? atof(b + strlen("바이아웃 $")) : 0; bool ok = sal > 0 && buy > 0 && buy >= sal * least / 100 - .01 && buy <= sal + .01;
        bad += !ok; ed_log("probe", "PROBE%s option %s: year %d salary %.2f buyout %.2f", ok ? "" : " FAIL", who, atoi(y), sal, buy);
    }
    if (strstr(offer, "선수 옵션") || strstr(offer, "베스팅 옵션")) ed_log("probe", "PROBE option %s: %s", who, offer);
    return bad;
}
static void rules_probe(void) {   // the game's own answers: a qualifying offer twice, then the stove and the international market
    uint8_t *t = g_team(g_my_team()), *lg = g_league(rd32(t, TEAM_LEAGUE)); int qo = rd32(lg, 0x2c0), asked = 0, yes = 0, same = 0;
    for (int i = 0; i < total && asked < 40; i++) { uint8_t *p = g_player_at(i); if (!p || p[0xb8] || rd32(p, P_TEAM) <= 0 || g_salary_now(p) < 5000000) continue;
        int team = rd32(p, P_TEAM), a = stove_qo_answer(lg, p, team, qo), b = stove_qo_answer(lg, p, team, qo); if (a < 0) continue;
        asked++; yes += a == 1; same += a == b;
        if (asked <= 8) { char nm[96] = "?"; g_player_name(p, nm, sizeof nm); ed_log("probe", "PROBE qo %s age %d %d/%d salary %d qo %d -> %s", nm, rd16(p, P_AGE), g_ovr(p, 0), g_pot(p, 0), g_salary_now(p), qo, a ? "takes" : "declines"); } }
    ed_log("probe", "PROBE qo asked %d: takes %d, same twice %d%s", asked, yes, same, same == asked ? "" : " FAIL");
    changed("qualifying offer answers");
    static StoveReport r; memset(&r, 0, sizeof r); bool ok = stove_analyze(&r);
    ed_log("probe", "PROBE stove %s: %d internal", ok ? "ok" : r.error, r.nin);
    for (int i = 0; i < r.nin; i++) ed_log("probe", "PROBE stove in %s: %s | %s", r.in[i].name, r.in[i].verdict, r.in[i].contract);
    int least = lg[0x3a8], bad = 0; for (int i = 0; i < r.nin; i++) bad += option_check(r.in[i].name, r.in[i].offer, least);
    for (int i = 0; i < r.nfa; i++) bad += option_check(r.fa[i].name, r.fa[i].offer, least);
    ed_log("probe", "PROBE options least %d%%: %d refused by the offer screen%s, %.1fs", least, bad, bad ? " FAIL" : "", r.seconds);
    changed("the stove");
    static IafaReport R; bool io = stove_iafa(&R); ed_log("probe", "PROBE iafa %s: %s", io ? "ok" : R.error, io ? R.summary : "");
    for (int i = 0; io && i < R.n && i < 15; i++) ed_log("probe", "PROBE iafa %s demand %lld rival %lld bid %lld chosen %d: %s", R.r[i].name, (long long)R.r[i].demand, (long long)R.r[i].rival, (long long)R.r[i].bid, R.r[i].chosen, R.r[i].note);
    changed("the international market");
}
// The monthly focus through the game's own "may the day be played" check: assigned once, left alone that month, done again the next.
#include "features.h"
#include "store.h"
#include "development/slots.h"
static int focus_look(bool mine, int *locked, int *bad) {   // the sum of every slider, to see a change
    int sum = 0; *locked = *bad = 0;
    for (int i = 0, n = g_player_count(); i < n; i++) { uint8_t *p = g_player_at(i); if (!p || (g_mine(p) != 0) != mine) continue; int a = 0, b = 0;
        for (int k = 0; k < 12; k++) a += rd32(p, F_PITCH + 4 * k); for (int k = 0; k < 10; k++) b += rd32(p, F_MOVE + 4 * k);
        for (int k = 0; k < 22; k++) { int v = rd32(p, F_PITCH + 4 * k); if (mine && (v < 0 || v > 100)) ++*bad; sum = sum * 31 + v; }
        *locked += p[FOCUS_LOCKED] != 0; if (mine && (a != 600 || b != 500)) ++*bad; }
    return sum;
}
uint8_t (*may)(void *, uint8_t, int *, void *);
static void focus_probe(void) {
    void *world = rdptr(g_db(), DB_WORLD); extern const char *g_save_raw(void); const char *save = g_save_raw(); int code = 0, l, bad, l2, bad2, men = 0; static _Alignas(16) uint8_t text[1024];
    for (int i = 0, n = g_player_count(); i < n; i++) { uint8_t *p = g_player_at(i); men += p && g_mine(p); }
    if (!may || !world || !feature_state(F_FOCUS)->ok) { ed_log("probe", "PROBE focus FAIL: may %d world %d ok %d", may != 0, world != 0, feature_state(F_FOCUS)->ok); return; }
    SaveOptions o = store_options(save); o.focus_auto = 0; o.il_auto = 0; store_set_options(save, o);
    int was = focus_look(true, &l, &bad), others = focus_look(false, &l2, &bad2); may(world, 0, &code, text);
    ed_log("probe", "PROBE focus off: %s, %d of %d locked", focus_look(true, &l, &bad) == was ? "untouched" : "FAIL changed", l, men);
    o.focus_auto = 1; o.focus_day = 0; store_set_options(save, o); struct timespec t0, t1; clock_gettime(CLOCK_MONOTONIC, &t0); may(world, 0, &code, text); clock_gettime(CLOCK_MONOTONIC, &t1);
    int now = focus_look(true, &l, &bad); ed_log("probe", "PROBE focus on: %s, %d of %d locked, %d outside the budget%s, day %d, %.0f ms", now != was ? "assigned" : "same", l, men, bad, bad || l != men ? " FAIL" : "", store_options(save).focus_day, (t1.tv_sec - t0.tv_sec) * 1e3 + (t1.tv_nsec - t0.tv_nsec) / 1e6);
    ed_log("probe", "PROBE focus other clubs: %s", focus_look(false, &l2, &bad2) == others ? "untouched" : "FAIL changed");
    uint8_t *p = NULL; for (int i = 0, n = g_player_count(); i < n && !p; i++) { uint8_t *q = g_player_at(i); if (q && g_mine(q)) p = q; }
    int kept = rd32(p, F_DEF); wr32(p, F_DEF, 7); may(world, 0, &code, text); ed_log("probe", "PROBE focus same month: %s", rd32(p, F_DEF) == 7 ? "left alone" : "FAIL assigned again");
    o = store_options(save); o.focus_day -= 100; store_set_options(save, o); may(world, 0, &code, text); ed_log("probe", "PROBE focus next month: %s", rd32(p, F_DEF) == kept && focus_look(true, &l, &bad) == now ? "assigned again" : "FAIL not assigned");
}
uint8_t (*trade_valid)(const void *trade);
void **text_engine;   // the game makes it last, when a save has been read in full
void (*check_trades)(void *league);   // the game's own day step for trades, through the editor's hook
// Twenty offers laid in the mail, unanswered, then one day step: the editor has to close them all. One asks for my least man
// and gives the other club's best; my own offer to another club must stay open. Changes the cloned save: last.
static int man(int club, bool best) {
    int id = 0, at = 0; uint8_t *t = g_team(club);
    for (int k = 0; t && k < 200; k++) { int i = rd32(t, 0x2aa0 + 4 * k); uint8_t *p = i > 0 ? g_player(i) : NULL; if (!p || p[0x8d1]) continue;
        int v = g_ovr(p, 0); if (!id || (best ? v > at : v < at)) { id = i; at = v; } }
    return id;
}
// The one button on the clone: lineups, depth charts and the staff in the game have to be what the pages' calculation says; twice changes nothing.
#include "roles.h"
#include "evaluation/nine.h"
#include <dispatch/dispatch.h>
static unsigned others_look(void) { unsigned h = 5381; int me = g_my_team(); for (int i = 1; i < 2000; i++) { uint8_t *t = g_team(i); if (t && i != me) for (int k = 0xc94; k < 0x18b4; k++) h = h * 33 + t[k]; } return h; }
static void club_once(const char *what, int preset, int plan) {
    const char *save = g_save_raw(); SaveOptions o = store_options(save); o.order_preset = preset; o.stopper_plan = plan; store_set_options(save, o);
    uint8_t *t = g_team(g_my_team()); static char rep[2000]; unsigned was = others_look(); uint8_t staff[0x20]; memcpy(staff, t + 0x1894, sizeof staff); int first = roles_apply_club(rep, sizeof rep), again = roles_apply_club(NULL, 0), bad = 0;
    static HubBat b[HUB_BATS]; int n = hub_bats(0, b, HUB_BATS, false), back = 0, sub = 0, hit = 0, run = 0;
    #define ID(i) ((i) < 0 ? 0 : b[i].id)
    for (int L = 0; L < 4; L++) { Nine q = club_nine(b, n, L & 1, preset, L > 1); Depth d = club_depth(b, n, &q, L & 1); if (!q.ok || q.clash) { ed_log("probe", "PROBE club %s lineup %d: ok %d clash %d", what, L, q.ok, q.clash); bad++; continue; }
        uint8_t *lu = t + 0x13e4 + L * 0x48, *c = t + 0xc94 + L * 0x1d4;
        for (int k = 0; k < 9; k++) { if (q.man[k] < 0) { bad += L > 1 || k != 8 || lu[k * 8 + 4] > 1; continue; }
            bad += rd32(lu, k * 8) != ID(q.man[k]) || lu[k * 8 + 4] != q.field[k]; if (q.field[k] < 11) bad += rd32(c, q.field[k] * 0x24) != ID(q.man[k]); }
        for (int p = 2; p < 10; p++) { uint8_t *r = c + p * 0x24; for (int k = 0; k < 2; k++) { bad += rd32(r, 4 + 8 * k) != ID(d.back[p][k]) || r[8 + 8 * k] != d.every[p][k]; back += d.back[p][k] >= 0; } bad += rd32(r, 20) != ID(d.sub[p]); sub += d.sub[p] >= 0; }
        for (int k = 0; k < 4; k++) { bad += rd32(c + 11 * 0x24, 4 + 8 * k) != ID(d.hit[k]) || rd32(c + 12 * 0x24, 4 + 8 * k) != (k < 2 ? ID(d.run[k]) : 0); hit += d.hit[k] >= 0; run += k < 2 && d.run[k] >= 0; } }
    static RoleRec r[200]; TeamPlan tp; int m = roles_analyze(r, 200, &tp), rot = 0, closer = 0, stopper = 0, page = 0; Nine q = club_nine(b, n, 0, preset, true);
    for (int i = 0; i < m; i++) rot += r[i].pitcher && r[i].starter;
    bool full = rot == 5;   // fewer who can start: the lineups go in, the staff has to stay as it was
    for (int i = 0; i < m; i++) { if (full && r[i].pitcher && r[i].starter) { bad += rd32(t, 0x1894 + 4 * (r[i].order - 1)) != r[i].id; } closer += r[i].pitcher && r[i].bp_role == 8; stopper += r[i].pitcher && r[i].bp_role == 7;
        if (!r[i].pitcher && r[i].starter) page += r[i].order > 0 && q.man[r[i].order - 1] >= 0 && ID(q.man[r[i].order - 1]) == r[i].id && q.field[r[i].order - 1] == r[i].field; }
    bad += full ? t[0x18ac] != 5 || t[0x18ae] != 2 || t[0x18af] || t[0x18b0] != 1 || closer != 1 || stopper != plan : memcmp(staff, t + 0x1894, sizeof staff) != 0;
    ed_log("probe", "PROBE club %s: %d places changed, again %d, wrong %d%s; backups %d subs %d hitters %d runners %d; rotation %d closer %d stopper %d, table agrees %d of 9; other clubs %s", what, first, again, bad, bad || again || first < 0 ? " FAIL" : "", back, sub, hit, run, rot, closer, stopper, page, others_look() == was ? "untouched" : "FAIL changed");
    for (char *l = strtok(rep, "\n"); l; l = strtok(NULL, "\n")) ed_log("probe", "PROBE club said: %s", l);
}
static void club_probe(void) { club_once("saber", ORDER_SABER, 0); club_once("glove", ORDER_GLOVE, 1); club_once("saber again", ORDER_SABER, 0); }
static void *trades_probe(void *x) {   // on a thread of its own, as the game steps its days: from the main one its progress bar waits forever
    enum { SUBMITTED = 0xc8, PROPOSED = 0xd0, ID = 0xd4, DONE = 0xd8 };
    while (!*text_engine) usleep(200000);
    usleep(3000000);
    focus_probe();
    dispatch_sync(dispatch_get_main_queue(), ^{ club_probe(); });
    uint8_t *db = g_db(), **list = rdptr(db, 0x158), *made[20]; int count = rd32(db, 0x164), me = g_my_team(), n = 0, other = 0, open = 0, live = 0;
    if (!list || count < 20) { ed_log("probe", "PROBE trades: only %d in this save", count); return NULL; }
    for (int i = 0; i < count; i++) open += !list[i][DONE];
    for (int i = count - 1; i >= 0 && n < 20; i--) { uint8_t *t = list[i]; if (!t[DONE]) continue;
        do { other++; } while (other < 400 && (other == me || !g_team(other) || g_team_level(other) != 1 || rd32(g_team(other), TEAM_LEAGUE) != rd32(g_team(me), TEAM_LEAGUE))); if (other >= 400) other = 1;
        int from = n == 19 ? me : other, to = n == 19 ? other : me;
        memset(t + 0x10, 0, 0xb8 - 0x10); memcpy(t + 8, &from, 4); memcpy(t + 0xc, &to, 4);
        int a = man(from, n == 0), b = man(to, n != 0); memcpy(t + 0x10, &a, 4); memcpy(t + 0x38, &b, 4);
        { int y, m, d; g_date(&y, &m, &d); int16_t yy = (int16_t)y; memcpy(t + 0xc0, &yy, 2); t[0xc2] = (uint8_t)d; t[0xc3] = (uint8_t)m; }   // offers lapse 15 days after this date
        memset(t + SUBMITTED, 0, 8); t[SUBMITTED] = 1; t[PROPOSED] = 1; t[0xcf] = 1; t[DONE] = 0; live += trade_valid(t); made[n++] = t; }
    ed_log("probe", "PROBE trades: %d in the save, %d open; %d laid in the mail, %d valid", count, open, n, live);
    bool answers = store_flags(g_save_raw()).trade_auto; int mine_ok = trade_valid(made[n - 1]);   // off: the good offers wait for the user, the game closes only those that cannot be done
    check_trades(g_league(rd32(g_team(me), TEAM_LEAGUE)));
    // none valid to begin with (no trades at this time of its year): the game closes them itself
    int left = 0; for (int i = 0; i + 1 < n; i++) left += !made[i][DONE];
    ed_log("probe", "PROBE trades after a day (answers %d): %d of %d still open%s, mine %s", answers, left, n - 1, left != (!live || (g_league_editor() == LEAGUE_EDITOR_MLB && answers) ? 0 : live - mine_ok) ? " FAIL" : "", made[n - 1][DONE] ? "closed" : "open");
    return NULL;
}
// The money left for offers must follow the payroll: the game keeps the figure it worked out before until something of its own clears it.
static void funds_probe(void) {
    uint8_t *team = g_team(g_my_team()); ClubFunds was = g_club_funds(team); enum { RAISE = 500000, SALARY = 0x900, YEARS = 15 };
    for (int i = 0; i < g_player_count(); i++) {
        uint8_t *p = g_player_at(i); if (!p || !g_mine(p) || !p[0x8d0] || p[0x93d] + 1 >= YEARS || rd32(p, SALARY + 4 * p[0x93d]) <= 0 || rd32(p, SALARY + 4 * (p[0x93d] + 1)) <= 0) continue;   // under contract next season too
        int keep[YEARS]; memcpy(keep, p + SALARY, sizeof keep); for (int k = 0; k < YEARS; k++) if (keep[k]) wr32(p, SALARY + 4 * k, keep[k] + RAISE);
        ClubFunds f = g_club_funds(team); memcpy(p + SALARY, keep, sizeof keep); ClubFunds back = g_club_funds(team);
        ed_log("probe", "PROBE %sfunds after a raise of %d: valid %d reserved %lld room %lld, before %lld, put back %lld", f.valid && f.room < was.room && back.room == was.room ? "" : "FAIL ", RAISE, f.valid, f.reserved, f.room, was.room, back.room);
        return;
    }
    ed_log("probe", "PROBE funds: nobody with two paid seasons to try");
}
#include "profile.h"
#include "evaluation/nine.h"
// who can play where, and the nine the batting-order page makes of them
static void nine_probe(void) {
    static HubBat b[HUB_BATS]; int n = hub_bats(0, b, HUB_BATS, false);
    for (int i = 0; i < n; i++) { const uint8_t *p = g_player(b[i].id); char at[200] = ""; for (int s = 2; s < 10; s++) snprintf(at + strlen(at), sizeof at - strlen(at), " %d:%d/%d/%d%s", s, b[i].at[s], b[i].glove[s], p[0xc20 + s], b[i].can[s] ? "*" : ""); ed_log("probe", "PROBE bat %s pos %d lock %d woba %.3f %.3f ovr %d (at/glove/experience, * can)%s", b[i].name, b[i].pos, b[i].lock, b[i].woba[0], b[i].woba[1], b[i].ovr, at); }
    for (int side = 0; side < 2; side++) for (int preset = 0; preset < ORDER_COUNT; preset++) { Nine q = club_nine(b, n, side, preset, true); char say[600] = ""; for (int i = 0; q.ok && i < 9; i++) snprintf(say + strlen(say), sizeof say - strlen(say), " %d:[pos %d ovr %d at %d xp %d]", q.field[i], b[q.man[i]].pos, b[q.man[i]].ovr, b[q.man[i]].at[q.field[i]], g_player(b[q.man[i]].id)[0xc20 + q.field[i]]); ed_log("probe", "PROBE nine side %d preset %d runs %.2f:%s", side, preset, q.runs, say); }
}
static void experience_probe(void) {   // how full the men on big-league active lists are at the position they are listed at
    int full = 0, near = 0, less = 0, most = 0, bars[9] = { 0 }; for (int i = 0, c = g_player_count(); i < c; i++) { const uint8_t *p = g_player_at(i); if (!p) continue; for (int s = 2; s < 10; s++) if (p[0xc20 + s] > most) most = p[0xc20 + s]; int pos = p[P_POSITION]; if (pos < 2 || pos > 9 || rd32(p, P_TEAM) <= 0 || g_team_level(rd32(p, P_TEAM)) != 1) continue; int e = p[0xc20 + pos]; bars[e / 25 > 8 ? 8 : e / 25]++; full += e >= 200; near += e >= 150 && e < 200; less += e < 150; }
    ed_log("probe", "PROBE experience: highest %d; big leaguers at their own position: full %d, 150-199 %d, less %d; by 25s %d %d %d %d %d %d %d %d %d", most, full, near, less, bars[0], bars[1], bars[2], bars[3], bars[4], bars[5], bars[6], bars[7], bars[8]);
}
void game_probe(void) {
    nine_probe(); experience_probe();
    { static HubFarm f[HUB_FARM]; static HubClub c[32]; int nc = hub_farm_clubs(c, 32), n = hub_farm(f, HUB_FARM); for (int i = 0; i < n; i++) for (int k = 0; k < nc; k++) { int lg = rd32(g_team(c[k].team), TEAM_LEAGUE); ProfileBars b; const uint8_t *p = g_player(f[i].r.id); profile_bars_in(p, lg, &b); ed_log("probe", "THERE %d %s %d %d %d %d %d %d %d", f[i].r.id, c[k].lvl, c[k].rung, f[i].r.age, f[i].r.pot, g_ovr_in(p, lg), b.cur[0], b.cur[1], b.cur[2]); } }
    for (int t = 1, seen[400] = { 0 }; t < 400; t++) { uint8_t *tm = g_team(t); if (!tm || (t != g_my_team() && rd32(tm, TEAM_PARENT) != g_my_team())) continue; int id = rd32(tm, TEAM_LEAGUE); if (seen[id % 400]++) continue; const uint8_t *lg = g_league(id); if (lg) ed_log("probe", "PROBE league %d rules: phase %d active %d expanded %d (%d) spring %d forty %d service %d ages %d-%d association %d", id, lg[0x4640], rd16(lg, 0x24a), rd16(lg, 0x24e), lg[0x20f], rd16(lg, 0x252), rd16(lg, 0x24c), rd16(lg, 0x26e), lg[0x307], lg[0x306], rd32(lg, 0x14)); }
    funds_probe();
    miles_probe();
    total = g_player_count(); was = malloc((size_t)total * SEEN); if (!was) return; look(); usleep(2000000); changed("two seconds before the rules"); rules_probe(); free(was);
    static TradeAsk a[24]; total = g_player_count(); was = malloc((size_t)total * SEEN); if (!was) return; look();
    for (int i = 0; i < 3; i++) { usleep(2000000); org_of_changes(0xcc0, 0xd28); changed("two seconds of nothing"); }
    static uint8_t *mine[600]; static double v[600]; int m = 0; for (int i = 0; i < total && m < 600; i++) { uint8_t *p = g_player_at(i); if (p && g_mine(p) && rd32(p, P_TEAM) > 0) mine[m++] = p; }
    stove_prospect_values(mine, m, v); org_of_changes(0xcc0, 0xd28); changed("the prospect values the editor already used");
    for (int round = 0; round < 2; round++) {
        int n = someone(a, round * 3), done = trade_asks(a, n, 40);
        for (int i = 0; i < n; i++) { uint8_t *p = g_player(a[i].id);
            ed_log("probe", "PROBE ask #%d age %d %d/%d salary %d -> state %d n %d value %.2fM", a[i].id, rd16(p, P_AGE), g_ovr(p, 0), g_pot(p, 0), g_salary_now(p), a[i].state, a[i].n, a[i].value / 1e6); }
        ed_log("probe", "PROBE asked %d of %d", done, n); org_of_changes(0xcc0, 0xd28); changed(round ? "asking prices again" : "asking prices");
    }
    int n = someone(a, 3); trade_asks(a, n, 40); for (int i = 0; i < n; i++) if (getenv("PROBE_EXHAUST")) asks_exhaust(&a[i], 25);
    free(was);
    pthread_t t; if (!pthread_create(&t, NULL, trades_probe, NULL)) pthread_detach(t);
}
