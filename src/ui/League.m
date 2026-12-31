// League pages: standings, games, and the leaders of each category.
#import "Shell.h"
#include "core/calendar.h"

enum { LEAD = 8, GAMES_MAX = 5000, PEOPLE = 2400 };
static NSString *const lead_name[2][LEAD] = { { @"WAR", @"타율", @"홈런", @"타점", @"OPS", @"출루율", @"안타", @"도루" }, { @"WAR", @"평균자책점", @"다승", @"탈삼진", @"WHIP", @"세이브", @"이닝", @"9이닝당 탈삼진" } };
static double lead_value(const ListRow *r, bool pit, int k) {
    const ProfileSeason *s = &r->now; BatRate b = bat_rate(&s->bat); PitRate p = pit_rate(&s->pit);
    if (pit) return k == 0 ? r->war : k == 1 ? p.era : k == 2 ? s->w : k == 3 ? s->pit.k : k == 4 ? p.whip : k == 5 ? s->s : k == 6 ? s->pit.outs / 3.0 : p.k9;
    return k == 0 ? r->war : k == 1 ? b.avg : k == 2 ? s->bat.hr : k == 3 ? s->rbi : k == 4 ? b.obp + b.slg : k == 5 ? b.obp : k == 6 ? s->bat.h : s->sb;
}
static NSString *lead_text(double v, bool pit, int k) {
    if (pit) return k == 0 || k == 7 ? num(v, @"%.1f") : k == 1 || k == 4 ? num(v, @"%.2f") : k == 6 ? num(v, @"%.1f") : num(v, @"%.0f");
    return k == 0 ? num(v, @"%.1f") : k == 1 || k == 4 || k == 5 ? rate3(v) : num(v, @"%.0f");
}

