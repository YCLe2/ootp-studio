#include "league_now.h"
#import "Shell.h"
#include "season.h"
#include "core/calendar.h"
// The app's mark and the HOT / NEW / WIN badges carry white text: the same in both themes.
static NSColor *badge(uint32_t v) { return [NSColor colorWithSRGBRed:((v >> 16) & 255) / 255.0 green:((v >> 8) & 255) / 255.0 blue:(v & 255) / 255.0 alpha:1]; }

const PageDef page_defs[] = {   // the upper tab, the page, its lower tab, what it shows
    { @"현황", @"뉴스", @"뉴스", @"경기 결과, 부상, 이적 시장 소식", @"", IN_ANY },
    { @"현황", @"순위", @"순위", @"지구별 순위와 팀 기록", @"", IN_ANY },
    { @"현황", @"경기·일정", @"경기·일정", @"경기 결과와 남은 일정", @"", IN_ANY },
    { @"현황", @"시즌 결산", @"시즌 결산", @"팀 기록 순위, 월별 성적, 잘한 선수와 못 한 선수", @"", IN_ANY },
    { @"현황", @"시즌 진행", @"시즌 자동 진행", @"시즌과 스토브리그를 멈출 때까지 하루씩 자동으로 진행하고, 치른 시즌에서 배워요", @"", NOT_KBO },
    { @"1군", @"1군 로스터", @"로스터", @"우리 팀 1군 로스터와 시즌 성적", @"", IN_ANY },
    { @"1군", @"타순", @"타순·수비", @"세이버 프리셋 타순과 뎁스 차트", @"", IN_ANY },
    { @"1군", @"투수진", @"투수진", @"로테이션·불펜 보직·보직 전환", @"", IN_ANY },
    { @"1군", @"역할 추천", @"역할·전략", @"선수 역할과 선수·팀 전략", @"", IN_ANY },
    { @"1군", @"매치업", @"매치업", @"상대 구단과의 시리즈 승률, 선발 맞대결, 맞춤 타순", @"", IN_ANY },
    { @"1군", @"부상자 명단", @"부상자", @"부상 이름과 복귀까지 남은 날", @"", IN_ANY },
    { @"1군", @"클럽하우스", @"클럽하우스", @"선수들의 사기와 이유, 성격, 캡틴", @"", IN_ANY },
    { @"육성", @"마이너 관제", @"승격·강등", @"모든 산하의 콜업·강등 추천, 리그 규정 반영", @"", IN_ANY },
    { @"육성", @"마이너 선수단", @"마이너 로스터", @"우리 조직 하부 리그 선수", @"", IN_ANY },
    { @"육성", @"유망주", @"유망주", @"신인 자격이 남은 선수, 게임 랭킹 순", @"", IN_ANY },
    { @"육성", @"40인 가드", @"40인·룰5", @"룰5 보호, 옵션 소진, DFA 정리", @"", IN_MLB },
    { @"육성", @"육성캠프", @"육성캠프", @"오프시즌 육성센터 추천", @"", IN_MAJORS },
    { @"육성", @"선수 성장", @"선수별 성장", @"선수별 성장 규칙·곡선", @"", IN_ANY },
    { @"육성", @"TCR 예측", @"성장 예측", @"앞으로 몇 시즌의 능력치 변화와 그 폭", @"", IN_ANY },
    { @"육성", @"성장 기록", @"성장 기록", @"성장 때 바뀐 능력치", @"", IN_ANY },
    { @"영입", @"FA 시장", @"FA 시장", @"지금 계약할 수 있는 선수", @"", NOT_KBO },
    { @"영입", @"국내 FA", @"국내 FA", @"시장에 나온 국내 선수와 에디터 랭킹", @"", IN_KBO },
    { @"영입", @"외인 FA", @"외인 FA", @"KBO에 올 만한 외국인 선수와 에디터 랭킹", @"", IN_KBO },
    { @"영입", @"대체 외인", @"대체 외인", @"외인이 6주 이상 다쳤을 때 돌아올 때까지 쓸 선수", @"", IN_KBO },
    { @"영입", @"단기 보강", @"단기 보강", @"내부 콜업·웨이버·단년 FA·룰5 비교", @"", IN_MLB },
    { @"영입", @"지명할당", @"지명할당", @"지금 데려올 수 있는 다른 팀 선수", @"#", IN_MLB },
    { @"영입", @"저점·고점", @"저점·고점", @"실력보다 성적이 나빴던 선수와 좋았던 선수", @"", IN_ANY },
    { @"영입", @"선수 찾기", @"선수 찾기", @"리그에서의 위치로 여러 조건을 한꺼번에", @"", IN_ANY },
    { @"트레이드", @"트레이드 찾기", @"트레이드 찾기", @"상대가 받아들이면서 우리에게 가장 이득인 거래", @"", IN_MLB },
    { @"트레이드", @"트레이드 계산기", @"계산기", @"직접 짠 거래에 대한 상대의 답과 우리 손익", @"", IN_MLB },
    { @"트레이드", @"트레이드", @"자동 판단", @"받은 제안을 팀 기조로 자동 수락·거절", @"", IN_MLB },
    { @"트레이드", @"트레이드 블록", @"트레이드 블록", @"구단들이 내놓은 선수", @"", IN_ANY },
    { @"구단 운영", @"스토브리그", @"스토브리그", @"재계약·연봉조정·보강·외부 FA 추천", @"", IN_MAJORS },
    { @"구단 운영", @"로스터 관리", @"계약·연한", @"통제 연한·Rule 5·다음 FA·마감 구매", @"", IN_MLB },
    { @"구단 운영", @"재정", @"재정", @"5년 페이롤, 사치세, 선수를 뺐을 때", @"", IN_ANY },
    { @"구단 운영", @"전력 지도", @"5년 전력", @"포지션별 5년 전망과 그해 시장에 나오는 선수", @"", IN_MAJORS },
    { @"구단 운영", @"직원 교체", @"직원 교체", @"FA로 나온 코치·스카우트와 우리 팀·산하 직원 비교", @"", IN_ANY },
    { @"구단 운영", @"프랜차이즈", @"구단 역사", @"신인 때부터 우리 조직에만 있었던 선수", @"", IN_MAJORS },
    { @"기록·비교", @"전체 선수", @"전체 선수", @"우리 리그 모든 구단의 1군 선수", @"", IN_ANY },
    { @"기록·비교", @"기록 리더", @"기록 순위", @"규정 타석·이닝을 채운 선수의 부문별 순위", @"", IN_ANY },
    { @"기록·비교", @"어워드 레이스", @"어워드", @"MVP·사이영·신인왕·골든글러브 경쟁", @"", IN_ANY },
    { @"기록·비교", @"선수 비교", @"선수 비교", @"최대 네 명을 나란히 비교", @"", IN_ANY },
    { @"기록·비교", @"스카우팅 리포트", @"스카우팅 리포트", @"20-80 평가와 전망을 담은 스카우트 보고서", @"", IN_ANY },
    { @"마일스톤", @"마일스톤", @"마일스톤", @"1군 현역 선수가 다음 대기록까지 남은 수와 예상 시기", @"", IN_ANY },
    { @"설정", @"팀 규칙", @"성장 규칙", @"내 팀과 산하 팀 전체의 성장 규칙", @"", IN_ANY },
    { @"설정", @"계약·육성", @"자동 처리", @"계약·로스터·육성센터 옵션", @"", IN_ANY },
    { @"설정", @"리그 규칙", @"리그 규칙", @"세이브에서 읽은 올해 규칙과 지난 시즌에서 바뀐 것", @"", IN_ANY },
    { @"설정", @"상태", @"상태", @"세이브와 기능 상태", @"", IN_ANY },
};
static const struct { NSString *__unsafe_unretained group, *icon, *holds; } group_icons[] = { { @"현황", @"📰", @"뉴스 · 순위 · 일정" }, { @"1군", @"⚾️", @"로스터 · 타순 · 투수" }, { @"육성", @"🌱", @"승격 · 유망주 · 성장" }, { @"영입", @"✍️", @"FA · 보강 · 선수 찾기" }, { @"트레이드", @"🤝", @"찾기 · 계산 · 자동 판단" }, { @"구단 운영", @"💰", @"재계약 · 재정 · 직원" }, { @"기록·비교", @"📊", @"전체 선수 · 순위 · 비교" }, { @"마일스톤", @"🎖", @"대기록까지 남은 수" }, { @"설정", @"⚙️", @"규칙 · 자동 처리 · 상태" } };
static NSString *group_holds(NSString *g) { for (size_t i = 0; i < sizeof group_icons / sizeof *group_icons; i++) if ([group_icons[i].group isEqual:g]) return group_icons[i].holds; return @""; }
static NSString *group_icon(NSString *g) { for (size_t i = 0; i < sizeof group_icons / sizeof *group_icons; i++) if ([group_icons[i].group isEqual:g]) return group_icons[i].icon; return @""; }
const int page_def_count = sizeof page_defs / sizeof *page_defs;

