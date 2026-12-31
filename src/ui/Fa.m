// The free-agent market of a league with foreigners' places, ranked for my club, and how my men's ratings should move from here.
#import "Sheet.h"
#import "Shell.h"
#include "evaluation/lineup.h"
#include "fa.h"

static NSString *m2(double v) { return [NSString stringWithFormat:@"%@%@", v < 0 ? @"-" : @"", @(money_text(fabs(v), 2))]; }

enum { BY_SCORE, BY_WAR, BY_GAIN, BY_SURPLUS, BY_AGE, BY_POT, ORDERS }; static NSString *const order_name[ORDERS] = { @"종합 랭킹", @"실력", @"우리 팀 보탬", @"가성비", @"어린 순", @"잠재력" };
enum { SEATS = 12, PAGE = 60 }; static const int seat_spot[SEATS] = { 0, 11, 12, 2, 3, 4, 5, 6, 7, 8, 9, 10 };
static double sort_value(const FaMan *p, int by) {
    double v = by == BY_SCORE ? p->place.rank ? -p->place.rank : NAN : by == BY_WAR ? p->war : by == BY_GAIN ? p->gain : by == BY_SURPLUS ? p->surplus : by == BY_AGE ? -p->age : p->pot;
    return isnan(v) ? -1e18 : v;
}

