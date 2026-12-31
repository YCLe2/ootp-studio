// The editor's daily work: after WORLD::advance_world moved the date, and in WORLD::can_advance_world, before the game
// checks rosters for the next day. Each automation keeps its own account of what it has done for the date.
#include "features.h"
#include "core.h"
#include "game.h"
#include "core/spare.h"
#include <string.h>
static int depth;   // inside advance_world, which asks can_advance_world itself
static uint8_t (*orig_advance)(void *world, uint8_t flag);
static uint8_t (*orig_can_advance)(void *world, uint8_t flag, int *code, void *message);
static void day(void) {
    if (depth) return;
    // during a sim this is the game's simulation thread: the game's own thread for its data, so the
    // role tab's analysis may run here too (g_owner_thread)
    g_sim_hook_enter(); focus_day(); il_maybe(); g_sim_hook_leave();
}
// The day's games are played by several threads at once. The one that ends a game adds its result to both clubs' lists (GAME::assign_team_end_stats, no lock) while another, on its way to the crowd of its own
// game, breaks a tie by those lists: caught in between it read an empty place and the game was gone. Before the day the lists get room and, in the free places, a result against nobody in no league.
enum { T_RESULTS = 0x3ac0, R_LEAGUE = 0x10, A_DAY = 8 };
static bool results_known;
static void results_room(void) {
    static uint8_t nobody[0x20]; const int none = -1; memcpy(nobody + R_LEAGUE, &none, sizeof none); uint8_t *db = g_solo_db(); if (!db || !results_known) return;
    for (int t = 1, n = rd32(db, DB_TEAM_COUNT); t <= n; t++) { uint8_t *tm = g_team(t); if (tm && rd32(tm, T_RESULTS + 0xc) > 0) spare_fill(tm + T_RESULTS, A_DAY, nobody); }
}
static uint8_t hook_advance(void *world, uint8_t flag) { if (!depth) results_room(); depth++; uint8_t r = orig_advance(world, flag); depth--; day(); return r; }
static uint8_t hook_can_advance(void *world, uint8_t flag, int *code, void *message) { day(); return orig_can_advance(world, flag, code, message); }
bool day_install(void) {
    static int state;   // 0 not tried, 1 in place, -1 failed
    if (state) return state > 0;
    uintptr_t adv = sym("__ZN5WORLD13advance_worldEh"), can = sym("__ZN5WORLD17can_advance_worldEhPiP11PISD_STRING");
    state = adv && can && hook_function(adv, hook_advance, (void **)&orig_advance) && hook_function(can, hook_can_advance, (void **)&orig_can_advance) ? 1 : -1;
    results_known = find_in_function("__ZN4GAME21assign_team_end_statsEv", "49 8d bd c0 3a 00 00", NULL) > 0; if (!results_known) ed_log("day", "경기 결과 목록을 찾지 못했어요");
    return state > 0;
}