static NSTrackingArea *follow(NSView *v, NSTrackingArea *old) {
    if (old) [v removeTrackingArea:old];
    NSTrackingArea *t = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect owner:v userInfo:nil];
    [v addTrackingArea:t]; return t;
}

enum { TAB_PAD = 11, TAB_GAP = 4 };
static const CGFloat TAB_TEXT = 12.5;
@implementation TabRow { NSTrackingArea *area; NSInteger over; }
- (instancetype)initWithFrame:(NSRect)r { if ((self = [super initWithFrame:r])) over = -1; return self; }
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)setItems:(NSArray *)i { _items = [i copy]; self.needsDisplay = YES; }
- (void)setSelected:(NSInteger)s { _selected = s; self.needsDisplay = YES; }
- (void)setPicked:(NSIndexSet *)p { _picked = [p copy]; self.needsDisplay = YES; }
- (CGFloat)badge:(NSString *)b { return b.length ? text_width(b, 8.5, NSFontWeightBold) + 10 : 0; }
- (NSRect)rectOf:(NSInteger)i {
    CGFloat x = 0; NSRect r = NSZeroRect;
    for (NSInteger k = 0; k <= i && k < (NSInteger)self.items.count; k++) {
        CGFloat b = [self badge:self.items[(NSUInteger)k][1]], w = text_width(self.items[(NSUInteger)k][0], TAB_TEXT, NSFontWeightSemibold) + 2 * TAB_PAD + (b ? b + 5 : 0);
        r = self.lower ? NSMakeRect(x, 0, w, self.bounds.size.height) : NSMakeRect(x, 4, w, self.bounds.size.height - 8); x += w + (self.lower ? 0 : TAB_GAP);
    }
    return r;
}
- (NSInteger)at:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) if (NSPointInRect(p, [self rectOf:i])) return i;
    return -1;
}
- (void)updateTrackingAreas { [super updateTrackingAreas]; area = follow(self, area); }
- (void)mouseMoved:(NSEvent *)e { NSInteger i = [self at:e]; if (i != over) { over = i; self.needsDisplay = YES; } }
- (void)mouseExited:(NSEvent *)e { over = -1; self.needsDisplay = YES; }
- (void)mouseDown:(NSEvent *)e { NSInteger i = [self at:e]; if (i >= 0 && self.onPick) self.onPick(i); }
- (void)drawRect:(NSRect)dirty {
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        NSRect r = [self rectOf:i]; BOOL on = self.picked ? [self.picked containsIndex:(NSUInteger)i] : i == self.selected; NSString *t = self.items[(NSUInteger)i][0], *b = self.items[(NSUInteger)i][1];
        NSColor *ink = on ? C_SELECT : i == over ? C_INK : C_MUTED;
        if (self.lower) {   // text on a line, the open page underlined: nothing like the filled rows of the upper tabs
            if (on) ink = C_INK;
            if (on) { [C_SELECT setFill]; NSRectFill(NSMakeRect(r.origin.x + TAB_PAD - 2, NSMaxY(r) - 3, r.size.width - 2 * TAB_PAD + 4, 3)); }
            else if (i == over) pill(NSInsetRect(r, 2, 6), 6, C_CALLOUT, nil);
        } else pill(r, r.size.height / 2, on ? [C_SELECT colorWithAlphaComponent:.16] : C_CALLOUT, on ? C_SELECT : i == over ? C_MUTED : C_HAIR);
        CGFloat w = text_width(t, TAB_TEXT, NSFontWeightSemibold);
        text(t, NSMakeRect(r.origin.x + TAB_PAD, NSMidY(r) - 9, w + 4, 18), TAB_TEXT, on ? NSFontWeightSemibold : NSFontWeightMedium, ink, NSTextAlignmentLeft);
        if (b.length) {
            BOOL hot = [b isEqual:@"HOT"] || [b isEqual:@"WIN"], live = [b isEqual:@"LIVE"]; CGFloat bw = [self badge:b]; NSRect q = NSMakeRect(r.origin.x + TAB_PAD + w + 5, NSMidY(r) - 7, bw, 14);
            pill(q, 4, hot ? badge(0xc9541f) : live ? badge(0xc23a52) : badge(0x1f8a58), nil); text(b, NSMakeRect(q.origin.x, q.origin.y + 1.5, bw, 12), 8.5, NSFontWeightBold, NSColor.whiteColor, NSTextAlignmentCenter);
        }
    }
}
@end

