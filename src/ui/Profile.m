// The player profile: its own window, drawn on one canvas so the whole page scales with the window.
#import "Shell.h"
#import "Draw.h"
#include "club.h"
#include "core/calendar.h"
#include "decision.h"
#include "features.h"
#include "stove.h"

enum { CW = 1400, GAP = 12, PAD = 16, TOP = 72, SIDE_W = 190, LEFT_W = 714, ROW1 = 292, ROW2 = 300, STRIP = 84, LINE = 23 };
static NSString *const injury_kr[] = { @"-", @"매우 튼튼", @"매우 튼튼", @"튼튼", @"튼튼", @"보통", @"보통", @"약함", @"약함", @"매우 약함", @"매우 약함", @"매우 약함" };

enum { T_SEASON, T_GROWTH, T_PAY, T_PERSON, TABS, S_FIELD = 0, S_BALLS, S_PITCHES };   // tabs; what the second table of the first tab shows
static const CGFloat TABLE_Y = TOP + ROW1 + GAP + ROW2 + GAP, HEAD_H = 46, TITLE_H = 22, MIN_CANVAS = TABLE_Y + HEAD_H + 2 * (TITLE_H + LINE) + 7.5 * LINE + 20 + PAD;
// The records of the chosen tab: only this part of the window scrolls.
@interface RecordRows : NSView
@property(nonatomic, copy) NSArray<NSArray *> *cols;               // title, width, @YES: a plus is good and a minus bad
@property(nonatomic, copy) NSArray<NSArray<NSString *> *> *rows;
@property(nonatomic, copy) NSString *empty;
@property(nonatomic) CGFloat k;                                    // widths times this
@end
static void record_row(NSArray<NSArray *> *cols, NSArray<NSString *> *row, CGFloat x, CGFloat y, CGFloat k) {   // row nil: the titles
    NSUInteger j = 0;
    for (NSArray *c in cols) {
        CGFloat w = [c[1] doubleValue] * k; NSString *s = row ? row[j] : c[0]; double v = s.doubleValue;
        NSColor *ink = !row ? N_MUTED : c.count > 2 && v ? (v > 0 ? N_GOOD : N_BAD) : N_INK;
        text(s, NSMakeRect(x, y, w - 8, 18), row ? 12.5 : 11.5, row ? NSFontWeightRegular : NSFontWeightMedium, ink, NSTextAlignmentLeft); x += w; j++;
    }
}
@implementation RecordRows
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    for (NSInteger i = 0; i < (NSInteger)self.rows.count; i++) {
        CGFloat y = i * LINE; if (y > NSMaxY(dirty) || y + LINE < NSMinY(dirty)) continue;
        if (i % 2) { [[N_TRACK colorWithAlphaComponent:.45] setFill]; NSRectFillUsingOperation(NSMakeRect(0, y, self.bounds.size.width, LINE), NSCompositingOperationSourceOver); }
        record_row(self.cols, self.rows[(NSUInteger)i], 15, y + 3, self.k);
    }
    if (!self.rows.count) text(self.empty, NSMakeRect(15, 8, self.bounds.size.width - 30, 18), 12.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
}
@end

