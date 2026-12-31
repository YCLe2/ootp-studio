// Side-by-side comparison of up to four players, and a written report on one of them.
#import "Lists.h"
#include "hub.h"
enum { SLOTS = 4, PICK_MAX = 300, PEOPLE = 4000 };

// The list both pages choose from: every player of the league's clubs and my farm, by name.
@interface PlayerPicker : NSObject <NSSearchFieldDelegate>
@property(nonatomic, strong) NSSearchField *search;
@property(nonatomic, strong) Table *table;
@property(nonatomic, copy) void (^onPick)(int id);
- (instancetype)initIn:(NSView *)v title:(NSString *)t button:(NSString *)b;
- (void)reload;
@end
@implementation PlayerPicker
static ListRow *people; static int npeople;
- (instancetype)initIn:(NSView *)v title:(NSString *)t button:(NSString *)b {
    if (!(self = [super init])) return nil;
    CGFloat H = v.bounds.size.height; heading(v, t, NSMakeRect(20, H - 28, 260, 20)).autoresizingMask = NSViewMinYMargin;
    self.search = [[NSSearchField alloc] initWithFrame:NSMakeRect(20, H - 62, 262, 26)]; self.search.placeholderString = @"이름으로 찾기"; self.search.delegate = self; self.search.autoresizingMask = NSViewMinYMargin; [v addSubview:self.search];
    self.table = [Table tableIn:v frame:NSMakeRect(20, 50, 262, H - 120) columns:@[ @[@"선수", @158], @[@"OVR", @38], @[@"POT", @38] ]]; self.table.badges = [NSSet setWithObjects:@1, @2, nil];
    self.table.scroll.autoresizingMask = NSViewHeightSizable; self.table.view.intercellSpacing = NSMakeSize(5, 0);
    NSButton *add = primary(button(v, b, NSMakeRect(20, 12, 262, 30), self, @selector(pick:))); add.autoresizingMask = NSViewMaxYMargin;
    return self;
}
- (void)pick:(id)s { int id = [self.table playerAt:self.table.selectedIndex]; if (id && self.onPick) self.onPick(id); else if (!id) NSBeep(); }
- (void)controlTextDidChange:(NSNotification *)n { [self filter]; }
- (void)reload {
    if (!people) people = calloc(PEOPLE, sizeof *people);
    int all; npeople = 0; if (people && g_solo_db()) { npeople = club_list(LIST_LEAGUE, people, PEOPLE, &all); npeople += club_list(LIST_FARM, people + npeople, PEOPLE - npeople, &all); }
    [self filter];
}
- (void)filter {
    NSMutableArray *rows = [NSMutableArray array], *ids = [NSMutableArray array], *marks = [NSMutableArray array], *colors = [NSMutableArray array];
    for (NSNumber *i in list_names(people, npeople, self.search.stringValue, PICK_MAX)) {
        const ListRow *r = &people[i.intValue]; [rows addObject:@[ S(r->name), @(r->ovr).stringValue, @(r->pot).stringValue ]]; [ids addObject:@(r->id)];
        [marks addObject:@[ @[ [NSString stringWithFormat:@"%@ %@", S(r->abbr), spot_short(r->pos, r->role)], r->flags & PR_MINE ? C_SELECT : C_MUTED ] ]]; [colors addObject:@{ @0: C_INK }];
    }
    self.table.ids = ids; self.table.marks = marks; self.table.colors = colors; self.table.rows = rows;
}
@end

