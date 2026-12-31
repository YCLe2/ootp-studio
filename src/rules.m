// What the game does not keep: how the rules stood in earlier seasons. One file a save, <data>/rules/<hash>.json: { "1946": { "games": 154, ... } }.
#import <Foundation/Foundation.h>
#include "rules.h"
#include "core.h"
#include "finance/dollars.h"
#include "game.h"
#include "store.h"

static NSMutableDictionary *book; static NSString *book_path; static LeagueRules kept;
static NSString *path_of(const char *save) {
    uint64_t h = 1469598103934665603ULL; for (const unsigned char *q = (const unsigned char *)save; *q; q++) { h ^= *q; h *= 1099511628211ULL; }
    return [NSString stringWithFormat:@"%@/rules/%016llx.json", @(store_directory()), (unsigned long long)h];
}
static void open_book(NSString *path) {
    if ([book_path isEqual:path]) return;
    book_path = path; kept = (LeagueRules){ 0 }; NSData *d = [NSData dataWithContentsOfFile:path];
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:nil] : nil; book = [j isKindOfClass:NSMutableDictionary.class] ? j : [NSMutableDictionary dictionary];
}
static void earlier(const LeagueRules *now, LeagueRules *o) {   // the last season kept before this one; a rule the file does not know yet counts as unchanged
    int best = 0; for (NSString *k in book) if (k.intValue < now->season && k.intValue > best) best = k.intValue;
    *o = (LeagueRules){ 0 }; NSDictionary *d = best ? book[@(best).stringValue] : nil; if (![d isKindOfClass:NSDictionary.class]) return;
    *o = *now; o->season = best; for (int i = 0; i < RULES; i++) { id v = d[@(rule_key(i))]; if ([v isKindOfClass:NSNumber.class]) o->value[i] = [v intValue]; }
}
static void keep(const LeagueRules *r) {
    if (kept.season == r->season && !memcmp(kept.value, r->value, sizeof r->value)) return;
    NSString *year = @(r->season).stringValue; bool first = !book[year]; NSMutableDictionary *d = [NSMutableDictionary dictionary]; for (int i = 0; i < RULES; i++) d[@(rule_key(i))] = @(r->value[i]);
    kept = *r; if ([book[year] isEqual:d]) return;
    book[year] = d; [NSFileManager.defaultManager createDirectoryAtPath:book_path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *j = [NSJSONSerialization dataWithJSONObject:book options:NSJSONWritingSortedKeys error:nil]; if (![j writeToFile:book_path atomically:YES]) ed_log("rules", "리그 규칙 기록을 저장하지 못했어요");
    LeagueRules was; earlier(r, &was); int ch[RULES], n = was.season ? rules_changed(&was, r, ch) : 0; NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < n; i++) { char a[96], b[96]; rule_say(ch[i], was.value[ch[i]], a, sizeof a); rule_say(ch[i], r->value[ch[i]], b, sizeof b); [s appendFormat:@" · %@ %@ → %@", @(rule_name(ch[i])), @(a), @(b)]; }
    ed_log("rules", "%d 시즌 리그 규칙을 %s: %s%s", r->season, first ? "읽었어요" : "다시 읽었어요", was.season ? n ? [NSString stringWithFormat:@"%d 시즌에서 %d개 바뀜", was.season, n].UTF8String : "지난 시즌과 같음" : "첫 기록", s.UTF8String);
}
bool league_rules(LeagueRules *now, LeagueRules *before) {
    *now = *before = (LeagueRules){ 0 }; const char *save = g_save_raw(); uint8_t *t = g_solo_db() ? g_team(g_my_team()) : NULL, *lg = t ? g_league(rd32(t, TEAM_LEAGUE)) : NULL;
    if (!lg || !save || !*save || !store_directory()) return false;
    rules_read(lg, now); if (now->season <= 0) return false;
    money_small = now->small_money;
    @autoreleasepool { @synchronized(NSMutableDictionary.class) { open_book(path_of(save)); keep(now); earlier(now, before); } }   // days pass on another thread than the window asks from
    return true;
}
void rules_tick(void) { LeagueRules a, b; league_rules(&a, &b); }
