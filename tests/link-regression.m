// The link between the editor app and the game: values arrive as they were, and a busy, closed or different game only gives empty answers.
#import <Foundation/Foundation.h>
#include <spawn.h>
#include <signal.h>
#include <sys/wait.h>
#include "remote/client.h"
static int failed; extern char **environ;
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL link %s:%d %s\n", __FILE__, __LINE__, #x); failed++; } } while (0)
static pid_t start(const char *game, const char *path) {
    pid_t p = 0; char *a[] = { (char *)game, (char *)path, NULL }; posix_spawn(&p, game, NULL, NULL, a, environ);
    for (int i = 0; i < 50 && remote_open() == LINK_NONE; i++) usleep(100000);
    return p;
}
static double timed(void (^f)(void)) { NSDate *t = [NSDate date]; f(); return -t.timeIntervalSinceNow; }
int main(int argc, char **argv) {
    const char *path = argv[3]; remote_path(path, "/dev/null"); signal(SIGCHLD, SIG_DFL);
    CHECK(remote_open() == LINK_NONE); CHECK(!g_solo_db() && !g_save_raw() && !club_viewed());
    pid_t game = start(argv[1], path); CHECK(remote_up());

    char ab[8] = "??"; club_abbr(7, ab, sizeof ab); CHECK(!strcmp(ab, "SD")); strcpy(ab, "--"); club_abbr(1, ab, sizeof ab); CHECK(!strcmp(ab, "--"));
    static ListRow r[2000]; r[1999].id = 5; int total = 0; CHECK(club_list(LIST_ORG, r, 2000, &total) == 3 && total == 41);
    CHECK(r[2].id == 102 && r[2].war == 2.5 && !strcmp(r[0].name, "김하성") && !r[1999].id); CHECK(club_list(LIST_ORG, r, 2, NULL) == 3 && r[1].id == 101);
    int y, m; g_date(&y, &m, NULL); CHECK(y == 2032 && m == 3);
    CHECK(!strcmp(g_save_raw(), "MLB 2027") && g_save_raw() == g_save_raw() && !g_context_problem()); CHECK(g_solo_db() == (uint8_t *)0x123456789abcULL);
    char *j = store_history_json("저장", 31); CHECK(j && !strcmp(j, "저장/31")); free(j); CHECK(!store_history_json(NULL, 1));
    SaveOptions o = { .trade_max_season = 9 }; o.trade.nprotect = 40; strcpy(o.trade.protect[39].name, "끝 선수"); store_set_options("저장", o);
    SaveOptions back = store_options("저장"); CHECK(!memcmp(&o, &back, sizeof o)); trade_fixed_policy(&back); CHECK(back.trade_max_season == 10 && back.trade.nprotect == 40);
    const FeatureState *f = feature_state(F_TRADE); CHECK(f->ok && !strcmp(f->name, "트레이드") && !strcmp(f->why, "이유")); CHECK([record_forecast_history() isEqual:@"기록"]);
    NSArray *legs = @[ @{ @"in": @[ @1 ], @"terms": @(UINT64_MAX) } ]; offer_watch(legs); CHECK(club_viewed() > 0);
    double each = timed(^{ for (int i = 0; i < 2000; i++) club_viewed(); }) / 2000; CHECK(each < .002); fprintf(stderr, "     one question %.0f µs\n", each * 1e6);

    static StoveReport report; __block int done = 0; stove_analyze_async(&report, 1, ^(bool ok, bool stale) { done = ok && stale ? 1 : 2; });
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, false); CHECK(done == 1 && report.nfa == 12 && report.nsets == 3);
    __block int beats = 0, photo = 0; remote_watch(^(Link k, const Pulse *p) { if (k == LINK_OK && p) { beats++; photo = p->photo[0]; } });
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, false); CHECK(beats >= 2 && photo == 42 && remote_quiet() < 1);

    // the game starts simulating: one question waits a moment, the others not at all, and what was asked meanwhile never happens later
    club_view(50); trade_resume(); usleep(50000); int was = 0; double wait = timed(^{ club_view(999); }); CHECK(wait > 2 && wait < 4); CHECK(!remote_up());
    CHECK(timed(^{ for (int i = 0; i < 100; i++) CHECK(!club_viewed()); }) < .1); (void)was;
    SaveOptions none = store_options("저장"); CHECK(!none.trade.nprotect); store_set_options("저장", none);   // read nothing, so writes nothing
    sleep(3); CHECK(remote_open() == LINK_OK); CHECK(club_viewed() / 100 == 50); CHECK(store_options("저장").trade.nprotect == 40);
    club_view(1); CHECK(remote_up() && club_viewed() / 100 == 1);   // once it has begun, an answer may take as long as it needs

    club_view(2); CHECK(!remote_up() && !g_solo_db()); int st; waitpid(game, &st, 0); CHECK(remote_open() == LINK_NONE);   // the game fails in the middle of an answer
    game = start(argv[1], path); CHECK(club_viewed() == 0 && remote_up()); kill(game, SIGKILL); waitpid(game, &st, 0); CHECK(!club_viewed() && !remote_up());
    game = start(argv[2], path); CHECK(remote_open() == LINK_OLD && !remote_up()); kill(game, SIGKILL); waitpid(game, &st, 0);
    if (!failed) puts("PASS link to the game: values, busy game, failing game, other version"); return failed != 0;
}
