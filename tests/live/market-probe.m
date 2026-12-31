// Offers every free agent the plan recommends his contract, one at a time, and analyses again after each: the rest of the plan
// should hold, not fill the same hole again. The offers are made up in the engine (fake-offers.c); nothing is sent to the game.
#import "Shell.h"
#include "remote/client.h"
static bool analysed(Editor *e) {
    for (int tries = 0; tries < 5; tries++) {   // a save that just came up still changes
        [e analyzeStove:nil]; for (int i = 0; e.stoveBusy && i < 600; i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, .1, false);
        if (e.stoveReady) return true;
        fprintf(stderr, "PROBE not analysed: %s\n", e.stoveNote.stringValue.UTF8String); CFRunLoopRunInMode(kCFRunLoopDefaultMode, 3, false);
    }
    return false;
}
void ui_probe(void) {
    int up = 0; for (int i = 0; i < 400 && up < 6; i++) { sleep(1); if (remote_up() || remote_open() == LINK_OK) up = g_solo_db() ? up + 1 : 0; }
    if (up < 6) { fprintf(stderr, "PROBE no save came up\n"); _exit(3); }
    NSString *file = @(getenv("OOTP_PROBE_OFFERS")); NSMutableString *made = [NSMutableString string]; NSMutableSet *first = [NSMutableSet set]; int extra = 0;
    Editor *e = [[Editor alloc] initWithLeague:g_league_editor() db:g_solo_db() team:g_my_team() save:S(g_save_raw())]; [e refreshShell]; [e openPage:@"스토브리그"];
    for (int round = 0; round < 14 && analysed(e); round++) {
        StoveReport *r = [e stove]; int take = -1;
        fprintf(stderr, "PROBE round %d: wins %.1f, plan %.1f, left %.1fM, room %.1fM, slots %d, pending %d (%s)\n", round, r->fin.internal[0], r->fin.projected[0], r->fin.remaining[0] / 1e6, r->fin.room / 1e6, r->fin.slots_left, r->fin.pending_count, r->fin.bids);
        for (int i = 0; i < r->nfa; i++) if (r->fa[i].chosen) {
            NSNumber *id = @(r->fa[i].id); bool fresh = round && ![first containsObject:id]; if (!round) [first addObject:id]; else if (fresh) { extra++; [first addObject:id]; }
            fprintf(stderr, "PROBE   %s%s %s %d/%d %+.1f wins, %.60s\n", fresh ? "NEW " : "", r->fa[i].name, r->fa[i].slot, r->fa[i].ovr, r->fa[i].pot, r->fa[i].dwins, r->fa[i].contract); if (take < 0) take = i; }
        for (int i = 0; i < r->nneed; i++) fprintf(stderr, "%s%s %.0f/%.0f", i ? ", " : "PROBE   needs ", r->need[i].slot, r->need[i].mine, r->need[i].league); fprintf(stderr, "\n");
        if (take < 0) break;
        int years = 1; sscanf(r->fa[take].contract, "%d", &years); [made appendFormat:@"%d %d %d\n", r->fa[take].id, years, r->fa[take].first]; [made writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
    fprintf(stderr, "PROBE done: %d recommended at first, %d more after the offers\n", (int)first.count - extra, extra); _exit(0);
}
