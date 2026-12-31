// "뉴스": what happened lately, from the running game.
#import "Lists.h"
#include "core/calendar.h"

@implementation Editor (News)
- (void)buildNews {
    NSView *v = [self flexTab:@"뉴스"]; CGFloat W = v.bounds.size.width, H = v.bounds.size.height; heading(v, @"📰 최근 소식", NSMakeRect(20, H - 30, 300, 20)).autoresizingMask = NSViewMinYMargin;
    NSTextField *n = note(v, @"경기 결과, 부상, 지명할당·웨이버, 트레이드 블록을 게임에서 바로 읽어요.", NSMakeRect(330, H - 28, 546, 18)); n.autoresizingMask = NSViewMinYMargin;
    self.news = [Table tableIn:v frame:NSMakeRect(20, 14, W - 34, H - 52) columns:@[ @[@"날짜", @100], @[@"구분", @80], @[@"선수", @210], @[@"소식", @620] ]];
    self.news.nameColumn = 2; self.news.labels = [NSSet setWithObject:@1]; self.news.view.rowHeight = 32; self.news.scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
}
- (void)refreshNews {
    NSMutableArray *rows = [NSMutableArray array], *ids = [NSMutableArray array], *colors = [NSMutableArray array], *marks = [NSMutableArray array];
    void (^add)(NSString *, NSString *, NSColor *, const ListRow *, NSString *) = ^(NSString *day, NSString *kind, NSColor *c, const ListRow *p, NSString *what) {
        [rows addObject:@[ day, kind, p ? S(p->name) : @"", what ]]; [ids addObject:@(p ? p->id : 0)]; [colors addObject:@{ @1: c, @2: C_INK }];
        [marks addObject:p ? @[ @[ [NSString stringWithFormat:@"%@ %@", S(p->abbr), spot_short(p->pos, p->role)], p->flags & PR_MINE ? C_SELECT : C_MUTED ] ] : @[]];
    };
    if (g_solo_db()) {
        int y, m, d; g_date(&y, &m, &d); NSString *today = [NSString stringWithFormat:@"%d-%02d-%02d", y, m, d]; int my = g_my_team();
        enum { CAP = 400, SHOW = 60, GAMES = 15 }; static ListRow r[CAP]; int all, n = club_list(LIST_MOVES, r, CAP, &all);
        for (int i = 0; i < n && i < SHOW; i++) add(today, r[i].flags & PR_DFA ? @"지명할당" : @"웨이버", N_POT, &r[i], [NSString stringWithFormat:@"%@ 구단이 내놨어요. %d일 안에 데려올 수 있어요. OVR %d · POT %d", S(r[i].abbr), r[i].days, r[i].ovr, r[i].pot]);
        static ClubGame g[CAP]; int k = club_games(g, CAP, true), seen = 0;
        for (int i = k - 1; i >= 0 && seen < GAMES; i--) {
            if (!g[i].played) continue;
            bool home = g[i].home == my, won = home == (g[i].hr > g[i].ar); seen++;
            add([NSString stringWithFormat:@"%d-%02d-%02d", g[i].year, g[i].month, g[i].day], won ? @"승리" : @"패배", won ? N_GOOD : N_BAD, NULL, [NSString stringWithFormat:@"%@ %d : %d %@%@", team_label(g[i].away), g[i].ar, g[i].hr, team_label(g[i].home), g[i].innings > 9 ? [NSString stringWithFormat:@" · 연장 %d회", g[i].innings] : @""]);
        }
        n = club_list(LIST_INJURED, r, CAP, &all);
        for (int pass = 0; pass < 2; pass++) for (int i = 0, c = 0; i < n && c < SHOW; i++) {   // my players first
            if (((r[i].flags & PR_MINE) != 0) != (pass == 0)) continue;
            c++; add(today, @"부상", N_BAD, &r[i], [NSString stringWithFormat:@"%@%@", r[i].note[0] ? [S(r[i].note) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"부상자 명단", r[i].days > 0 ? [NSString stringWithFormat:@" · %d일 뒤 복귀 예상", r[i].days] : @""]);
        }
        n = club_list(LIST_BLOCK, r, CAP, &all);
        for (int i = 0; i < n && i < SHOW; i++) add(today, @"트레이드", C_SELECT, &r[i], [NSString stringWithFormat:@"%@ 구단의 트레이드 블록에 있어요. OVR %d · POT %d · 올해 %@", S(r[i].abbr), r[i].ovr, r[i].pot, r[i].salary ? money_m(r[i].salary) : @"-"]);
    }
    Table *t = self.news; t.ids = ids; t.marks = marks; t.colors = colors; t.rows = rows;
}
@end