// ---- comparison --------------------------------------------------------------------------------------
@interface CompareCanvas : NSView
@property(nonatomic, strong) NSMutableArray<NSNumber *> *ids;
@property(nonatomic, strong) NSMutableArray *photos;
@property(nonatomic, copy) void (^onRemove)(int id);
- (Profile *)slot:(NSUInteger)i;
- (ProfileBars *)barsOf:(NSUInteger)i;
@end
@implementation CompareCanvas { Profile P[SLOTS]; ProfileBars B[SLOTS]; }
- (BOOL)isFlipped { return YES; }
- (Profile *)slot:(NSUInteger)i { return &P[i]; }
- (ProfileBars *)barsOf:(NSUInteger)i { return &B[i]; }
- (CGFloat)colw { return (self.bounds.size.width - 92) / SLOTS; }
- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil]; CGFloat w = [self colw];
    for (NSUInteger i = 0; i < self.ids.count; i++) {
        CGFloat x = 92 + i * w;
        if (NSPointInRect(p, NSMakeRect(x + w - 26, 8, 20, 20))) { if (self.onRemove) self.onRemove(self.ids[i].intValue); return; }
        if (NSPointInRect(p, NSMakeRect(x, 0, w, 150))) { profile_show(self.ids, (NSInteger)i); return; }
    }
}
// One line: the best value is marked; `high` says whether more is better, 0 neither.
- (void)line:(NSString *)name at:(CGFloat)y high:(int)high value:(double (^)(const Profile *, const ProfileBars *))value show:(NSString *(^)(double))show rating:(BOOL)rating {
    CGFloat w = [self colw]; double best = NAN; NSUInteger n = self.ids.count;
    for (NSUInteger i = 0; i < n && high; i++) { double v = value(&P[i], &B[i]); if (!isnan(v) && (isnan(best) || (high > 0 ? v > best : v < best))) best = v; }
    text(name, NSMakeRect(8, y + 2, 84, 16), 11.5, NSFontWeightMedium, N_MUTED, NSTextAlignmentLeft);
    for (NSUInteger i = 0; i < n; i++) {
        double v = value(&P[i], &B[i]); CGFloat x = 92 + i * w; BOOL top = n > 1 && high && !isnan(v) && v == best;
        if (rating) {
            bar(NSMakeRect(x + 10, y + 7, w - 62, 7), 0, N_TRACK); if (v > 0) pill(NSMakeRect(x + 10, y + 7, fmax(7, (w - 62) * scale20(v)), 7), 3.5, tier((int)v), nil); chip(isnan(v) ? 0 : (int)v, x + w - 42, y + 1);
        } else text(isnan(v) ? @"-" : show(v), NSMakeRect(x + 10, y + 1, w - 20, 17), 12.5, top ? NSFontWeightBold : NSFontWeightMedium, top ? N_GOOD : N_INK, NSTextAlignmentLeft);
    }
    [[N_EDGE colorWithAlphaComponent:.6] setFill]; NSRectFillUsingOperation(NSMakeRect(8, y + 22, self.bounds.size.width - 16, 1), NSCompositingOperationSourceOver);
}
- (void)drawRect:(NSRect)dirty {
    CGFloat w = [self colw]; pill(self.bounds, 10, N_CARD, N_EDGE);
    if (!self.ids.count) { text(@"왼쪽에서 선수를 골라 ‘비교에 담기’를 누르세요. 네 명까지 나란히 볼 수 있어요.", NSMakeRect(20, 40, self.bounds.size.width - 40, 20), 13, NSFontWeightRegular, N_MUTED, NSTextAlignmentCenter); return; }
    for (NSUInteger i = 0; i < self.ids.count; i++) {
        CGFloat x = 92 + i * w; const Profile *p = &P[i]; id im = self.photos[i];
        draw_photo(im == NSNull.null ? nil : im, NSMakeRect(x + 10, 12, 72, 104), 8); symbol(@"xmark.circle.fill", NSMakeRect(x + w - 26, 8, 20, 20), 13, N_MUTED);
        CGFloat tx = x + 90, tw = w - 96; NSDictionary *at = @{ NSFontAttributeName: boldf(13.5), NSForegroundColorAttributeName: N_INK };
        [S(p->name) drawWithRect:NSMakeRect(tx, 28, tw, 36) options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine attributes:at];
        text([NSString stringWithFormat:@"%@ · %d세", short_pos(p), p->age], NSMakeRect(tx, 66, tw, 16), 11.5, NSFontWeightMedium, N_NOW, NSTextAlignmentLeft); text(S(p->team), NSMakeRect(tx, 82, tw, 16), 11, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
        chip(p->ovr, tx, 100); chip(p->pot, tx + 34, 100);
    }
    CGFloat y = 130; BOOL pits = YES, bats = YES; for (NSUInteger i = 0; i < self.ids.count; i++) { if (P[i].pitcher) bats = NO; else pits = NO; }
    for (int k = 0; k < 5; k++, y += 24) [self line:bats ? S(profile_bar_name[0][k]) : pits ? S(profile_bar_name[1][k]) : [NSString stringWithFormat:@"%@·%@", S(profile_bar_name[0][k]), S(profile_bar_name[1][k])] at:y high:1 value:^double(const Profile *p, const ProfileBars *b) { return b->cur[k] ? b->cur[k] : NAN; } show:nil rating:YES];
    double (^war)(const Profile *, int) = ^double(const Profile *p, int years) {
        double s = 0; bool any = false; if (!p->nseason) return NAN; int lv = p->season[0].level; for (int i = 0; i < p->nseason; i++) if (p->season[i].level == lv && p->season[i].year > p->season[0].year - years && !isnan(p->season[i].war)) { s += p->season[i].war; any = true; } return any ? s : NAN; };
    NSString *(^one)(double) = ^(double v) { return num(v, @"%.1f"); }, *(^whole)(double) = ^(double v) { return num(v, @"%.0f"); }, *(^three)(double) = ^(double v) { return rate3(v); }, *(^two)(double) = ^(double v) { return num(v, @"%.2f"); };
    [self line:@"최근 시즌 WAR" at:y high:1 value:^double(const Profile *p, const ProfileBars *b) { return war(p, 1); } show:one rating:NO]; y += 24;
    [self line:@"최근 3년 WAR" at:y high:1 value:^double(const Profile *p, const ProfileBars *b) { return war(p, 3); } show:one rating:NO]; y += 24;
    if (!pits) {
        [self line:@"타율" at:y high:1 value:^double(const Profile *p, const ProfileBars *b) { return p->pitcher ? NAN : bat_rate(&p->split[0].bat).avg; } show:three rating:NO]; y += 24;
        [self line:@"OPS" at:y high:1 value:^double(const Profile *p, const ProfileBars *b) { BatRate r = bat_rate(&p->split[0].bat); return p->pitcher ? NAN : r.obp + r.slg; } show:three rating:NO]; y += 24;
        [self line:@"홈런" at:y high:1 value:^double(const Profile *p, const ProfileBars *b) { return p->pitcher || !p->split[0].pa ? NAN : p->split[0].bat.hr; } show:whole rating:NO]; y += 24;
    }
    if (!bats) {
        [self line:@"평균자책점" at:y high:-1 value:^double(const Profile *p, const ProfileBars *b) { return p->pitcher ? pit_rate(&p->split[0].pit).era : NAN; } show:two rating:NO]; y += 24;
        [self line:@"WHIP" at:y high:-1 value:^double(const Profile *p, const ProfileBars *b) { return p->pitcher ? pit_rate(&p->split[0].pit).whip : NAN; } show:two rating:NO]; y += 24;
        [self line:@"탈삼진" at:y high:1 value:^double(const Profile *p, const ProfileBars *b) { return p->pitcher && p->split[0].pit.outs ? p->split[0].pit.k : NAN; } show:whole rating:NO]; y += 24;
    }
    [self line:@"오른손 상대" at:y high:1 value:^double(const Profile *p, const ProfileBars *b) { return p->vs_r ? p->vs_r : NAN; } show:nil rating:YES]; y += 24;
    [self line:@"왼손 상대" at:y high:1 value:^double(const Profile *p, const ProfileBars *b) { return p->vs_l ? p->vs_l : NAN; } show:nil rating:YES]; y += 24;
    [self line:@"올해 연봉" at:y high:0 value:^double(const Profile *p, const ProfileBars *b) { return p->salary ? p->salary : NAN; } show:^(double v) { return money_m((long long)v); } rating:NO]; y += 24;
    [self line:@"남은 계약" at:y high:0 value:^double(const Profile *p, const ProfileBars *b) { return p->years_left > 0 ? p->years_left : NAN; } show:^(double v) { return [NSString stringWithFormat:@"%.0f년", v]; } rating:NO]; y += 24;
    [self line:@"부상 위험" at:y high:-1 value:^double(const Profile *p, const ProfileBars *b) { return injury_level(p->prone); } show:^(double v) { return [NSString stringWithFormat:@"11단계 중 %.0f", v]; } rating:NO];
}
@end
@interface ComparePage : NSObject
@property(nonatomic, strong) PlayerPicker *picker; @property(nonatomic, strong) CompareCanvas *canvas;
@end
@implementation ComparePage
- (instancetype)initIn:(NSView *)v {
    if (!(self = [super init])) return nil;
    self.picker = [[PlayerPicker alloc] initIn:v title:@"선수 고르기" button:@"비교에 담기"]; self.canvas = [[CompareCanvas alloc] initWithFrame:NSMakeRect(296, 12, v.bounds.size.width - 310, v.bounds.size.height - 22)];
    self.canvas.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; self.canvas.ids = [NSMutableArray array]; self.canvas.photos = [NSMutableArray array]; [v addSubview:self.canvas];
    __weak ComparePage *w = self; self.picker.onPick = ^(int id) { [w add:id]; }; self.canvas.onRemove = ^(int id) { [w.canvas.ids removeObject:@(id)]; [w load]; };
    return self;
}
- (void)add:(int)id {
    if ([self.canvas.ids containsObject:@(id)]) return;
    if (self.canvas.ids.count == SLOTS) [self.canvas.ids removeObjectAtIndex:0];   // the one added first makes room
    [self.canvas.ids addObject:@(id)]; [self load];
}
- (void)load {
    [self.canvas.photos removeAllObjects];
    for (NSUInteger i = 0; i < self.canvas.ids.count;) {
        int id = self.canvas.ids[i].intValue; if (!profile_brief(id, [self.canvas slot:i])) { [self.canvas.ids removeObjectAtIndex:i]; continue; }
        player_bars(id, [self.canvas barsOf:i]); BOOL large; [self.canvas.photos addObject:player_photo([self.canvas slot:i], &large) ?: (NSImage *)NSNull.null]; i++;
    }
    self.canvas.needsDisplay = YES;
}
@end

// ---- report ------------------------------------------------------------------------------------------
// Written by evaluation/scoutreport.c from the same numbers the profile shows: no outside service, nothing invented.
@interface ReportHead : NSView
@property(nonatomic, strong) NSImage *photo; @property(nonatomic) BOOL have;
- (Profile *)profile; - (ScoutLook *)look; - (ScoutReport *)report;
@end
@implementation ReportHead { Profile P; ScoutLook K; ScoutReport R; }
- (Profile *)profile { return &P; }
- (ScoutLook *)look { return &K; }
- (ScoutReport *)report { return &R; }
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    CGFloat w = self.bounds.size.width; pill(self.bounds, 10, N_CARD, N_EDGE);
    if (!self.have) { text(@"왼쪽에서 선수를 골라 ‘리포트 보기’를 누르세요.", NSMakeRect(20, 60, w - 40, 20), 13, NSFontWeightRegular, N_MUTED, NSTextAlignmentCenter); return; }
    draw_photo(self.photo, NSMakeRect(14, 12, 92, 126), 9);
    text(S(P.name), NSMakeRect(122, 14, 260, 26), 19, NSFontWeightBold, N_INK, NSTextAlignmentLeft);
    text([NSString stringWithFormat:@"%@%@ · %@ · %d세 · %@투%@타", S(P.team), K.level[0] ? [NSString stringWithFormat:@" (%@)", S(K.level)] : @"", short_pos(&P), P.age, hand(P.throws_), hand(P.bats)], NSMakeRect(122, 42, 270, 17), 12, NSFontWeightMedium, N_NOW, NSTextAlignmentLeft);
    for (int k = 0; k < 2; k++) {
        int v = k ? R.future : R.now; NSRect r = NSMakeRect(122 + k * 76, 70, 66, 60); pill(r, 8, [tier(v) colorWithAlphaComponent:.14], [tier(v) colorWithAlphaComponent:.5]);
        text(k ? @"미래" : @"현재", NSMakeRect(r.origin.x, 75, 66, 14), 10.5, NSFontWeightMedium, N_MUTED, NSTextAlignmentCenter); text(@(v).stringValue, NSMakeRect(r.origin.x, 90, 66, 34), 25, NSFontWeightBold, tier(v), NSTextAlignmentCenter);
    }
    NSString *what[] = { @"현재 역할", @"최대치", @"주전 도달", @"위험도" }, *is[] = { S(R.role), S(R.ceiling), S(R.arrival), S(R.risk) };
    for (int i = 0; i < 4 && w > 520; i++) { CGFloat y = 20 + i * 29; text(what[i], NSMakeRect(404, y, 70, 17), 12, NSFontWeightMedium, N_MUTED, NSTextAlignmentLeft); text(is[i].length ? is[i] : @"-", NSMakeRect(476, y - 1, w - 490, 19), 13.5, NSFontWeightSemibold, N_INK, NSTextAlignmentLeft); }
}
@end
// The grade table of a report: each tool now and at his best, on the 20-80 scale.
@interface GradeTable : NSView
@property(nonatomic, weak) ReportHead *head;
@end
@implementation GradeTable
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    if (!self.head.have) return;
    const ScoutReport *r = self.head.report; CGFloat w = self.bounds.size.width, h = self.bounds.size.height, row = r->ngrade ? fmin(36, floor((h - 46) / r->ngrade)) : 0; pill(self.bounds, 10, N_CARD, N_EDGE);
    text(@"20-80 평가", NSMakeRect(14, 12, 110, 18), 13, NSFontWeightBold, N_INK, NSTextAlignmentLeft);
    text(@"현재", NSMakeRect(w - 84, 14, CHIP_W, 14), 10.5, NSFontWeightMedium, N_MUTED, NSTextAlignmentCenter); text(@"미래", NSMakeRect(w - 44, 14, CHIP_W, 14), 10.5, NSFontWeightMedium, N_MUTED, NSTextAlignmentCenter);
    for (int i = 0; i < r->ngrade; i++) {
        const ScoutGrade *g = &r->grade[i]; CGFloat y = 38 + i * row, mid = y + row / 2;
        text(S(g->tool), NSMakeRect(14, mid - 9, 84, 17), 12.5, NSFontWeightMedium, N_INK, NSTextAlignmentLeft); text(S(g->word), NSMakeRect(98, mid - 8, w - 190, 16), 11, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
        chip(g->now, w - 84, mid - CHIP_H / 2.0); chip(g->future, w - 44, mid - CHIP_H / 2.0);
    }
}
@end
@interface ReportPage : NSObject
@property(nonatomic, strong) PlayerPicker *picker; @property(nonatomic, strong) ReportHead *head; @property(nonatomic, strong) GradeTable *grades; @property(nonatomic, strong) NSTextView *body;
@end
@implementation ReportPage
- (instancetype)initIn:(NSView *)v {
    if (!(self = [super init])) return nil;
    enum { TABLE_W = 262 };
    CGFloat W = v.bounds.size.width, H = v.bounds.size.height, x = 296 + TABLE_W + 12; self.picker = [[PlayerPicker alloc] initIn:v title:@"리포트를 쓸 선수" button:@"리포트 보기"];
    self.head = [[ReportHead alloc] initWithFrame:NSMakeRect(296, H - 160, W - 310, 150)]; self.head.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin; [v addSubview:self.head];
    self.grades = [[GradeTable alloc] initWithFrame:NSMakeRect(296, 50, TABLE_W, H - 222)]; self.grades.head = self.head; self.grades.autoresizingMask = NSViewHeightSizable; [v addSubview:self.grades];
    NSScrollView *s = [[NSScrollView alloc] initWithFrame:NSMakeRect(x, 50, W - x - 14, H - 222)]; s.hasVerticalScroller = YES; s.drawsBackground = NO; s.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NSTextView *t = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, W - x - 30, H - 222)]; t.editable = NO; t.drawsBackground = NO; t.verticallyResizable = YES; t.horizontallyResizable = NO; t.autoresizingMask = NSViewWidthSizable; t.textContainer.widthTracksTextView = YES; t.textContainerInset = NSMakeSize(6, 8);
    s.documentView = t; [v addSubview:s]; self.body = t;
    note(v, @"게임의 능력치·기록과 성장 예측에서만 뽑아 쓴 글이에요. 외부 AI를 쓰지 않아요.", NSMakeRect(296, 18, 460, 18));
    button(v, @"글 복사", NSMakeRect(W - 94, 12, 80, 30), self, @selector(copyText:)).autoresizingMask = NSViewMinXMargin;
    __weak ReportPage *w = self; self.picker.onPick = ^(int id) { [w show:id]; };
    return self;
}
- (void)copyText:(id)sender {
    if (!self.head.have) { NSBeep(); return; }
    const Profile *p = self.head.profile; const ScoutReport *r = self.head.report; NSMutableString *all = [NSMutableString stringWithFormat:@"%@ 스카우팅 리포트\n현재 %d / 미래 %d\n\n", S(p->name), r->now, r->future];
    for (int i = 0; i < r->ngrade; i++) [all appendFormat:@"%@ %d / %d\n", S(r->grade[i].tool), r->grade[i].now, r->grade[i].future];
    [all appendFormat:@"\n%@", self.body.string]; [NSPasteboard.generalPasteboard clearContents]; [NSPasteboard.generalPasteboard setString:all forType:NSPasteboardTypeString];
}
- (void)show:(int)id {
    Profile *p = self.head.profile; self.head.have = profile_brief(id, p); if (!self.head.have) { [self.body setString:@""]; self.head.needsDisplay = self.grades.needsDisplay = YES; return; }
    profile_records(p); if (!scout_look(id, self.head.look)) *self.head.look = (ScoutLook){ 0 };
    BOOL large; self.head.photo = player_photo(p, &large); [self write];
}
- (void)write {
    ScoutReport *r = self.head.report; scout_report(self.head.profile, self.head.look, r); self.head.needsDisplay = self.grades.needsDisplay = YES;
    NSMutableAttributedString *a = [NSMutableAttributedString new]; NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new], *last = [NSMutableParagraphStyle new]; ps.lineSpacing = last.lineSpacing = 4; ps.paragraphSpacing = 3; last.paragraphSpacing = 12;
    for (int i = 0; i < r->nnote; i++) {
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:[S(r->note[i].head) stringByAppendingString:@"\n"] attributes:@{ NSFontAttributeName: boldf(13.5), NSForegroundColorAttributeName: C_SELECT, NSParagraphStyleAttributeName: ps }]];
        NSArray<NSString *> *lines = [S(r->note[i].text) componentsSeparatedByString:@"\n"];
        for (NSString *l in lines) [a appendAttributedString:[[NSAttributedString alloc] initWithString:[l stringByAppendingString:@"\n"] attributes:@{ NSFontAttributeName: font(13), NSForegroundColorAttributeName: C_INK, NSParagraphStyleAttributeName: l == lines.lastObject ? last : ps }]];
    }
    [self.body.textStorage setAttributedString:a]; [self.body scrollPoint:NSZeroPoint];
}
@end