@interface ProfileCanvas : NSView
@property(nonatomic, strong) NSScrollView *scroll, *scroll2;
@property(nonatomic, strong) RecordRows *records, *records2;   // the first tab shows two tables, one above the other
@property(nonatomic) NSInteger second;
@property(nonatomic, copy) NSString *training; @property(nonatomic) double trainingGain;   // best development lab program, nil: none or not mine
@property(nonatomic, copy) NSString *price, *priceWorth;   // what his club would take for him, another club's man
- (void)layoutRecords;
- (void)tips;
- (void)showRecords:(BOOL)top;              // fill the table of the chosen tab; top: back to its first row
@property(nonatomic) NSInteger tab, span;   // tab: the bottom table; span: months of growth shown, 0 all
@property(nonatomic) BOOL hidden_;          // personality and durability covered
@property(nonatomic, strong) NSImage *photo;
@property(nonatomic) NSInteger index, count;
- (Profile *)profile;
@end
@implementation ProfileCanvas { Profile P; }
- (Profile *)profile { return &P; }
- (BOOL)isFlipped { return YES; }
- (void)header {
    pill(NSMakeRect(PAD, 12, CW - 2 * PAD, 48), 10, N_CARD, N_EDGE);
    pill(NSMakeRect(PAD + 12, 23, 40, 26), 6, N_NOW, nil);
    text(short_pos(&P), NSMakeRect(PAD + 12, 27, 40, 20), 13, NSFontWeightBold, N_PAGE, NSTextAlignmentCenter);
    CGFloat x = PAD + 64; x += text(S(P.name), NSMakeRect(x, 22, 380, 28), 20, NSFontWeightBold, N_INK, NSTextAlignmentLeft) + 10;
    if (P.number) x += text([NSString stringWithFormat:@"#%d", P.number], NSMakeRect(x, 28, 50, 20), 14, NSFontWeightMedium, N_MUTED, NSTextAlignmentLeft) + 14;
    NSMutableArray *bits = [NSMutableArray arrayWithObjects:S(P.team), [NSString stringWithFormat:@"%d세", P.age],
                            [NSString stringWithFormat:@"%@투%@타", hand(P.throws_), hand(P.bats)], nil];
    if (P.nation[0]) [bits addObject:S(P.nation)];
    text([bits componentsJoinedByString:@"  ·  "], NSMakeRect(x, 28, 1000 - x, 20), 13.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
    if (self.count > 1) text([NSString stringWithFormat:@"%ld / %ld", (long)self.index + 1, (long)self.count], NSMakeRect(CW - PAD - 158, 28, 60, 20), 13, NSFontWeightMedium, N_MUTED, NSTextAlignmentCenter);
}
- (void)side {
    CGFloat h = ROW1 + GAP + ROW2, x = PAD, w = SIDE_W; pill(NSMakeRect(x, TOP, w, h), 10, N_CARD, N_EDGE);
    draw_photo(self.photo, NSMakeRect(x + 20, TOP + 14, 150, 176), 10);
    CGFloat y = TOP + 198;   // stars: the 20-80 scale spread over five
    for (int i = 0; i < 5; i++) {
        double fill = fmax(0, fmin(1, (P.ovr - 20) / 12.0 - i));
        NSImage *st = [NSImage imageWithSystemSymbolName:fill >= .75 ? @"star.fill" : fill >= .25 ? @"star.leadinghalf.filled" : @"star" accessibilityDescription:nil];
        st = [st imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightRegular]];
        NSImage *tinted = [NSImage imageWithSize:st.size flipped:NO drawingHandler:^BOOL(NSRect r) { [st drawInRect:r]; [N_POT set]; NSRectFillUsingOperation(r, NSCompositingOperationSourceAtop); return YES; }];
        [tinted drawInRect:NSMakeRect(x + 41 + i * 22, y, 19, 18) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    }
    y += 26;
    for (int k = 0; k < 2; k++) {
        int v = k ? P.pot : P.ovr; CGFloat cx = x + 18 + k * 84;
        pill(NSMakeRect(cx, y, 70, 58), 8, [tier(v) colorWithAlphaComponent:.16], [tier(v) colorWithAlphaComponent:.5]);
        text(k ? @"POT" : @"OVR", NSMakeRect(cx, y + 5, 70, 14), 10.5, NSFontWeightSemibold, N_MUTED, NSTextAlignmentCenter);
        text(@(v).stringValue, NSMakeRect(cx, y + 18, 70, 36), 27, NSFontWeightBold, tier(v), NSTextAlignmentCenter);
    }
    text(@"→", NSMakeRect(x + 87, y + 18, 16, 20), 13, NSFontWeightMedium, N_MUTED, NSTextAlignmentCenter);
    y += 64; text([NSString stringWithFormat:@"🔍 스카우트 평가 · %@ 기준", profile_scale_name()], NSMakeRect(x, y, w, 16), 10.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentCenter); y += 24;
    int lv = injury_level(P.prone);
    NSArray *rows = @[ @[@"체격", P.height ? [NSString stringWithFormat:@"%dcm / %dkg", P.height, P.weight] : @"-"], @[@"내구도", self.hidden_ ? @"••••" : injury_kr[lv]], @[@"연봉", P.salary ? money_m(P.salary) : @"-"],
                       @[@"잔여 계약", P.years_left > 0 ? [NSString stringWithFormat:@"%d년", P.years_left] : @"없음"], @[@"서비스 타임", [NSString stringWithFormat:@"%d년", P.service]] ];
    for (NSArray *r in rows) {
        [N_EDGE setFill]; NSRectFill(NSMakeRect(x + 14, y, w - 28, 1));
        text(r[0], NSMakeRect(x + 14, y + 11, 80, 16), 11.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
        text(r[1], NSMakeRect(x + 76, y + 10, w - 90, 18), 12.5, NSFontWeightSemibold, N_INK, NSTextAlignmentRight); y += 42;
    }
}
- (void)grade:(const ProfileGrade *)g named:(NSString *)name at:(CGFloat)y in:(NSRect)r key:(BOOL)key sub:(BOOL)sub faded:(BOOL)faded {
    if (key) { pill(NSMakeRect(r.origin.x - 4, y - 4, r.size.width + 8, 25), 5, [N_GOOD colorWithAlphaComponent:.14], nil); pill(NSMakeRect(r.origin.x - 4, y - 4, 3, 25), 1.5, N_GOOD, nil); }
    text(sub ? [@"└ " stringByAppendingString:name] : name, NSMakeRect(r.origin.x + (sub ? 12 : 4), y, r.size.width - 70, 18), sub ? 12 : 12.5, NSFontWeightMedium, faded || sub ? N_MUTED : N_INK, NSTextAlignmentLeft);
    CGFloat right = NSMaxX(r) - 2; NSString *pot = g->pot ? @(g->pot).stringValue : nil;
    if (pot) { text(pot, NSMakeRect(right - 24, y, 24, 18), 13, NSFontWeightBold, tier(g->pot), NSTextAlignmentRight); text(@"/", NSMakeRect(right - 34, y, 10, 18), 12, NSFontWeightRegular, N_MUTED, NSTextAlignmentCenter); right -= 34; }
    text(g->cur ? @(g->cur).stringValue : @"-", NSMakeRect(right - 24, y, 24, 18), 13, NSFontWeightBold, [tier(g->cur) colorWithAlphaComponent:faded ? .55 : 1], NSTextAlignmentRight);
}
- (void)radar:(NSRect)r {
    CGFloat cx = NSMidX(r), cy = NSMinY(r) + 118, R = 76;
    NSPoint (^at)(int, double) = ^NSPoint(int i, double v) { double a = -M_PI / 2 + i * M_PI / 3; return NSMakePoint(cx + cos(a) * R * v, cy + sin(a) * R * v); };
    for (int k = 1; k <= 4; k++) {
        NSBezierPath *g = [NSBezierPath bezierPath]; for (int i = 0; i < PF_RADAR; i++) i ? [g lineToPoint:at(i, k / 4.0)] : [g moveToPoint:at(i, k / 4.0)];
        [g closePath]; [N_EDGE setStroke]; g.lineWidth = 1; [g stroke];
    }
    for (int pass = 0; pass < 2; pass++) {   // potential dashed, then today
        NSBezierPath *g = [NSBezierPath bezierPath];
        for (int i = 0; i < PF_RADAR; i++) {
            int v = pass ? P.radar[i].cur : MAX(P.radar[i].pot, P.radar[i].cur); NSPoint q = at(i, fmax(.03, scale20(v)));
            i ? [g lineToPoint:q] : [g moveToPoint:q];
        }
        [g closePath]; g.lineWidth = pass ? 2 : 1.5; g.lineJoinStyle = NSLineJoinStyleRound;
        if (pass) { [[N_NOW colorWithAlphaComponent:.25] setFill]; [g fill]; [N_NOW setStroke]; }
        else { CGFloat d[] = { 4, 3 }; [g setLineDash:d count:2 phase:0]; [N_POT setStroke]; }
        [g stroke];
    }
    for (int i = 0; i < PF_RADAR; i++) {
        NSPoint q = at(i, 1.24);
        text(S(P.radar[i].name), NSMakeRect(q.x - 34, q.y - 14, 68, 14), 11, NSFontWeightMedium, N_MUTED, NSTextAlignmentCenter);
        text(P.radar[i].cur ? @(P.radar[i].cur).stringValue : @"-", NSMakeRect(q.x - 34, q.y - 1, 68, 16), 12, NSFontWeightBold, tier(P.radar[i].cur), NSTextAlignmentCenter);
    }
    text(@"실선=현재 · 점선=포텐", NSMakeRect(r.origin.x, r.origin.y - 8, r.size.width, 14), 10, NSFontWeightRegular, N_MUTED, NSTextAlignmentCenter);
}
- (void)field:(NSRect)r {
    if (P.pitcher) {
        CGFloat y = r.origin.y + 8;
        for (int s = 11; s <= 12; s++) {
            text(s == 11 ? @"선발로 뛸 때" : @"불펜으로 뛸 때", NSMakeRect(r.origin.x, y + 1, 120, 18), 13, NSFontWeightMedium, N_INK, NSTextAlignmentLeft);
            bar(NSMakeRect(r.origin.x, y + 26, r.size.width, 9), scale20(P.at[s]), tier(P.at[s])); chip(P.at[s], NSMaxX(r) - 30, y); y += 58;
        }
        int stamina = P.body[0].cur; bool enough = starter_eligible(stamina);
        text([NSString stringWithFormat:@"체력 %d · 선발 기준 %d %@", stamina, STARTER_STAMINA, enough ? @"충족" : @"미달"], NSMakeRect(r.origin.x, y, r.size.width, 16), 11.5, NSFontWeightSemibold, enough ? N_GOOD : N_BAD, NSTextAlignmentLeft);
        [self duty:[NSString stringWithFormat:@"%@ (%@)", [self standing], suits_rotation(stamina, P.at[11], P.at[12]) ? @"선발이 알맞아요" : @"불펜이 알맞아요"] in:NSMakeRect(r.origin.x, NSMaxY(r) - 56, r.size.width, 46)];
        return;
    }
    static const struct { double x, y; } at[11] = { {0,0},{0,0},{.5,.93},{.83,.62},{.67,.43},{.17,.62},{.33,.43},{.14,.24},{.5,.09},{.86,.24},{.86,.93} };
    NSRect f = NSMakeRect(r.origin.x, r.origin.y, r.size.width, 176); CGFloat hx = NSMidX(f), hy = NSMaxY(f) - 10, R = 152;
    NSBezierPath *g = [NSBezierPath bezierPath]; [g moveToPoint:NSMakePoint(hx, hy)];
    [g appendBezierPathWithArcWithCenter:NSMakePoint(hx, hy) radius:R startAngle:214 endAngle:326 clockwise:NO]; [g closePath];
    [NSGraphicsContext saveGraphicsState]; NSRectClip(f);
    [tone(TONE_GRASS) setFill]; [g fill]; [tone(TONE_GRASS_EDGE) setStroke]; g.lineWidth = 1; [g stroke];
    NSBezierPath *d = [NSBezierPath bezierPath]; [d moveToPoint:NSMakePoint(hx, hy)]; [d lineToPoint:NSMakePoint(hx + 46, hy - 46)]; [d lineToPoint:NSMakePoint(hx, hy - 92)]; [d lineToPoint:NSMakePoint(hx - 46, hy - 46)]; [d closePath];
    [tone(TONE_DIRT) setFill]; [d fill]; [tone(TONE_DIRT_EDGE) setStroke]; [d stroke];
    [NSGraphicsContext restoreGraphicsState];
    int best = 0;
    for (int s = 2; s <= 10; s++) {
        CGFloat x = f.origin.x + at[s].x * f.size.width, y = f.origin.y + at[s].y * f.size.height; bool ok = P.trained[s]; int v = P.at[s];
        NSRect c = NSMakeRect(x - 15, y - 15, 30, 30); NSColor *t = ok ? tier(v) : C_FAINT;
        pill(c, 15, N_PAGE, nil); pill(c, 15, [t colorWithAlphaComponent:ok ? .3 : .25], t);
        if (s == P.pos) pill(NSInsetRect(c, -3, -3), 18, nil, N_INK);
        text(ok && v ? @(v).stringValue : @"-", NSMakeRect(x - 15, y - 8, 30, 16), 12, NSFontWeightBold, ok ? N_INK : N_MUTED, NSTextAlignmentCenter);
        if (ok && s <= 9 && v > (best ? P.at[best] : 0)) best = s;
    }
    [self duty:[NSString stringWithFormat:@"%@ (%@)", [self standing], spot_short(best ? best : P.pos, 0)] in:NSMakeRect(r.origin.x, NSMaxY(f) + 10, r.size.width, 46)];
}
- (NSString *)standing {   // what he is to his club now: from his own season
    const ProfileSeason *q = P.split; static ClubLine c[CLUB_MAX]; int n = g_solo_db() ? club_lines(c, CLUB_MAX) : 0, games = 0; for (int i = 0; i < n; i++) games = MAX(games, c[i].g);
    if (!q->level || q->level != 1) return q->level ? @"마이너" : @"기록 없음";
    if (P.pitcher) return P.role == 11 ? @"1군 선발" : P.role == 13 ? @"1군 마무리" : @"1군 불펜";
    return !games || q->pa >= 2 * games ? @"1군 주전" : @"1군 백업";
}
- (void)duty:(NSString *)t in:(NSRect)r {
    pill(r, 7, [N_NOW colorWithAlphaComponent:.1], [N_NOW colorWithAlphaComponent:.35]);
    text(@"추천 보직 · 역할", NSMakeRect(r.origin.x + 10, r.origin.y + 6, r.size.width - 20, 14), 10.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
    text([@"ⓘ " stringByAppendingString:t], NSMakeRect(r.origin.x + 10, r.origin.y + 21, r.size.width - 20, 18), 13, NSFontWeightBold, N_INK, NSTextAlignmentLeft);
}
- (void)rowOne {
    CGFloat x = PAD + SIDE_W + GAP, y0 = TOP; CGFloat w[] = { 250, 240, 200, 220, 0 }; w[4] = CW - PAD - x - 4 * GAP - 910;
    NSRect r = card(x, y0, w[0], ROW1, P.pitcher ? @"⚾️ 투구 능력치 (현재 / 포텐)" : @"🏏 타격 능력치 (현재 / 포텐)"); CGFloat y = r.origin.y + 4;
    static NSString *const bn[] = { @"컨택 (CON)", @"삼진 회피 (AvK)", @"BABIP", @"갭파워 (GAP)", @"홈런 파워 (POW)", @"선구안 (EYE)" }, *const pn[] = { @"구위 (STU)", @"제구 (CON)", @"무브먼트 (MOV)", @"피홈런 억제 (HRA)", @"피BABIP" };
    for (int i = 0; i < P.nmain; i++) { bool sub = P.pitcher ? i >= 3 : i == 1 || i == 2; [self grade:&P.main[i] named:P.pitcher ? pn[i % 5] : bn[i % 6] at:y in:r key:P.pitcher ? i < 3 : i == 0 || i > 3 sub:sub faded:NO]; y += 31; }
    text([NSString stringWithFormat:@"%@ 1군 평균이 50 · 20–80 척도", profile_scale_name()], NSMakeRect(r.origin.x, NSMaxY(r) - 12, r.size.width, 14), 10, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
    x += w[0] + GAP; r = card(x, y0, w[1], ROW1, P.pitcher ? @"🎯 구종 (현재 / 포텐)" : @"🧤 수비 세부 능력치 (20-80)"); y = r.origin.y + 2;
    for (int i = 0; i < P.nside; i++) { [self grade:&P.side[i] named:S(P.side[i].name) at:y in:r key:NO sub:NO faded:P.side[i].idle]; y += P.nside > 10 ? 20 : 24; }
    x += w[1] + GAP; r = card(x, y0, w[2], ROW1, P.pitcher ? @"⚡️ 체력 · 스플릿" : @"⚡️ 주루 · 스플릿 · 타구"); y = r.origin.y + 4;
    for (int i = 0; i < P.nbody; i++) { [self grade:&P.body[i] named:!i ? (P.pitcher ? @"체력 (STA)" : @"주력 (SPD)") : S(P.body[i].name) at:y in:r key:!i sub:NO faded:NO]; y += 30; }
    ProfileGrade v[2] = { { "", P.vs_r, 0, 0, false }, { "", P.vs_l, 0, 0, false } };
    for (int i = 0; i < 2; i++) { [self grade:&v[i] named:P.pitcher ? (i ? @"vs 좌타 투구" : @"vs 우타 투구") : (i ? @"vs 좌투 타격" : @"vs 우투 타격") at:y in:r key:NO sub:NO faded:NO]; y += 30; }
    text(P.pitcher ? @"투수 수비 RAA" : @"주포지션 수비 RAA", NSMakeRect(r.origin.x + 4, y, 130, 18), 12.5, NSFontWeightMedium, N_INK, NSTextAlignmentLeft);
    text(num(P.raa, @"%+.1f"), NSMakeRect(r.origin.x + 100, y, r.size.width - 102, 18), 13, NSFontWeightBold, P.raa > 0 ? N_GOOD : P.raa < 0 ? N_BAD : N_INK, NSTextAlignmentRight);
    x += w[2] + GAP; [self radar:card(x, y0, w[3], ROW1, @"🔷 6각형 능력치 레이더")];
    x += w[3] + GAP; [self field:card(x, y0, w[4], ROW1, P.pitcher ? @"📍 보직 적성" : @"📍 포지션 적성 맵")];
}
- (int)grades:(const ProfileGrade **)out {   // every rating his job uses
    int n = 0;
    for (int i = 0; i < P.nmain; i++) out[n++] = &P.main[i];
    for (int i = 0; i < P.nside; i++) if (!P.side[i].idle) out[n++] = &P.side[i];
    for (int i = 0; i < P.nbody; i++) out[n++] = &P.body[i];
    return n;
}
static NSString *score_word(int v) { return v >= 65 ? @"특급" : v >= 55 ? @"우수" : v >= 45 ? @"준수" : v >= 35 ? @"아쉬움" : v > 0 ? @"약함" : @"-"; }
- (void)rowTwo {
    CGFloat x = PAD + SIDE_W + GAP, y0 = TOP + ROW1 + GAP, half = (LEFT_W - GAP) / 2, h = ROW2 - STRIP - GAP;
    const ProfileGrade *all[32]; int n = [self grades:all];
    NSRect r = card(x, y0, half, h, @"📊 리그 내 수준"); CGFloat y = r.origin.y + 4;
    const ProfileGrade *lv[5]; NSString *ln[5]; int nl = 0;
    if (P.pitcher) { for (int i = 0; i < 3; i++) { lv[nl] = &P.main[i]; ln[nl++] = S(P.main[i].name); } lv[nl] = &P.body[0]; ln[nl++] = @"체력"; lv[nl] = &P.radar[4]; ln[nl++] = @"주무기"; }
    else { static const int at[] = { 0, 4, 5 }; NSString *const nm[] = { @"컨택", @"파워", @"선구" }; for (int i = 0; i < 3; i++) { lv[nl] = &P.main[at[i]]; ln[nl++] = nm[i]; } lv[nl] = &P.body[0]; ln[nl++] = @"주력"; lv[nl] = &P.radar[4]; ln[nl++] = @"수비력"; }
    for (int i = 0; i < nl; i++) {
        int top = lv[i]->top; if (!top && i == 4) { int sum = 0, k = 0; for (int j = 0; j < P.nside; j++) if (!P.side[j].idle && P.side[j].top) { sum += P.side[j].top; k++; } top = k ? sum / k : 0; }   // fielding: his position's ratings together
        NSColor *c = !top ? N_MUTED : top <= 25 ? tone(TONE_TOP) : top <= 40 ? C_ORANGE : top <= 60 ? C_SLATE : tone(TONE_LOW);
        text(ln[i], NSMakeRect(r.origin.x, y, 60, 18), 12.5, NSFontWeightSemibold, N_INK, NSTextAlignmentLeft);
        bar(NSMakeRect(r.origin.x + 62, y + 5, r.size.width - 192, 9), top ? (101 - top) / 100.0 : 0, c);
        text(top ? [NSString stringWithFormat:@"상위 %d%% · %@", top, S(grade_word(top))] : @"-", NSMakeRect(NSMaxX(r) - 124, y, 124, 18), 12, NSFontWeightSemibold, c, NSTextAlignmentRight); y += 26;
    }
    text([NSString stringWithFormat:@"%@ %@ 대비", profile_scale_name(), P.pitcher ? @"투수" : @"야수"], NSMakeRect(r.origin.x, NSMaxY(r) - 8, 160, 14), 10, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
    text(@"빨강=최상위 · 파랑=하위권", NSMakeRect(NSMaxX(r) - 180, NSMaxY(r) - 8, 180, 14), 10, NSFontWeightRegular, N_MUTED, NSTextAlignmentRight);

    x += half + GAP; r = card(x, y0, half, h, @"🎯 좌우 상성 · 추천 오프시즌 훈련"); y = r.origin.y - 2; int gap = P.vs_r - P.vs_l;
    NSString *foe[2] = { P.pitcher ? @"우타자" : @"우투수", P.pitcher ? @"좌타자" : @"좌투수" };
    pill(NSMakeRect(r.origin.x, y, r.size.width, 24), 6, [N_POT colorWithAlphaComponent:.14], [N_POT colorWithAlphaComponent:.4]);
    text(abs(gap) < 5 ? @"⚡️ 좌우를 크게 가리지 않아요" : [NSString stringWithFormat:@"⚡️ %@에게 더 강함 (+%d 우위%@)", foe[gap < 0], abs(gap), P.pitcher || abs(gap) < 10 ? @"" : @" · 반대 손 선발 때 플래툰 고려"], NSMakeRect(r.origin.x + 8, y + 4, r.size.width - 16, 16), 12, NSFontWeightSemibold, N_POT, NSTextAlignmentLeft); y += 30;
    for (int k = 0; k < 2; k++) {
        CGFloat bw = (r.size.width - 10) / 2, bx = r.origin.x + k * (bw + 10); int v = k ? P.vs_l : P.vs_r;
        pill(NSMakeRect(bx, y, bw, 56), 7, N_PAGE, N_EDGE); text([foe[k] stringByAppendingString:@" 상대"], NSMakeRect(bx + 10, y + 5, bw - 20, 14), 10.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
        text([NSString stringWithFormat:@"%d점 (%@)", v, score_word(v)], NSMakeRect(bx + 10, y + 19, bw - 20, 18), 13.5, NSFontWeightBold, N_INK, NSTextAlignmentLeft);
        const ProfileSeason *q = &P.split[k + 1];
        text(P.pitcher ? (q->pit.outs ? [NSString stringWithFormat:@"올해 WHIP %@ · K/9 %@", num(pit_rate(&q->pit).whip, @"%.2f"), num(pit_rate(&q->pit).k9, @"%.1f")] : @"올해 기록 없음") : isnan(P.xobp[k]) ? [@"올해 OPS " stringByAppendingString:rate3(k ? P.ops_l : P.ops_r)] : [NSString stringWithFormat:@"예상 출루 %@ · 장타 %@", rate3(P.xobp[k]), rate3(P.xslg[k])],
             NSMakeRect(bx + 10, y + 38, bw - 16, 14), 10.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
    }
    y += 61;
    if (!P.pitcher && P.ground[0]) text([NSString stringWithFormat:@"플레이 성향: %@ 많음 · 땅볼 %@ · 뜬공 %@", P.balls_word[0] ? S(P.balls_word) : @"-", S(P.ground), S(P.fly)], NSMakeRect(r.origin.x, y, r.size.width, 15), 11, NSFontWeightMedium, N_NOW, NSTextAlignmentLeft);
    y += 19; NSRect t = NSMakeRect(r.origin.x, y, r.size.width, NSMaxY(r) + 6 - y); pill(t, 7, [N_NOW colorWithAlphaComponent:.09], [N_NOW colorWithAlphaComponent:.35]);
    const ProfileGrade *grow = NULL; for (int i = 0; i < n; i++) if (all[i]->pot > all[i]->cur && (!grow || all[i]->pot - all[i]->cur > grow->pot - grow->cur)) grow = all[i];
    if (self.price) {   // the names need the whole width: two lines
        text(@"🔁 영입 대가 (게임 평결 기준)", NSMakeRect(t.origin.x + 10, y + 4, t.size.width - 120, 16), 11, NSFontWeightSemibold, N_MUTED, NSTextAlignmentLeft);
        if (self.priceWorth) text(self.priceWorth, NSMakeRect(NSMaxX(t) - 112, y + 4, 102, 16), 11, NSFontWeightSemibold, N_MUTED, NSTextAlignmentRight);
        text(self.price, NSMakeRect(t.origin.x + 10, y + t.size.height - 21, t.size.width - 20, 17), 11, NSFontWeightSemibold, N_INK, NSTextAlignmentLeft);
    } else text(self.training ? [@"🧪 ★ " stringByAppendingString:self.training] : grow ? [NSString stringWithFormat:@"🌱 %@ %d → %d까지 자랄 수 있어요", S(grow->name), grow->cur, grow->pot] : @"🌳 남은 성장 여지가 없어요", NSMakeRect(t.origin.x + 10, y + (t.size.height - 18) / 2, t.size.width - 120, 18), 12, NSFontWeightSemibold, N_INK, NSTextAlignmentLeft);
    if (self.training && !self.price) text([NSString stringWithFormat:@"최대 WAR +%.1f", self.trainingGain], NSMakeRect(NSMaxX(t) - 112, y + (t.size.height - 18) / 2, 102, 18), 12, NSFontWeightSemibold, N_GOOD, NSTextAlignmentRight);

    x = PAD + SIDE_W + GAP; y = y0 + h + GAP; NSRect q = NSMakeRect(x, y, LEFT_W, STRIP); pill(q, 10, [N_POT colorWithAlphaComponent:.06], [N_POT colorWithAlphaComponent:.4]);
    int work = P.persona[1], wit = P.persona[2], greed = P.persona[5];
    text([NSString stringWithFormat:@"🔒 히든 성격 · 사기 · 내구도%@", self.hidden_ ? @"" : work >= 121 && wit >= 121 ? @" — 🔥 모범생(육성 유리)" : work <= 80 ? @" — 🐢 훈련에 소홀한 편" : greed >= 121 ? @" — 💸 재계약이 비싼 편" : @""], NSMakeRect(x + 14, y + 8, 420, 17), 12.5, NSFontWeightSemibold, N_POT, NSTextAlignmentLeft);
    text(@"항목에 마우스를 올리면 0–200 원본 수치", NSMakeRect(NSMaxX(q) - 264, y + 9, 250, 15), 10, NSFontWeightRegular, N_MUTED, NSTextAlignmentRight);
    for (int i = 0; i < 8; i++) {
        NSRect c = [self trait:i]; bool mood = i == 6; NSString *name = i < PF_PERSONA ? (i == 5 ? @"탐욕" : S(profile_persona[i])) : mood ? @"사기" : @"내구도";
        int step = i < PF_PERSONA ? persona_step(P.persona[i]) : mood ? (P.mood < 0 ? 2 : P.mood >= 6 ? 4 : P.mood > 3 ? 3 : P.mood == 3 ? 2 : P.mood == 2 ? 1 : 0) : 4 - (injury_level(P.prone) - 1) * 4 / 10;
        NSString *word = self.hidden_ ? @"••" : i < PF_PERSONA ? S(persona_word(P.persona[i])) : mood ? (P.morale[0] ? S(P.morale) : @"-") : injury_kr[injury_level(P.prone)];
        int good = i == 5 ? 4 - step : step; NSColor *k = self.hidden_ || good == 2 ? N_INK : good > 2 ? N_GOOD : good == 1 ? N_POT : N_BAD;
        CGFloat nw = text(name, NSMakeRect(c.origin.x, c.origin.y, 70, 18), 12, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
        text(word, NSMakeRect(c.origin.x + nw + 8, c.origin.y, c.size.width - nw - 8, 18), 12.5, NSFontWeightBold, k, NSTextAlignmentLeft);
    }

    x = PAD + SIDE_W + GAP + LEFT_W + GAP; CGFloat wide = CW - PAD - x, sw = (wide - GAP) / 2; enum { NOTES = 118 };
    for (int k = 0; k < 2; k++) {
        NSRect b = NSMakeRect(x + k * (sw + GAP), y0, sw, NOTES); NSColor *c = k ? N_BAD : N_GOOD; pill(b, 10, [c colorWithAlphaComponent:.09], [c colorWithAlphaComponent:.45]);
        text(k ? @"⚠️ 단점 · 주의" : @"✅ 스카우트 강점", NSMakeRect(b.origin.x + 12, b.origin.y + 8, sw - 24, 17), 12.5, NSFontWeightSemibold, c, NSTextAlignmentLeft);
        NSArray<NSString *> *lines = [self notes:k from:all count:n]; CGFloat yy = b.origin.y + 29;
        for (NSString *s in lines) { CGFloat got = wrap([@"• " stringByAppendingString:s], b.origin.x + 12, yy, sw - 22, 10.5, N_INK); yy += got + 3; if (yy > NSMaxY(b) - 16) break; }
        if (!lines.count) wrap(k ? @"• 치명적인 약점이 감지되지 않음" : @"• 리그 상위권에 드는 무기가 아직 없음", b.origin.x + 12, yy, sw - 22, 10.5, N_MUTED);
    }
    [self growth:card(x, y0 + NOTES + GAP, wide, ROW2 - NOTES - GAP, @"📈 포텐셜 · OVR 성장 추이")];
}
- (NSRect)trait:(int)i { return NSMakeRect(PAD + SIDE_W + GAP + 16 + i % 4 * (LEFT_W - 20) / 4.0, TOP + ROW1 + GAP + ROW2 - STRIP + 33 + i / 4 * 24, (LEFT_W - 40) / 4.0, 18); }
- (NSArray<NSString *> *)notes:(BOOL)bad from:(const ProfileGrade **)all count:(int)n {   // sentences from his own numbers
    NSMutableArray *a = [NSMutableArray array]; bool done[32] = { false };
    static NSDictionary *why; if (!why) why = @{ @"컨택": @"꾸준한 고타율 생산성", @"삼진 회피": @"쉽게 물러나지 않는 타석", @"BABIP": @"질 좋은 타구", @"갭 파워": @"장타로 이어지는 라인드라이브", @"파워": @"한 방을 갖춘 장타력", @"선구안": @"볼넷으로 만드는 출루", @"주력": @"넓은 주루 범위", @"도루 능력": @"한 베이스를 더 뺏는 발", @"주루 센스": @"실수 없는 주루",
        @"구위": @"삼진을 잡는 공", @"제구": @"볼넷을 내주지 않는 투구", @"무브먼트": @"장타 억제", @"피BABIP": @"약한 타구 유도", @"체력": @"긴 이닝 소화", @"구속": @"빠른 공", @"주자 견제": @"도루 억제" };
    while (a.count < 3) {
        int b = -1; for (int i = 0; i < n; i++) if (!done[i] && all[i]->top && (bad ? all[i]->top > 80 : all[i]->top <= 20) && (b < 0 || (bad ? all[i]->top > all[b]->top : all[i]->top < all[b]->top))) b = i;
        if (b < 0) break;
        done[b] = true; NSString *m = why[S(all[b]->name)];
        [a addObject:bad ? [NSString stringWithFormat:@"%@(%d) 리그 하위 %d%%", S(all[b]->name), all[b]->cur, MAX(1, 101 - all[b]->top)] : [NSString stringWithFormat:@"%@ %@(%d)%@", all[b]->top <= 10 ? @"엘리트" : @"플러스", S(all[b]->name), all[b]->cur, m ? [@" — " stringByAppendingString:m] : @""]];
    }
    if (!isnan(P.raa) && (bad ? P.raa <= -5 : P.raa >= 5)) [a addObject:[NSString stringWithFormat:@"%@ 수비(RAA %+.1f) — %@", bad ? @"마이너스" : @"플러스", P.raa, bad ? @"실점이 늘어나는 수비" : @"팀 실점 억제 기여"]];
    if (!self.hidden_) {
        int lv = injury_level(P.prone); if (bad ? lv >= 7 : lv <= 2 && lv) [a addObject:bad ? [NSString stringWithFormat:@"내구도 %@ — 결장 위험", injury_kr[lv]] : @"매우 튼튼함 — 장기 풀시즌 소화"];
        if (!bad && P.persona[1] >= 121 && P.persona[2] >= 121) [a addObject:@"높은 성실성/지능 — 육성에 유리"];
        if (bad && P.persona[5] >= 161) [a addObject:@"탐욕이 매우 높음 — 재계약 비용 주의"];
    }
    return a;
}
- (void)growth:(NSRect)r {
    NSRect g = NSMakeRect(r.origin.x + 24, r.origin.y + 4, r.size.width - 30, r.size.height - 34);
    double last = P.npoint ? P.point[P.npoint - 1].when : 0, from = self.span ? last - self.span / 12.0 : P.npoint ? P.point[0].when : 0;
    int a = 0; while (a < P.npoint - 1 && P.point[a].when < from) a++;
    int lo = 80, hi = 20; for (int i = a; i < P.npoint; i++) { lo = MIN(lo, MIN(P.point[i].ovr, P.point[i].pot)); hi = MAX(hi, MAX(P.point[i].ovr, P.point[i].pot)); }
    lo = lo / 10 * 10; hi = (hi + 9) / 10 * 10; if (hi <= lo) hi = lo + 10;
    for (int v = lo; v <= hi; v += 10) {
        CGFloat y = NSMaxY(g) - g.size.height * (v - lo) / (hi - lo); [N_EDGE setFill]; NSRectFill(NSMakeRect(g.origin.x, y, g.size.width, 1));
        text(@(v).stringValue, NSMakeRect(r.origin.x - 4, y - 7, 22, 14), 10.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentRight);
    }
    if (P.npoint - a >= 2) {
        double t0 = P.point[a].when, t1 = last;
        for (int k = 0; k < 2; k++) {
            NSBezierPath *l = [NSBezierPath bezierPath]; NSColor *c = k ? N_NOW : N_POT;
            for (int i = a; i < P.npoint; i++) {
                int v = k ? P.point[i].ovr : P.point[i].pot;
                NSPoint q = NSMakePoint(g.origin.x + 4 + (g.size.width - 8) * (P.point[i].when - t0) / (t1 - t0), NSMaxY(g) - g.size.height * (double)(v - lo) / (hi - lo));
                i > a ? [l lineToPoint:q] : [l moveToPoint:q];
                if (P.npoint - a <= 12) { [c setFill]; [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(q.x - 3, q.y - 3, 6, 6)] fill]; }
            }
            l.lineWidth = 2; l.lineJoinStyle = NSLineJoinStyleRound; [c setStroke]; [l stroke];
        }
        text([NSString stringWithFormat:@"%d", (int)t0], NSMakeRect(g.origin.x, NSMaxY(g) + 4, 60, 14), 10.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
        text([NSString stringWithFormat:@"%d", (int)t1], NSMakeRect(NSMaxX(g) - 60, NSMaxY(g) + 4, 60, 14), 10.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentRight);
    } else wrap(@"아직 기록이 한 번뿐이에요. 시즌이 지나면 선으로 이어져요.", g.origin.x + 8, NSMidY(g) - 16, g.size.width - 16, 12, N_MUTED);
    CGFloat y = NSMaxY(r) - 5;
    for (int k = 0; k < 2; k++) {
        CGFloat x = NSMidX(r) - 60 + k * 70; [(k ? N_POT : N_NOW) setFill]; NSRectFill(NSMakeRect(x, y + 6, 14, 3));
        text(k ? @"POT" : @"OVR", NSMakeRect(x + 19, y, 40, 14), 11, NSFontWeightMedium, N_MUTED, NSTextAlignmentLeft);
    }
}
- (CGFloat)split { return self.tab == T_SEASON ? floor((self.bounds.size.height - PAD - TABLE_Y - HEAD_H - 16) * .54) : 0; }   // height of the first of two tables
- (void)layoutRecords {
    CGFloat w = CW - 2 * PAD - 2, top = TABLE_Y + HEAD_H, end = self.bounds.size.height - PAD - 8; BOOL two = self.tab == T_SEASON; CGFloat cut = top + [self split];
    self.scroll.frame = NSMakeRect(PAD + 1, top + (two ? TITLE_H : 0) + LINE, w, (two ? cut : end) - top - (two ? TITLE_H : 0) - LINE);
    self.scroll2.hidden = !two; if (two) self.scroll2.frame = NSMakeRect(PAD + 1, cut + 8 + TITLE_H + LINE, w, end - cut - 8 - TITLE_H - LINE);
    for (NSScrollView *v in @[self.scroll, self.scroll2]) { RecordRows *r = v.documentView; r.frame = NSMakeRect(0, 0, v.contentSize.width, fmax(v.contentSize.height, LINE * r.rows.count)); }
}
- (void)table {
    pill(NSMakeRect(PAD, TABLE_Y, CW - 2 * PAD, self.bounds.size.height - PAD - TABLE_Y), 10, N_CARD, N_EDGE);
    for (int i = 0; i < (self.tab == T_SEASON ? 2 : 1); i++) {
        RecordRows *r = i ? self.records2 : self.records; NSScrollView *v = i ? self.scroll2 : self.scroll; CGFloat y = v.frame.origin.y - LINE;
        pill(NSMakeRect(PAD + 8, y - 2, CW - 2 * PAD - 16, LINE - 1), 4, [N_TRACK colorWithAlphaComponent:.8], nil); record_row(r.cols, nil, PAD + 16, y + 2, r.k);
        if (self.tab != T_SEASON) continue;
        static NSString *const second[] = { @"🧤 포지션별 수비 시즌 통계", @"💥 타구 기록 (스탯캐스트)", @"🎯 투구 기록 (스탯캐스트)" };
        text([NSString stringWithFormat:@"%@ (%lu행%@)", i ? second[self.second] : @"📅 전체 시즌 기록", (unsigned long)r.rows.count, i && self.second == S_FIELD ? @" · ZR 포함" : @""], NSMakeRect(PAD + 16, y - TITLE_H + 1, 500, 17), 12, NSFontWeightSemibold, N_NOW, NSTextAlignmentLeft);
        if (LINE * r.rows.count > v.contentSize.height + 1) text(@"스크롤하면 이전 시즌이 나와요", NSMakeRect(CW - PAD - 316, y - TITLE_H + 2, 300, 15), 10.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentRight);
    }
}
static NSString *innings(double ip) { int outs = (int)lround(ip * 3); return [NSString stringWithFormat:@"%d.%d", outs / 3, outs % 3]; }
- (void)show:(RecordRows *)r cols:(NSArray *)cols rows:(NSArray *)rows empty:(NSString *)empty {
    double total = 0, w = CW - 2 * PAD; for (NSArray *c in cols) total += [c[1] doubleValue];
    r.cols = cols; r.rows = rows; r.empty = empty; r.k = total > w - 100 || self.tab == T_SEASON ? (w - 48) / total : 1; r.needsDisplay = YES;
}
- (double)zrIn:(const ProfileSeason *)s {   // over the positions he played for that club
    double z = NAN; for (int i = 0; i < P.nfield; i++) if (P.field[i].year == s->year && P.field[i].level == s->level && !strcmp(P.field[i].team, s->team) && !isnan(P.field[i].zr)) z = isnan(z) ? P.field[i].zr : z + P.field[i].zr;
    return z;
}
- (void)showSecond {
    NSArray<NSArray *> *cols = @[]; NSMutableArray<NSArray *> *rows = [NSMutableArray array]; NSString *empty = @"", *spd = P.kmh ? @"km/h" : @"mph";
    if (self.second == S_FIELD) {
        cols = @[ @[@"연도", @56], @[@"팀", @190], @[@"리그", @190], @[@"포지션", @64], @[@"경기", @50], @[@"선발", @50], @[@"이닝", @64], @[@"TC", @48], @[@"PO", @48], @[@"A", @44], @[@"E", @40], @[@"DP", @44], @[@"수비율", @56], @[@"RF/9", @52],
                  @[@"도루 저지", @68], @[@"ZR", @54, @YES], @[@"프레이밍", @66, @YES], @[@"송구", @54, @YES], @[@"수비 득점", @70, @YES] ];
        for (int i = 0; i < P.nfield; i++) {
            const ProfileField *f = &P.field[i];
            [rows addObject:@[ @(f->year).stringValue, S(f->team), S(f->league), position_name(f->pos), @(f->g).stringValue, @(f->gs).stringValue, innings(f->ip), @(f->po + f->a + f->e).stringValue, @(f->po).stringValue, @(f->a).stringValue, @(f->e).stringValue, @(f->dp).stringValue,
                               rate3(f->pct), num(f->rf, @"%.2f"), num(f->caught, @"%.0f%%"), num(f->zr, @"%+.1f"), num(f->framing, @"%+.1f"), num(f->arm, @"%+.1f"), num(f->runs, @"%+.1f") ]];
        }
        empty = @"아직 수비 기록이 없어요.";
    } else if (self.second == S_BALLS) {
        cols = @[ @[@"연도", @56], @[@"팀", @190], @[@"리그", @190], @[P.pitcher ? @"맞은 타구" : @"타구", @64], @[[@"평균 타구속도 " stringByAppendingString:spd], @126], @[@"최고 속도", @70], @[@"발사각", @58], @[@"배럴", @58], @[@"강한 타구", @68],
                  @[@"땅볼", @56], @[@"뜬공", @56], @[@"라인드라이브", @84], @[@"당겨친 공", @66], @[@"xBA", @54], @[@"xSLG", @54], @[@"xwOBA", @58] ];
        for (int i = 0; i < P.nballs; i++) {
            const ProfileBalls *b = &P.balls[i]; NSString *(^pc)(double) = ^(double v) { return num(v, @"%.1f%%"); };
            [rows addObject:@[ @(b->year).stringValue, S(b->team), S(b->league), @(b->balls).stringValue, num(b->ev, @"%.1f"), num(b->ev_max, @"%.1f"), num(b->la, @"%.1f°"), pc(b->barrel), pc(b->hard), pc(b->gb), pc(b->fb), pc(b->ld), pc(b->pull), rate3(b->xba), rate3(b->xslg), rate3(b->xwoba) ]];
        }
        empty = @"이 선수의 타구 기록(스탯캐스트)이 아직 없어요.";
    } else if (self.second == S_PITCHES) {
        cols = @[ @[@"연도", @56], @[@"팀", @200], @[@"리그", @200], @[P.pitcher ? @"던진 공" : @"본 공", @70], @[[(P.pitcher ? @"직구 구속 " : @"상대 직구 ") stringByAppendingString:spd], @120], @[@"존 안 비율", @84], @[@"스윙", @66], @[@"헛스윙", @70], @[@"존 밖 스윙", @84],
                  @[@"직구 득점가치", @96, @YES], @[@"변화구", @70, @YES], @[@"체인지업류", @84, @YES], @[@"합계", @66, @YES] ];
        for (int i = 0; i < P.npitches; i++) {
            const ProfilePitches *q = &P.pitches[i]; NSString *(^pc)(double) = ^(double v) { return num(v, @"%.1f%%"); }, *(^rv)(double) = ^(double v) { return num(v, @"%+.1f"); };
            [rows addObject:@[ @(q->year).stringValue, S(q->team), S(q->league), @(q->pitches).stringValue, num(q->velo, @"%.1f"), pc(q->zone), pc(q->swing), pc(q->whiff), pc(q->chase), rv(q->rv_fast), rv(q->rv_break), rv(q->rv_off), rv(q->rv) ]];
        }
        empty = @"이 선수의 투구 기록(스탯캐스트)이 아직 없어요.";
    }
    [self show:self.records2 cols:cols rows:rows empty:empty];
}
- (void)showRecords:(BOOL)top {
    NSArray<NSArray *> *cols; NSMutableArray<NSArray *> *rows = [NSMutableArray array]; NSString *empty = @"";
    if (self.tab == T_SEASON) [self showSecond];
    if (self.tab == 0) {
        cols = P.pitcher ? @[ @[@"연도", @56], @[@"팀", @200], @[@"리그", @196], @[@"경기", @52], @[@"이닝", @64], @[@"승", @44], @[@"패", @44], @[@"세", @44], @[@"ERA", @60], @[@"ERA+", @60], @[@"FIP", @60], @[@"WHIP", @60], @[@"K/9", @60], @[@"BB/9", @60], @[@"탈삼진", @60], @[@"WAR", @56] ]
                         : @[ @[@"연도", @54], @[@"팀", @186], @[@"리그", @184], @[@"경기", @48], @[@"타석", @48], @[@"타율", @54], @[@"출루율", @56], @[@"장타율", @56], @[@"OPS", @56], @[@"OPS+", @54], @[@"wRC+", @54], @[@"wOBA", @56], @[@"BABIP", @58], @[@"홈런", @46], @[@"타점", @46], @[@"볼넷", @46], @[@"삼진", @46], @[@"도루", @46], @[@"ZR", @50, @YES], @[@"WAR", @50] ];
        for (int i = 0; i < P.nseason; i++) {
            const ProfileSeason *s = &P.season[i]; NSString *yr = @(s->year).stringValue, *war = num(s->war, @"%.1f");
            if (s->pitching) {
                PitRate q = pit_rate(&s->pit);
                [rows addObject:@[ yr, S(s->team), S(s->league), @(s->g).stringValue, [NSString stringWithFormat:@"%d.%d", s->pit.outs / 3, s->pit.outs % 3], @(s->w).stringValue, @(s->l).stringValue, @(s->s).stringValue,
                                   num(q.era, @"%.2f"), num(s->era_plus, @"%.0f"), num(s->fip, @"%.2f"), num(q.whip, @"%.2f"), num(q.k9, @"%.1f"), num(q.bb9, @"%.1f"), @(s->pit.k).stringValue, war ]];
            } else {
                BatRate q = bat_rate(&s->bat);
                [rows addObject:@[ yr, S(s->team), S(s->league), @(s->g).stringValue, @(s->pa).stringValue, rate3(q.avg), rate3(q.obp), rate3(q.slg), rate3(q.obp + q.slg), num(s->ops_plus, @"%.0f"), num(s->wrc_plus, @"%.0f"), rate3(s->woba), rate3(q.babip),
                                   @(s->bat.hr).stringValue, @(s->rbi).stringValue, @(s->bat.bb).stringValue, @(s->bat.k).stringValue, @(s->sb).stringValue, num([self zrIn:s], @"%+.1f"), war ]];
            }
        }
        empty = @"아직 시즌 기록이 없어요.";
    } else if (self.tab == T_GROWTH) {
        cols = @[ @[@"시점", @120], @[@"나이", @70], @[@"OVR", @80], @[@"POT", @80], @[@"OVR 변화", @100], @[@"POT 변화", @100] ];
        for (int i = P.npoint - 1; i >= 0; i--) {
            const ProfilePoint *q = &P.point[i]; int mo = (int)((q->when - floor(q->when)) * 12) + 1;
            [rows addObject:@[ i == P.npoint - 1 ? @"오늘" : [NSString stringWithFormat:@"%d년 %d월", (int)q->when, mo], [NSString stringWithFormat:@"%d세", q->age], @(q->ovr).stringValue, @(q->pot).stringValue,
                               i ? [NSString stringWithFormat:@"%+d", q->ovr - q[-1].ovr] : @"-", i ? [NSString stringWithFormat:@"%+d", q->pot - q[-1].pot] : @"-" ]];
        }
    } else if (self.tab == T_PAY) {
        cols = @[ @[@"시즌", @140], @[@"연봉", @140], @[@"구분", @400] ];
        static NSString *const opt[] = { @"보장", @"선수 옵션", @"팀 옵션", @"베스팅 옵션" };
        for (int i = 0; i < P.npay; i++) {
            const ProfilePay *q = &P.pay[i]; NSString *k = opt[q->option >= 0 && q->option <= 3 ? q->option : 0];
            [rows addObject:@[ [NSString stringWithFormat:@"%d%@", q->year, q->current ? @" (올해)" : @""], money_m(q->salary), q->extension ? [@"연장 계약 · " stringByAppendingString:k] : k ]];
        }
        if (P.npay) {
            [rows addObject:@[ @"트레이드 거부권", P.no_trade ? @"있음" : @"없음", @"" ]];
            [rows addObject:@[ @"마이너 옵션", [NSString stringWithFormat:@"%d회 사용", P.options], [NSString stringWithFormat:@"서비스 타임 %d년", P.service] ]];
        }
        empty = @"지금 맺은 계약이 없어요.";
    } else {
        cols = @[ @[@"항목", @140], @[@"값 (0–200)", @120], @[@"의미", @700] ];
        static NSString *const what[] = { @"높을수록 클럽하우스를 이끌어요", @"높을수록 훈련에 성실해요", @"높을수록 경기를 읽는 눈이 좋아요", @"높을수록 원소속팀과 다시 계약하기 쉬워요", @"높을수록 이기는 팀을 좋아해요", @"높을수록 돈을 더 따져요" };
        for (int i = 0; i < PF_PERSONA; i++) [rows addObject:@[ S(profile_persona[i]), self.hidden_ ? @"••" : @(P.persona[i]).stringValue, what[i] ]];
        [rows addObject:@[ @"부상 위험", self.hidden_ ? @"••" : @(P.prone).stringValue, self.hidden_ ? @"" : [NSString stringWithFormat:@"%@ · 게임의 11단계 중 %d단계 (낮을수록 튼튼)", injury_kr[injury_level(P.prone)], injury_level(P.prone)] ]];
    }
    [self show:self.records cols:cols rows:rows empty:empty]; [self layoutRecords];
    if (top) for (NSScrollView *v in @[self.scroll, self.scroll2]) [v.documentView scrollPoint:NSZeroPoint];
    self.needsDisplay = YES;
}
- (void)tips {   // the raw 0-200 values behind the words
    [self removeAllToolTips]; if (self.hidden_) return;
    for (int i = 0; i < 8; i++) if (i != 6) [self addToolTipRect:[self trait:i] owner:self userData:(void *)(intptr_t)i];
}
- (NSString *)view:(NSView *)v stringForToolTip:(NSToolTipTag)t point:(NSPoint)p userData:(void *)data {
    int i = (int)(intptr_t)data; return [NSString stringWithFormat:@"%@ %d / 200", i < PF_PERSONA ? S(profile_persona[i]) : @"부상 성향", i < PF_PERSONA ? P.persona[i] : P.prone];
}
- (void)drawRect:(NSRect)dirty {
    [N_PAGE setFill]; NSRectFill(dirty);
    [self header]; [self side]; [self rowOne]; [self rowTwo]; [self table];
}
@end

@interface ProfileWindow : NSObject <NSWindowDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) ProfileCanvas *canvas;
@property(nonatomic, strong) NSButton *previous, *next, *cover;
@property(nonatomic, strong) Choice *tabs, *span, *second;
@property(nonatomic, strong) NSPopUpButton *scale;
@property(nonatomic, copy) NSArray<NSNumber *> *ids;
@property(nonatomic) NSInteger at;
@end
@implementation ProfileWindow
- (instancetype)init {
    if (!(self = [super init])) return nil;
    self.canvas = [[ProfileCanvas alloc] initWithFrame:NSMakeRect(0, 0, CW, MIN_CANVAS)];
    NSRect screen = NSScreen.mainScreen ? NSScreen.mainScreen.visibleFrame : NSMakeRect(0, 0, CW, 1000);
    CGFloat k = fmin(1, fmin((screen.size.width - 40) / CW, (screen.size.height - 60) / MIN_CANVAS));
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, round(CW * k), round(MIN_CANVAS * k))
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                                backing:NSBackingStoreBuffered defer:NO];
    self.window.releasedWhenClosed = NO; self.window.delegate = self; self.window.contentMinSize = NSMakeSize(840, round(840 * MIN_CANVAS / CW));
    self.window.backgroundColor = N_PAGE;
    [self.window.contentView addSubview:self.canvas];
    for (int i = 0; i < 2; i++) {
        NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(PAD, TABLE_Y, 100, 100)]; sv.hasVerticalScroller = YES; sv.autohidesScrollers = YES; sv.scrollerStyle = NSScrollerStyleLegacy; sv.drawsBackground = NO; sv.borderType = NSNoBorder;
        RecordRows *r = [[RecordRows alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)]; sv.documentView = r; [self.canvas addSubview:sv]; if (i) { self.canvas.records2 = r; self.canvas.scroll2 = sv; } else { self.canvas.records = r; self.canvas.scroll = sv; }
    }
    self.previous = button(self.canvas, @"◀ 이전", NSMakeRect(CW - PAD - 232, 23, 70, 26), self, @selector(step:)); self.previous.tag = -1;
    self.next = button(self.canvas, @"다음 ▶", NSMakeRect(CW - PAD - 94, 23, 80, 26), self, @selector(step:)); self.next.tag = 1;
    self.previous.keyEquivalent = [NSString stringWithFormat:@"%C", (unichar)NSLeftArrowFunctionKey]; self.previous.keyEquivalentModifierMask = 0;
    self.next.keyEquivalent = [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey]; self.next.keyEquivalentModifierMask = 0;
    self.cover = check(self.canvas, @"🔒 히든 값 보기", NSMakeRect(CW - PAD - 366, 24, 122, 24), self, @selector(coverChanged:)); self.cover.state = NSControlStateValueOn; self.cover.contentTintColor = N_POT;
    self.tabs = [Choice choiceOf:@[@"📊 시즌 통계 · 스탯캐스트", @"📈 성장 추이(스냅샷)", @"💰 계약 · FA · 옵션", @"🧠 성격 · 클럽하우스", @"🕰 실제 커리어"] target:self action:@selector(tabChanged:)];
    self.tabs.frame = NSMakeRect(PAD + 12, TABLE_Y + 10, 760, 26); self.tabs.selectedSegment = 0; [self.canvas addSubview:self.tabs];
    self.second = [Choice choiceOf:@[@"포지션별 수비", @"타구 기록", @"투구 기록"] target:self action:@selector(secondChanged:)];
    self.second.frame = NSMakeRect(CW - PAD - 322, TABLE_Y + 10, 310, 26); self.second.selectedSegment = 0; self.second.trailing = YES; [self.canvas addSubview:self.second];
    self.scale = popup(self.canvas, @[top_league()], NSMakeRect(PAD + SIDE_W + GAP + (LEFT_W - GAP) / 2 - 144, TOP + ROW1 + GAP + 7, 134, 24), self, @selector(scalePicked:)); self.scale.font = font(11.5);
    self.span = [Choice choiceOf:@[@"3달", @"6달", @"1년", @"3년", @"전체"] target:self action:@selector(spanChanged:)];
    self.span.trailing = YES; self.span.selectedSegment = 4;
    self.span.frame = NSMakeRect(CW - PAD - 222, TOP + ROW1 + GAP + 118 + GAP + 9, 210, 20); [self.canvas addSubview:self.span];
    [self.window center];
    return self;
}
- (void)fit {   // the whole page always fits the window; a taller window shows more record rows
    NSSize v = self.window.contentView.bounds.size; CGFloat k = fmin(v.width / CW, v.height / MIN_CANVAS), h = v.height / k;
    self.canvas.frame = NSMakeRect(round((v.width - CW * k) / 2), 0, CW * k, v.height); [self.canvas setBoundsSize:NSMakeSize(CW, h)]; [self.canvas setBoundsOrigin:NSZeroPoint];
    [self.canvas layoutRecords]; self.canvas.needsDisplay = YES;
}
- (void)windowDidResize:(NSNotification *)n { [self fit]; }
- (void)present {
    Profile *p = self.canvas.profile;
    self.window.title = [NSString stringWithFormat:@"%@ — 선수 프로필", S(p->name)];
    self.canvas.index = self.at; self.canvas.count = (NSInteger)self.ids.count;
    BOOL large; self.canvas.photo = player_photo(p, &large);
    self.previous.hidden = self.next.hidden = self.ids.count < 2;
    self.previous.enabled = self.at > 0; self.next.enabled = self.at + 1 < (NSInteger)self.ids.count;
    [self.second setLabel:p->pitcher ? @"맞은 타구" : @"타구 기록" forSegment:S_BALLS]; [self.second setLabel:p->pitcher ? @"투구 기록" : @"상대 투구" forSegment:S_PITCHES];
    [self.scale removeAllItems]; profile_scale_fill(self.scale); [self.canvas tips]; [self findTraining];
    [self fit]; [self.canvas showRecords:YES];
}
- (BOOL)load:(BOOL)stepping {   // stepping keeps to the save the list came from
    static Profile p;
    if (!profile_read(self.ids[(NSUInteger)self.at].intValue, &p) || (stepping && strcmp(p.save, self.canvas.profile->save))) return NO;
    *self.canvas.profile = p; [self present]; return YES;
}
- (void)step:(NSButton *)s {
    NSInteger to = self.at + s.tag; if (to < 0 || to >= (NSInteger)self.ids.count) return;
    NSInteger was = self.at; self.at = to; if (![self load:YES]) { self.at = was; NSBeep(); }
}
- (void)coverChanged:(id)s { self.canvas.hidden_ = self.cover.state != NSControlStateValueOn; [self.canvas tips]; [self.canvas showRecords:NO]; }
- (void)secondChanged:(id)s { self.canvas.second = self.second.selectedSegment; [self.canvas showRecords:NO]; [self.canvas.records2 scrollPoint:NSZeroPoint]; }
- (void)scalePicked:(id)s { profile_scale_pick(self.scale.indexOfSelectedItem); if (self.canvas.profile->id && g_solo_db()) [self load:YES]; }
- (void)findTraining {   // the development lab program the 육성캠프 page puts first for him; worked out once a game day, after the window shows
    static CampRec camp[CAMP_MAX]; static int camps = -1; static long day; static char save[300]; Profile *p = self.canvas.profile; self.canvas.training = nil; self.canvas.price = self.canvas.priceWorth = nil;
    if (p->id && !p->mine) { [self findPrice]; return; }
    if (!p->mine || !g_solo_db() || !feature_state(F_STOVE)->ok) return;
    int id = p->id; __weak ProfileWindow *w = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (w.canvas.profile->id != id || !g_solo_db()) return;
        int y, m, d; g_date(&y, &m, &d); long now = days_from_civil(y, m, d);
        if (camps < 0 || now != day || strcmp(save, w.canvas.profile->save)) { camps = stove_camp(camp, CAMP_MAX); day = now; snprintf(save, sizeof save, "%s", w.canvas.profile->save); }
        for (int i = 0; i < camps; i++) if (camp[i].id == id && camp[i].nopt) { w.canvas.training = [NSString stringWithFormat:@"%@ (%@)", S(camp[i].opt[0].name), S(camp[i].opt[0].stat)]; w.canvas.trainingGain = camp[i].opt[0].gain; w.canvas.needsDisplay = YES; }
    });
}
- (void)findPrice {   // another club's man: the cheapest of mine its own verdict says yes to, after the window shows
    if (!g_solo_db() || g_league_editor() == LEAGUE_EDITOR_KBO || !feature_state(F_STOVE)->ok) return;   // no trade offers in the KBO editor
    int id = self.canvas.profile->id; __weak ProfileWindow *w = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        TradeAsk a; if (w.canvas.profile->id != id || !g_solo_db() || !trade_ask(id, &a) || a.state == ASK_UNKNOWN) return;
        w.canvas.price = a.state == ASK_FOUND ? S(a.names) : a.state == ASK_NONE ? @"1군 밖 선수로는 부족해요" : @"지금은 거래할 수 없어요";
        if (a.state == ASK_FOUND) w.canvas.priceWorth = [NSString stringWithFormat:@"가치 %@", money_m((long long)a.value)];
        w.canvas.needsDisplay = YES;
    });
}
- (void)tabChanged:(id)s { self.canvas.tab = self.tabs.selectedSegment; self.second.hidden = self.canvas.tab != T_SEASON; [self.canvas showRecords:YES]; }
- (void)spanChanged:(id)s { self.canvas.span = (NSInteger[]){ 3, 6, 12, 36, 0 }[self.span.selectedSegment]; self.canvas.needsDisplay = YES; }
@end

