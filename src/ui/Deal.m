// A trade put together by hand: what the other club says, and what it does for mine.
#import "Sheet.h"
#include "asks.h"
enum { MEN = 700, SHOWN = 40, GROUPS = 6 };
static NSString *const group_name[GROUPS] = { @"전체", @"포수", @"내야수", @"외야수", @"선발", @"불펜" };
static bool in_group(const ListRow *r, int g) { return !g || (g == 1 ? r->pos == 2 : g == 2 ? r->pos >= 3 && r->pos <= 6 : g == 3 ? r->pos >= 7 : r->pos == 1 && (r->role == 11) == (g == 4)); }
static NSString *m1(double v) { return [NSString stringWithFormat:@"%@%@", v < 0 ? @"-" : @"", @(money_text(fabs(v), 1))]; }
@implementation DealSheet { ListRow *men[2]; int n[2], group[2], nclubs, at; BOOL young[2]; ClubLine clubs[CLUB_MAX]; Deal deal; DealAnswer said; BOOL asked; }   // side 0 mine, 1 theirs; at: the other club's place in clubs
- (instancetype)init { if ((self = [super init])) for (int s = 0; s < 2; s++) men[s] = calloc(MEN, sizeof(ListRow)); return self; }
- (int *)list:(int)side { return side ? deal.in : deal.out; }
- (int *)count:(int)side { return side ? &deal.nin : &deal.nout; }
- (const ListRow *)man:(int)id side:(int)s { for (int i = 0; i < n[s]; i++) if (men[s][i].id == id) return &men[s][i]; return NULL; }
- (void)load {
    bool on = g_solo_db() != NULL; int all; nclubs = on ? club_lines(clubs, CLUB_MAX) : 0; int keep = -1, other = -1; for (int i = 0; i < nclubs; i++) { if (clubs[i].id == deal.club && !clubs[i].mine) keep = i; if (!clubs[i].mine && other < 0) other = i; }
    at = keep >= 0 ? keep : other; int was = deal.club; deal.club = at >= 0 ? clubs[at].id : 0; n[0] = on ? club_org(0, men[0], MEN, &all) : 0; n[1] = deal.club ? club_org(deal.club, men[1], MEN, &all) : 0; if (was != deal.club) deal.nin = 0;
    for (int s = 0; s < 2; s++) { int *l = [self list:s], *c = [self count:s], k = 0; for (int i = 0; i < *c; i++) if ([self man:l[i] side:s]) l[k++] = l[i]; *c = k; }   // those who left since
    asked = NO; [self changed];
}
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc {
    nclubs = nc; memcpy(clubs, cl, sizeof *cl * (size_t)nc); at = 0; for (int s = 0; s < 2; s++) { n[s] = c; memcpy(men[s], r, sizeof *r * (size_t)c); }
    deal = (Deal){ .club = clubs[0].id, .nout = 2, .nin = 1, .out = { 5, 9 }, .in = { 2 } }; asked = YES; said = (DealAnswer){ .asked = true, .allowed = true, .yes = true, .weighed = true, .ratio = 1.0123, .need = 1.0021, .gain = 14.2e6, .gain_war = 1.8, .chance = .71, .value_in = 61e6, .value_out = 47e6, .wins_now = { 91.2, 92.6 }, .wins_next = { 88.4, 89.9 }, .pay = { { 240e6, 210e6, 180e6, 150e6, 90e6 }, { 246e6, 214e6, 171e6, 150e6, 90e6 } }, .why = "예시 설명이에요." };
}
- (void)club:(int)i { int k = 0; for (int j = 0; j < nclubs; j++) if (!clubs[j].mine && k++ == i) { deal.club = clubs[j].id; deal.nin = 0; } [self load]; }
- (void)group:(int)g side:(int)s { group[s] = g; [self changed]; }
- (void)turn:(int)s { young[s] = !young[s]; [self changed]; }
- (void)toggle:(int)id side:(int)s { int *l = [self list:s], *c = [self count:s], k = 0, had = *c; for (int i = 0; i < had; i++) if (l[i] != id) l[k++] = l[i]; if (k == had && k < DEAL_MEN) l[k++] = id; *c = k; asked = NO; [self changed]; }
- (void)take:(Deal)d { deal = d; [self load]; [self ask]; }
- (void)clear { deal.nin = deal.nout = 0; asked = NO; [self changed]; }
- (void)ask { if (g_solo_db() && deal.nin + deal.nout) asked = trade_deal(&deal, &said); [self changed]; }
- (CGFloat)answer:(Board *)b at:(CGFloat)y width:(CGFloat)w {
    if (!asked) { [b panel:NSMakeRect(0, y, w, 48) title:deal.nin + deal.nout ? @"‘계산하기’를 누르면 상대 구단의 답과 우리 손익을 보여줘요" : @"아래 두 명단에서 주고받을 선수를 고르세요" note:nil]; return 48; }
    CGFloat cw = (w - 36) / 4, below = 82; const ClubLine *c = &clubs[at];
    NSString *reply = !said.allowed ? @"지금은 못 하는 거래" : said.yes ? @"수락" : @"거절", *how = !said.allowed ? said.stop[0] ? @"아래 이유 때문이에요" : @"게임 규칙이 이 거래를 막아요" : isnan(said.ratio) ? @"게임이 평가 비율을 내지 않았어요" : [NSString stringWithFormat:@"상대 눈에 %.2f%% · %.2f%%를 넘으면 수락", said.ratio * 100, said.need * 100 - .01];
    [b card:NSMakeRect(0, y, cw, 70) title:[NSString stringWithFormat:@"%@의 답", S(c->name)] value:reply color:!said.allowed ? N_POT : said.yes ? N_GOOD : N_BAD note:how];
    if (!said.allowed && said.stop[0]) { [b banner:NSMakeRect(0, y + 82, w, 40) color:N_POT parts:@[ @"거래할 수 없는 이유: ", @[ S(said.stop), C_SLATE, @0 ] ]]; below += 50; }
    if (!said.weighed) { [b card:NSMakeRect(cw + 12, y, w - cw - 12, 70) title:@"우리 손익" value:@"-" color:C_MUTED note:@"스토브리그 기능이 꺼져 있어 계산하지 못했어요"]; return below - 12; }
    [b card:NSMakeRect(cw + 12, y, cw, 70) title:@"우리 손익" value:[NSString stringWithFormat:@"%@%@", said.gain > 0 ? @"+" : @"", m1(said.gain)] color:said.gain > 0 ? N_GOOD : N_BAD note:[NSString stringWithFormat:@"WAR로 %+.1f · 이득일 확률 %.0f%%", said.gain_war, said.chance * 100]];
    [b card:NSMakeRect(2 * (cw + 12), y, cw, 70) title:@"예상 승수" value:[NSString stringWithFormat:@"올해 %+.1f · 내년 %+.1f", said.wins_now[1] - said.wins_now[0], said.wins_next[1] - said.wins_next[0]] color:nil note:[NSString stringWithFormat:@"내년 %.1f승 → %.1f승", said.wins_next[0], said.wins_next[1]]];
    double more = 0; for (int k = 0; k < 5; k++) more += said.pay[1][k] - said.pay[0][k];
    [b card:NSMakeRect(3 * (cw + 12), y, cw, 70) title:@"5년 페이롤 변화" value:[NSString stringWithFormat:@"%@%@", more > 0 ? @"+" : @"", m1(more)] color:said.over ? N_BAD : nil note:said.over ? @"구단 예산을 넘는 해가 생겨요" : [NSString stringWithFormat:@"첫해 %@ → %@", m1(said.pay[0][0]), m1(said.pay[1][0])]];
    NSString *t = [[S(said.why) stringByAppendingFormat:@"%@%@", said.notes[0] ? @"\n" : @"", S(said.notes)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; if (!t.length) return below - 12;
    CGFloat inside = 0; NSAttributedString *a = [[NSAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:12] }]; inside = ceil([a boundingRectWithSize:NSMakeSize(w - 32, 2000) options:NSStringDrawingUsesLineFragmentOrigin].size.height * 1.35);
    [b panel:NSMakeRect(0, y + below, w, inside + 56) title:@"왜 이렇게 봤나요" note:nil]; CGFloat got = wrap(t, 14, y + below + 38, w - 28, 12, C_SLATE); (void)got; return below + inside + 56;
}
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    if (!n[0] || at < 0) return empty_sheet(b, w, @"구단 선수단을");
    __weak DealSheet *me = self; NSMutableArray *names = [NSMutableArray array]; NSInteger chosen = -1; for (int i = 0; i < nclubs; i++) if (!clubs[i].mine) { if (i == at) chosen = (NSInteger)names.count; [names addObject:S(clubs[i].name)]; }
    CGFloat half = (w - 12) / 2, y = 0; int rows = MAX(1, MAX(deal.nin, deal.nout)); CGFloat h = 52 + rows * 30 + 10;
    for (int s = 0; s < 2; s++) {
        CGFloat x = s * (half + 12); double pay = 0; for (int i = 0; i < *[self count:s]; i++) { const ListRow *r = [self man:[self list:s][i] side:s]; if (r) pay += r->salary; }
        [b panel:NSMakeRect(x, y, half, h) title:s ? @"받을 선수" : @"보낼 선수" note:s ? nil : [NSString stringWithFormat:@"올해 연봉 합계 %@", m1(pay)]]; if (s) [b menu:names chosen:chosen in:NSMakeRect(x + half - 214, y + 9, 200, 28) pick:^(NSInteger i) { [me club:(int)i]; }];
        if (s && pay > 0) text([NSString stringWithFormat:@"올해 연봉 합계 %@", m1(pay)], NSMakeRect(x + 90, y + 14, half - 320, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
        for (int i = 0; i < *[self count:s]; i++) { int id = [self list:s][i]; const ListRow *r = [self man:id side:s]; if (!r) continue; CGFloat ry = y + 48 + i * 30; [b pill:@"✕" at:NSMakePoint(x + 12, ry) on:NO tap:^{ [me toggle:id side:s]; }];
            CGFloat got = [b name:id text:S(r->name) at:NSMakePoint(x + 56, ry + 4) size:12.5 width:200]; [b parts:@[ @[ [NSString stringWithFormat:@"%@ · %d세 · %@%@", spot_short(r->pos, r->role), r->age, r->salary > 0 ? m1(r->salary) : @"-", r->years_left > 0 ? [NSString stringWithFormat:@" · %d년", r->years_left] : @""], C_SLATE, @0 ] ] at:NSMakePoint(x + 64 + got, ry + 5) size:12 width:half - got - 160]; [b pair:r->ovr of:r->pot at:NSMakePoint(x + half - 86, ry + 3)]; }
        if (!*[self count:s]) text(@"아직 없어요", NSMakeRect(x + 14, y + 52, 200, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    }
    y += h + 10; CGFloat x = 0; x += [b pill:@"계산하기" at:NSMakePoint(x, y) on:deal.nin + deal.nout > 0 tap:^{ [me ask]; }] + 8; x += [b pill:@"모두 비우기" at:NSMakePoint(x, y) on:NO tap:^{ [me clear]; }];
    text(@"상대의 답은 게임의 트레이드 평가를 그대로 불러와요. 여기서 계산해도 게임에는 아무것도 보내지 않아요.", NSMakeRect(x + 12, y + 5, w - x - 12, 16), 11.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    y += 38; y += [self answer:b at:y width:w] + 12; CGFloat tall = 0;
    for (int s = 0; s < 2; s++) {
        x = s * (half + 12); int idx[MEN], m = 0; for (int i = 0; i < n[s]; i++) if (in_group(&men[s][i], group[s])) idx[m++] = i;
        const ListRow *all = men[s]; bool pot = young[s]; qsort_b(idx, (size_t)m, sizeof *idx, ^int(const void *p, const void *q) { const ListRow *a = &all[*(const int *)p], *z = &all[*(const int *)q]; int d = pot ? (a->rung <= 1) - (z->rung <= 1) : 0; if (d) return d; d = pot ? z->pot - a->pot : z->ovr - a->ovr; return d ? d : a->id - z->id; });
        int show = MIN(m, SHOWN); CGFloat ph = 80 + 30 + show * 31 + 12; tall = fmax(tall, ph); [b panel:NSMakeRect(x, y, half, ph) title:s ? S(clubs[at].name) : @"우리 구단" note:m > SHOWN ? [NSString stringWithFormat:@"%d명 중 위에서 %d명", m, SHOWN] : nil];
        CGFloat px = x + 12; for (int g = 0; g < GROUPS; g++) px += [b pill:group_name[g] at:NSMakePoint(px, y + 40) on:group[s] == g tap:^{ [me group:g side:s]; }] + 5; [b pill:@"마이너 유망주" at:NSMakePoint(px + 5, y + 40) on:pot tap:^{ [me turn:s]; }];
        NSMutableArray *r = [NSMutableArray array]; NSMutableIndexSet *lit = [NSMutableIndexSet indexSet];
        for (int i = 0; i < show; i++) { const ListRow *p = &all[idx[i]]; bool in = false; for (int k = 0; k < *[self count:s]; k++) in |= [self list:s][k] == p->id; if (in) [lit addIndex:(NSUInteger)i]; NSMutableArray *tags = [NSMutableArray array]; if (p->rung > 1) [tags addObject:@[ S(p->lvl), C_VIOLET ]]; if (p->flags & PR_BLOCK) [tags addObject:@[ @"블록", N_POT ]];
            [r addObject:@[ @[ @"text", in ? @"빼기" : @"＋ 추가", in ? N_BAD : C_SELECT, @1 ], @[ @"name", N(p->id), S(p->name), tags ], @[ @"tag", spot_short(p->pos, p->role), C_SELECT ], [NSString stringWithFormat:@"%d", p->age], @[ @"pair", N(p->ovr), N(p->pot) ], p->salary > 0 ? m1(p->salary) : @"-" ]]; }
        [b table:@[ @[ @"", @54 ], @[ @"선수", @200 ], @[ @"포지션", @50 ], @[ @"나이", @36 ], @[ @"현재/잠재", @84 ], @[ @"연봉", @60 ] ] rows:r at:NSMakePoint(x + 12, y + 76) width:half - 24 line:31 mine:lit];
        for (int i = 0; i < show; i++) { int id = all[idx[i]].id; [b area:NSMakeRect(x + 12, y + 76 + 30 + i * 31, (half - 36) * 54 / 484, 31) tap:^{ [me toggle:id side:s]; }]; }
    }
    return y + tall;
}
@end