@implementation Editor (Compare)
- (void)buildCompare { self.compare = [[ComparePage alloc] initIn:[self flexTab:@"선수 비교"]]; self.report = [[ReportPage alloc] initIn:[self flexTab:@"스카우팅 리포트"]]; }
- (void)refreshCompare:(NSString *)page {
    if ([page isEqual:@"선수 비교"]) { [self.compare.picker reload]; [self.compare load]; } else { [self.report.picker reload]; if (self.report.head.have) [self.report show:self.report.head.profile->id]; }
}
- (void)comparePlayer:(int)id { if (![self.compare.canvas.ids containsObject:@(id)]) [self.compare add:id]; [self openPage:@"선수 비교"]; }
- (void)reportPlayer:(int)id { [self.report show:id]; [self openPage:@"스카우팅 리포트"]; }
- (void)comparePreview {
    for (NSUInteger i = 0; i < 3; i++) { profile_sample([self.compare.canvas slot:i], false); [self.compare.canvas barsOf:i][0] = (ProfileBars){ { 60 + (int)i * 4, 55, 62 - (int)i * 5, 48, 66 }, { 0 } }; [self.compare.canvas.ids addObject:@(i + 1)]; [self.compare.canvas.photos addObject:NSNull.null]; }
    profile_sample(self.report.head.profile, false); *self.report.head.look = (ScoutLook){ .level = "MLB", .rung = 1, .spot = 7, .seen = true, .rating = { 60, 60, 59, 58, 56, 54, 51 }, .spread = { 0, 3, 4, 5, 6, 6, 7 }, .regular = 54, .spare = 42 }; self.report.head.have = YES; [self.report write];
}
@end
