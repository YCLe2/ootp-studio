#include "evaluation/outcomes.h"
#import "evaluation/acquisitions.h"
#include "evaluation/forecast.h"
#import "evaluation/offer_history.h"
#include "core/calendar.h"
// My organization's daily arrival/departure record: how each player came (the acquisition route) and
// who left, kept per save once a game day. The franchise page (record_homegrown) reads it to leave out
// players who were ever gone.
//
// What the game keeps:
//   PLAYER::get_batting_war(year, league, level, team, 0) / get_pitching_war(.., 0, 0): the game's own
//     WAR from its stat lines (as PLAYER::get_war_during_time_on_team adds them); level 1 = majors,
//     league 0 with a team = that team's league, 0 everywhere = any.
// What the game does not keep, and the editor notes once a day (record_tick, from LEAGUE::check_trades):
//   how a player came: PLAYER +0x1088 the type of his last transaction (LEAGUE::add_transaction writes
//   it; get_player_transaction_type_string: 0 FA, 1 trade, 2 waivers, 3 draft, 4 Rule 5, 5 expansion,
//   6 retired, 7 released, 8 left as FA, 9 extension, 10 international FA, 11 purchased, 12 minor FA,
//   13 scout discovery) read when he is first seen in my organization; +0xdac the club that drafted
//   him (sort_player_by_draft_team), which settles a draftee whose last move was an extension.
//   Departures: who left, when, how (the same transaction type), to which club.
// File per save and club: <store>/records/<hash>-<team>.json { "start": date, "in": {id: {r, since, name}},
//   "out": {id: {r, out, date, to, name}}, "g2": {year: dollars} }.
#import <Foundation/Foundation.h>
#include "record.h"
#include "core.h"
#include "game.h"
#include "store.h"
#include "statline.h"
#include <math.h>

enum { P_LAST_TX = 0x1088, P_DRAFT_TEAM = 0xdac, T_AFFIL = 0x134, T_AFFIL_N = 40,
       TH_YEAR = 0x8, TH_W = 0x46a, TH_L = 0x46c, TH_RS = 0x6c, TH_RA = 0x1c4, TH_POST = 0x5d2, TH_CHAMP = 0x5d3,
       TS_W = 0x882, TS_L = 0x884, TS_RS = 0x64, TS_RA = 0x1bc, LG_SEASON = 0x4644,
       P_HAS_CONTRACT = 0x8d0, P_MINOR_DEAL = 0x8d2, P_OPT_TYPE = 0x8d6, P_BUYOUT = 0x8e0, P_CONTRACT_YEARS = 0x93c,
       ROUTE_UNKNOWN = -1 };

static double (*bat_war_fn)(const void *p, int year, int league, int level, int team, int x);
static double (*pit_war_fn)(const void *p, int year, int league, int level, int team, int x, uint8_t h);
static bool ready;
static const uint8_t *(*team_stats)(const void *,int);

bool record_init(void) {
    team_stats=(void *)sym("__ZNK4TEAM9get_statsEi");
    bat_war_fn = (void *)sym("__ZNK6PLAYER15get_batting_warEiiiii");
    pit_war_fn = (void *)sym("__ZNK6PLAYER16get_pitching_warEiiiiih");
    ready = bat_war_fn && pit_war_fn;
    if (!ready) ed_log("record", "영입 기록: 게임 WAR 함수를 찾지 못해 꺼요 (타자 %d · 투수 %d)", !!bat_war_fn, !!pit_war_fn);
    return ready;
}

// ---- routes ------------------------------------------------------------------------------------
static const char *route_kr(int r) {
    switch (r) {
        case 0: return "FA"; case 1: return "트레이드"; case 2: return "웨이버"; case 3: return "드래프트";
        case 4: return "룰5"; case 5: return "확장 드래프트"; case 10: return "국제 아마추어"; case 11: return "현금 구매";
        case 12: return "마이너 FA"; case 13: return "스카우트 발굴"; default: return "확인 못함";
    }
}
// The study's four groups: own acquisitions (draft, international, scout discovery), trades, free agents, the rest.
enum { G_OWN, G_TRADE, G_FA, G_OTHER, G_N };
static int group_of(int r) {
    if (r == 3 || r == 10 || r == 13) return G_OWN;
    if (r == 1) return G_TRADE;
    if (r == 0 || r == 12) return G_FA;
    return G_OTHER;
}
// How he came, read now: drafted by my club wins over a later extension; otherwise his last move if it
// is a way in.
static int route_now(const uint8_t *p, int my) {
    if (rd32(p, P_DRAFT_TEAM) == my) return 3;
    int t = rd16(p, P_LAST_TX);
    switch (t) { case 0: case 1: case 2: case 3: case 4: case 5: case 10: case 11: case 12: case 13: return t; default: return ROUTE_UNKNOWN; }
}

