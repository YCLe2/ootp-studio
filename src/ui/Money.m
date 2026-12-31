// The club's money and men over the seasons ahead: payroll by kind with the luxury tax, and who still plays where.
#import "Shell.h"
#import "Sheet.h"
#include "evaluation/office.h"
#include "office.h"
#include "evaluation/lineup.h"

static NSString *const pay_name[] = { @"-", @"계약", @"옵션", @"연봉조정 예상", @"최저 연봉", @"FA" };
static NSColor *pay_color(int k) { return k == PAY_CONTRACT ? C_SELECT : k == PAY_OPTION ? N_POT : k == PAY_ARBITRATION ? C_VIOLET : k == PAY_MINIMUM ? N_GOOD : C_MUTED; }
static NSString *m1(double v) { return [NSString stringWithFormat:@"%@", @(money_text(v, 1))]; }
static const char *const sample_name[] = { "예시 선수 하나", "예시 선수 둘", "예시 선수 셋", "예시 선수 넷", "예시 선수 다섯", "예시 선수 여섯" };
static int sample_men(OfficeMan *o, int n, bool market) {
    for (int i = 0; i < n; i++) {
        int spot = 2 + i % 11; spot = spot == 10 ? 11 : spot; int gone = market ? i % 5 : 1 + i % 7, base = 66 - i / 3;
        o[i] = (OfficeMan){ .id = i + 1, .pos = spot > 9 ? 1 : spot, .role = spot == 11 ? 11 : 12, .age = 22 + i % 13, .ovr = base, .pot = base + i % 9, .rung = i < 26 ? 1 : 2 + i % 3, .spot = spot, .active = i < 26, .forty = i < 40, .no_trade = i % 9 == 0 };
        strlcpy(o[i].name, sample_name[i % 6], sizeof o[i].name); strlcpy(o[i].lvl, i < 26 ? "MLB" : "AAA", sizeof o[i].lvl); strlcpy(o[i].abbr, market ? "LAD" : "SD", sizeof o[i].abbr);
        for (int k = 0; k < OFFICE_YEARS; k++) { o[i].kind[k] = k >= gone ? PAY_FREE : i % 4 == 1 ? PAY_ARBITRATION : i % 4 == 3 ? PAY_MINIMUM : k == gone - 1 && i % 3 == 0 ? PAY_OPTION : PAY_CONTRACT; o[i].pay[k] = k >= gone ? 0 : i % 4 == 3 ? 780000 : 32000000 - 800000 * i; if (o[i].pay[k] < 0) o[i].pay[k] = 780000; o[i].at[k] = base + (i % 3 - 1) * 2 * k; }
    }
    return n;
}
static OfficeMoney sample_money(void) {
    OfficeMoney m = { .first = 2027, .season = 2027, .cap = 140, .rate = 30, .taxed = true, .players = 168e6, .staff = 14e6, .line = 254.8e6, .my_staff = 18e6, .minimum = 780000 }; m.funds = (ClubFunds){ .valid = true, .budget = 260000000, .payroll = 241000000, .room = 19000000 };
    for (int k = 0; k < OFFICE_YEARS; k++) m.total[k] = 262e6 - 30e6 * k;
    for (int s = 0; s < 13; s++) { m.level[0][s] = 55; m.level[1][s] = 42; }
    return m;
}