static ProfileWindow *shown;
void profile_show(NSArray<NSNumber *> *ids, NSInteger at) {
    if (at < 0 || at >= (NSInteger)ids.count) return;
    if (!shown) shown = [ProfileWindow new];
    NSArray *was = shown.ids; NSInteger index = shown.at;
    shown.ids = ids; shown.at = at;
    if (![shown load:NO]) { shown.ids = was; shown.at = index; NSBeep(); return; }
    [shown.window makeKeyAndOrderFront:nil];
}
void profile_photo_ready(int player) {   // the large photo was drawn while he is shown
    if (!shown.window.visible || shown.canvas.profile->id != player) return;
    BOOL large; shown.canvas.photo = player_photo(shown.canvas.profile, &large); shown.canvas.needsDisplay = YES;
}
bool profile_close(NSWindow *w) { if (!shown || w != shown.window) return false; [w performClose:nil]; return true; }
NSWindow *profile_preview(int tab, int second, bool pitcher) {   // the made-up player, for the preflight snapshot
    static ProfileWindow *w; w = [ProfileWindow new];
    Profile *p = w.canvas.profile; profile_sample(p, pitcher);
    w.ids = @[@1, @2, @3]; w.at = 1; w.tabs.selectedSegment = tab; w.canvas.tab = tab; w.second.selectedSegment = second; w.canvas.second = second; w.second.hidden = tab != T_SEASON;
    [w.window setContentSize:NSMakeSize(CW, MIN_CANVAS)]; [w present];
    if (second == S_PITCHES) { w.canvas.price = @"윌프레드 파카이, 마리오 토레스, 니콜라스 킨테로"; w.canvas.priceWorth = @"가치 $12.37M"; }
    return w.window;
}