@implementation CardStrip
- (BOOL)isFlipped { return YES; }
- (void)setCards:(NSArray *)c { _cards = [c copy]; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirty {
    NSUInteger n = self.cards.count; if (!n) return;
    CGFloat gap = 10, w = (self.bounds.size.width - gap * (n - 1)) / n, h = self.bounds.size.height - 8;
    for (NSUInteger i = 0; i < n; i++) {
        NSArray *c = self.cards[i]; CGFloat x = i * (w + gap);
        pill(NSMakeRect(x, 2, w, h), ROUND, C_CARD, C_HAIR);
        text(c[0], NSMakeRect(x + 14, 9, w - 24, 15), 11, NSFontWeightMedium, C_MUTED, NSTextAlignmentLeft);
        text(c[1], NSMakeRect(x + 14, 26, w - 24, 22), 16, NSFontWeightBold, c.count > 3 ? c[3] : C_INK, NSTextAlignmentLeft);
        text(c[2], NSMakeRect(x + 14, 50, w - 24, 15), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    }
}
@end

@implementation TopBar
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return YES; }
- (void)setLine:(NSString *)l { _line = [l copy]; self.needsDisplay = YES; }
- (void)setChips:(NSArray *)c { _chips = [c copy]; self.needsDisplay = YES; }
- (NSRect)chipRect:(NSInteger)n {   // right to left; empty when it does not fit beside the heading
    CGFloat right = self.bounds.size.width - self.room - 6, left = 174 + text_width(self.heading, 17, NSFontWeightBold) + 20;
    for (NSInteger i = 0; i <= n && i < (NSInteger)self.chips.count; i++) {
        CGFloat w = text_width(self.chips[(NSUInteger)i][0], 11.5, NSFontWeightSemibold) + 22; if (right - w < left) return NSZeroRect;
        if (i == n) return NSMakeRect(right - w, 8, w, 25);
        right -= w + 7;
    }
    return NSZeroRect;
}
- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    for (NSInteger i = 0; i < (NSInteger)self.chips.count; i++) if (NSPointInRect(p, [self chipRect:i])) { if (self.onChip) self.onChip(i); return; }
    [super mouseDown:e];
}
- (void)drawRect:(NSRect)dirty {
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    [C_SIDEBAR setFill]; NSRectFill(self.bounds); [C_HAIR setFill]; NSRectFill(NSMakeRect(0, h - 1, w, 1));
    CGFloat x = 84;   // the window's own buttons sit at the left
    NSRect b = NSMakeRect(x, 14, 78, 36); NSGradient *g = [[NSGradient alloc] initWithStartingColor:badge(0xd02c42) endingColor:badge(0x1f4fb4)];
    [g drawInBezierPath:[NSBezierPath bezierPathWithRoundedRect:b xRadius:7 yRadius:7] angle:0];
    text(@"OOTP 27", NSMakeRect(b.origin.x, b.origin.y + 3, b.size.width, 17), 13, NSFontWeightHeavy, NSColor.whiteColor, NSTextAlignmentCenter);
    text([@"LIVE v" stringByAppendingString:[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @""], NSMakeRect(b.origin.x, b.origin.y + 20, b.size.width, 13), 9.5, NSFontWeightBold, NSColor.whiteColor, NSTextAlignmentCenter);
    x = NSMaxX(b) + 12;
    for (NSInteger i = 0; i < (NSInteger)self.chips.count; i++) {
        NSRect r = [self chipRect:i]; if (!r.size.width) break;
        NSArray *c = self.chips[(NSUInteger)i]; pill(r, r.size.height / 2, [c[1] colorWithAlphaComponent:.12], [c[1] colorWithAlphaComponent:.55]);
        text(c[0], NSMakeRect(r.origin.x, r.origin.y + 5, r.size.width, 16), 11.5, NSFontWeightSemibold, c[1], NSTextAlignmentCenter);
    }
    text(self.heading, NSMakeRect(x, 9, 300, 24), 17, NSFontWeightBold, C_INK, NSTextAlignmentLeft);
    text(self.line, NSMakeRect(x, 39, w - x - 16, 17), 12, NSFontWeightRegular, C_SLATE, NSTextAlignmentLeft);
}
@end

@implementation SideMenu { NSTrackingArea *area; NSInteger over; }
enum { TEAM_H = 78, ITEM_H = 44 };
- (instancetype)initWithFrame:(NSRect)r { if ((self = [super initWithFrame:r])) over = -1; return self; }
- (BOOL)isFlipped { return YES; }
- (void)setCurrent:(NSString *)c { _current = [c copy]; self.needsDisplay = YES; }
- (void)setItems:(NSArray *)i { _items = [i copy]; self.needsDisplay = YES; }
- (NSRect)rectOf:(NSInteger)i { return NSMakeRect(8, TEAM_H + 14 + i * ITEM_H, self.bounds.size.width - 16, ITEM_H - 4); }
- (NSInteger)at:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) if (NSPointInRect(p, [self rectOf:i])) return i;
    return -1;
}
- (void)updateTrackingAreas { [super updateTrackingAreas]; area = follow(self, area); }
- (void)mouseMoved:(NSEvent *)e { NSInteger i = [self at:e]; if (i != over) { over = i; self.needsDisplay = YES; } }
- (void)mouseExited:(NSEvent *)e { over = -1; self.needsDisplay = YES; }
- (void)mouseDown:(NSEvent *)e { NSInteger i = [self at:e]; if (i >= 0 && self.onPick) self.onPick(self.items[(NSUInteger)i][2]); }
- (void)drawRect:(NSRect)dirty {
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    [C_SIDEBAR setFill]; NSRectFill(self.bounds); [C_HAIR setFill]; NSRectFill(NSMakeRect(w - 1, 0, 1, h));
    NSRect b = NSMakeRect(12, 14, 40, 40);
    if (self.logo) [self.logo drawInRect:b fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    else { pill(b, 9, [C_SELECT colorWithAlphaComponent:.15], C_SELECT); text(self.abbr ?: @"-", NSMakeRect(12, 25, 40, 18), 13, NSFontWeightHeavy, C_INK, NSTextAlignmentCenter); }
    text(self.team ?: @"세이브 없음", NSMakeRect(60, 16, w - 68, 18), 13, NSFontWeightBold, C_INK, NSTextAlignmentLeft);
    text(self.record ?: @"", NSMakeRect(60, 36, w - 64, 15), 10.5, NSFontWeightMedium, C_MUTED, NSTextAlignmentLeft);
    [C_HAIR setFill]; NSRectFill(NSMakeRect(10, TEAM_H - 8, w - 20, 1));
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        NSArray *it = self.items[(NSUInteger)i]; NSRect r = [self rectOf:i]; BOOL on = [it[2] isEqual:self.current];
        if (on || i == over) pill(r, 8, on ? [C_SELECT colorWithAlphaComponent:.18] : C_CALLOUT, nil);
        if (on) { [C_SELECT setFill]; [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(r.origin.x, r.origin.y + 8, 3, r.size.height - 16) xRadius:1.5 yRadius:1.5] fill]; }
        bool two = it.count > 3 && [it[3] length];
        text(it[1], NSMakeRect(r.origin.x + 7, NSMidY(r) - 10, 24, 20), 15, NSFontWeightRegular, C_INK, NSTextAlignmentCenter);
        text(it[0], NSMakeRect(r.origin.x + 36, two ? r.origin.y + 4 : NSMidY(r) - 9, r.size.width - 38, 18), 13.5, on ? NSFontWeightBold : NSFontWeightSemibold, on ? C_INK : C_SLATE, NSTextAlignmentLeft);
        if (two) text(it[3], NSMakeRect(r.origin.x + 36, r.origin.y + 22, r.size.width - 36, 14), 10, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    }
    text(@"닫아도 게임은 그대로예요", NSMakeRect(18, h - 26, w - 30, 15), 10.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
}
@end

// ---- the window --------------------------------------------------------------------------------------
static __weak Editor *shell;
NSString *top_league(void) { return shell.leagueEditor == LEAGUE_EDITOR_KBO ? @"KBO" : @"MLB"; }
LeagueRules shell_rules, shell_rules_before;
NSString *roster_list_name(void) { int n = shell_rules.season ? shell_rules.value[RULE_FORTY] : 40; return shell.leagueEditor == LEAGUE_EDITOR_KBO || n <= 0 ? @"등록 명단" : [NSString stringWithFormat:@"%d인 명단", n]; }
uint64_t shell_pages(LeagueEditor l) { uint64_t m = 0; for (int i = 0; i < page_def_count; i++) if (page_open(l, i)) m |= 1ull << i; return m; }
bool page_open(LeagueEditor l, int i) {
    if (shell_rules.season && !rules_page(&shell_rules, page_defs[i].page.UTF8String)) return false;
    PageLeague w = page_defs[i].where; bool mlb = l == LEAGUE_EDITOR_MLB, kbo = l == LEAGUE_EDITOR_KBO;
    return w == IN_ANY || (w == IN_MLB && mlb) || (w == IN_MAJORS && (mlb || kbo)) || (w == IN_KBO && kbo) || (w == NOT_KBO && !kbo);
}
NSString *page_title(LeagueEditor l, int i) { return l == LEAGUE_EDITOR_KBO ? [page_defs[i].title stringByReplacingOccurrencesOfString:@"MLB" withString:@"KBO"] : page_defs[i].title; }
static NSString *const find_item = @"선수 검색", *const layout_key = @"OOTP27EditorLayout", *const page_key = @"OOTP27EditorStartPage";

@implementation Editor (Shell)
- (NSArray<NSNumber *> *)pagesIn:(NSString *)group {
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < page_def_count; i++) if (page_open(self.leagueEditor, i) && [page_defs[i].group isEqual:group]) [a addObject:@(i)];
    return a;
}
- (NSArray<NSString *> *)groups {
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < page_def_count; i++) if (page_open(self.leagueEditor, i) && ![a containsObject:page_defs[i].group]) [a addObject:page_defs[i].group];
    return a;
}
- (int)shownPage { NSString *t = self.tabs.selectedTabViewItem.identifier; for (int i = 0; i < page_def_count; i++) if ([page_defs[i].page isEqual:t]) return i; return 0; }
- (void)openPage:(NSString *)page {
    bool listed = false; for (int i = 0; i < page_def_count; i++) listed |= page_open(self.leagueEditor, i) && [page_defs[i].page isEqual:page];
    if (listed && [self.tabs indexOfTabViewItemWithIdentifier:page] != NSNotFound) [self.tabs selectTabViewItemWithIdentifier:page]; }

