// A made-up game for tests/link-regression.m: known answers behind the real server.
#import <Foundation/Foundation.h>
#include <stdarg.h>
#include "remote/bridge.h"
#include "remote/server.h"
static int season, changes; static SaveOptions options;
void ed_log(const char *tag, const char *fmt, ...) {}
void bridge_init(void) {}
void club_abbr(int team, char *out, int cap) { if (team == 7) strlcpy(out, "SD", (size_t)cap); }   // any other: left as it was
int club_list(ListKind kind, ListRow *out, int cap, int *total) {
    for (int i = 0; i < 3 && i < cap; i++) { out[i].id = 100 + i; out[i].war = i + .5; strlcpy(out[i].name, "김하성", sizeof out[i].name); }
    if (total) *total = 41; return 3;
}
void club_view(int s) { season = s; changes++; if (s == 1) sleep(5); if (s == 2) _exit(9); }   // 1: the game is simulating; 2: it dies
int club_viewed(void) { return season * 100 + changes; }
const char *g_context_problem(void) { return NULL; }
void g_date(int *y, int *m, int *d) { *y = 2032; *m = 3; if (d) *d = 25; }
const char *g_save_raw(void) { return "MLB 2027"; }
uint8_t *g_solo_db(void) { return (uint8_t *)0x123456789abcULL; }
void trade_resume(void) { dispatch_async(dispatch_get_main_queue(), ^{ sleep(5); }); }   // busy from the next turn on
char *store_history_json(const char *save, int id) { if (!save) return NULL; char *s; asprintf(&s, "%s/%d", save, id); return s; }
SaveOptions store_options(const char *save) { return options; }
void store_set_options(const char *save, SaveOptions o) { options = o; }
void trade_fixed_policy(SaveOptions *o) { o->trade_max_season++; }
Pulse bridge_pulse(void) { return (Pulse){ .db = 5, .team = 7, .photos = 1, .photo = { 42 } }; }
FeatureWire bridge_feature(int f) { FeatureWire w = { .ok = f == F_TRADE }; strcpy(w.name, "트레이드"); strcpy(w.why, "이유"); return w; }
char *bridge_forecast_history(void) { return strdup("기록"); }
void bridge_offer_watch(const char *plist, int len) { season = len; }
int bridge_stove_start(uint64_t r) { return 3; }
int bridge_stove_result(int job, StoveReport *out, bool *stale) { out->nfa = 12; out->nsets = job; *stale = true; return JOB_DONE; }
int main(int argc, char **argv) { if (!remote_serve(argv[1])) return 1; puts("up"); fflush(stdout); dispatch_main(); }