@interface LeaguePages : NSObject
@property(nonatomic, strong) Table *standings, *games;
@property(nonatomic, strong) NSArray<Table *> *leaders;
@property(nonatomic, strong) NSArray<NSTextField *> *leadTitles;
@property(nonatomic, strong) Choice *half, *whose, *when, *side;
@property(nonatomic, strong) NSTextField *gameNote, *leadNote;
@property(nonatomic, weak) Editor *editor;
@end
@implementation LeaguePages
- (Choice *)seg:(NSArray *)t at:(NSRect)r in:(NSView *)v action:(SEL)a {
    Choice *s = [Choice choiceOf:t target:self action:a];
    s.frame = r; s.selectedSegment = 0; s.autoresizingMask = NSViewMinYMargin; [v addSubview:s]; return s;
}
- (void)buildStandings:(NSView *)v {
    CGFloat W = v.bounds.size.width, H = v.bounds.size.height;
    self.half = [self seg:@[@"전체", @"AL", @"NL"] at:NSMakeRect(20, H - 36, 240, 26) in:v action:@selector(showStandings)];
    self.standings = [Table tableIn:v frame:NSMakeRect(20, 14, W - 34, H - 58) columns:@[ @[@"지구", @130], @[@"순위", @40], @[@"구단", @190], @[@"승", @40], @[@"패", @40], @[@"승률", @52], @[@"경기 차", @56], @[@"연속", @50],
        @[@"득점", @50], @[@"실점", @50], @[@"득실 차", @56], @[@"타율", @50], @[@"홈런", @44], @[@"OPS", @50], @[@"도루", @44], @[@"ERA", @50], @[@"WHIP", @50] ]];
    self.standings.scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; self.standings.sideways = YES;
}
- (void)showStandings {
    static ClubLine c[CLUB_MAX]; int n = g_solo_db() ? club_lines(c, CLUB_MAX) : 0; NSMutableArray *rows = [NSMutableArray array], *colors = [NSMutableArray array];
    for (int i = 0, k = 0; i < n && k < 2; i++) {   // the halves by the first word of their divisions (AL, NL)
        if (i && c[i].sub == c[i - 1].sub) continue;
        NSString *t = [S(c[i].group) componentsSeparatedByString:@" "].firstObject; k++; [self.half setLabel:t.length ? t : [NSString stringWithFormat:@"%d조", k] forSegment:k];
    }
    NSInteger want = self.half.selectedSegment; int half = 0;
    for (int i = 0; i < n; i++) {
        const ClubLine *x = &c[i]; if (!i || x->sub != c[i - 1].sub) half++; if (want && half != want) continue;
        NSString *g = [S(x->group) stringByReplacingOccurrencesOfString:@" 디비전" withString:@""];
        [rows addObject:@[ g, @(x->pos).stringValue, [NSString stringWithFormat:@"%@  %@", S(x->abbr), S(x->name)], @(x->w).stringValue, @(x->l).stringValue, rate3(x->pct), x->gb > 0 ? num(x->gb, @"%.1f") : @"-",
                           x->streak ? [NSString stringWithFormat:@"%d%@", abs(x->streak), x->streak > 0 ? @"승" : @"패"] : @"-", @(x->r).stringValue, @(x->ra).stringValue, [NSString stringWithFormat:@"%+d", x->r - x->ra],
                           rate3(x->avg), @(x->hr).stringValue, rate3(x->ops), @(x->sb).stringValue, num(x->era, @"%.2f"), num(x->whip, @"%.2f") ]];
        NSMutableDictionary *k = [@{ @10: x->r >= x->ra ? N_GOOD : N_BAD, @7: x->streak > 0 ? N_GOOD : N_BAD, @0: C_MUTED } mutableCopy]; if (x->mine) k[@2] = C_SELECT; if (x->pos == 1) k[@1] = N_POT;
        [colors addObject:k];
    }
    self.standings.colors = colors; self.standings.rows = rows;
}
- (void)buildGames:(NSView *)v {
    CGFloat W = v.bounds.size.width, H = v.bounds.size.height;
    self.whose = [self seg:@[@"우리 구단", @"리그 전체"] at:NSMakeRect(20, H - 36, 200, 26) in:v action:@selector(showGames)];
    self.when = [self seg:@[@"지난 경기", @"남은 경기"] at:NSMakeRect(232, H - 36, 200, 26) in:v action:@selector(showGames)];
    self.gameNote = note(v, @"", NSMakeRect(446, H - 32, W - 462, 18)); self.gameNote.autoresizingMask = NSViewMinYMargin | NSViewWidthSizable;
    self.games = [Table tableIn:v frame:NSMakeRect(20, 14, W - 34, H - 58) columns:@[ @[@"날짜", @124], @[@"시작", @52], @[@"원정", @170], @[@"점수", @70], @[@"홈", @170], @[@"결과", @70], @[@"이닝", @44], @[@"승리 투수", @150], @[@"패전 투수", @150], @[@"세이브", @150] ]];
    self.games.labels = [NSSet setWithObject:@5]; self.games.scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; self.games.sideways = YES;
}
static NSString *person(int id, NSMutableDictionary *asked) {   // asked: the names so far; the same pitchers come back game after game
    char n[96]; NSString *was = asked[@(id)]; if (was) return was;
    return asked[@(id)] = id > 0 && player_name(id, n, sizeof n) ? S(n) : @"-";
}
- (void)showGames {
    static ClubGame g[GAMES_MAX]; bool mine = self.whose.selectedSegment == 0, past = self.when.selectedSegment == 0; int n = g_solo_db() ? club_games(g, GAMES_MAX, mine) : 0, my = g_solo_db() ? g_my_team() : 0, w = 0, l = 0;
    NSMutableArray *rows = [NSMutableArray array], *colors = [NSMutableArray array]; NSMutableDictionary *names = [NSMutableDictionary dictionary]; static NSString *const wd[] = { @"일", @"월", @"화", @"수", @"목", @"금", @"토" };
    enum { SHOWN = 400 };
    for (int k = 0; k < n; k++) {
        const ClubGame *x = &g[past ? n - 1 - k : k]; if (x->played != past) continue;
        bool in = x->home == my || x->away == my, won = in && (x->home == my) == (x->hr > x->ar); if (past && in) { if (won) w++; else l++; }
        if (rows.count >= SHOWN) continue;
        [rows addObject:@[ [NSString stringWithFormat:@"%d-%02d-%02d (%@)", x->year, x->month, x->day, wd[((days_from_civil(x->year, x->month, x->day) + 4) % 7 + 7) % 7]], [NSString stringWithFormat:@"%02d:%02d", x->time / 100, x->time % 100],
                           team_label(x->away), past ? [NSString stringWithFormat:@"%d : %d", x->ar, x->hr] : @"-", team_label(x->home), past && in ? (won ? @"승" : @"패") : past ? @"종료" : @"예정",
                           past ? @(x->innings).stringValue : @"-", past ? person(x->win, names) : @"-", past ? person(x->lose, names) : @"-", past ? person(x->save, names) : @"-" ]];
        NSMutableDictionary *c = [@{ @5: !past || !in ? C_MUTED : won ? N_GOOD : N_BAD } mutableCopy]; if (x->away == my) c[@2] = C_SELECT; if (x->home == my) c[@4] = C_SELECT;
        [colors addObject:c];
    }
    self.games.colors = colors; self.games.rows = rows;
    self.gameNote.stringValue = !rows.count ? (past ? @"아직 치른 경기가 없어요." : @"남은 경기가 없어요.") : past && mine ? [NSString stringWithFormat:@"정규시즌 %d승 %d패 · 최근 경기부터", w, l] : rows.count >= SHOWN ? [NSString stringWithFormat:@"가까운 %d경기만 보여요", SHOWN] : @"정규시즌 일정";
}
- (void)buildLeaders:(NSView *)v {
    self.side = [self seg:@[@"타자", @"투수"] at:NSMakeRect(20, 534, 160, 26) in:v action:@selector(showLeaders)];
    self.leadNote = note(v, @"", NSMakeRect(194, 538, 680, 18));
    NSMutableArray *t = [NSMutableArray array], *h = [NSMutableArray array]; CGFloat w = 208, g = 10, hh = 252;
    for (int i = 0; i < LEAD; i++) {
        CGFloat x = 20 + (i % 4) * (w + g), y = i < 4 ? 14 + hh + 6 : 14;
        [h addObject:heading(v, @"", NSMakeRect(x, y + hh - 22, w, 18))];
        Table *q = [Table tableIn:v frame:NSMakeRect(x, y, w, hh - 26) columns:@[ @[@"", @20], @[@"선수", @112], @[@"기록", @46] ]]; q.nameColumn = 1; q.view.rowHeight = 26; q.view.intercellSpacing = NSMakeSize(5, 0); [t addObject:q];
    }
    self.leaders = t; self.leadTitles = h;
}
- (void)showLeaders {
    static ListRow *r; if (!r) r = calloc(PEOPLE, sizeof *r); int all, n = r && g_solo_db() ? club_list(LIST_LEAGUE, r, PEOPLE, &all) : 0, games = 0; bool pit = self.side.selectedSegment == 1;
    static ClubLine c[CLUB_MAX]; int clubs = n ? club_lines(c, CLUB_MAX) : 0; for (int i = 0; i < clubs; i++) games = MAX(games, c[i].g); if (club_viewed() != club_season()) games = self.editor.seasonGames;
    for (int k = 0; k < LEAD; k++) {
        bool low = pit && (k == 1 || k == 4), rate = pit ? k == 1 || k == 4 || k == 7 : k == 1 || k == 4 || k == 5; int *at = calloc((size_t)n + 1, sizeof *at), m = 0;
        for (int i = 0; i < n; i++) {
            const ProfileSeason *s = &r[i].now; if ((r[i].pos == 1) != pit || isnan(lead_value(&r[i], pit, k)) || (pit ? !s->pit.outs : !s->pa)) continue;
            if (rate && !(pit ? pit_qualified(s->pit.outs, games) : bat_qualified(s->pa, games))) continue;
            at[m++] = i;
        }
        qsort_b(at, (size_t)m, sizeof *at, ^int(const void *a, const void *b) { double x = lead_value(&r[*(const int *)a], pit, k), y = lead_value(&r[*(const int *)b], pit, k); return (low ? (x > y) - (x < y) : (x < y) - (x > y)); });
        NSMutableArray *rows = [NSMutableArray array], *ids = [NSMutableArray array], *marks = [NSMutableArray array], *colors = [NSMutableArray array];
        for (int i = 0; i < m && i < 10; i++) {
            const ListRow *x = &r[at[i]]; [rows addObject:@[ @(i + 1).stringValue, S(x->name), lead_text(lead_value(x, pit, k), pit, k) ]]; [ids addObject:@(x->id)];
            [marks addObject:@[ @[ S(x->abbr), x->flags & PR_MINE ? C_SELECT : C_MUTED ] ]]; [colors addObject:@{ @0: i < 3 ? N_POT : C_MUTED, @1: x->flags & PR_MINE ? C_SELECT : C_INK }];
        }
        free(at); Table *t = self.leaders[(NSUInteger)k]; t.ids = ids; t.marks = marks; t.colors = colors; t.rows = rows; self.leadTitles[(NSUInteger)k].stringValue = lead_name[pit][k];
    }
    self.leadNote.stringValue = n ? [NSString stringWithFormat:@"%d 시즌 · 비율 기록은 규정 %@ 이상 · 다른 구단으로 옮긴 선수는 시즌 기록을 합쳤어요", club_viewed(), pit ? @"이닝(팀 경기당 1이닝)" : @"타석(팀 경기당 3.1타석)"] : @"세이브를 열면 기록이 나와요.";
}
@end

@implementation Editor (League)
- (void)buildLeague {
    self.league = [LeaguePages new]; self.league.editor = self;
    [self.league buildStandings:[self flexTab:@"순위"]]; [self.league buildGames:[self flexTab:@"경기·일정"]]; [self.league buildLeaders:[self tab:@"기록 리더"]];
}
- (void)refreshLeague:(NSString *)page {
    if ([page isEqual:@"순위"]) [self.league showStandings]; else if ([page isEqual:@"경기·일정"]) [self.league showGames]; else [self.league showLeaders];
}
@end
