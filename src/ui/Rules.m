// 리그 규칙: what the save's league plays by this season, and what changed from the season before.
#import "Sheet.h"
#import "Shell.h"
@implementation RulesSheet
- (void)load { [self changed]; }   // the window reads the rules anew every second (ui.m, read_rules)
static NSString *said(RuleId i, const LeagueRules *r) { if (rule_moot(r, i)) return @"해당 없음"; char s[96]; rule_say(i, r->value[i], s, sizeof s); return S(s); }
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    const LeagueRules *now = &shell_rules, *was = &shell_rules_before; const int *v = now->value; if (!now->season) return empty_sheet(b, w, @"리그 규칙을");
    enum { LINE = 30, HEAD = 46, GAP = 12 }; int ch[RULES], n = was->season ? rules_changed(was, now, ch) : 0; NSMutableIndexSet *moved = [NSMutableIndexSet indexSet]; for (int i = 0; i < n; i++) [moved addIndex:(NSUInteger)ch[i]];
    CGFloat cw = (w - 3 * GAP) / 4, y = 0; NSString *pay = v[RULE_FA_YEARS] > 0 ? [NSString stringWithFormat:@"FA %@", said(RULE_FA_YEARS, now)] : @"서비스 타임 FA 없음";
    [b card:NSMakeRect(0, y, cw, 70) title:@"시즌" value:[NSString stringWithFormat:@"%d", now->season] color:nil note:[NSString stringWithFormat:@"정규 시즌 %@", said(RULE_GAMES, now)]];
    [b card:NSMakeRect(cw + GAP, y, cw, 70) title:@"선수 보유" value:pay color:nil note:v[RULE_RESERVE] ? @"보류 조항: 우리 선수는 계속 우리 선수예요. 소속 없는 선수와는 계약할 수 있어요" : v[RULE_ARB_YEARS] > 0 ? [NSString stringWithFormat:@"연봉조정 %@부터", said(RULE_ARB_YEARS, now)] : @"연봉조정 없음"];
    [b card:NSMakeRect(2 * (cw + GAP), y, cw, 70) title:@"최저 연봉" value:said(RULE_LEAST_PAY, now) color:nil note:[NSString stringWithFormat:@"슈퍼스타 %@", said(RULE_STAR_PAY, now)]];
    [b card:NSMakeRect(3 * (cw + GAP), y, cw, 70) title:@"지난 시즌에서 바뀐 규칙" value:was->season ? [NSString stringWithFormat:@"%d개", n] : @"–" color:n ? C_SELECT : nil note:was->season ? [NSString stringWithFormat:@"%d 시즌과 비교", was->season] : @"다음 시즌부터 비교해요"];
    y += 70 + GAP;
    if (n) {
        NSMutableArray *rows = [NSMutableArray array]; for (int i = 0; i < n; i++) [rows addObject:@[ @[ @"tag", S(rule_group(ch[i])), C_SELECT ], S(rule_name(ch[i])), @[ @"text", said(ch[i], was), C_MUTED, @0 ], @[ @"text", said(ch[i], now), C_INK, @1 ] ]];
        CGFloat h = HEAD + 30 + LINE * n + 12; [b panel:NSMakeRect(0, y, w, h) title:@"🔄 바뀐 규칙" note:@"세이브에서 다시 읽은 값이에요. 추천과 계산도 새 규칙을 따라요"];
        [b table:@[ @[ @"분야", @110 ], @[ @"규칙", @240 ], @[ [NSString stringWithFormat:@"%d", was->season], @150 ], @[ [NSString stringWithFormat:@"%d", now->season], @150 ] ] rows:rows at:NSMakePoint(12, y + HEAD - 4) width:w - 24 line:LINE mine:[NSIndexSet indexSet]]; y += h + GAP;
    }
    CGFloat half = (w - GAP) / 2, at[2] = { y, y };   // a panel for each field, into the shorter column
    for (int i = 0; i < RULES;) {
        int end = i; while (end < RULES && !strcmp(rule_group(end), rule_group(i))) end++;
        int c = at[1] < at[0]; CGFloat x = c * (half + GAP), h = HEAD + 30 + LINE * (end - i) + 12; NSMutableArray *rows = [NSMutableArray array]; NSMutableIndexSet *lit = [NSMutableIndexSet indexSet];
        for (int k = i; k < end; k++) { bool m = [moved containsIndex:(NSUInteger)k]; if (m) [lit addIndex:rows.count]; [rows addObject:@[ S(rule_name(k)), @[ @"text", said(k, now), C_INK, @(m) ] ]]; }
        [b panel:NSMakeRect(x, at[c], half, h) title:S(rule_group(i)) note:nil];
        [b table:@[ @[ @"규칙", @230 ], @[ @"올해", @150 ] ] rows:rows at:NSMakePoint(x + 12, at[c] + HEAD - 4) width:half - 24 line:LINE mine:lit]; at[c] += h + GAP; i = end;
    }
    return fmax(at[0], at[1]);
}
@end
