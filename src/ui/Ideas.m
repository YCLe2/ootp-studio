// The trades worth proposing: every club asked in turn, the deals it says yes to now, by what they do for mine.
#import "Sheet.h"
#import "Shell.h"
#include "asks.h"
enum { EACH = 4, KEPT = CLUB_MAX * EACH, SHOWN = 10, ROW = 26 };
static NSString *won(double v) { return [NSString stringWithFormat:@"%@%@", v < 0 ? @"-" : @"+", @(money_text(fabs(v), 1))]; }
static NSString *said_of(const IdeaMan *m) { return [NSString stringWithFormat:@"%@ (%@ · %d세 · %d/%d)", S(m->name), spot_short(m->pos, m->role), m->age, m->ovr, m->pot]; }
@implementation IdeaSheet { TradeIdea best[KEPT]; int n, asked, nclubs, day; bool closed, busy, done; ClubLine clubs[CLUB_MAX]; uint64_t run; NSString *news; BOOL good; }
static int today(void) { int y, m, d; if (!g_solo_db()) return 0; g_date(&y, &m, &d); return y * 400 + m * 32 + d; }
- (void)empty { n = asked = 0; closed = busy = done = false; run++; }
- (void)load { int now = today(); if (now != day) { [self empty]; news = nil; day = now; } nclubs = now ? club_lines(clubs, CLUB_MAX) : 0; [self changed]; }
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc {
    nclubs = nc; memcpy(clubs, cl, sizeof *cl * (size_t)nc); n = 0; asked = nc - 1; done = true;
    for (int i = 0; i < 3 && 4 * i + 3 < c; i++) {
        TradeIdea *t = &best[n++]; *t = (TradeIdea){ .deal = { .club = clubs[(1 + i) % nc].id, .nout = 3 - i, .nin = 1 + i % 2 }, .gain = 14.2e6 - 4e6 * i, .gain_war = 1.8 - .5 * i, .chance = .81 - .1 * i, .wins_now = { 91.2, 92.6 }, .wins_next = { 88.4, 89.9 - i }, .pay = { 181e6, 176e6 + 9e6 * i }, .over = i == 2 };
        for (int k = 0; k < 5; k++) { const ListRow *x = &r[(4 * i + k) % c]; IdeaMan m = { x->id, x->pos, x->role, x->age, x->ovr, x->pot, x->salary }; strlcpy(m.name, x->name, sizeof m.name); if (k < 3) t->out[k] = m; else t->in[k - 3] = m; }
    }
}
- (const ClubLine *)club:(int)id { for (int i = 0; i < nclubs; i++) if (clubs[i].id == id) return &clubs[i]; return NULL; }
- (void)find { if (busy || !g_solo_db()) return; [self empty]; news = nil; [self load]; busy = true; [self changed]; [self next:0 of:run]; }
- (void)next:(int)i of:(uint64_t)mine {   // a club at a time, so the game and this window go on in between
    __weak IdeaSheet *me = self; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [me ask:i of:mine]; });
}
- (void)ask:(int)i of:(uint64_t)mine {
    if (mine != run) return;
    while (i < nclubs && clubs[i].mine) i++;
    if (i >= nclubs || !g_solo_db()) { busy = false; done = true; [self changed]; return; }
    TradeIdea got[EACH]; IdeaInfo f; int k = trade_ideas(clubs[i].id, got, EACH, &f); if (mine != run) return;
    asked++; closed |= f.closed; for (int j = 0; j < k && n < KEPT; j++) best[n++] = got[j];
    qsort_b(best, (size_t)n, sizeof *best, ^int(const void *a, const void *b) { double x = ((const TradeIdea *)a)->gain, y = ((const TradeIdea *)b)->gain; return (x < y) - (x > y); });
    [self changed]; [self next:i + 1 of:mine];
}
- (void)show:(Deal)d { Editor *e = self.editor; DealSheet *s = (DealSheet *)e.sheets[@"트레이드 계산기"]; if (!s) return; [e openPage:@"트레이드 계산기"]; [s take:d]; }
- (void)make:(TradeIdea)t {
    const ClubLine *c = [self club:t.deal.club]; NSMutableString *what = [NSMutableString stringWithString:@"보내는 선수\n"]; for (int i = 0; i < t.deal.nout; i++) [what appendFormat:@"  %@\n", said_of(&t.out[i])];
    [what appendString:@"\n받는 선수\n"]; for (int i = 0; i < t.deal.nin; i++) [what appendFormat:@"  %@\n", said_of(&t.in[i])]; [what appendString:@"\n게임에서 바로 성사돼요. 되돌리려면 저장하지 않고 세이브를 다시 불러와야 해요."];
    NSAlert *a = [NSAlert new]; a.messageText = [NSString stringWithFormat:@"%@와(과) 이 트레이드를 할까요?", c ? S(c->name) : @"상대 구단"]; a.informativeText = what; [a addButtonWithTitle:@"트레이드하기"]; [a addButtonWithTitle:@"취소"];
    __weak IdeaSheet *me = self; Deal d = t.deal; [a beginSheetModalForWindow:self.board.window completionHandler:^(NSModalResponse r) { if (r == NSAlertFirstButtonReturn) [me send:d]; }];
}
- (void)send:(Deal)d {
    if (!g_solo_db()) return; TradeSent s; good = trade_send(&d, &s); NSString *said = S(s.said);
    if (good) { [self empty]; said = [said stringByAppendingString:@" 선수단이 바뀌었으니 다른 거래는 다시 찾아 주세요."]; } news = said.length ? said : @"게임에서 답을 받지 못했어요. 게임의 로스터를 확인해 주세요."; [self changed];
}
- (CGFloat)idea:(int)i at:(CGFloat)y width:(CGFloat)w in:(Board *)b {
    const TradeIdea *t = &best[i]; const ClubLine *c = [self club:t->deal.club]; int rows = MAX(t->deal.nin, t->deal.nout); CGFloat h = 44 + 22 + rows * ROW + 8 + 70 + 12, half = (w - 40) / 2; __weak IdeaSheet *me = self; TradeIdea copy = *t;
    [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"%d순위 · %@", i + 1, c ? S(c->name) : @"-"] note:nil];
    if (!busy) { [b pill:@"트레이드하기" at:NSMakePoint(w - 108, y + 9) on:YES tap:^{ [me make:copy]; }]; [b pill:@"계산기에서 보기" at:NSMakePoint(w - 232, y + 9) on:NO tap:^{ [me show:copy.deal]; }]; }
    for (int s = 0; s < 2; s++) {
        CGFloat x = 14 + s * (half + 12), ry = y + 44; text(s ? @"받는 선수" : @"보내는 선수", NSMakeRect(x, ry, half, 16), 11.5, NSFontWeightSemibold, s ? N_GOOD : N_BAD, NSTextAlignmentLeft); ry += 22;
        for (int k = 0; k < (s ? t->deal.nin : t->deal.nout); k++, ry += ROW) { const IdeaMan *m = s ? &t->in[k] : &t->out[k]; CGFloat got = [b name:m->id text:S(m->name) at:NSMakePoint(x, ry) size:13 width:half * .45];
            [b parts:@[ @[ [NSString stringWithFormat:@"%@ · %d세 · 현재 %d / 잠재 %d · %@", spot_short(m->pos, m->role), m->age, m->ovr, m->pot, m->salary > 0 ? S(money_text(m->salary, 1)) : @"-"], C_SLATE, @0 ] ] at:NSMakePoint(x + got + 10, ry + 1) size:12 width:half - got - 10]; }
    }
    CGFloat cw = (w - 28 - 36) / 4, cy = y + 44 + 22 + rows * ROW + 8; double now = t->wins_now[1] - t->wins_now[0], next = t->wins_next[1] - t->wins_next[0], pay = t->pay[1] - t->pay[0];
    [b card:NSMakeRect(14, cy, cw, 70) title:@"우리 손익" value:won(t->gain) color:N_GOOD note:[NSString stringWithFormat:@"WAR로 %+.1f", t->gain_war]];
    [b card:NSMakeRect(14 + cw + 12, cy, cw, 70) title:@"이득일 확률" value:[NSString stringWithFormat:@"%.0f%%", t->chance * 100] color:t->chance >= .5 ? N_GOOD : N_POT note:@"선수 성장과 부상까지 따져서"];
    [b card:NSMakeRect(14 + 2 * (cw + 12), cy, cw, 70) title:@"예상 승수" value:[NSString stringWithFormat:@"올해 %+.1f · 내년 %+.1f", now, next] color:nil note:[NSString stringWithFormat:@"내년 %.1f승 → %.1f승", t->wins_next[0], t->wins_next[1]]];
    [b card:NSMakeRect(14 + 3 * (cw + 12), cy, cw, 70) title:@"첫해 페이롤 변화" value:won(pay) color:t->over ? N_BAD : nil note:t->over ? @"나중에 구단 예산을 넘는 해가 생겨요" : @"예산 안이에요"];
    return h;
}
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    if (nclubs < 2) return empty_sheet(b, w, @"구단 목록을");
    __weak IdeaSheet *me = self; CGFloat y = 0; int others = nclubs - 1;
    NSArray *say = busy ? @[ [NSString stringWithFormat:@"구단에 물어보는 중 (%d/%d) ", asked, others], @[ @"찾은 거래부터 바로 보여줘요", C_SLATE, @0 ] ] : news ? @[ news ] : closed && !n ? @[ @"트레이드 마감일이 지났어요. ", @[ @"시즌이 끝나면 다시 찾을 수 있어요", C_SLATE, @0 ] ]
        : done ? n ? @[ [NSString stringWithFormat:@"상대가 지금 수락하는 거래 %d건을 찾았어요. ", n], @[ [NSString stringWithFormat:@"우리에게 가장 이득인 순서로 %d건이에요", MIN(n, SHOWN)], C_SLATE, @0 ] ] : @[ @"지금은 우리에게 이득이면서 상대가 받는 거래가 없어요. ", @[ @"선수단이나 날짜가 바뀌면 다시 찾아 보세요", C_SLATE, @0 ] ]
        : @[ @"모든 구단에 제안을 시험해 가장 이득인 거래를 찾아요. ", @[ @"찾는 동안 게임에는 아무 변화가 없어요", C_SLATE, @0 ] ];
    [b banner:NSMakeRect(0, y, w, 44) color:news ? good ? N_GOOD : N_BAD : done && n ? N_GOOD : C_SELECT parts:say]; y += 54;
    if (!busy) { CGFloat x = [b pill:done || n ? @"다시 찾기" : @"최적의 트레이드 찾기" at:NSMakePoint(0, y) on:YES tap:^{ [me find]; }];
        text(@"트레이드 설정에서 보호한 선수와 거부권이 있는 선수는 내주지 않아요.", NSMakeRect(x + 12, y + 5, w - x - 12, 16), 11.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); y += 38; }
    int show = MIN(n, SHOWN); for (int i = 0; i < show; i++) y += [self idea:i at:y width:w in:b] + 12;
    if (show) { text(@"상대의 답은 게임의 트레이드 평가를 그대로 써요. 거래마다 따로 계산한 값이라, 하나를 하면 나머지는 달라질 수 있어요.", NSMakeRect(4, y, w - 8, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); y += 24; }
    return y;
}
@end
