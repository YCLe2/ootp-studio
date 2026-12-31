// The game's side of bridge.h. Everything here runs on the game's main thread.
#import <Foundation/Foundation.h>
#include "bridge.h"
#include "server.h"

static int drawn[PULSE_PHOTOS], ndrawn;
static void photo_drawn(int player) { if (ndrawn == PULSE_PHOTOS) { memmove(drawn, drawn + 1, sizeof drawn - sizeof *drawn); ndrawn--; } drawn[ndrawn++] = player; }
void bridge_init(void) { photo_ready = photo_drawn; }
Pulse bridge_pulse(void) {
    Pulse p = { .db = (uintptr_t)g_solo_db(), .photos = ndrawn }; memcpy(p.photo, drawn, sizeof drawn); ndrawn = 0;
    if (p.db) { p.team = g_my_team(); p.league = g_league_editor(); }
    return p;
}
FeatureWire bridge_feature(int feature) {
    FeatureWire w = { .why = "알 수 없는 기능" }; if (feature < 0 || feature >= F_COUNT) return w;
    const FeatureState *s = feature_state(feature); w.ok = s->ok; w.skipped = s->skipped;
    strlcpy(w.name, s->name, sizeof w.name); strlcpy(w.why, s->why, sizeof w.why); return w;
}
char *bridge_forecast_history(void) { return strdup(record_forecast_history().UTF8String ?: ""); }
void bridge_offer_watch(const char *plist, int len) {
    NSArray *legs = [NSPropertyListSerialization propertyListWithData:[NSData dataWithBytes:plist length:(NSUInteger)MAX(0, len)] options:0 format:NULL error:NULL];
    if ([legs isKindOfClass:NSArray.class]) offer_watch(legs);
}

static struct { int id, state; bool stale; StoveReport *report; } job;
int bridge_stove_start(uint64_t revision) {
    StoveReport *r = calloc(1, sizeof *r); if (!r) return 0;
    if (job.state != JOB_RUNNING) free(job.report);   // a running one belongs to its own callback
    int id = ++job.id; job.state = JOB_RUNNING; job.stale = false; job.report = r;
    stove_analyze_async(r, revision, ^(bool ok, bool stale) {
        if (id != job.id) { free(r); return; }
        job.state = ok ? JOB_DONE : JOB_FAILED; job.stale = stale;
    });
    return id;
}
int bridge_stove_result(int id, StoveReport *out, bool *stale) {
    if (id != job.id || !job.report) return JOB_GONE;
    if (job.state == JOB_RUNNING) return JOB_RUNNING;
    *out = *job.report; *stale = job.stale; free(job.report); job.report = NULL; return job.state;
}
