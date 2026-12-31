// Added to the end of season.c for the probe: a clone that is in its offseason is played on to the new year with everything left to the game's staff.
#include <unistd.h>
// Played from hook_monitor, as the season is (ui-probe.sh puts the call there): the game's progress window locks up when a day is played from a timer.
static bool winter_day(void) {   // false when there is no more winter
    uint8_t *db = g_solo_db(), *team = db ? g_team(g_my_team()) : NULL, *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL, *boss = db ? rdptr(db, DB_MANAGER) : NULL; if (!lg || !boss || !ready || lg[LG_PHASE] <= SEASON_PLAYOFFS) return false;
    static int stuck; int before = today(); uint8_t was[NCONTROLS + 1]; memcpy(was, boss + CONTROLS - 1, sizeof was); memset(boss + CONTROLS - 1, 1, sizeof was); *notice = 0; busy = true;
    minor_fn(team, 0); active_fn(team, 1); advance_fn(rdptr(db, DB_WORLD), 1); busy = false; if (rdptr(db, DB_MANAGER) == boss) memcpy(boss + CONTROLS - 1, was, sizeof was);
    char text[600]; const char *ko; read_notice(text, sizeof text, &ko); if (today() == before) { if (stuck++ < 10) ed_log("probe", "PROBE winter waits on %d: %.300s", before, text); if (stuck > 40) { ed_log("probe", "PROBE FAIL winter does not pass"); return false; } } else stuck = 0;
    *notice = 0; if (today() / 100 != before / 100) ed_log("probe", "PROBE winter %d", today()); return true;
}
static int asked, over;   // winter: wanted by season-watch.c, and done
bool season_winter(void) { asked = 1; return !over; }
// The KBO game hardly ever offers a trade: an entry of its trade list is made an offer to me and laid in the mail after a week, and the next day has to refuse it.
static void offer_tick(void) {
    enum { SENT = 0xc8, PROPOSED = 0xd0, CLOSED = 0xd8 }; static uint8_t *laid; static int day; static bool told; uint8_t *db = g_solo_db(), **list = db ? rdptr(db, 0x158) : NULL;
    if (told || !list || run.state != RUN_PLAYING || g_league_editor() == LEAGUE_EDITOR_MLB) return;
    if (laid) { if (run.days > day) { ed_log("probe", "PROBE %s the offer laid in the mail: closed %d, declined %d", laid[CLOSED] && run.declined ? "ok" : "FAIL", laid[CLOSED], run.declined); told = true; } return; }
    if (run.days < 7) return;
    int me = g_my_team(), other = 0; for (int i = 1; i < 5000 && !other; i++) { uint8_t *t = i != me ? g_team(i) : NULL; if (t && rd32(t, TEAM_LEAGUE) == rd32(g_team(me), TEAM_LEAGUE)) other = i; }
    for (int i = rd32(db, 0x164) - 1; i >= 0 && !laid; i--) if (list[i]) laid = list[i];
    if (!laid || !other) { static int said; if (run.days / 50 > said) { said = run.days / 50; ed_log("probe", "PROBE no trade to lay yet: %d in the save, club %d", rd32(db, 0x164), other); } laid = NULL; return; }
    memset(laid + 0x10, 0, 0xb8 - 0x10); memcpy(laid + 8, &other, 4); memcpy(laid + 0xc, &me, 4); int a = rd32(g_team(other), 0x2aa0), b = rd32(g_team(me), 0x2aa0); memcpy(laid + 0x10, &a, 4); memcpy(laid + 0x38, &b, 4);
    int y, m, d; g_date(&y, &m, &d); int16_t yy = (int16_t)y; memcpy(laid + 0xc0, &yy, 2); laid[0xc2] = (uint8_t)d; laid[0xc3] = (uint8_t)m; memset(laid + SENT, 0, 8); laid[SENT] = laid[PROPOSED] = laid[0xcf] = 1; laid[CLOSED] = 0; day = run.days;
    ed_log("probe", "PROBE an offer from club %d is laid in the mail", other);
}
// The app's probe asks by a file; the game saves the clone here, where its progress window works, as its own menu does.
void (*save_fn)(void *, uint8_t, uint8_t);
static void keep_tick(void) {
    const char *k = getenv("OOTP_PROBE_KEEP"); static bool did; char at[1200]; if (did || !k || !*k || run.state == RUN_PLAYING || !save_fn) return;
    snprintf(at, sizeof at, "%s.ask", k); if (access(at, F_OK)) return;
    did = true; busy = true; save_fn(g_solo_db(), 0, 1); busy = false; snprintf(at, sizeof at, "%s.saved", k); FILE *f = fopen(at, "w"); if (f) fclose(f); ed_log("probe", "PROBE the clone is saved at %d", today());
}
void winter_tick(void) { keep_tick(); offer_tick(); if (asked && !over && !winter_day()) over = 1; }
