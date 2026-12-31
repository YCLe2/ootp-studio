// The rules a save had season by season: read again by itself when the league turns the year, kept apart for each save, still there after a restart.
#import <Foundation/Foundation.h>
#include "../src/rules.m"
#include <assert.h>
static uint8_t team[0x3000], league[0x5000]; static char where[1024]; static const char *save = "one.lg"; static bool open_save = true; static char last_log[4000];
uint8_t *g_solo_db(void) { return open_save ? team : NULL; }
int g_my_team(void) { return 1; }
uint8_t *g_team(int id) { return id == 1 ? team : NULL; }
uint8_t *g_league(int id) { return id == 100 ? league : NULL; }
const char *g_save_raw(void) { return save; }
const char *store_directory(void) { return where; }
void ed_log(const char *tag, const char *f, ...) { va_list a; va_start(a, f); vsnprintf(last_log, sizeof last_log, f, a); va_end(a); }
static void put(int at, int v, int n) { memcpy(league + at, &v, (size_t)n); }
int main(void) {
    @autoreleasepool {
        strlcpy(where, [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString].fileSystemRepresentation, sizeof where);
        int lg = 100; memcpy(team + TEAM_LEAGUE, &lg, 4); put(0x4644, 1975, 2); put(0x3dc, 162, 2); put(0x310, 1, 1); put(0x278, 16000, 4); put(0x29c, 240000, 4); put(0x2e4, 1, 1);
        LeagueRules now, was; int ch[RULES];
        assert(league_rules(&now, &was) && now.season == 1975 && !was.season && money_small);   // the first season seen has nothing before it
        put(0x278, 17000, 4); assert(league_rules(&now, &was) && now.value[RULE_LEAST_PAY] == 17000 && !was.season);   // changed by hand within the season
        put(0x4644, 1976, 2); put(0x310, 0, 1); put(0x25a, 6, 2); rules_tick();                                      // a new year, noticed as the days pass
        assert(strstr(last_log, "1976") && strstr(last_log, "FA 자격 없음 → 6년"));
        assert(league_rules(&now, &was) && was.season == 1975 && was.value[RULE_RESERVE] == 1 && was.value[RULE_LEAST_PAY] == 17000 && rules_changed(&was, &now, ch) == 2 && ch[0] == RULE_RESERVE && ch[1] == RULE_FA_YEARS);
        save = "two.lg"; assert(league_rules(&now, &was) && !was.season);                                            // another save has its own years
        save = "one.lg"; assert(league_rules(&now, &was) && was.season == 1975);                                      // back again: read from the file, as after a restart
        put(0x4644, 1975, 2); assert(league_rules(&now, &was) && now.season == 1975 && !was.season);                  // an older copy of the save was loaded
        open_save = false; assert(!league_rules(&now, &was) && !now.season);
        [NSFileManager.defaultManager removeItemAtPath:@(where) error:nil]; puts("rulebook ok");
    }
    return 0;
}
