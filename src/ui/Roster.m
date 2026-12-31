#include "evaluation/outcomes.h"
#import "Editor.h"

@implementation Editor (Roster)
// ---- 로스터 관리 ----------------------------------------------------------------------------
enum { RV_CONTROL, RV_RULE5, RV_FA, RV_BUY };
static int fa_cmp(const void *a, const void *b) { const FaRow *x = a, *y = b; return x->extended != y->extended ? x->extended - y->extended : y->ovr - x->ovr; }
static NSString *buy_price(const BuyRow *x) {
    return x->ask == ASK_FOUND ? [NSString stringWithFormat:@"%@ (%@)", S(x->ask_names), money_m((long long)x->ask_value)] : x->ask == ASK_NONE ? @"내줄 선수로는 부족" : x->ask == ASK_CLOSED ? @"지금 거래 불가" : @"아직 확인 전";
}
static int buy_cmp(const void *a, const void *b) { const BuyRow *x = a, *y = b; return x->net == y->net ? x->id-y->id : x->net > y->net ? -1 : 1; }

static NSString *roster_money(int v) { return v > 0 ? [NSString stringWithFormat:@"%@", @(money_text(v, 2))] : @"–"; }
static NSString *spot_name(int pos, int role) {
    if (pos == 1) return role == 11 ? @"선발" : role == 13 ? @"마무리" : @"불펜";
    return position_name(pos);
}
- (void)buildRoster {
    NSView *v = [self tab:@"로스터 관리"];
    self.rosterView = [Choice choiceOf:@[@"통제 연한", @"Rule 5 보호", @"다음 FA 시장", @"마감 구매"] target:self action:@selector(refreshRoster:)];
    self.rosterView.frame = NSMakeRect(20, 532, 470, 26);
    self.rosterView.selectedSegment = RV_CONTROL;
    [v addSubview:self.rosterView];
    primary(button(v, @"새로고침", NSMakeRect(766, 530, 110, 30), self, @selector(refreshRoster:)));
    NSRect f = NSMakeRect(20, 64, 856, 456);
    NSArray *cols[] = {
        @[ @[@"선수", @139], @[@"소속", @109], @[@"포지션", @48], @[@"나이", @34], @[@"현재", @34], @[@"잠재", @34], @[@"서비스", @66],
           @[@"연봉조정", @55], @[@"FA", @48], @[@"옵션", @52], @[@"계약", @52], @[@"콜업 마감일", @98], @[@"다음 연수 미달 시작", @125], @[@"남은 시즌 ΔWAR", @106], @[@"대기 시 손실", @90], @[@"등록 판단", @115] ],
        @[ @[@"구분", @110], @[@"선수", @190], @[@"포지션", @70], @[@"나이", @50], @[@"현재", @60], @[@"잠재", @60], @[@"판단", @280] ],
        @[ @[@"선수", @170], @[@"소속팀", @160], @[@"포지션", @70], @[@"나이", @50], @[@"현재", @60], @[@"잠재", @60], @[@"올해 연봉", @100], @[@"상태", @142] ],
        @[ @[@"선수", @130], @[@"소속팀", @115], @[@"자리", @50], @[@"나이", @40], @[@"능력", @45], @[@"우리 기준", @65], @[@"잔여 WAR", @68], @[@"올해 연봉", @76], @[@"계약", @52], @[@"내년 이후", @77], @[@"게임 구단이 받을 대가", @400] ],
    };
    NSMutableArray *ts = [NSMutableArray array];
    for (int i = 0; i < 4; i++) {
        Table *table = [Table tableIn:v frame:f columns:cols[i]];
        table.view.intercellSpacing = NSMakeSize(3, 0);
        table.sideways = YES;
        [ts addObject:table];
    }
    self.rosterTables = ts;
    self.rosterNote = note(v, @"", NSMakeRect(22, 6, 670, 52));
    self.rosterProtect = button(v, @"보호 선수 40인 등록", NSMakeRect(716, 18, 160, 30), self, @selector(rosterProtect:));
}
- (void)rosterProtect:(id)s {
    char msg[200]; roster_rule5_apply(msg, sizeof msg);
    [self refreshRoster:nil];
    self.rosterNote.stringValue = S(msg);
}
- (void)refreshRoster:(id)s {
    NSInteger view = self.rosterView.selectedSegment;
    for (NSInteger i = 0; i < 4; i++) self.rosterTables[i].scroll.hidden = i != view;
    self.rosterProtect.hidden = view != RV_RULE5;
    Table *t = self.rosterTables[view];
    if (!g_solo_db()) { t.rows = @[]; self.rosterNote.stringValue = S(g_context_problem()); return; }
    if (!feature_state(F_ROSTER)->ok) { t.rows = @[]; self.rosterNote.stringValue = @"이 게임 빌드에서 로스터 관리 함수를 찾지 못했어요."; return; }
    NSMutableArray *rows = [NSMutableArray array], *colors = [NSMutableArray array];
    NSColor *warn = C_ORANGE, *good = C_GOOD;
    if (view == RV_CONTROL) {
        enum { CAP = 400 };
        static CtlRow r[CAP]; CtlSummary sum;
        int n = roster_control(r, CAP, &sum);
        if (n < 0) { t.rows = @[]; self.rosterNote.stringValue = @"MLB 세이브의 1군 구단일 때 쓸 수 있어요."; return; }
        int y, m, d; g_date(&y, &m, &d);
        NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        calendar.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        NSDateComponents *gameDate = [NSDateComponents new];
        gameDate.year = y; gameDate.month = m; gameDate.day = d;
        NSDate *today = [calendar dateFromComponents:gameDate];
        int r5 = 0;
        for (int i = 0; i < n; i++) {
            CtlRow *x = &r[i];
            r5 += x->rule5;
            NSString *arb = x->ctl.to_arb < 0 ? @"–" : x->ctl.to_arb == 0 ? (x->super2 ? @"Super 2" : @"대상") : [NSString stringWithFormat:@"%d년 뒤", x->ctl.to_arb];
            NSString *fa = x->ctl.to_fa < 0 ? @"–" : x->ctl.to_fa == 0 ? @"자격" : [NSString stringWithFormat:@"%d년 뒤", x->ctl.to_fa];
            NSString *opt = x->options_left < 0 ? @"–" : x->out_of_options ? @"소진" : [NSString stringWithFormat:@"%d년 남음", x->options_left];
            NSString *call = x->active ? @"1군" : sum.days_left <= 0 ? @"–" : @"올해 도달 불가";
            NSString *later=@"–";
            if (x->callup_full && today) {
                NSDate *next=[calendar dateByAddingUnit:NSCalendarUnitDay value:x->callup_wait toDate:today options:0];
                NSDateComponents *nc=[calendar components:NSCalendarUnitYear|NSCalendarUnitMonth|NSCalendarUnitDay fromDate:next];
                later=[NSString stringWithFormat:@"%04ld-%02ld-%02ld",(long)nc.year,(long)nc.month,(long)nc.day];
                NSDate *deadline = [calendar dateByAddingUnit:NSCalendarUnitDay value:x->callup_wait - 1 toDate:today options:0];
                NSDateComponents *parts = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:deadline];
                call = [NSString stringWithFormat:@"%04ld-%02ld-%02ld", (long)parts.year, (long)parts.month, (long)parts.day];
            }
            [rows addObject:@[ x->rule5 ? [NSString stringWithFormat:@"%@ (R5)", S(x->name)] : S(x->name), S(x->where), spot_name(x->pos, x->role),
                               @(x->age).stringValue, @(x->ovr).stringValue, @(x->pot).stringValue,
                               [NSString stringWithFormat:@"%d년 %d일", x->svc_years, x->svc_days], arb, fa, opt,
                               x->contract_left ? [NSString stringWithFormat:@"+%d년", x->contract_left] : @"올해까지", call, later,
                               x->evaluated ? [NSString stringWithFormat:@"%+.2f",x->callup_gain] : @"–",
                               x->evaluated && x->callup_full && x->callup_gain>0 ? [NSString stringWithFormat:@"%.2f WAR",x->wait_cost] : @"–",
                               x->active ? @"1군" : x->needs_space ? @"40인 정리 필요" : !x->evaluated ? @"검토 보류" :
                               x->callup_gain<=0 ? @"현상 유지" : !x->forty ? @"40인 등록 검토" : @"콜업 검토" ]];
            NSMutableDictionary *c = [NSMutableDictionary dictionary];
            if (x->out_of_options && !x->active) c[@9] = warn;
            if (x->rule5) c[@0] = warn;
            if (!x->active && x->callup_full) c[@11] = warn;
            [colors addObject:c];
        }
        t.rows = rows; t.colors = colors;
        self.rosterNote.stringValue = [NSString stringWithFormat:
            @"조직 %d명 · 40인 %d/%d · Rule 5 대상(40인 밖) %d명 · 옵션 소진인데 1군 밖 %d명(내리면 웨이버를 거쳐요)\n"
             "정규시즌 남은 %d일 · 서비스 1년 = %d일 · 연봉조정 %d년, FA %d년\n"
             "오른쪽 열에서 서비스 연수 미달 시작일과 그날까지 기다릴 때의 추정 WAR 손실을 비교하세요. 실제 등록 가능 여부는 별도 확인하세요.",
            n, sum.forty, sum.forty_max, r5, sum.out_of_options_down, sum.days_left, sum.per_year, sum.arb_at, sum.fa_at];
    } else if (view == RV_RULE5) {
        enum { CAP = 400 };
        static R5Row c[CAP], w[200];
        int nw, open, n = roster_rule5(c, CAP, w, 200, &nw, &open);
        if (n < 0) { t.rows = @[]; self.rosterNote.stringValue = @"MLB 세이브의 1군 구단일 때 쓸 수 있어요."; return; }
        Observations groups[3]; rule5_groups(groups);
        AgeProfile profiles[26]; age_profiles(false,profiles);
        int picks = 0, drops = 0;
        for (int pass = 0; pass < 2; pass++)
            for (int i = 0; i < (pass ? nw : n); i++) {
                R5Row *x = pass ? &w[i] : &c[i];
                if (pass && !x->pick) continue;   // only the 40-man players worth dropping
                picks += !pass && x->pick; drops += pass;
                NSString *kind = pass ? @"40인 비우기 후보" : x->pick ? @"보호 추천" : @"Rule 5 대상";
                NSString *why = pass ? @"즉시 전력과 성장 여지를 합친 우선순위가 낮아요. 빼면 웨이버(지명 할당)를 거쳐요."
                              : x->pick ? @"40인에 넣어 Rule 5 지명을 막아요." : @"현재 대체 전력과 성장 여지를 비교해 보류했어요.";
                int group=x->pos==1 ? 1 : 2;
                if (groups[group].count<20) group=0;
                Observations obs=groups[group];
                if (!pass && obs.count) {
                    RateRange range=observed_range(obs);
                    why=[why stringByAppendingFormat:@" · %@ 미보호 이탈 %d/%d (95%% 구간 %.0f–%.0f%%)",
                        group==1 ? @"투수" : group==2 ? @"야수" : @"구단 전체",
                        obs.positive,obs.count,100*range.low,100*range.high];
                }
                int nearby=0;
                bool local=false;
                double risk=validated_probability(&profiles[x->pos==1 ? 1 : 2],x->age,&nearby,&local);
                if (!pass && isfinite(risk))
                    why=[why stringByAppendingFormat:@" · %@ 이탈 추정 %.0f%%",
                        local ? [NSString stringWithFormat:@"같은 투타 ±2세 %d건",nearby] : @"같은 투타 전체",100*risk];
                why=[NSString stringWithFormat:@"우선도 %+.1f · %@",x->priority,why];
                [rows addObject:@[ kind, S(x->name), spot_name(x->pos, 0), @(x->age).stringValue, @(x->ovr).stringValue, @(x->pot).stringValue, why ]];
                [colors addObject:pass ? @{ @0: warn } : x->pick ? @{ @0: good } : @{}];
            }
        t.rows = rows; t.colors = colors;
        self.rosterNote.stringValue = [NSString stringWithFormat:@"40인 빈자리 %d개 · Rule 5 대상 %d명 중 보호 추천 %d명 · 40인 비우기 후보 %d명\n"
                                       "'보호 선수 40인 등록'은 빈자리 안에서만 보호 우선순위대로 등록해요. 비우기는 직접 판단하세요.", open, n, picks, drops];
        self.rosterProtect.enabled = picks > 0 && open > 0;
    } else if (view == RV_FA) {
        enum { CAP = 400 };
        static FaRow r[CAP];
        int n = roster_fa_preview(r, CAP);
        if (n < 0) { t.rows = @[]; self.rosterNote.stringValue = @"MLB 세이브의 1군 구단일 때 쓸 수 있어요."; return; }
        qsort(r, (size_t)n, sizeof *r, fa_cmp);
        int ext = 0;
        for (int i = 0; i < n; i++) {
            ext += r[i].extended;
            [rows addObject:@[ S(r[i].name), S(r[i].team), spot_name(r[i].pos, r[i].role), @(r[i].age).stringValue, @(r[i].ovr).stringValue,
                               @(r[i].pot).stringValue, roster_money(r[i].salary), r[i].extended ? @"연장 계약 (시장에서 빠짐)" : @"시즌 뒤 FA 예정" ]];
            [colors addObject:r[i].extended ? @{ @7: warn } : @{}];
        }
        t.rows = rows; t.colors = colors;
        self.rosterNote.stringValue = [NSString stringWithFormat:@"다른 구단 메이저리거 중 이번 시즌 뒤 FA가 될 선수 %d명 · 이 목록에 있다가 연장 계약한 선수 %d명\n"
                                       "게임의 FA 자격 판정(시즌 끝 서비스 기준)과 계약 마지막 해로 골랐어요. 열 제목을 눌러 포지션별로 정렬할 수 있어요.", n - ext, ext];
    } else {
        enum { CAP = 300 };
        static BuyRow r[CAP]; char why[200];
        int n = roster_buy(r, CAP, why, sizeof why);
        if (n < 0) { t.rows = @[]; self.rosterNote.stringValue = @"MLB 세이브의 1군 구단일 때 쓸 수 있어요."; return; }
        RouteWeights weights=record_route_weights();
        for (int i=0;i<n;i++) r[i].net+=fabs(r[i].net)*(weights.of[r[i].pos==1][1]-1);
        qsort(r, (size_t)n, sizeof *r, buy_cmp);
        for (int i = 0; i < n; i++) {
            BuyRow *x = &r[i];
            [rows addObject:@[ S(x->name), S(x->team), spot_name(x->pos, x->role), @(x->age).stringValue, @(x->ovr).stringValue, @(x->mine).stringValue,
                               [NSString stringWithFormat:@"+%.2f", x->gain], roster_money(x->salary), x->contract_left ? [NSString stringWithFormat:@"+%d년", x->contract_left] : @"렌털", money_m(x->future_salary), buy_price(x) ]];
            NSMutableDictionary *ink = [NSMutableDictionary dictionary]; if (!x->contract_left) ink[@8] = good; if (x->ask == ASK_NONE || x->ask == ASK_CLOSED) ink[@10] = warn; [colors addObject:ink];
        }
        t.rows = rows; t.colors = colors;
        self.rosterNote.stringValue = [NSString stringWithFormat:@"우리 팀: %@\n판매 구단 후보 %d명 · 잔여 WAR 가치에서 잔여 급여 차감 · 순위 보정 투수 %+.1f%% / 야수 %+.1f%% · 대가는 게임의 트레이드 평결 기준, 1군 밖 선수 3명까지 · 괄호는 우리에게 주는 가치이며 순위에서 차감", S(why), n,100*(weights.of[1][1]-1),100*(weights.of[0][1]-1)];
    }
}

@end
