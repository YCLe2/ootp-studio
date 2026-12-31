// The season page's button, pressed on a cloned save: stopped once on the way, started again, and followed to its end. No pictures.
// PROBE_YEARS: seasons to see closed (1), the winter after the last one played too
// PROBE_GAME_SOURCE=tests/live/season-watch.c PROBE_SECONDS=2400 tests/live/ui-probe.sh "<save>" <folder> tests/live/season-probe.m
#import "Board.h"
#import "Shell.h"
#import "Sheet.h"
#include "planning/season.h"
#include "remote/client.h"
#include "season.h"
static void draw(NSWindow *w) { NSView *v = w.contentView; [v layoutSubtreeIfNeeded]; NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds]; [v cacheDisplayInRect:v.bounds toBitmapImageRep:r]; }
static void nap(double s) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, s, false); }
static void say(const char *what, const SeasonRun *r) { fprintf(stderr, "PROBE %s state %d phase %d day %d-%d-%d (%d days, %d-%d, place %d, champion %d) handed %d lineups %d moves %d declined %d hurt %d back %d called %d trades %d events %d, %.1fs in the days | %s\n", what, r->state, r->phase, r->day[0], r->day[1], r->day[2], r->days, r->w, r->l, r->place, r->champion, r->handed, r->lineups, r->moves, r->declined, r->hurt, r->back, r->called, r->trades, r->nevents, r->seconds, r->why); }
void ui_probe(void) {
    int up = 0; for (int i = 0; i < 400 && up < 6; i++) { sleep(1); if (remote_up() || remote_open() == LINK_OK) up = g_solo_db() ? up + 1 : 0; }
    if (up < 6) { fprintf(stderr, "PROBE no save came up\n"); _exit(3); }
    league_rules(&shell_rules, &shell_rules_before); money_small = shell_rules.small_money;
    Editor *e = [[Editor alloc] initWithLeague:g_league_editor() db:g_solo_db() team:g_my_team() save:S(g_save_raw())]; [e refreshShell]; [e openPage:@"시즌 진행"]; [e refreshPage:@"시즌 진행"]; draw(e.window);
    SaveOptions before = store_options(g_save_raw()); static SeasonRun r; NSDate *t = [NSDate date]; id page = e.sheets[@"시즌 진행"]; char why[300] = "";
    [page performSelector:@selector(go)]; season_status(&r); for (int i = 0; r.state != RUN_PLAYING && i < 900; i++) { nap(1); if (!remote_up() && remote_open() != LINK_OK) continue; if (season_start(why, sizeof why)) t = [NSDate date]; season_status(&r); }   // a clone in its offseason: season-watch.c plays on to the new year first
    if (r.state != RUN_PLAYING) { season_start(why, sizeof why); fprintf(stderr, "PROBE FAIL did not start: %s\n", why); _exit(4); }
    fprintf(stderr, "PROBE %s a second start is refused: %s\n", season_start(why, sizeof why) ? "FAIL" : "ok", why); double slow = 0; bool stopped = false; int lost = 0, years = 0, want = getenv("PROBE_YEARS") ? atoi(getenv("PROBE_YEARS")) : 1;
    for (int i = 0; lost < 60; i++) {
        nap(1); NSDate *a = [NSDate date]; [(RunSheet *)page poll]; season_status(&r); double took = -a.timeIntervalSinceNow; slow = fmax(slow, took); if (!remote_up() || !r.state) { lost++; if (remote_open() != LINK_OK) continue; continue; } lost = 0;
        if (i % 10 == 0) { draw(e.window); say("at", &r); }
        if (!stopped && r.days > 12) { stopped = true; season_stop(); for (int k = 0; k < 20 && r.state == RUN_PLAYING; k++) { nap(.5); season_status(&r); } say(r.state == RUN_STOPPED ? "ok stopped" : "FAIL not stopped", &r); int d = r.day[2]; nap(3); season_status(&r); fprintf(stderr, "PROBE %s the calendar stands still\n", r.day[2] == d ? "ok" : "FAIL"); draw(e.window); [page performSelector:@selector(go)]; season_status(&r); if (r.state != RUN_PLAYING) { say("FAIL not started again", &r); break; } }
        if (r.nyears > years) years = r.nyears, say("ok a season closed", &r);
        if (r.nyears >= want && r.phase == SEASON_REGULAR && r.w + r.l > 5 && r.state == RUN_PLAYING) season_stop();   // the winters after it and opening day are behind it
        if (r.state != RUN_PLAYING) break;
    }
    [(RunSheet *)page load]; draw(e.window); say(r.nyears >= want ? "ok finished" : "FAIL ended early", &r); for (int i = 0; i < r.nyears; i++) fprintf(stderr, "PROBE season %d: %d-%d place %d champion %d\n", r.years[i].year, r.years[i].w, r.years[i].l, r.years[i].place, r.years[i].champion); fprintf(stderr, "PROBE contracts: offered %d kept %d joined %d lost %d, %lld in all\n", r.offered, r.kept, r.joined, r.lost, r.spent); fprintf(stderr, "PROBE season took %.0fs, the slowest answer %.1fs\n", -t.timeIntervalSinceNow, slow);
    SaveOptions after = store_options(g_save_raw()); fprintf(stderr, "PROBE %s the saved switches: trade %d/%d draft %d/%d il %d/%d focus %d/%d\n", before.trade_auto == after.trade_auto && before.draft_auto == after.draft_auto && before.il_auto == after.il_auto && before.focus_auto == after.focus_auto ? "ok" : "FAIL", before.trade_auto, after.trade_auto, before.draft_auto, after.draft_auto, before.il_auto, after.il_auto, before.focus_auto, after.focus_auto);
    static SeasonEvent ev[SEASON_EVENTS]; int n = season_events(ev, SEASON_EVENTS); for (int i = 0; i < n; i++) fprintf(stderr, "PROBE event %d-%02d-%02d %d %s\n", ev[i].year, ev[i].month, ev[i].day, ev[i].kind, ev[i].text);
    const char *keep = getenv("OOTP_PROBE_KEEP");
    if (keep && *keep && r.nyears >= want && r.state == RUN_STOPPED) {
        FILE *f = fopen([S(keep) stringByAppendingString:@".ask"].UTF8String, "w"); if (f) fclose(f);
        NSString *done = [S(keep) stringByAppendingString:@".saved"]; int i = 0; while (i++ < 180 && access(done.UTF8String, F_OK)) sleep(1);
        fprintf(stderr, "PROBE %s the clone saved after %ds\n", access(done.UTF8String, F_OK) ? "FAIL" : "ok", i);
    }
    fprintf(stderr, "PROBE done\n"); _exit(0);
}
