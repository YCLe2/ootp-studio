// Test builds only: opens OOTP_PROBE_SAVE as soon as the game can.
#import <Foundation/Foundation.h>
#include "core.h"
#include "game.h"
void load_save(void) {
    extern void (*save_fn)(void *, uint8_t, uint8_t); save_fn = (void *)sym("__ZN8DATABASE13save_databaseEhh");
    static void (*load_fn)(char *); static int tick; load_fn = (void *)sym("__ZN13APP_FRAMEWORK21set_request_load_gameEPc"); extern void (*check_trades)(void *); extern uint8_t (*may)(void *, uint8_t, int *, void *); may = (void *)sym("__ZN5WORLD17can_advance_worldEhPiP11PISD_STRING"); extern void **text_engine; text_engine = (void **)sym("_text_engine"); extern uint8_t (*trade_valid)(const void *); trade_valid = (void *)sym("__ZNK5TRADE14is_still_validEv"); check_trades = (void *)sym("__ZN6LEAGUE12check_tradesEv");
    dispatch_async(dispatch_get_main_queue(), ^{ [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) {
        if (g_solo_db() && g_player_count() > 0) { [t invalidate]; extern void game_probe(void); game_probe(); return; }
        if (++tick % 12 == 8) { char b[300]; strlcpy(b, getenv("OOTP_PROBE_SAVE"), sizeof b); load_fn(b); }
    }]; });
}