// ---- organization ------------------------------------------------------------------------------
typedef struct { int ids[T_AFFIL_N + 1], n; } Org;
static Org org_of(int my) {
    Org o = { { my }, 1 };
    uint8_t *t = g_team(my);
    for (int i = 0; t && i < T_AFFIL_N; i++) { int a = rd32(t, T_AFFIL + 4 * i); if (a > 0 && a != my && g_team(a)) o.ids[o.n++] = a; }
    return o;
}
static bool in_org(const uint8_t *p, const Org *o) {
    int t = rd32(p, P_TEAM);
    if (rd32(p, P_ORG) == o->ids[0]) return true;
    for (int i = 0; i < o->n; i++) if (t == o->ids[i]) return true;
    return false;
}

// Salary guaranteed for the two seasons after the current contract slot: a team or vesting option
// year counts only its buyout, a player option year in full; minor-league deals left out.
static long long guaranteed_next2(const Org *o) {
    long long sum = 0;
    int n = g_player_count();
    for (int i = 0; i < n; i++) {
        const uint8_t *p = g_player_at(i);
        if (!p || !in_org(p, o) || !p[P_HAS_CONTRACT] || p[P_MINOR_DEAL]) continue;
        int yrs = p[P_CONTRACT_YEARS], cur = p[P_SALARY_YEAR];
        if (yrs < 1 || yrs > 15 || cur > 14) continue;
        for (int k = 1; k <= 2; k++) {
            int j = cur + k; if (j >= g_contract_years(p)) break;   // a signed extension included
            int slot = -1;
            for (int s = 0; s < 2; s++) { int t = p[P_OPT_TYPE + s]; if (t >= 1 && t <= 3 && j == yrs - 2 + s) slot = s; }
            int t = slot >= 0 ? p[P_OPT_TYPE + slot] : 0, sal = g_contract_salary(p, j);
            if (t == 2 || t == 3) sum += rd32(p, P_BUYOUT + 4 * slot);
            else if (sal > 0) sum += sal;
        }
    }
    return sum;
}