- (void)nameTheme {   // the small button shows the theme a click brings
    NSButton *b = self.themeButton; bool dark = theme_dark(); b.title = dark ? @"☀️" : @"🌙"; b.toolTip = dark ? @"라이트 모드로 바꾸기" : @"다크 모드로 바꾸기"; b.accessibilityLabel = b.toolTip; [b viewDidChangeEffectiveAppearance];
}
- (void)switchTheme:(id)b { hover_close(); theme_pick(!theme_dark()); [self nameTheme]; }
- (void)buildShellIn:(NSView *)root {
    self.bar = [TopBar new]; self.side = [SideMenu new]; self.pageTabs = [TabRow new]; self.pageTabs.lower = YES; self.strip = [CardStrip new]; self.about = note(root, @"", NSZeroRect);
    self.about.maximumNumberOfLines = 1; self.about.lineBreakMode = NSLineBreakByTruncatingTail;
    for (NSView *v in @[self.strip, self.pageTabs, self.side, self.bar]) [root addSubview:v];
    shell = self; bool mlb = self.leagueEditor == LEAGUE_EDITOR_MLB; self.bar.heading = mlb || self.leagueEditor == LEAGUE_EDITOR_KBO ? [NSString stringWithFormat:@"🏟 %@ 본부", top_league()] : @"🏟 구단 본부"; self.bar.line = @"";
    club_view(0); profile_scale(0);
    NSButton *quit = primary(button(self.bar, @"창 닫기", NSMakeRect(0, 0, 82, 25), self.window, @selector(performClose:)));
    self.scaleMenu = popup(self.bar, @[[@"기준: " stringByAppendingString:top_league()]], NSMakeRect(0, 0, 132, 25), self, @selector(scaleChanged:)); self.scaleMenu.bezelColor = tone(TONE_SCALE);
    self.seasonMenu = popup(self.bar, @[@"시즌"], NSMakeRect(0, 0, 126, 25), self, @selector(seasonChanged:));
    self.sizeMenu = popup(self.bar, @[@"가 작게", @"가 보통", @"가 크게"], NSMakeRect(0, 0, 84, 25), self, @selector(sizeChanged:)); [self.sizeMenu selectItemAtIndex:1];
    self.themeButton = button(self.bar, @"", NSMakeRect(0, 0, 28, 25), self, @selector(switchTheme:)); [self nameTheme];
    self.haltButton = button(self.bar, @"■ 자동 진행 중지", NSMakeRect(0, 0, 122, 25), self, @selector(haltRun:)); self.haltButton.contentTintColor = N_BAD; self.haltButton.hidden = YES; self.haltButton.toolTip = @"오늘 경기까지 치르고 멈춰요";
    self.barButtons = @[ quit, self.haltButton, self.themeButton, self.sizeMenu, button(self.bar, @"↔ 넓게", NSMakeRect(0, 0, 60, 25), self.window, @selector(zoom:)), self.scaleMenu, self.seasonMenu, button(self.bar, @"→ 화면배치 저장", NSMakeRect(0, 0, 108, 25), self, @selector(saveLayout:)), button(self.bar, @"? 도움말", NSMakeRect(0, 0, 74, 25), self, @selector(showHelp:)) ];
    __weak Editor *w = self;
    self.bar.onChip = ^(NSInteger i) { if (!i) [w shellRefresh:nil]; };
    self.pageTabs.onPick = ^(NSInteger i) { [w openPage:page_defs[[w pagesIn:page_defs[[w shownPage]].group][(NSUInteger)i].intValue].page]; };
    NSMutableArray *items = [NSMutableArray arrayWithObject:@[ find_item, @"🔍", find_item ]];
    for (NSString *g in [self groups]) [items addObject:@[ g, group_icon(g), g, group_holds(g) ]];
    self.side.items = items;
    self.side.onPick = ^(NSString *g) {   // a group opens on the page last used in it
        if ([g isEqual:find_item]) { [w openPage:@"1군 로스터"]; [w focusSearch]; return; }
        if (![page_defs[[w shownPage]].group isEqual:g]) [w openPage:w.lastPages[g] ?: page_defs[[w pagesIn:g].firstObject.intValue].page];
    };
    self.lastPages = [NSMutableDictionary dictionary]; [self buildPageMenu];
}
- (void)buildPageMenu {
    NSMenu *bar = NSApp.mainMenu; NSInteger old = [bar indexOfItemWithTag:'page']; if (old >= 0) [bar removeItemAtIndex:old];
    if (!bar) return;
    NSMenuItem *top = [bar insertItemWithTitle:@"화면" action:nil keyEquivalent:@"" atIndex:MAX(0, bar.numberOfItems - 1)]; top.tag = 'page'; NSMenu *m = top.submenu = [[NSMenu alloc] initWithTitle:@"화면"]; int k = 0;
    for (NSString *g in [self groups]) { NSMenuItem *i = [m addItemWithTitle:[NSString stringWithFormat:@"%@ %@", group_icon(g), g] action:@selector(menuGroup:) keyEquivalent:++k < 10 ? @(k).stringValue : @""]; i.target = self; i.representedObject = g; }
    [m addItem:NSMenuItem.separatorItem];
    NSMenuItem *b = [m addItemWithTitle:@"이전 하위 탭" action:@selector(menuStep:) keyEquivalent:@"["], *f = [m addItemWithTitle:@"다음 하위 탭" action:@selector(menuStep:) keyEquivalent:@"]"]; b.target = f.target = self; b.tag = -1; f.tag = 1;
    NSMenuItem *s = [m addItemWithTitle:@"선수 검색" action:@selector(menuFind:) keyEquivalent:@"f"]; s.target = self;
}
- (void)menuGroup:(NSMenuItem *)i { self.side.onPick(i.representedObject); }
- (void)menuStep:(NSMenuItem *)i { NSInteger n = (NSInteger)self.pageTabs.items.count; if (n > 1) self.pageTabs.onPick((self.pageTabs.selected + i.tag + n) % n); }
- (void)menuFind:(id)s { self.side.onPick(find_item); }
- (void)sizeChanged:(NSPopUpButton *)p { static const CGFloat k[] = { .88, 1, 1.14 }; [self zoomBy:k[p.indexOfSelectedItem]]; }
- (void)seasonChanged:(NSPopUpButton *)p { club_view(p.indexOfSelectedItem ? (int)p.selectedItem.tag : 0); [self refreshTab]; }
static NSString *scale_name;
NSString *profile_scale_name(void) { return scale_name ?: top_league(); }
- (void)scaleChanged:(NSPopUpButton *)p { scale_name = p.selectedItem.representedObject; profile_scale(p.indexOfSelectedItem ? (int)p.selectedItem.tag : 0); [self refreshTab]; }
void profile_scale_fill(NSPopUpButton *m) {
    NSPopUpButton *all = shell.scaleMenu; for (NSMenuItem *i in all.itemArray) [m addItemWithTitle:i.representedObject ?: top_league()];
    if (!m.numberOfItems) [m addItemWithTitle:top_league()];
    [m selectItemAtIndex:MAX(0, all.indexOfSelectedItem)];
}
void profile_scale_pick(NSInteger i) { if (i < 0 || i >= shell.scaleMenu.numberOfItems) return; [shell.scaleMenu selectItemAtIndex:i]; [shell scaleChanged:shell.scaleMenu]; }
- (void)fillMenus {   // seasons he can look back on, and the leagues of my organization to measure ratings against
    int season = club_season(), was = self.seasonMenu.indexOfSelectedItem > 0 ? (int)self.seasonMenu.selectedItem.tag : 0; enum { BACK = 6 };
    [self.seasonMenu removeAllItems];
    for (int i = 0; i < BACK; i++) { [self.seasonMenu addItemWithTitle:[NSString stringWithFormat:@"%d 시즌%@", season - i, i ? @"" : @"(현재)"]]; self.seasonMenu.lastItem.tag = season - i; }
    if (was) [self.seasonMenu selectItemWithTag:was];
    int my = g_my_team(), base = club_league(my), chosen = self.scaleMenu.indexOfSelectedItem > 0 ? (int)self.scaleMenu.selectedItem.tag : 0, leagues[16], n = club_leagues(leagues, 16); char name[96];
    [self.scaleMenu removeAllItems];
    for (int i = 0; i < n; i++) {
        int lg = leagues[i]; NSString *n = lg == base && self.leagueEditor != LEAGUE_EDITOR_GENERAL ? top_league() : g_league_name(lg, name, sizeof name) ? S(name) : [NSString stringWithFormat:@"리그 %d", lg];
        [self.scaleMenu addItemWithTitle:[@"기준: " stringByAppendingString:n]]; self.scaleMenu.lastItem.tag = lg; self.scaleMenu.lastItem.representedObject = n;
    }
    if (chosen) [self.scaleMenu selectItemWithTag:chosen];
    if (self.scaleMenu.indexOfSelectedItem < 0) [self.scaleMenu selectItemAtIndex:0];
    scale_name = self.scaleMenu.selectedItem.representedObject;
}
- (NSView *)flexTab:(NSString *)page {
    NSTabViewItem *it = [[NSTabViewItem alloc] initWithIdentifier:page]; NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 896, 570)];
    it.view = v; [self.tabs addTabViewItem:it]; return v;
}
- (void)haltRun:(id)b { season_stop(); self.haltButton.enabled = NO; }
- (void)watchRun {   // once a second: the stop button is on every page while the seasons are being played
    static SeasonRun r; r.state = RUN_IDLE; season_status(&r); bool on = r.state == RUN_PLAYING; if (on != self.haltButton.hidden) return;
    self.haltButton.hidden = !on; self.haltButton.enabled = YES; [self layoutShell:self.window.contentView.bounds.size];
}
- (void)layoutShell:(NSSize)s {   // the root view is not flipped
    CGFloat w = s.width, y = s.height - BAR_H, x = SIDE + 14, cw = w - x - 14;
    self.bar.frame = NSMakeRect(0, y, w, BAR_H); self.side.frame = NSMakeRect(0, 0, SIDE, y);
    CGFloat right = w - 14;
    for (NSButton *b in self.barButtons) { if (b == self.haltButton && b.hidden) continue; CGFloat bw = b.frame.size.width; b.frame = NSMakeRect(right - bw, 8, bw, 25); right -= bw + 6; }
    self.bar.room = w - right;
    ((Canvas *)self.window.contentView).panel = NSMakeRect(SIDE, y - TABS_H, w - SIDE, TABS_H);
    self.pageTabs.frame = NSMakeRect(x - 6, y - TABS_H, cw + 12, TABS_H); y -= TABS_H + 4;
    self.about.frame = NSMakeRect(x + 2, y - ABOUT_H + 4, cw - 4, 17); y -= ABOUT_H;
    self.strip.hidden = [@[@"타순", @"투수진", @"마이너 관제", @"직원 교체", @"40인 가드", @"어워드 레이스", @"마일스톤"] containsObject:page_defs[[self shownPage]].page];   // these bring their own cards
    if (!self.strip.hidden) { self.strip.frame = NSMakeRect(x - 2, y - STRIP_H, cw + 4, STRIP_H); y -= STRIP_H; }
    self.tabs.frame = NSMakeRect(SIDE - 6, 2, w - SIDE + 8, y - 2);
}
- (void)syncTabs {
    int at = [self shownPage]; NSString *g = page_defs[at].group; NSArray<NSNumber *> *in = [self pagesIn:g];
    self.lastPages[g] = page_defs[at].page;
    NSMutableArray *items = [NSMutableArray array]; NSInteger sel = 0;
    for (NSNumber *n in in) {
        const PageDef *d = &page_defs[n.intValue]; if (n.intValue == at) sel = (NSInteger)items.count;
        NSString *badge = d->badge; if ([badge isEqual:@"#"]) badge = self.movesCount > 0 ? @(self.movesCount).stringValue : @"";
        [items addObject:@[ page_title(self.leagueEditor, n.intValue), badge ]];
    }
    self.pageTabs.items = items; self.pageTabs.selected = sel; self.side.current = g;
    bool reserve = shell_rules.season && shell_rules.value[RULE_RESERVE] && shell_rules.value[RULE_FA_YEARS] <= 0;
    NSString *what = reserve && [page_defs[at].page isEqual:@"스토브리그"] ? @"계약이 끝나는 우리 선수의 보유·정리와 소속 없는 선수 영입 추천 · 실제 선수 기록 기준" : self.leagueEditor == LEAGUE_EDITOR_KBO && [page_defs[at].page isEqual:@"스토브리그"] ? @"우리 선수 재계약·연장, 외인 재계약과 교체 비교, 예산 계획" : page_defs[at].about;
    NSMutableAttributedString *path = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@  ›  ", g] attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightMedium], NSForegroundColorAttributeName: C_MUTED }];
    [path appendAttributedString:[[NSAttributedString alloc] initWithString:page_title(self.leagueEditor, at) attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:12.5 weight:NSFontWeightBold], NSForegroundColorAttributeName: C_INK }]];
    [path appendAttributedString:[[NSAttributedString alloc] initWithString:[@"    " stringByAppendingString:what] attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:11.5], NSForegroundColorAttributeName: C_SLATE }]];
    self.about.attributedStringValue = path;
    [self layoutShell:self.window.contentView.bounds.size];
}
- (void)shellRefresh:(id)s { [self refreshShell]; [self refreshTab]; }