@implementation FaSheet { FaMan *men; int n, order, seat, shown; FaInfo info; bool ok, cheap, ranked, fits; NSMutableSet<NSNumber *> *cart; }
- (BOOL)foreign { return NO; }
- (instancetype)init { if ((self = [super init])) { men = calloc(FA_MEN, sizeof *men); cart = [NSMutableSet set]; shown = PAGE; ranked = self.foreign; } return self; }   // thousands of foreigners are looking for work: first those better than anybody I could call up
- (void)load {
    ok = g_solo_db() != NULL; n = ok ? fa_market(self.foreign, men, FA_MEN, &info) : 0; ok = ok && info.first > 0;
    NSMutableSet *here = [NSMutableSet set]; for (int i = 0; i < n; i++) [here addObject:@(men[i].id)]; [cart intersectSet:here]; [self changed];
}
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc {
    static const char *const who[] = { "예시 선수 하나", "크리스토퍼 엔카나시온", "예시 선수 셋" }; bool f = self.foreign; ok = true; n = 40;
    info = (FaInfo){ .first = 2027, .all = f ? 812 : 40, .shut = { 120, 460, 31, 12 }, .out = f, .pitchers = 2, .hitters = 0, .pitcher_limit = 2, .hitter_limit = 2, .limit = 3, .salary_cap = 1000000, .years_cap = 1, .price = 900000, .minimum = 30000, .funds = { .valid = true, .budget = 12000000, .payroll = 10400000, .room = 1600000 } };
    if (!f) memset(info.shut, 0, sizeof info.shut);
    for (int i = 0; i < n; i++) {
        int spot = 2 + i % 11; men[i] = (FaMan){ .id = i + 1, .pos = spot > 10 ? 1 : spot, .role = spot, .spot = spot, .age = 24 + i % 13, .ovr = 66 - i, .pot = 68 - i, .war = 4.4 - .13 * i, .gain = 2.2 - .06 * i, .years = 1 + i % 3, .ask = 900000 - 18000 * i, .surplus = 2.1e6 - 9e4 * i, .open = f || i % 9 != 8, .out = f && spot > 10 ? 900 : 0, .out_pitches = true, .out_name = "예시 외인 투수", .at = { 66 - i, 65 - i, 63 - i } };
        men[i].place = i < 30 ? (FaPlace){ .rank = i + 1, .score = 97 - 3 * i, .part = { 98 - 3 * i, 95 - 3 * i, 97 - 3 * i } } : (FaPlace){ .rank = i + 1 };
        strlcpy(men[i].name, who[i % 3], sizeof men[i].name); strlcpy(men[i].nation, f ? "도미니카 공화국" : "대한민국", sizeof men[i].nation);
    }
    [cart addObject:@1]; [cart addObject:@3];
}
- (void)by:(int)o { order = o; [self changed]; }
- (void)sit:(NSInteger)s { seat = (int)s; shown = PAGE; [self changed]; }
- (void)turn:(int)w { if (w == 0) cheap = !cheap; else if (w == 1) ranked = !ranked; else fits = !fits; shown = PAGE; [self changed]; }
- (void)more { shown += PAGE; [self changed]; }
- (void)take:(int)id { if ([cart containsObject:@(id)]) [cart removeObject:@(id)]; else [cart addObject:@(id)]; [self changed]; }
- (void)empty { [cart removeAllObjects]; [self changed]; }
- (int)room:(bool)pitcher { return foreign_room(info.pitchers + info.hitters, info.limit, pitcher ? info.pitchers : info.hitters, pitcher ? info.pitcher_limit : info.hitter_limit); }
- (bool)seated:(const FaMan *)p { return !self.foreign || [self room:p->pos == 1] != 0; }
- (bool)paid:(const FaMan *)p { return !info.funds.valid || p->ask <= info.funds.room; }
// The best of those I could sign today: ranked, within the money left, a foreigner with a place free.
- (const FaMan *)best:(int)by { const FaMan *b = NULL; for (int i = 0; i < n; i++) if (men[i].place.score && men[i].ask > 0 && [self paid:&men[i]] && (men[i].out ? men[i].gain > 0 : [self seated:&men[i]]) && (!b || sort_value(&men[i], by) > sort_value(b, by))) b = &men[i]; return b; }
static NSString *of(int used, int limit) { return limit > 0 ? [NSString stringWithFormat:@"%d/%d", used, limit] : [NSString stringWithFormat:@"%d", used]; }
- (CGFloat)cartAt:(CGFloat)y in:(Board *)b width:(CGFloat)w {
    double pay = 0, war = 0, gain = 0; int pit = 0, hit = 0; NSMutableSet *gone = [NSMutableSet set]; NSMutableArray *names = [NSMutableArray array];
    for (int i = 0; i < n; i++) if ([cart containsObject:@(men[i].id)]) { pay += men[i].ask; war += men[i].war; gain += isnan(men[i].gain) ? 0 : men[i].gain; if (men[i].pos == 1) pit++; else hit++; if (men[i].out && ![gone containsObject:@(men[i].out)]) { [gone addObject:@(men[i].out)]; if (men[i].out_pitches) pit--; else hit--; } [names addObject:S(men[i].name)]; }
    if (!names.count) return 0;
    double left = info.funds.room - pay; bool over = info.funds.valid && left < 0, full = false; NSString *seats = @"";
    if (self.foreign) { int p = info.pitchers + pit, h = info.hitters + hit; full = (info.limit > 0 && p + h > info.limit) || (info.pitcher_limit > 0 && p > info.pitcher_limit) || (info.hitter_limit > 0 && h > info.hitter_limit); seats = [NSString stringWithFormat:@" · 외인 자리 %@%@%@", of(p + h, info.limit), gone.count ? [NSString stringWithFormat:@" (%lu명 교체)", (unsigned long)gone.count] : @"", full ? @" 초과" : @""]; }
    __weak FaSheet *me = self; [b panel:NSMakeRect(0, y, w, 76) title:[NSString stringWithFormat:@"🧺 담은 선수 %lu명", (unsigned long)names.count] note:nil]; [b pill:@"비우기" at:NSMakePoint(w - 80, y + 9) on:NO tap:^{ [me empty]; }];
    [b parts:@[ @[ [NSString stringWithFormat:@"한 해 요구액 합계 %@", m2(pay)], C_INK ], @[ info.funds.valid ? [NSString stringWithFormat:@" · 영입 뒤 예산 여유 %@", m2(left)] : @"", over ? N_BAD : N_GOOD ], @[ seats, full ? N_BAD : C_SLATE ], @[ [NSString stringWithFormat:@" · WAR 합 %.1f, 한 명씩 넣었을 때 보탬 합 %+.1f승 · %@", war, gain, [names componentsJoinedByString:@", "]], C_SLATE, @0 ] ] at:NSMakePoint(14, y + 46) size:12 width:w - 28];
    return 88;
}
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    bool f = self.foreign; if (!ok) return empty_sheet(b, w, @"FA 시장을");
    if (info.level[0][2] <= 0 && self.editor.saveDb) return empty_sheet(b, w, @"능력치 전망을");
    __weak FaSheet *me = self; const FaMan *top = [self best:BY_SCORE], *help = [self best:BY_GAIN], *deal = [self best:BY_SURPLUS]; CGFloat y = 0;
    [b banner:NSMakeRect(0, 0, w, 44) color:top ? N_GOOD : C_SELECT parts:top ? @[ @"지금 영입 1순위: ", @[ [NSString stringWithFormat:@"%@ (%@, %d세)", S(top->name), spot_name(top->spot), top->age], N_GOOD ], @[ [NSString stringWithFormat:@" · 랭킹 %d위 · 요구액 %@ × %d년%@", top->place.rank, m2(top->ask), top->years, f ? top->out ? [NSString stringWithFormat:@" · %@ 대신 %+.1f승", S(top->out_name), top->gain] : @" · 예산과 외인 자리 안에서" : @" · 예산 안에서"], C_SLATE, @0 ] ] : @[ f ? @"지금 예산과 외인 자리로 영입할 수 있는 추천 선수가 없어요" : @"지금 국내 FA 중에는 대체 선수보다 나으면서 예산에 맞는 선수가 없어요" ]];
    y += 56; CGFloat cw = (w - 36) / 4;
    int kept = 0; for (int i = 0; i < SHUTS; i++) kept += info.shut[i];
    if (f) { int used = info.pitchers + info.hitters; bool full = [self room:true] == 0 && [self room:false] == 0; [b card:NSMakeRect(0, y, cw, 70) title:@"외인 자리 (1군)" value:info.limit < 0 ? @"없음" : info.limit ? [NSString stringWithFormat:@"%d / %d", used, info.limit] : [NSString stringWithFormat:@"%d · 제한 없음", used] color:full ? N_BAD : N_GOOD note:[NSString stringWithFormat:@"투수 %@ · 타자 %@%@", of(info.pitchers, info.pitcher_limit), of(info.hitters, info.hitter_limit), info.hurt ? [NSString stringWithFormat:@" · 부상 %d명 포함", info.hurt] : @""]]; }
    else { int r = 0; for (int i = 0; i < n; i++) r += men[i].place.score > 0; [b card:NSMakeRect(0, y, cw, 70) title:@"시장에 나온 국내 선수" value:[NSString stringWithFormat:@"%d명", info.all] color:nil note:[NSString stringWithFormat:@"대체 선수보다 나은 선수 %d명", r]]; }
    [b card:NSMakeRect(cw + 12, y, cw, 70) title:@"예산 여유" value:info.funds.valid ? m2(info.funds.room) : @"-" color:info.funds.valid && info.funds.room < 0 ? N_BAD : N_GOOD note:info.funds.valid ? [NSString stringWithFormat:@"예산 %@ · 페이롤 %@", m2(info.funds.budget), m2(info.funds.payroll)] : @"예산을 읽지 못했어요"];
    [b card:NSMakeRect(2 * (cw + 12), y, cw, 70) title:@"가장 보탬이 되는 선수" value:help ? S(help->name) : @"-" color:nil note:help && !isnan(help->gain) ? [NSString stringWithFormat:@"%@ · 한 시즌 %+.1f승", spot_name(help->spot), help->gain] : @"-"];
    [b card:NSMakeRect(3 * (cw + 12), y, cw, 70) title:@"가성비가 가장 좋은 선수" value:deal ? S(deal->name) : @"-" color:nil note:deal && !isnan(deal->surplus) ? [NSString stringWithFormat:@"%@ · 요구액보다 %@ 더 가치", spot_name(deal->spot), m2(deal->surplus)] : @"-"];
    y += 82; y += [self cartAt:y in:b width:w];
    static int idx[FA_MEN]; int m = 0;
    for (int i = 0; i < n; i++) { const FaMan *p = &men[i]; if ((!seat || p->spot == seat_spot[seat]) && (!cheap || (p->ask > 0 && [self paid:p])) && (!ranked || p->place.score) && (!fits || [self seated:p])) idx[m++] = i; }
    const FaMan *all = men; int by = order; mergesort_b(idx, (size_t)m, sizeof *idx, ^int(const void *p, const void *q) { double x = sort_value(&all[*(const int *)p], by), z = sort_value(&all[*(const int *)q], by); return x < z ? 1 : x > z ? -1 : *(const int *)p - *(const int *)q; });
    enum { ROW = 34, HEAD = 80 }; int show = MIN(m, shown); CGFloat foot = (show < m ? 40 : 10) + 40, h = HEAD + 30 + ROW * fmax(1, show) + foot;
    [b panel:NSMakeRect(0, y, w, h) title:f ? @"🌏 외인 FA 랭킹" : @"✍️ 국내 FA 랭킹" note:[NSString stringWithFormat:@"%d명 · 종합 점수는 실력·보탬·가성비가 시장에서 몇 %% 위치인지의 평균이에요", m]];
    CGFloat x = 14; for (int o = 0; o < ORDERS; o++) x += [b pill:order_name[o] at:NSMakePoint(x, y + 40) on:order == o tap:^{ [me by:o]; }] + 5;
    NSMutableArray *seats = [NSMutableArray arrayWithObject:@"모든 포지션"]; for (int i = 1; i < SEATS; i++) [seats addObject:spot_name(seat_spot[i])];
    [b menu:seats chosen:seat in:NSMakeRect(x + 6, y + 39, 116, 28) pick:^(NSInteger i) { [me sit:i]; }]; x += 136;
    NSString *ticks[3] = { @"예산 안에서", @"대체 선수보다 나은 선수만", @"빈 외인 자리에 맞게" }; bool on[3] = { cheap, ranked, fits };
    for (int t = 0; t < (f ? 3 : 2); t++) { [b tick:ticks[t] on:on[t] at:NSMakePoint(x, y + 44) tap:^{ [me turn:t]; }]; x += text_width(ticks[t], 12, NSFontWeightSemibold) + 34; }
    NSMutableArray *rows = [NSMutableArray array];
    for (int r = 0; r < show; r++) {
        const FaMan *p = &men[idx[r]]; NSMutableArray *tags = [NSMutableArray array]; if (f && p->nation[0]) [tags addObject:@[ S(p->nation), C_SLATE ]]; if (p->out) [tags addObject:@[ [NSString stringWithFormat:@"↔ %@", S(p->out_name)], p->gain > .05 ? N_GOOD : C_MUTED ]]; if (!p->open) [tags addObject:@[ @"우리와 계약 안 함", N_BAD ]];
        double change = p->at[FA_YEARS - 1] - p->at[0];
        [rows addObject:@[ @"", p->place.rank ? @[ @"text", [NSString stringWithFormat:@"%d위", p->place.rank], p->place.rank <= 3 && p->place.score ? N_GOOD : C_INK, @1 ] : @[ @"text", @"-", C_MUTED ], @[ @"name", N(p->id), S(p->name), tags ], @[ @"tag", spot_name(p->spot), C_SELECT ], [NSString stringWithFormat:@"%d", p->age], @[ @"pair", N(p->ovr), N(p->pot) ],
                           p->place.score ? @[ @"bar", N(p->place.score / 100.0), [NSString stringWithFormat:@"%d점", p->place.score] ] : @[ @"text", @"대체 선수 수준", C_MUTED ],
                           p->place.score ? @[ @"parts", @[ @[ [NSString stringWithFormat:@"%d", p->place.part[FA_WAR]], C_INK ], @[ [NSString stringWithFormat:@" · %d · %d", p->place.part[FA_GAIN], p->place.part[FA_SURPLUS]], C_SLATE ] ] ] : @"-",
                           [NSString stringWithFormat:@"%.1f", p->war], isnan(p->gain) ? @"-" : @[ @"text", [NSString stringWithFormat:@"%+.1f승", p->gain], p->gain > .05 ? N_GOOD : p->out && p->gain < -.05 ? N_BAD : C_MUTED ],
                           p->ask ? @[ @"text", [NSString stringWithFormat:@"%@ × %d년", m2(p->ask), p->years], [self paid:p] ? C_INK : N_BAD ] : @"-", isnan(p->surplus) ? @"-" : @[ @"text", m2(p->surplus), p->surplus > 0 ? N_GOOD : N_BAD ],
                           p->at[0] < 0 ? @"-" : @[ @"text", [NSString stringWithFormat:@"%.0f → %.0f", p->at[0], p->at[FA_YEARS - 1]], change > .5 ? N_GOOD : change < -.5 ? N_BAD : C_SLATE ] ]];
    }
    [b table:@[ @[ @"담기", @40 ], @[ @"랭킹", @46 ], @[ @"선수", f ? @240 : @200 ], @[ @"포지션", @52 ], @[ @"나이", @38 ], @[ @"현재/잠재", @84 ], @[ @"종합 점수", @120 ], @[ @"실력·보탬·가성비", @104 ], @[ @"예상 WAR", @58 ], @[ info.out ? @"교체 효과" : @"우리 팀 보탬", @74 ], @[ @"요구액", @116 ], @[ @"가성비", @76 ], @[ [NSString stringWithFormat:@"%d년 뒤", FA_YEARS - 1], @72 ] ] rows:rows at:NSMakePoint(12, y + HEAD - 4) width:w - 24 line:ROW mine:nil];
    for (int r = 0; r < show; r++) { int id = men[idx[r]].id; [b tick:@"" on:[cart containsObject:@(id)] at:NSMakePoint(26, y + HEAD - 4 + 30 + r * ROW + 8) tap:^{ [me take:id]; }]; }
    if (!m) text(@"조건에 맞는 선수가 없어요.", NSMakeRect(24, y + HEAD + 36, 300, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    CGFloat end = y + HEAD + 30 + ROW * fmax(1, show) + 6; if (show < m) { [b pill:[NSString stringWithFormat:@"%d명 더 보기", MIN(PAGE, m - show)] at:NSMakePoint(14, end) on:NO tap:^{ [me more]; }]; end += 34; }
    NSString *why = f ? [NSString stringWithFormat:@"외국인 FA %d명 중 KBO에 올 가능성이 없는 %d명은 뺐어요: 규정상 계약 불가 %d · KBO행 거절 %d · 우리 구단 거절 %d · 요구액이 외인 연봉 상한%@ 초과 %d", info.all, kept, info.shut[SHUT_RULES], info.shut[SHUT_LEAGUE], info.shut[SHUT_CLUB], info.salary_cap ? [NSString stringWithFormat:@"(%@)", m2(info.salary_cap)] : @"", info.shut[SHUT_MONEY]]
        : @"예상 WAR은 대체 선수보다 더하는 승수, 보탬은 지금 1군에 넣었을 때 늘어나는 승수예요. 가성비는 그 WAR의 시장 가격에서 요구액을 뺀 값이에요.";
    text(why, NSMakeRect(16, end + 6, w - 32, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    return y + h;
}
@end
@implementation HomeMarketSheet @end
@implementation AwayMarketSheet - (BOOL)foreign { return YES; } @end

static NSString *day_of(const int d[3]) { return [NSString stringWithFormat:@"%d년 %d월 %d일", d[0], d[1], d[2]]; }
@implementation StandInSheet { FaMan *men; int n, chosen, shown; StandIns info; bool ok, dear; }   // dear: those past my budget too
- (instancetype)init { if ((self = [super init])) { men = calloc(FA_MEN, sizeof *men); shown = PAGE; } return self; }
- (void)load { ok = g_solo_db() != NULL; n = ok ? fa_stand_ins(men, FA_MEN, &info) : 0; if (chosen >= info.n) chosen = 0; [self changed]; }
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc {
    static const char *const who[] = { "예시 선수 하나", "크리스토퍼 엔카나시온", "예시 선수 셋" }; ok = true; n = 24;
    info = (StandIns){ .n = 2, .man = { { .id = 901, .pos = 1, .spot = 11, .ovr = 66, .length = 75, .left = 58, .back = { 2027, 7, 14 }, .seat = true, .share = .31, .name = "예시 외인 투수" }, { .id = 902, .pos = 3, .spot = 3, .ovr = 61, .length = 45, .left = 45, .back = { 2027, 7, 1 }, .share = .24, .name = "예시 외인 타자" } },
                        .funds = { .valid = true, .budget = 12000000, .payroll = 11200000, .room = 800000 }, .salary_cap = 1000000, .rated = true };
    for (int i = 0; i < n; i++) {
        bool pit = i % 3 != 2; men[i] = (FaMan){ .id = i + 1, .pos = pit ? 1 : 3 + i % 5, .spot = pit ? 11 : 3 + i % 5, .age = 25 + i % 11, .ovr = 63 - i, .pot = 64 - i, .war = 3.4 - .12 * i, .gain = 2.9 - .11 * i, .years = 1, .ask = 950000 - 30000 * i, .open = true };
        if (!pit) { men[i].out = 903; strlcpy(men[i].out_name, "예시 외인 야수", sizeof men[i].out_name); }
        strlcpy(men[i].name, who[i % 3], sizeof men[i].name); strlcpy(men[i].nation, "도미니카 공화국", sizeof men[i].nation);
    }
}
- (void)pick:(int)i { chosen = i; shown = PAGE; [self changed]; }
- (void)money { dear = !dear; shown = PAGE; [self changed]; }
- (void)more { shown += PAGE; [self changed]; }
- (bool)paid:(const FaMan *)p { return !info.funds.valid || p->ask <= info.funds.room; }
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    if (!ok) return empty_sheet(b, w, @"FA 시장을");
    if (!info.n) { [b panel:NSMakeRect(0, 0, w, 84) title:@"지금은 대체 외인이 필요 없어요" note:nil]; text([NSString stringWithFormat:@"우리 외국인 선수가 %d주 이상의 부상으로 부상자 명단에 오르면, 돌아올 때까지 쓸 선수를 FA 시장에서 찾아 여기에 보여줘요.", LONG_INJURY / 7], NSMakeRect(14, 46, w - 28, 18), 12, NSFontWeightRegular, C_SLATE, NSTextAlignmentLeft); return 84; }
    if (!info.rated && self.editor.saveDb) return empty_sheet(b, w, @"능력치 전망을");
    __weak StandInSheet *me = self; const HurtMan *h = &info.man[chosen]; static int idx[FA_MEN]; int m = 0, kind = 0; const FaMan *top = NULL;
    for (int i = 0; i < n; i++) { const FaMan *p = &men[i]; if (!stands_in(h->spot, p->spot)) continue; kind++; bool paid = [self paid:p]; if (paid && !top) top = p; if (paid || dear) idx[m++] = i; }
    CGFloat y = 0; if (info.n > 1) { CGFloat x = 0; for (int i = 0; i < info.n; i++) x += [b pill:[NSString stringWithFormat:@"%@ (%@)", S(info.man[i].name), spot_name(info.man[i].spot)] at:NSMakePoint(x, y) on:i == chosen tap:^{ [me pick:i]; }] + 6; y += 36; }
    [b banner:NSMakeRect(0, y, w, 44) color:top ? N_GOOD : C_SELECT parts:top ? @[ [NSString stringWithFormat:@"%@ 대신: ", S(h->name)], @[ [NSString stringWithFormat:@"%@ (%@, %d세)", S(top->name), spot_name(top->spot), top->age], N_GOOD ], @[ [NSString stringWithFormat:@" · 결장하는 동안 %+.2f승 · 요구액 %@%@", top->gain * h->share, m2(top->ask), top->out ? [NSString stringWithFormat:@" · 자리가 차서 %@ 자리에", S(top->out_name)] : @""], C_SLATE, @0 ] ] : @[ kind ? @"예산 안에서 쓸 수 있는 대체 선수가 없어요" : @"지금 FA 시장에는 빈자리를 메워 줄 외국인 선수가 없어요" ]];
    y += 56; CGFloat cw = (w - 36) / 4;
    [b card:NSMakeRect(0, y, cw, 70) title:@"다친 선수" value:S(h->name) color:nil note:[NSString stringWithFormat:@"%@ · 능력치 %d · 부상 기간 %@", spot_name(h->spot), h->ovr, h->career ? @"선수 생명 끝" : [NSString stringWithFormat:@"%d일", h->length]]];
    [b card:NSMakeRect(cw + 12, y, cw, 70) title:@"복귀까지" value:h->career ? @"복귀 불가" : [NSString stringWithFormat:@"%d일", h->left] color:N_BAD note:h->career ? @"새 외인을 찾는 편이 나아요" : [NSString stringWithFormat:@"%@ 예정 · 시즌의 %.0f%% 결장", day_of(h->back), 100 * h->share]];
    [b card:NSMakeRect(2 * (cw + 12), y, cw, 70) title:@"외인 자리" value:h->seat ? @"비어 있음" : @"다 찼어요" color:h->seat ? N_GOOD : N_BAD note:h->seat ? @"다친 선수 자리에 바로 넣을 수 있어요" : @"이미 대신 뛰는 외인이 있어요"];
    [b card:NSMakeRect(3 * (cw + 12), y, cw, 70) title:@"예산 여유" value:info.funds.valid ? m2(info.funds.room) : @"-" color:info.funds.valid && info.funds.room < 0 ? N_BAD : N_GOOD note:info.funds.valid ? [NSString stringWithFormat:@"예산 %@ · 페이롤 %@", m2(info.funds.budget), m2(info.funds.payroll)] : @"예산을 읽지 못했어요"];
    y += 82; enum { ROW = 34, HEAD = 80 }; int show = MIN(m, shown); CGFloat h2 = HEAD + 30 + ROW * fmax(1, show) + (show < m ? 40 : 10) + 40;
    [b panel:NSMakeRect(0, y, w, h2) title:@"🩹 대체 외인 후보" note:[NSString stringWithFormat:@"%d명 · 다치지 않은 외국인 %@ 중 결장하는 동안 보탬이 큰 순", m, h->spot == 11 ? @"선발 투수" : h->spot == 12 ? @"투수" : @"타자"]];
    [b tick:@"예산을 넘는 선수도 보기" on:dear at:NSMakePoint(14, y + 44) tap:^{ [me money]; }];
    NSMutableArray *rows = [NSMutableArray array]; bool swaps = false; for (int r = 0; r < m; r++) swaps = swaps || men[idx[r]].out;
    for (int r = 0; r < show; r++) {
        const FaMan *p = &men[idx[r]]; NSMutableArray *tags = [NSMutableArray array]; if (p->nation[0]) [tags addObject:@[ S(p->nation), C_SLATE ]]; if (p->out) [tags addObject:@[ [NSString stringWithFormat:@"↔ %@", S(p->out_name)], C_MUTED ]];
        [rows addObject:@[ [NSString stringWithFormat:@"%d", r + 1], @[ @"name", N(p->id), S(p->name), tags ], @[ @"tag", spot_name(p->spot), C_SELECT ], [NSString stringWithFormat:@"%d", p->age], @[ @"pair", N(p->ovr), N(p->pot) ],
                           @[ @"text", [NSString stringWithFormat:@"%+.2f승", p->gain * h->share], N_GOOD, @1 ], [NSString stringWithFormat:@"%+.1f승", p->gain], [NSString stringWithFormat:@"%.1f", p->war], @[ @"text", [NSString stringWithFormat:@"%@ × %d년", m2(p->ask), p->years], [self paid:p] ? C_INK : N_BAD ] ]];
    }
    [b table:@[ @[ @"순위", @46 ], @[ @"선수", @300 ], @[ @"포지션", @60 ], @[ @"나이", @44 ], @[ @"현재/잠재", @90 ], @[ @"결장 동안 보탬", @110 ], @[ swaps ? @"교체 효과 (한 시즌)" : @"보탬 (한 시즌)", @120 ], @[ @"예상 WAR", @70 ], @[ @"요구액", @120 ] ] rows:rows at:NSMakePoint(12, y + HEAD - 4) width:w - 24 line:ROW mine:nil];
    if (!m) text(kind ? @"예산 안에 드는 선수가 없어요. 위의 ‘예산을 넘는 선수도 보기’를 켜 보세요." : @"조건에 맞는 선수가 없어요.", NSMakeRect(24, y + HEAD + 36, w - 48, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    CGFloat end = y + HEAD + 30 + ROW * fmax(1, show) + 6; if (show < m) { [b pill:[NSString stringWithFormat:@"%d명 더 보기", MIN(PAGE, m - show)] at:NSMakePoint(14, end) on:NO tap:^{ [me more]; }]; end += 34; }
    text(@"결장 동안 보탬은 다친 선수 없이 짠 지금 1군에 넣었을 때, 돌아올 날까지(시즌이 먼저 끝나면 그때까지) 늘어나는 승수예요. 요구액은 선수가 부르는 한 해 연봉이에요.", NSMakeRect(16, end + 6, w - 32, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    return y + h2;
}
@end

enum { FOR_ACTIVE, FOR_FARM, FOR_ALL, GROUPS }; static NSString *const group_name[GROUPS] = { @"1군", @"마이너", @"조직 전체" };
enum { BY_RISE, BY_FALL, BY_NOW, BY_WIDTH, MOVES }; static NSString *const move_name[MOVES] = { @"많이 오를 순", @"많이 떨어질 순", @"현재 능력치 순", @"변화 폭 큰 순" };
@implementation TcrSheet { TcrMan *men; int n, group, order, chosen; TcrInfo info; bool ok; }
- (instancetype)init { if ((self = [super init])) men = calloc(TCR_MEN, sizeof *men); return self; }
- (void)load { ok = g_solo_db() != NULL; n = ok ? tcr_men(men, TCR_MEN, &info) : 0; ok = ok && n > 0; [self changed]; }
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc {
    ok = true; n = 50; info = (TcrInfo){ .season = 2027, .randomness = 100, .learned = true }; for (int s = 0; s < 13; s++) { info.level[0][s] = 55; info.level[1][s] = 42; }
    for (int i = 0; i < n; i++) {
        int spot = 2 + i % 11, age = 19 + i % 18; men[i] = (TcrMan){ .id = i + 1, .pos = spot > 10 ? 1 : spot, .role = spot, .spot = spot, .age = age, .ovr = 62 - i / 2, .pot = 70 - i / 2, .rung = i < 26 ? 1 : 3 };
        strlcpy(men[i].name, i % 2 ? "예시 선수 하나" : "크리스토퍼 엔카나시온", sizeof men[i].name); strlcpy(men[i].lvl, i < 26 ? "1군" : "퓨처스", sizeof men[i].lvl);
        for (int k = 0; k <= TCR_YEARS; k++) { men[i].at[k] = 62 - i / 2 + (27 - age) * .35 * k; men[i].sd[k] = 2.4 * sqrt(k); }
    }
}
- (void)show:(int)g { group = g; [self changed]; }
- (void)by:(int)o { order = o; [self changed]; }
- (void)choose:(int)id { chosen = id; [self changed]; }
static double rise(const TcrMan *p) { return p->at[1] - p->at[0]; }
static double chance_up(const TcrMan *p) { return p->sd[1] > .05 ? ncdf(rise(p) / p->sd[1]) : rise(p) > 0 ? 1 : 0; }
- (void)chart:(const TcrMan *)p in:(NSRect)r {
    double lo = 1e9, hi = -1e9; for (int k = 0; k <= TCR_YEARS; k++) { lo = fmin(lo, p->at[k] - p->sd[k]); hi = fmax(hi, p->at[k] + p->sd[k]); }
    float reg = info.level[0][p->spot]; if (reg > 0) { lo = fmin(lo, reg); hi = fmax(hi, reg); } lo = floor(lo) - 1; hi = ceil(hi) + 1; CGFloat left = r.origin.x + 34, wide = r.size.width - 60, base = NSMaxY(r) - 24, tall = r.size.height - 46;
    CGFloat (^X)(int) = ^CGFloat(int k) { return left + wide * k / TCR_YEARS; }; CGFloat (^Y)(double) = ^CGFloat(double v) { return base - tall * (v - lo) / (hi - lo); };
    NSBezierPath *band = [NSBezierPath bezierPath], *line = [NSBezierPath bezierPath]; [band moveToPoint:NSMakePoint(X(0), Y(p->at[0] + p->sd[0]))];
    for (int k = 1; k <= TCR_YEARS; k++) [band lineToPoint:NSMakePoint(X(k), Y(p->at[k] + p->sd[k]))];
    for (int k = TCR_YEARS; k >= 0; k--) [band lineToPoint:NSMakePoint(X(k), Y(p->at[k] - p->sd[k]))];
    [band closePath]; [[C_SELECT colorWithAlphaComponent:.16] setFill]; [band fill];
    if (reg > 0) { [[C_MUTED colorWithAlphaComponent:.7] setFill]; for (CGFloat x = left; x < left + wide; x += 9) NSRectFillUsingOperation(NSMakeRect(x, Y(reg), 5, 1), NSCompositingOperationSourceOver); text([NSString stringWithFormat:@"리그 평균 주전 %.0f", reg], NSMakeRect(left + wide - 130, Y(reg) - 16, 130, 14), 10.5, NSFontWeightMedium, C_MUTED, NSTextAlignmentRight); }
    for (int k = 0; k <= TCR_YEARS; k++) { NSPoint q = NSMakePoint(X(k), Y(p->at[k])); if (k) [line lineToPoint:q]; else [line moveToPoint:q]; }
    line.lineWidth = 2; [C_SELECT setStroke]; [line stroke];
    for (int k = 0; k <= TCR_YEARS; k++) { pill(NSMakeRect(X(k) - 3.5, Y(p->at[k]) - 3.5, 7, 7), 3.5, C_SELECT, nil); text([NSString stringWithFormat:@"%.0f", p->at[k]], NSMakeRect(X(k) - 20, Y(p->at[k]) - 21, 40, 15), 12, NSFontWeightBold, C_INK, NSTextAlignmentCenter); text(k ? [NSString stringWithFormat:@"%d년 뒤 (%d세)", k, p->age + k] : [NSString stringWithFormat:@"지금 (%d세)", p->age], NSMakeRect(X(k) - 50, base + 6, 100, 15), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentCenter); }
}
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    if (!ok) return empty_sheet(b, w, @"선수단을"); if (info.level[0][2] <= 0) return empty_sheet(b, w, @"능력치 전망을");
    __weak TcrSheet *me = self; static int idx[TCR_MEN]; int m = 0; for (int i = 0; i < n; i++) if (men[i].spot && men[i].at[0] >= 0 && (group == FOR_ALL || (group == FOR_ACTIVE) == (men[i].rung <= 1))) idx[m++] = i;
    if (!m) { [b panel:NSMakeRect(0, 0, w, 84) title:@"예측할 선수가 없어요" note:nil]; CGFloat x = 14; for (int g = 0; g < GROUPS; g++) x += [b pill:group_name[g] at:NSMakePoint(x, 42) on:group == g tap:^{ [me show:g]; }] + 5; return 84; }
    const TcrMan *all = men, *up = &men[idx[0]], *down = up, *pick = NULL; double sum = 0; for (int i = 0; i < m; i++) { const TcrMan *p = &men[idx[i]]; if (rise(p) > rise(up)) up = p; if (rise(p) < rise(down)) down = p; if (p->id == chosen) pick = p; sum += rise(p); } if (!pick) pick = up;
    CGFloat cw = (w - 36) / 4, y = 0;
    [b card:NSMakeRect(0, y, cw, 70) title:@"이 세이브의 TCR 설정" value:info.randomness ? @(info.randomness).stringValue : @"0" color:nil note:info.randomness > 100 ? @"기본값 100보다 변화가 커요" : info.randomness < 100 ? @"기본값 100보다 변화가 작아요" : @"게임 기본값이에요"];
    [b card:NSMakeRect(cw + 12, y, cw, 70) title:@"1년 뒤 가장 오를 선수" value:S(up->name) color:nil note:[NSString stringWithFormat:@"%.0f → %.0f (%+.1f)", up->at[0], up->at[1], rise(up)]];
    [b card:NSMakeRect(2 * (cw + 12), y, cw, 70) title:@"1년 뒤 가장 떨어질 선수" value:S(down->name) color:nil note:[NSString stringWithFormat:@"%.0f → %.0f (%+.1f)", down->at[0], down->at[1], rise(down)]];
    [b card:NSMakeRect(3 * (cw + 12), y, cw, 70) title:[NSString stringWithFormat:@"%@ 평균 변화 (1년)", group_name[group]] value:[NSString stringWithFormat:@"%+.1f", sum / m] color:sum >= 0 ? N_GOOD : N_BAD note:info.learned ? @"이 세이브의 지난 성장 기록으로 예측" : @"기록이 쌓일 때까지 기본 곡선으로 예측"];
    y += 82; enum { CHART = 236, ROW = 32, HEAD = 80 }; [b panel:NSMakeRect(0, y, w, CHART) title:[NSString stringWithFormat:@"🔮 %@ (%@) 5년 예측", S(pick->name), spot_name(pick->spot)] note:@"선은 예상값, 색칠한 범위에 실제 값이 들어올 가능성은 약 3분의 2예요"]; [self chart:pick in:NSMakeRect(14, y + 34, w - 28, CHART - 40)];
    y += CHART + 12; int by = order; mergesort_b(idx, (size_t)m, sizeof *idx, ^int(const void *p, const void *q) { const TcrMan *s = &all[*(const int *)p], *t = &all[*(const int *)q]; double x = by == BY_RISE ? rise(s) : by == BY_FALL ? -rise(s) : by == BY_NOW ? s->at[0] : s->sd[1], z = by == BY_RISE ? rise(t) : by == BY_FALL ? -rise(t) : by == BY_NOW ? t->at[0] : t->sd[1]; return x < z ? 1 : x > z ? -1 : s->id - t->id; });
    CGFloat h = HEAD + 30 + ROW * m + 12, x = 14; [b panel:NSMakeRect(0, y, w, h) title:@"선수별 예측" note:@"예상 능력치 ± 흔들릴 수 있는 폭"];
    for (int g = 0; g < GROUPS; g++) x += [b pill:group_name[g] at:NSMakePoint(x, y + 40) on:group == g tap:^{ [me show:g]; }] + 5;
    x += 14; for (int o = 0; o < MOVES; o++) x += [b pill:move_name[o] at:NSMakePoint(x, y + 40) on:order == o tap:^{ [me by:o]; }] + 5;
    NSMutableArray *cols = [@[ @[ @"", @56 ], @[ @"선수", @200 ], @[ @"포지션", @52 ], @[ @"나이", @38 ], @[ @"현재/잠재", @84 ], @[ @"내년 오를 확률", @120 ] ] mutableCopy], *rows = [NSMutableArray array]; for (int k = 1; k <= TCR_YEARS; k++) [cols addObject:@[ [NSString stringWithFormat:@"%d년 뒤", k], @84 ]];
    NSMutableIndexSet *lit = [NSMutableIndexSet indexSet];
    for (int r = 0; r < m; r++) {
        const TcrMan *p = &men[idx[r]]; double c = chance_up(p); if (p == pick) [lit addIndex:(NSUInteger)r];
        NSMutableArray *row = [@[ @[ @"text", @"그래프", C_SELECT, @1 ], @[ @"name", N(p->id), S(p->name), p->rung > 1 && p->lvl[0] ? @[ @[ S(p->lvl), C_VIOLET ] ] : @[] ], @[ @"tag", spot_name(p->spot), C_SELECT ], [NSString stringWithFormat:@"%d", p->age], @[ @"pair", N(p->ovr), N(p->pot) ], @[ @"bar", N(c), [NSString stringWithFormat:@"%.0f%%", 100 * c] ] ] mutableCopy];
        for (int k = 1; k <= TCR_YEARS; k++) { double d = p->at[k] - p->at[0]; [row addObject:@[ @"parts", @[ @[ [NSString stringWithFormat:@"%.0f", p->at[k]], d > .5 ? N_GOOD : d < -.5 ? N_BAD : C_INK ], @[ [NSString stringWithFormat:@" ±%.1f", p->sd[k]], C_MUTED, @0 ] ] ]]; }
        [rows addObject:row];
    }
    [b table:cols rows:rows at:NSMakePoint(12, y + HEAD - 4) width:w - 24 line:ROW mine:lit];
    for (int r = 0; r < m; r++) { int id = men[idx[r]].id; [b area:NSMakeRect(12, y + HEAD - 4 + 30 + r * ROW, 56, ROW) tap:^{ [me choose:id]; }]; }
    return y + h;
}
@end
