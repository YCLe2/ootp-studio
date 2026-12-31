// Test builds only, inside the game while season-probe.m plays: my club against the league's limits each second, and the staff's bytes left as they were.
#include "core.h"
#include "game.h"
#include "core/membership.h"
#include "fa.h"
#include "remote/server.h"
#include <unistd.h>
#include <pthread.h>
#include <dispatch/dispatch.h>
#include <string.h>
#include <stdio.h>
enum { T_ACTIVE = 0x2aa0, LIST_MAX = 200 };
static uint8_t staff[0x15]; static int seconds, over, most[4], changed;
static void look(void *none);
static void *between(void *none) { while (!remote_pause()) usleep(1000); dispatch_sync_f(dispatch_get_main_queue(), NULL, look); remote_resume(); return NULL; }
static void again(void *none) { pthread_t t; if (!pthread_create(&t, NULL, between, NULL)) pthread_detach(t); }
static void look(void *none) {
    uint8_t *db = g_solo_db(), *t = db ? g_team(g_my_team()) : NULL, *lg = t ? g_league(rd32(t, TEAM_LEAGUE)) : NULL, *boss = db ? rdptr(db, DB_MANAGER) : NULL;
    if (lg && boss) {
        int ids[LIST_MAX], n = list_members(t + T_ACTIVE, ids), all = 0, pit = 0, hit = 0; for (int i = 0; i < n; i++) { uint8_t *p = g_player(ids[i]); if (p && foreigner_here(p)) { all++; if (p[P_POSITION] == 1) pit++; else hit++; } }
        int lim[3] = { (int16_t)rd16(lg, 0x274), (int16_t)rd16(lg, 0x260), (int16_t)rd16(lg, 0x262) }; bool bad = (lim[0] > 0 && all > lim[0]) || (lim[0] > 0 && lim[1] > 0 && pit > lim[1]) || (lim[0] > 0 && lim[2] > 0 && hit > lim[2]);
        if (!seconds) { ed_log("probe", "PROBE batted balls kept %d, pitches %d; kept for this season from here on", lg[0x4684], lg[0x4685]); if (!lg[0x4684]) lg[0x4684] = 1; if (!lg[0x4685]) lg[0x4685] = 1; }   // the league's own options, on a clone
        if (!seconds++) memcpy(staff, boss + 0x23d, sizeof staff);
        if (memcmp(staff, boss + 0x23d, sizeof staff) && !changed++) ed_log("probe", "PROBE FAIL the staff's work was changed");
        if (seconds == 1) { char b[200] = ""; for (unsigned i = 0; i < sizeof staff; i++) snprintf(b + strlen(b), sizeof b - strlen(b), "%x:%d ", 0x23d + i, staff[i]); ed_log("probe", "PROBE staff %s", b); }
        if (bad && over < 5) for (int i = 0; i < n; i++) { uint8_t *p = g_player(ids[i]); char nm[96]; if (p && foreigner_here(p)) { g_player_name(p, nm, sizeof nm); ed_log("probe", "PROBE foreigner %s", nm); } }
        if (bad && over++ < 5) ed_log("probe", "PROBE FAIL foreigners %d (%d pitchers, %d hitters) of %d/%d/%d", all, pit, hit, lim[0], lim[1], lim[2]);
        if (n > most[0]) most[0] = n; if (all > most[1]) most[1] = all;
        if (seconds % 20 == 0) ed_log("probe", "PROBE watch %d: active %d (most %d), foreigners %d (most %d; limits %d/%d/%d), over %d, staff changed %d", seconds, n, most[0], all, most[1], lim[0], lim[1], lim[2], over, changed);
    }
    dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), NULL, again);
}
void *check_trades, *may, *text_engine, *trade_valid;   // load-save.m fills these for game-probe.c
void game_probe(void) { look(NULL); }