static NSImage *team_logo(int team) {   // the save's own web pages carry every club's logo as a PNG
    char file[200]; if (!club_logo(team, file, sizeof file)) return nil;
    NSString *images = save_images(S(g_save_raw())); if (!images) return nil;
    NSString *base = [images stringByAppendingFormat:@"/team_logos/%@", S(file).stringByDeletingPathExtension];
    for (NSString *end in @[ @".png", @"_110.png", @"_50.png", @"_40.png" ]) { NSImage *im = [[NSImage alloc] initWithContentsOfFile:[base stringByAppendingString:end]]; if (im) return im; }
    return nil;
}
- (void)showClubs:(const ClubLine *)c count:(int)n park:(NSString *)park seats:(int)seats {
    const ClubLine *my = NULL; for (int i = 0; i < n; i++) if (c[i].mine) my = &c[i];
    if (!my) return;
    double ops[CLUB_MAX], era[CLUB_MAX], e = 0; for (int i = 0; i < n; i++) { ops[i] = c[i].ops; era[i] = c[i].era; e += c[i].era / n; }
    int season = self.saveDb ? club_season() : 2027, y = 2027, m = 7, d = 30; if (self.saveDb) g_date(&y, &m, &d);
    static NSString *const wd[] = { @"일요일", @"월요일", @"화요일", @"수요일", @"목요일", @"금요일", @"토요일" };
    NSString *group = S(my->group);
    NSMutableArray *line = [NSMutableArray arrayWithObjects:[NSString stringWithFormat:@"%d 시즌", season], [NSString stringWithFormat:@"%d년 %d월 %d일 %@", y, m, d, wd[((days_from_civil(y, m, d) + 4) % 7 + 7) % 7]], nil];
    if (park.length) [line addObject:seats ? [NSString stringWithFormat:@"%@ (수용 %@)", park, [NSNumberFormatter localizedStringFromNumber:@(seats) numberStyle:NSNumberFormatterDecimalStyle]] : park];
    group = [group stringByReplacingOccurrencesOfString:@" 디비전" withString:@""]; NSString *first = [group componentsSeparatedByString:@" "].firstObject, *half = [first isEqual:@"AL"] ? @"아메리칸 리그 (AL)" : [first isEqual:@"NL"] ? @"내셔널 리그 (NL)" : first.length ? first : @"-";
    NSString *where = my->pos ? [NSString stringWithFormat:@"%@ %d위", group, my->pos] : group;
    self.side.abbr = S(my->abbr); self.side.team = S(my->name); self.side.record = [NSString stringWithFormat:@"%d-%d (%@)", my->w, my->l, where];
    self.side.logo = self.saveDb ? team_logo(my->id) : nil; self.side.needsDisplay = YES;
    ClubFunds f = self.saveDb ? team_funds(my->id) : (ClubFunds){ .valid = true, .budget = 265000000, .payroll = 241000000, .room = 24000000 };
    NSMutableArray *chips = [NSMutableArray array]; bool funds = f.valid && f.budget > 0;
    [chips addObject:@[ @"● 실시간 ↻", N_GOOD ]];
    [chips addObject:@[ [NSString stringWithFormat:@"%@능력치 20–80 · 기준 %@", funds ? [NSString stringWithFormat:@"예산 %.0f%% 사용 · ", 100.0 * f.payroll / f.budget] : @"", profile_scale_name()], funds && f.room < 0 ? N_BAD : C_SLATE ]];
    if (funds) [line addObject:[NSString stringWithFormat:@"여유 %@", money_m(f.room)]];
    self.bar.line = [line componentsJoinedByString:@"  |  "]; self.bar.chips = chips;
    bool played = my->g > 0; int total = self.saveDb ? self.seasonGames : 162; NSString *lg = self.leagueEditor != LEAGUE_EDITOR_GENERAL ? top_league() : @"리그";
    int er = value_rank(era, n, my->era, false), or_ = value_rank(ops, n, my->ops, true);
    self.strip.cards = @[
        @[ @"🏟 소속 리그", half, group.length ? group : @"-" ],
        @[ [NSString stringWithFormat:@"🏆 %@ %d 시즌 기록", lg, season], played ? [NSString stringWithFormat:@"%d-%d (%@)", my->w, my->l, rate3(my->pct)] : @"아직 경기 전",
           [NSString stringWithFormat:@"(%@)%@%@", where, my->gb > 0 ? [NSString stringWithFormat:@" · %.1f경기 차", my->gb] : @"", my->streak ? [NSString stringWithFormat:@" · %d연%@", abs(my->streak), my->streak > 0 ? @"승" : @"패"] : @""], my->pct >= .5 ? N_GOOD : C_INK ],
        @[ @"🗓 경기 수", total ? [NSString stringWithFormat:@"%d / %d", my->g, total] : @(my->g).stringValue, [NSString stringWithFormat:@"득점 %d · 실점 %d", my->r, my->ra] ],
        @[ @"🛡 평균자책점 (ERA)", played ? [NSString stringWithFormat:@"%@ 전체 %d위 %.2f", lg, er, my->era] : @"-", played ? [NSString stringWithFormat:@"(리그 평균 %.2f)", e] : @"기록 없음", C_SELECT ],
        @[ @"⚔️ 팀 타율/출루율/장타율", played ? [NSString stringWithFormat:@"팀 타선 OPS %@", rate3(my->ops)] : @"-", played ? [NSString stringWithFormat:@"(%@ 전체 %d위) · %@/%@/%@", lg, or_, rate3(my->avg), rate3(my->obp), rate3(my->slg)] : @"기록 없음" ] ];
}
- (void)refreshShell {
    if (g_solo_db()) { stove_warm(); LeagueRuns now; league_now(&now); league_runs_use(&now); }
    static ClubLine c[CLUB_MAX]; int n = self.saveDb && g_solo_db() ? club_lines(c, CLUB_MAX) : 0;
    if (!n) { self.bar.line = S(g_context_problem()); self.bar.chips = @[]; self.side.team = nil; self.side.record = @"게임에서 세이브를 열어 주세요"; self.side.logo = nil; self.side.needsDisplay = YES; self.strip.cards = @[]; return; }
    [self fillMenus]; char park[120]; int seats; bool ok = club_park(park, sizeof park, &seats);
    enum { MY_GAMES = 400 }; static ClubGame g[MY_GAMES]; int games = club_games(g, MY_GAMES, true), season = club_season(); self.seasonGames = 0;
    for (int i = 0; i < games; i++) self.seasonGames += g[i].year == season;
    static ListRow r[1]; int moves; club_list(LIST_MOVES, r, 1, &moves); self.movesCount = moves;
    [self showClubs:c count:n park:ok ? S(park) : @"" seats:seats];
}
- (void)saveLayout:(id)s {
    [NSUserDefaults.standardUserDefaults setObject:NSStringFromRect(self.window.frame) forKey:layout_key];
    [NSUserDefaults.standardUserDefaults setObject:self.tabs.selectedTabViewItem.identifier forKey:page_key];
    self.about.stringValue = @"창 크기·위치와 시작 화면을 저장했어요";
}
- (void)restoreLayout {
    NSString *f = [NSUserDefaults.standardUserDefaults stringForKey:layout_key], *page = [NSUserDefaults.standardUserDefaults stringForKey:page_key];
    NSRect r = f ? NSRectFromString(f) : NSZeroRect;
    for (NSScreen *sc in NSScreen.screens) if (r.size.width > 0 && NSIntersectsRect(NSInsetRect(sc.visibleFrame, 80, 80), r)) { [self.window setFrame:r display:NO]; break; }
    if (page && self.saveDb) [self openPage:page];
}
- (void)showHelp:(NSButton *)s {
    NSPopover *p = [NSPopover new]; p.behavior = NSPopoverBehaviorTransient;
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 214)]; NSViewController *c = [NSViewController new]; c.view = v;
    heading(v, @"사용법", NSMakeRect(16, 182, 320, 20));
    label(v, @"• 선수 이름에 마우스를 올리면 요약 카드, 이름을 누르면 프로필 창이 열려요.\n• 열 제목을 누르면 그 값으로 정렬하고, 다시 누르면 순서가 뒤집혀요.\n• 능력치 20–80은 우리 리그 1군 평균이 50이에요.\n"
              "• OVR·POT은 게임 화면과 같은 스카우트 평가예요.\n• 왼쪽이 상위 탭(⌘1~⌘9), 위쪽 줄이 그 안의 하위 탭(⌘[ ⌘])이에요. ⌘F는 선수 검색. 초록색 ‘실시간’을 누르면 새로 읽어요.\n• ‘화면 배치 저장’은 창 크기와 지금 화면을 시작 화면으로 기억해요.\n• 에디터를 닫아도 게임은 그대로예요. Dock의 에디터 아이콘을 누르면 다시 열려요.", NSMakeRect(16, 12, 330, 166), font(12), C_SLATE);
    p.contentViewController = c; [p showRelativeToRect:s.bounds ofView:s preferredEdge:NSMinYEdge];
}
@end