// ---- file --------------------------------------------------------------------------------------
static NSMutableDictionary *R;          // the loaded file
static NSString *R_path;
static NSString *rec_path(const char *save, int team) {
    if (!save || !store_directory()) return nil;
    uint64_t h = 1469598103934665603ULL;
    for (const unsigned char *q = (const unsigned char *)save; *q; q++) { h ^= *q; h *= 1099511628211ULL; }
    NSString *d = [NSString stringWithFormat:@"%@/records", @(store_directory())];
    if (team <= 0) return [NSString stringWithFormat:@"%@/%016llx.json", d, (unsigned long long)h];
    return [NSString stringWithFormat:@"%@/%016llx-%d.json", d, (unsigned long long)h, team];
}
static NSMutableDictionary *read_record(NSString *path) {
    NSData *d = path ? [NSData dataWithContentsOfFile:path] : nil;
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:nil] : nil;
    return [j isKindOfClass:NSMutableDictionary.class] ? j : nil;
}
static NSMutableDictionary *rec_load(const char *save, int team) {
    NSString *path = rec_path(save, team);
    if (R && [R_path isEqualToString:path]) return R;
    R_path = path;
    R = read_record(path);
    if (!R) {
        // Older files had no team ID. Import one only when most of its last
        // observed roster is still in this club. Leave the source file intact.
        NSMutableDictionary *legacy = read_record(rec_path(save, 0));
        NSDictionary *roster = legacy[@"in"];
        if ([roster isKindOfClass:NSDictionary.class]) {
            Org org = org_of(team);
            NSUInteger matches = 0;
            for (NSString *key in roster) {
                uint8_t *p = g_player(key.intValue);
                if (p && in_org(p, &org)) matches++;
            }
            if (matches > roster.count / 2) R = legacy;
        }
    }
    if (!R) R = [NSMutableDictionary dictionary];
    for (NSString *k in @[ @"in", @"out", @"g2" ]) if (![R[k] isKindOfClass:NSMutableDictionary.class]) R[k] = [NSMutableDictionary dictionary];
    return R;
}
static bool rec_save(void) {
    if (!R_path || !R) return false;
    [NSFileManager.defaultManager createDirectoryAtPath:R_path.stringByDeletingLastPathComponent
                          withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *d = [NSJSONSerialization dataWithJSONObject:R options:NSJSONWritingPrettyPrinted error:nil];
    return [d writeToFile:R_path atomically:YES];
}
void record_access(bool (^update)(NSMutableDictionary *records)) {
    if (!ready || !g_solo_db() || !g_save_raw() || g_my_team()<=0) return;
    @autoreleasepool { @synchronized(NSMutableDictionary.class) {
        if (update(rec_load(g_save_raw(),g_my_team())) && !rec_save())
            ed_log("record","추천 결과 저장 실패");
    } }
}
static NSString *name_of(uint8_t *p) { char nm[128]; return g_player_name(p, nm, sizeof nm) ? @(nm) : @"?"; }
static int season_year(int my) {
    uint8_t *t = g_team(my), *lg = t ? g_league(rd32(t, TEAM_LEAGUE)) : NULL;
    int y = lg ? rd32(lg, LG_SEASON) : 0;
    if (y < 1800 || y > 3000) { int m, d; g_date(&y, &m, &d); }
    return y;
}

RouteWeights record_route_weights(void) {
    __block RouteWeights w={{{1,1},{1,1}}};
    record_access(^bool(NSMutableDictionary *j) {
        acquisition_weights(j,season_year(g_my_team()),w.of);
        return false;
    });
    return w;
}

// Preserve the first explicit projection per season. A later roster change
// must not overwrite the prediction being evaluated.
static bool save_forecast(int year,int games,double internal,double plan,long long remaining,bool rosterOnly) {
    double wins=forecast_team(internal,games);
    if (!isfinite(plan) || plan<0 || plan>games) return false;
    if (!ready || !g_solo_db() || !g_save_raw() || !isfinite(wins) || games<=0 || year<1800) return false;
    int my=g_my_team();
    if (my<=0 || year<season_year(my)) return false;
    @synchronized(NSMutableDictionary.class) {
        NSMutableDictionary *j=rec_load(g_save_raw(),my);
        if (![j[@"forecast"] isKindOfClass:NSMutableDictionary.class]) j[@"forecast"]=[NSMutableDictionary dictionary];
        NSString *key=@(year).stringValue;
        if (j[@"forecast"][key]) return false;
        int y,m,d; g_date(&y,&m,&d);
        NSMutableDictionary *entry=[@{@"date":[NSString stringWithFormat:@"%04d-%02d-%02d",y,m,d],
                                @"model":@2,@"internal":@(internal),@"plan":@(plan),
                                @"wins":@(wins),@"games":@(games),@"remaining":@(remaining)} mutableCopy];
        if (rosterOnly) {
            entry[@"model"]=@3;
            entry[@"roster"]=@(internal);
            [entry removeObjectsForKeys:@[@"internal",@"plan",@"remaining"]];
        }
        j[@"forecast"][key]=entry;
        if (rec_save()) return true;
        [j[@"forecast"] removeObjectForKey:key];
        return false;
    }
}
bool record_forecast(int year,int games,double internal,double plan,long long remaining) {
    return save_forecast(year,games,internal,plan,remaining,false);
}
bool record_roster_forecast(int year,int games,double roster) {
    return save_forecast(year,games,roster,roster,0,true);
}
NSString *record_forecast_history(void) {
    if (!ready || !g_solo_db() || !g_save_raw() || g_my_team()<=0) return @"기록을 확인할 수 없어요.";
    @synchronized(NSMutableDictionary.class) {
        NSDictionary *j=rec_load(g_save_raw(),g_my_team());
        NSString *outcomes=[outcomes_history(j) stringByAppendingString:acquisition_history(j,season_year(g_my_team()))];
        NSDictionary *records=j[@"forecast"];
        int y,m,d; g_date(&y,&m,&d);
        NSString *day=[NSString stringWithFormat:@"%04d-%02d-%02d",y,m,d];
        if (![records isKindOfClass:NSDictionary.class]) records=@{};
        NSString *offers=offer_history(j,days_from_civil(y,m,d));
        return [NSString stringWithFormat:@"%@%@%@",forecast_summary(records,season_year(g_my_team()),day),offers,outcomes];
    }
}

// ---- daily note --------------------------------------------------------------------------------
static double war_for(const uint8_t *,int,int,int);
void record_tick(void) {
    if (!ready || !g_solo_db()) return;
    const char *save = g_save_raw(); int my = g_my_team();
    if (!save || my <= 0) return;
    int y, m, d; g_date(&y, &m, &d);
    int day = y * 400 + m * 32 + d;
    @autoreleasepool { @synchronized(NSMutableDictionary.class) {
        static NSData *last_save;
        static int last_day, last_team;
        static const void *last_db;
        const void *db = g_db();
        NSData *save_name = [NSData dataWithBytes:save length:strlen(save)];
        if (db == last_db && my == last_team && day == last_day && [last_save isEqualToData:save_name]) return;
        last_db = db; last_team = my; last_day = day; last_save = save_name;
        NSMutableDictionary *J = rec_load(save, my), *IN = J[@"in"], *OUT = J[@"out"];
        NSString *today = [NSString stringWithFormat:@"%04d-%02d-%02d", y, m, d];
        bool first = !J[@"start"];
        bool changed = first || (R_path && ![NSFileManager.defaultManager fileExistsAtPath:R_path]);
        if (first) J[@"start"] = today;
        if (team_stats && [J[@"forecast"] isKindOfClass:NSDictionary.class]) {
            NSMutableDictionary *e=J[@"forecast"][@(season_year(my)).stringValue];
            uint8_t *club=g_team(my);
            if (club && [e isKindOfClass:NSMutableDictionary.class]) {
                const uint8_t *stats=team_stats(club,0);
                if (stats) {
                    int w=rd16(stats,TS_W), games=w+rd16(stats,TS_L);
                    changed |= forecast_update(e,today,games,w);
                }
            }
        }
        Org o = org_of(my);
        NSMutableSet *now = [NSMutableSet set];
        int n = g_player_count(), added = 0, left = 0;
        for (int i = 0; i < n; i++) {
            uint8_t *p = g_player_at(i);
            if (!p || !in_org(p, &o)) continue;
            NSString *k = [NSString stringWithFormat:@"%d", rd32(p, P_ID)];
            [now addObject:k];
            if (IN[k]) continue;
            NSDictionary *back = OUT[k];   // came back: counted by the way he came back
            int r = route_now(p, my);
            IN[k] = [@{ @"r": @(r), @"since": today, @"name": name_of(p), @"before": @(first) } mutableCopy];
            if (!first) acquisition_add(J,rd32(p,P_ID),rd32(p,P_BIRTH),r,y,p[P_POSITION]);
            if (back) [OUT removeObjectForKey:k];
            added++; changed = true;
        }
        changed |= offer_update(J,days_from_civil(y,m,d),trade_offer_lookup);
        changed |= outcomes_tick(J,now,y,m,d);
        changed |= acquisition_tick(J,season_year(my),my,war_for);
        for (NSString *k in IN.allKeys) {
            if ([now containsObject:k]) continue;
            uint8_t *p = g_player(k.intValue);
            NSMutableDictionary *e = IN[k];
            OUT[k] = [@{ @"r": e[@"r"] ?: @(ROUTE_UNKNOWN), @"out": @(p ? rd16(p, P_LAST_TX) : 6), @"date": today,
                         @"to": @(p ? rd32(p, P_TEAM) : 0), @"name": e[@"name"] ?: @"?" } mutableCopy];
            [IN removeObjectForKey:k]; left++; changed = true;
        }
        NSString *yk = [NSString stringWithFormat:@"%d", season_year(my)];
        NSNumber *g2 = @(guaranteed_next2(&o));
        if (![J[@"g2"][yk] isEqual:g2]) { J[@"g2"][yk] = g2; changed = true; }
        if (changed) rec_save();
        if (first) ed_log("record", "영입 기록 시작 %s: 조직 선수 %d명의 영입 경로를 적었어요", today.UTF8String, added);
        else if (added || left) ed_log("record", "%s 조직 변동: 합류 %d명 · 이탈 %d명", today.UTF8String, added, left);
    } }
}

// ---- WAR ---------------------------------------------------------------------------------------
static double war_for(const uint8_t *p, int year, int level, int team) {
    return bat_war_fn(p, year, 0, level, team, 0) + pit_war_fn(p, year, 0, level, team, 0, 0);
}
double record_war(const void *p, int year, int level, int team) { return ready ? war_for(p, year, level, team) : NAN; }
// ---- homegrown ---------------------------------------------------------------------------------
enum { P_DRAFT_YEAR = 0xdc0 };
const char *record_route_kr(int r) { return route_kr(r); }
static bool org_has(const Org *o, int team) { for (int i = 0; i < o->n; i++) if (o->ids[i] == team) return true; return false; }
int record_homegrown(HomeRec *out, int cap) {
    int my = g_my_team(); const char *save = g_save_raw();
    if (!ready || my <= 0 || !save) return -1;
    Org org = org_of(my);
    NSMutableDictionary *rec = rec_load(save, my);
    NSDictionary *in = rec[@"in"], *gone = rec[@"out"];
    int year = season_year(my), n = 0;
    for (int i = 0, count = g_player_count(); i < count && n < cap; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || p[P_DELETED] || rd32(p, P_TEAM) != my) continue;
        int id = rd32(p, P_ID);
        NSString *key = [NSString stringWithFormat:@"%d", id];
        bool returned = gone[key] != nil;
        // how he came: drafted by my club, or an international amateur / scout find
        int route = route_now(p, my); bool est = false;
        if (route == ROUTE_UNKNOWN) { NSDictionary *e = in[key]; if ([e isKindOfClass:NSDictionary.class] && e[@"r"]) route = [e[@"r"] intValue]; else est = true; }
        if (route == 3 && rd32(p, P_DRAFT_TEAM) != my) continue;   // drafted by another club
        if (route != 3 && route != 10 && route != 13 && !est && !returned) continue;
        // every stat line with my organization
        bool only_mine = true; int first = 0;
        for (int b = 0; b < 2 && only_mine; b++) {
            int k = rd32(p, b ? 0x1454 : 0x1354); uint8_t **arr = rdptr(p, b ? 0x1448 : 0x1348);
            if (!arr || k <= 0 || k > 5000) continue;
            for (int j = 0; j < k; j++) {
                if (!arr[j]) continue;
                int t = rd32(arr[j], 0x24), y = rd16(arr[j], 0x20);
                if (t > 0 && !org_has(&org, t)) { only_mine = false; break; }
                if (t > 0 && y > 1800 && (!first || y < first)) first = y;
            }
        }
        if (!only_mine && est && !returned) continue;
        HomeRec *h = &out[n++]; memset(h, 0, sizeof *h);
        h->id = id; h->pos = p[P_POSITION]; h->age = rd16(p, P_AGE); h->ovr = g_ovr(p, 0); h->route = route; h->estimated = est || !first; h->returned = returned || !only_mine;
        h->draft_year = route == 3 ? rd32(p, P_DRAFT_YEAR) : 0;
        h->first_year = first; h->seasons = first ? year - first + 1 : 0;
        for (int y = first ? first : year; y <= year; y++) h->war += war_for(p, y, 1, my);
        if (!g_player_name(p, h->name, sizeof h->name)) snprintf(h->name, sizeof h->name, "#%d", id);
    }
    return n;
}
const char *record_self_test(void) {
    if (group_of(3) != G_OWN || group_of(10) != G_OWN || group_of(1) != G_TRADE || group_of(12) != G_FA || group_of(ROUTE_UNKNOWN) != G_OTHER)
        return "영입 경로 묶음이 어긋나요";
    if (strcmp(route_kr(9), "확인 못함")) return "연장 계약은 영입 경로가 아니어야 해요";
    return NULL;
}