@implementation MoneySheet { OfficeMoney money; bool ok; OfficeMan *men; int n, view; NSMutableSet<NSNumber *> *off; }
- (instancetype)init { if ((self = [super init])) { men = calloc(OFFICE_MEN, sizeof *men); off = [NSMutableSet set]; } return self; }
- (void)load {
    bool on = g_solo_db() != NULL; n = on ? office_men(men, OFFICE_MEN) : 0; ok = on && office_money(&money);
    NSMutableSet *here = [NSMutableSet set]; for (int i = 0; i < n; i++) [here addObject:@(men[i].id)]; [off intersectSet:here]; [self changed];
}
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc { money = sample_money(); n = sample_men(men, 60, false); ok = true; [off addObject:@1]; }
- (void)toggle:(int)id { if ([off containsObject:@(id)]) [off removeObject:@(id)]; else [off addObject:@(id)]; [self changed]; }
- (void)show:(int)v { view = v; [self changed]; }
- (void)clear { [off removeAllObjects]; [self changed]; }
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    if (!ok) return empty_sheet(b, w, @"구단 재정을");
    __weak MoneySheet *me = self; double cut[OFFICE_YEARS] = { 0 }, part[OFFICE_YEARS][6] = { { 0 } }, total[OFFICE_YEARS], tax[OFFICE_YEARS], top = money.line; int gone = 0;
    for (int i = 0; i < n; i++) for (int k = 0; k < OFFICE_YEARS; k++) { bool out = [off containsObject:@(men[i].id)]; if (out && men[i].pay[k] > money.minimum) { cut[k] += men[i].pay[k] - money.minimum; part[k][PAY_MINIMUM] += money.minimum; } else part[k][men[i].kind[k]] += men[i].pay[k]; }   // somebody on the minimum takes his place
    for (int k = 0; k < OFFICE_YEARS; k++) { total[k] = money.total[k] - cut[k]; tax[k] = luxury_tax(total[k] + money.my_staff, money.line, money.rate); top = fmax(top, fmax(total[k] + money.my_staff, money.total[k] + money.my_staff)); }
    gone = (int)off.count; double saved = 0, saved_tax = 0; for (int k = 0; k < OFFICE_YEARS; k++) { saved += cut[k]; saved_tax += luxury_tax(money.total[k] + money.my_staff, money.line, money.rate) - tax[k]; }
    CGFloat cw = (w - 36) / 4, y = 0; double room = money.line - total[0] - money.my_staff;
    [b card:NSMakeRect(0, y, cw, 70) title:@"올해 선수 예산" value:money.funds.valid ? m1(money.funds.budget) : @"-" color:nil note:money.funds.valid ? [NSString stringWithFormat:@"페이롤 %@ · 여유 %@", m1(money.funds.payroll), m1(money.funds.room)] : @"예산을 읽지 못했어요"];
    [b card:NSMakeRect(cw + 12, y, cw, 70) title:@"사치세 기준선" value:money.taxed ? m1(money.line) : @"없음" color:nil note:money.taxed ? [NSString stringWithFormat:@"구단 평균 %@의 %d%% · 넘는 돈의 %d%%", m1(money.players + money.staff), money.cap, money.rate] : @"이 리그는 사치세를 쓰지 않아요"];
    [b card:NSMakeRect(2 * (cw + 12), y, cw, 70) title:[NSString stringWithFormat:@"%d년 기준선까지", money.first] value:!money.taxed ? @"-" : m1(room) color:!money.taxed ? C_MUTED : room >= 0 ? N_GOOD : N_BAD note:!money.taxed ? @"" : tax[0] > 0 ? [NSString stringWithFormat:@"예상 사치세 %@", m1(tax[0])] : @"선수와 스태프 연봉을 더해 비교해요"];
    [b card:NSMakeRect(3 * (cw + 12), y, cw, 70) title:gone ? [NSString stringWithFormat:@"%d명을 빼면 5년간", gone] : @"선수 빼 보기" value:gone ? m1(saved + saved_tax) : @"-" color:gone ? N_GOOD : C_MUTED note:gone ? [NSString stringWithFormat:@"연봉 %@ + 사치세 %@", m1(saved), m1(saved_tax)] : @"아래 표에서 빼 볼 선수를 고르세요"];
    y += 82; enum { CHART = 268 }; [b panel:NSMakeRect(0, y, w, CHART) title:@"연도별 예상 페이롤" note:@"게임이 계산한 다음 시즌들의 연봉 · 스태프 연봉과 기준선은 올해 값 그대로 봤어요"];
    CGFloat base = y + CHART - 34, high = CHART - 106, bw = (w - 28) / OFFICE_YEARS, lx = 14; static const int shown[4] = { PAY_CONTRACT, PAY_OPTION, PAY_ARBITRATION, PAY_MINIMUM };
    for (int j = 0; j < 6; j++) { NSString *t = j < 4 ? pay_name[shown[j]] : j == 4 ? @"빈자리·대기 제안" : @"스태프"; NSColor *c = j < 4 ? pay_color(shown[j]) : j == 4 ? C_FAINT : C_MUTED; pill(NSMakeRect(lx, y + 41, 10, 10), 3, c, nil); lx += 15 + text(t, NSMakeRect(lx + 15, y + 38, 160, 15), 11, NSFontWeightMedium, C_SLATE, NSTextAlignmentLeft) + 14; }
    for (int k = 0; k < OFFICE_YEARS && top > 0; k++) {
        CGFloat x = 14 + k * bw, at = base; double listed = 0; for (int j = 0; j < 4; j++) listed += part[k][shown[j]]; double fit = listed > total[k] ? total[k] / listed : 1;   // the game leaves some farmhands' pay out of its total
        for (int j = 0; j < 6; j++) { double v = j < 4 ? part[k][shown[j]] * fit : j == 4 ? fmax(0, total[k] - listed) : money.my_staff; CGFloat h = high * v / top; if (h < .5) continue; at -= h; pill(NSMakeRect(x + bw * .22, at, bw * .56, h), 0, j < 4 ? [pay_color(shown[j]) colorWithAlphaComponent:.85] : j == 4 ? C_FAINT : C_MUTED, nil); }
        text([NSString stringWithFormat:@"%@%@", m1(total[k] + money.my_staff), tax[k] > 0 ? [NSString stringWithFormat:@" · 세금 %@", m1(tax[k])] : @""], NSMakeRect(x, at - 18, bw, 15), 11, NSFontWeightSemibold, tax[k] > 0 ? N_BAD : C_INK, NSTextAlignmentCenter);
        text(@(money.first + k).stringValue, NSMakeRect(x, base + 8, bw, 16), 12, NSFontWeightMedium, C_MUTED, NSTextAlignmentCenter);
    }
    if (money.taxed && top > 0) { CGFloat ly = base - high * money.line / top; [[N_BAD colorWithAlphaComponent:.8] setFill]; for (CGFloat x = 14; x < w - 14; x += 9) NSRectFillUsingOperation(NSMakeRect(x, ly, 5, 1), NSCompositingOperationSourceOver); text(@"사치세 기준선", NSMakeRect(w - 136, ly - 17, 120, 14), 10.5, NSFontWeightSemibold, N_BAD, NSTextAlignmentRight); }
    y += CHART + 12; int idx[OFFICE_MEN], m = 0;
    for (int i = 0; i < n; i++) { double all = 0; for (int k = 0; k < OFFICE_YEARS; k++) all += men[i].pay[k]; if (all > 0 && (view == 0 ? men[i].forty : view == 1 ? men[i].kind[0] == PAY_ARBITRATION || men[i].kind[1] == PAY_ARBITRATION : view == 2 ? men[i].kind[0] == PAY_FREE || men[i].kind[1] == PAY_FREE : [off containsObject:@(men[i].id)])) idx[m++] = i; }
    OfficeMan *all = men; qsort_b(idx, (size_t)m, sizeof *idx, ^int(const void *p, const void *q) { const OfficeMan *x = &all[*(const int *)p], *z = &all[*(const int *)q]; for (int k = 0; k < OFFICE_YEARS; k++) if (x->pay[k] != z->pay[k]) return x->pay[k] < z->pay[k] ? 1 : -1; return x->id - z->id; });
    enum { ROW = 31 }; CGFloat h = 86 + 30 + ROW * fmax(1, m); [b panel:NSMakeRect(0, y, w, h) title:@"선수별 연봉" note:@"금액 색은 위 차트와 같아요 · 연봉조정은 게임의 예상액"];
    CGFloat x = 14; NSString *const views[4] = { roster_list_name(), @"연봉조정 대상", @"2년 안에 FA", @"뺀 선수" }; for (int v = 0; v < 4; v++) x += [b pill:views[v] at:NSMakePoint(x, y + 40) on:view == v tap:^{ [me show:v]; }] + 6;
    if (gone) [b pill:@"모두 되돌리기" at:NSMakePoint(x + 8, y + 40) on:NO tap:^{ [me clear]; }];
    NSMutableArray *cols = [@[ @[@"빼기", @44], @[@"선수", @210], @[@"나이", @44], @[@"현재/잠재", @90] ] mutableCopy], *rows = [NSMutableArray array]; for (int k = 0; k < OFFICE_YEARS; k++) [cols addObject:@[ @(money.first + k).stringValue, @92 ]];
    for (int r = 0; r < m; r++) {
        const OfficeMan *p = &men[idx[r]]; NSMutableArray *tags = [NSMutableArray array]; if (!p->active) [tags addObject:@[ S(p->lvl), C_VIOLET ]]; if (p->no_trade) [tags addObject:@[ @"거부권", N_POT ]];
        NSMutableArray *row = [@[ @"", @[ @"name", N(p->id), S(p->name), tags ], [NSString stringWithFormat:@"%d", p->age], @[ @"pair", N(p->ovr), N(p->pot) ] ] mutableCopy];
        for (int k = 0; k < OFFICE_YEARS; k++) [row addObject:@[ @"text", p->pay[k] ? m1(p->pay[k]) : pay_name[p->kind[k]], pay_color(p->kind[k]) ]];
        [rows addObject:row];
    }
    [b table:cols rows:rows at:NSMakePoint(12, y + 76) width:w - 24 line:ROW mine:nil];
    for (int r = 0; r < m; r++) { int id = men[idx[r]].id; [b tick:@"" on:[off containsObject:@(id)] at:NSMakePoint(26, y + 76 + 30 + r * ROW + 6) tap:^{ [me toggle:id]; }]; }
    if (!m) text(@"해당하는 선수가 없어요.", NSMakeRect(24, y + 114, 300, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    return y + h;
}
@end

enum { SPOTS = 10 }; static const int spots[SPOTS] = { 2, 3, 4, 5, 6, 7, 8, 9, 11, 12 };
static int seats(int spot) { return spot == 11 ? ROT : spot == 12 ? PEN : 1; }
@implementation OutlookSheet { OfficeMoney money; bool ok; OfficeMan *men, *market; int n, nmarket, spot, year; }
- (instancetype)init { if ((self = [super init])) { men = calloc(OFFICE_MEN, sizeof *men); market = calloc(OFFICE_MARKET, sizeof *market); spot = -1; } return self; }
- (void)load { bool on = g_solo_db() != NULL; n = on ? office_men(men, OFFICE_MEN) : 0; nmarket = on ? office_market(market, OFFICE_MARKET) : 0; ok = on && n && office_money(&money); [self changed]; }
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc { money = sample_money(); n = sample_men(men, 60, false); nmarket = sample_men(market, 60, true); ok = true; }
- (void)pick:(int)s year:(int)k { spot = s; year = k; [self changed]; }
// Those who play there in that season, best first.
- (int)at:(int)s year:(int)k out:(int *)idx from:(const OfficeMan *)who count:(int)count free:(bool)free_ {
    int m = 0; for (int i = 0; i < count; i++) if (who[i].spot == s && who[i].at[k] >= 0 && (free_ ? who[i].kind[k] == PAY_FREE && (!k || who[i].kind[k - 1] != PAY_FREE) : who[i].kind[k] != PAY_FREE)) idx[m++] = i;
    qsort_b(idx, (size_t)m, sizeof *idx, ^int(const void *p, const void *q) { const OfficeMan *x = &who[*(const int *)p], *z = &who[*(const int *)q]; return x->at[k] != z->at[k] ? x->at[k] < z->at[k] ? 1 : -1 : x->id - z->id; }); return m;
}
- (double)strength:(int)s year:(int)k {   // the seats there on average, a free replacement in the empty ones
    static int idx[OFFICE_MEN]; int m = [self at:s year:k out:idx from:men count:n free:false], need = seats(s); double sum = 0; for (int i = 0; i < need; i++) sum += i < m ? fmax(men[idx[i]].at[k], money.level[1][s]) : money.level[1][s]; return sum / need;
}
- (NSColor *)color:(double)v spot:(int)s { return v >= money.level[0][s] ? N_GOOD : v > money.level[1][s] + .5 ? N_POT : N_BAD; }
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    if (!ok) return empty_sheet(b, w, @"선수단을");
    if (money.level[0][2] <= 0) return empty_sheet(b, w, @"능력치 전망을");
    __weak OutlookSheet *me = self; static int idx[OFFICE_MARKET]; double v[SPOTS][OFFICE_YEARS], worst = 0; int ws = 0, wk = 0, holes = 0;
    for (int i = 0; i < SPOTS; i++) for (int k = 0; k < OFFICE_YEARS; k++) { v[i][k] = [self strength:spots[i] year:k]; double gap = money.level[0][spots[i]] - v[i][k]; holes += v[i][k] <= money.level[1][spots[i]] + .5; if (gap > worst) { worst = gap; ws = i; wk = k; } }
    int s = spot < 0 ? spots[ws] : spot, y0 = spot < 0 ? wk : year;
    [b banner:NSMakeRect(0, 0, w, 44) color:worst > 0 ? N_POT : N_GOOD parts:worst > 0 ? @[ @"가장 약해지는 자리: ", @[ [NSString stringWithFormat:@"%d년 %@", money.first + wk, spot_name(spots[ws])], N_BAD ], @[ [NSString stringWithFormat:@" · 예상 %.0f, 리그 평균 주전 %.0f · 대체 선수 수준까지 비는 칸 %d개", v[ws][wk], money.level[0][spots[ws]], holes], C_SLATE, @0 ] ] : @[ @"5년 동안 모든 자리가 리그 평균 주전 이상이에요" ]];
    enum { ROW = 46, HEAD = 34 }; CGFloat y = 56, h = 44 + HEAD + SPOTS * ROW + 34, lw = 96, cw = (w - 28 - lw) / OFFICE_YEARS; [b panel:NSMakeRect(0, y, w, h) title:@"5년 전력 지도" note:@"칸을 누르면 그해 우리 후보와 시장에 나오는 선수를 보여줘요"];
    for (int k = 0; k < OFFICE_YEARS; k++) text(@(money.first + k).stringValue, NSMakeRect(14 + lw + k * cw, y + 50, cw, 16), 12, NSFontWeightSemibold, C_MUTED, NSTextAlignmentCenter);
    for (int i = 0; i < SPOTS; i++) {
        CGFloat ry = y + 44 + HEAD + i * ROW; int sp = spots[i]; text(spot_name(sp), NSMakeRect(18, ry + 6, lw, 18), 13.5, NSFontWeightBold, C_INK, NSTextAlignmentLeft); text(seats(sp) > 1 ? [NSString stringWithFormat:@"%d명 평균", seats(sp)] : [NSString stringWithFormat:@"평균 %.0f", money.level[0][sp]], NSMakeRect(18, ry + 23, lw, 14), 10.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
        for (int k = 0; k < OFFICE_YEARS; k++) {
            NSRect r = NSMakeRect(14 + lw + k * cw + 3, ry + 2, cw - 6, ROW - 4); BOOL on = sp == s && k == y0; NSColor *c = [self color:v[i][k] spot:sp]; pill(r, 7, [c colorWithAlphaComponent:.13], on ? C_SELECT : [c colorWithAlphaComponent:.4]);
            int m = [self at:sp year:k out:idx from:men count:n free:false]; const OfficeMan *p = m ? &men[idx[0]] : NULL; NSString *who = !p || p->at[k] <= money.level[1][sp] ? @"빈자리" : S(p->name); if (p && seats(sp) > 1 && m > 1) who = [NSString stringWithFormat:@"%@ 외 %d", who, MIN(m, seats(sp)) - 1];
            text([NSString stringWithFormat:@"%.0f", v[i][k]], NSMakeRect(r.origin.x + 10, r.origin.y + 10, 30, 20), 16, NSFontWeightBold, c, NSTextAlignmentLeft);
            text(who, NSMakeRect(r.origin.x + 42, r.origin.y + 6, r.size.width - 48, 16), 12, NSFontWeightSemibold, C_INK, NSTextAlignmentLeft);
            text(p ? [NSString stringWithFormat:@"%d세 · %@", p->age + k + money.first - money.season, p->pay[k] ? m1(p->pay[k]) : p->rung > 1 ? S(p->lvl) : pay_name[p->kind[k]]] : @"", NSMakeRect(r.origin.x + 42, r.origin.y + 22, r.size.width - 48, 14), 10.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
            [b area:r tap:^{ [me pick:sp year:k]; }];
        }
    }
    text(@"초록: 리그 평균 주전 이상 · 노랑: 평균 아래 · 빨강: 대체 선수 수준. 각 선수는 자기 포지션에만 셌고, 앞으로의 능력치는 이 세이브의 성장·노화 곡선으로 예상했어요.", NSMakeRect(18, y + h - 26, w - 36, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    y += h + 12; CGFloat half = (w - 12) / 2, tall = 0; double mine = v[0][0]; for (int i = 0; i < SPOTS; i++) if (spots[i] == s) mine = v[i][y0];
    for (int side = 0; side < 2; side++) {
        CGFloat x = side * (half + 12); const OfficeMan *who = side ? market : men; int m = [self at:s year:y0 out:idx from:who count:side ? nmarket : n free:side], show = MIN(m, 15); NSMutableArray *rows = [NSMutableArray array];
        for (int r = 0; r < show; r++) { const OfficeMan *p = &who[idx[r]]; double up = p->at[y0] - mine;
            [rows addObject:@[ @[ @"name", N(p->id), S(p->name), side || p->rung <= 1 ? @[] : @[ @[ S(p->lvl), C_VIOLET ] ] ], [NSString stringWithFormat:@"%d", p->age + y0 + money.first - money.season], @[ @"pair", N(p->ovr), N(p->pot) ], @[ @"text", [NSString stringWithFormat:@"%.0f", p->at[y0]], [self color:p->at[y0] spot:s], @1 ],
                               side ? @[ @"parts", @[ @[ S(p->abbr), C_SLATE, @0 ], @[ [NSString stringWithFormat:@"  %+.0f", up], up > 0 ? N_GOOD : C_MUTED ] ] ] : @[ @"text", p->pay[y0] ? m1(p->pay[y0]) : pay_name[p->kind[y0]], pay_color(p->kind[y0]) ] ]]; }
        CGFloat ph = 44 + 30 + 31 * fmax(1, show) + 12; tall = fmax(tall, ph);
        [b panel:NSMakeRect(x, y, half, ph) title:[NSString stringWithFormat:side ? @"%d년 시장에 나오는 %@" : @"%d년 우리 %@ 후보", money.first + y0, spot_name(s)] note:side ? (y0 ? @"그해 계약이 끝나는 선수 · 그 전에 연장할 수도 있어요" : @"지금 자유계약 선수") : nil];
        [b table:@[ @[ @"선수", @180 ], @[ @"그해 나이", @60 ], @[ @"지금", @80 ], @[ @"그해 예상", @64 ], side ? @[ @"소속 · 우리와 차이", @110 ] : @[ @"그해 연봉", @110 ] ] rows:rows at:NSMakePoint(x + 12, y + 42) width:half - 24 line:31 mine:nil];
        if (!show) text(side ? @"그해 나오는 선수가 없어요." : @"그해까지 남아 있는 선수가 없어요.", NSMakeRect(x + 24, y + 80, 300, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    }
    return y + tall;
}
@end
