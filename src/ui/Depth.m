#import "Shell.h"
#import "Editor.h"

@implementation Editor (Depth)
// ---- 스토브리그 -----------------------------------------------------------------------------
// ---- 단기 보강 -------------------------------------------------------------------------
enum { GAP_MAX = 400 };
static StopRec gap_recs[GAP_MAX]; static int gap_n;
static NSString *const gap_src[] = { @"웨이버", @"단년 FA", @"룰5", @"내부 콜업" };
- (void)buildStopgap {
    NSView *v = [self tab:@"단기 보강"];
    note(v, @"내부 콜업·웨이버·단년 FA·룰5를 비교합니다. 남은 기간의 전력 상승과 예상 비용, 우승 가능성을 반영해 정렬합니다. "
            "FA는 예비비를 남기고 게임에서 제안 가능한 단년 조건을 확인합니다.",
         NSMakeRect(22, 528, 726, 34));
    self.gapTable = [Table tableIn:v frame:NSMakeRect(20, 46, 600, 474)
                           columns:@[ @[@"경로", @64], @[@"선수", @128], @[@"포지션", @48], @[@"나이", @36], @[@"자리", @56], @[@"WAR", @44], @[@"지금 선수", @110], @[@"차이", @52] ]];
    __weak Editor *weak = self;
    self.gapTable.onSelect = ^(NSInteger row) { [weak showStopgap:row]; };
    NSView *d = tall_box(v, NSMakeRect(632, 46, 244, 474));
    heading(d, @"자세히", NSMakeRect(14, 442, 216, 22));
    self.gapDetail = label(d, @"선수를 고르면 데려오는 방법과 비용이 나와요.", NSMakeRect(14, 14, 216, 422), font(12), nil);
    primary(button(v, @"다시 분석", NSMakeRect(766, 530, 110, 30), self, @selector(refreshStopgap:)));
    self.gapNote = note(v, @"", NSMakeRect(22, 6, 850, 34));
}
- (void)refreshStopgap:(id)s {
    if (!g_solo_db()) { gap_n = 0; self.gapTable.rows = @[]; self.gapNote.stringValue = S(g_context_problem()); return; }
    if (!feature_state(F_STOVE)->ok) { self.gapTable.rows = @[]; self.gapNote.stringValue = @"스토브리그 모델이 꺼져 있어 계산할 수 없어요."; return; }
    int gaps = 0; gap_n = stove_stopgap(gap_recs, GAP_MAX, &gaps);
    if (gap_n<0) {
        gap_n=0; self.gapTable.rows=@[]; self.gapDetail.stringValue=@"";
        self.gapNote.stringValue=@"구단 재정이나 전력을 확인할 수 없어 단기 보강 분석을 중단했습니다.";
        return;
    }
    static const char *const pk[13] = { "", "P", "C", "1B", "2B", "3B", "SS", "LF", "CF", "RF", "DH", "선발", "불펜" };
    NSMutableArray *rows = [NSMutableArray array], *tags = [NSMutableArray array];
    for (int i = 0; i < gap_n; i++) {
        StopRec *r = &gap_recs[i];
        [rows addObject:@[ r->conditional ? @"조건부" : gap_src[r->src], S(r->name), S(r->pos), [NSString stringWithFormat:@"%d", r->age], S(pk[r->slot]),
                           [NSString stringWithFormat:@"%.1f", r->war], S(r->over), [NSString stringWithFormat:@"+%.1f", r->gain] ]];
        [tags addObject:@(i)];
    }
    { NSMutableArray *ids = [NSMutableArray array]; for (int i = 0; i < gap_n; i++) [ids addObject:@(gap_recs[i].id)]; self.gapTable.nameColumn = 1; self.gapTable.ids = ids; }
    self.gapTable.tags = tags; self.gapTable.rows = rows;
    self.gapDetail.stringValue = @"선수를 고르면 데려오는 방법과 비용이 나와요.";
    self.gapNote.stringValue = gap_n ? [NSString stringWithFormat:@"후보 %d명 · 부상 등으로 비어 있는 자리 %d곳. WAR는 한 시즌 내내 뛸 때 기준이에요. 실제 영입은 게임 화면에서 해요.", gap_n, gaps]
                                     : [NSString stringWithFormat:@"현재 조건에 맞는 보강 후보가 없어요 (비어 있는 자리 %d곳).", gaps];
}
- (void)showStopgap:(NSInteger)row {
    NSNumber *n = [self.gapTable selectedTag];
    if (!n || n.intValue >= gap_n) return;
    StopRec *r = &gap_recs[n.intValue];
    NSString *how = r->conditional ? [NSString stringWithFormat:@"조건부 단년 FA · 연봉 %@. 잔여 급여가 %@ 미만일 때만 검토하세요. 전액 부담이면 제외합니다.",@(money_text(r->cost, 2)),@(money_text(r->limit, 2))]
                  : r->src == SG_INTERNAL ? @"40인 로스터 안의 건강한 산하 선수예요. 순위에는 성장 여력을 반영하고 WAR는 현재 전력만 표시합니다. 액티브 빈자리와 실제 콜업 가능 여부를 확인하세요."
                  : r->src == SG_WAIVER ? [NSString stringWithFormat:@"웨이버 클레임 (거래 화면의 웨이버 목록). 남은 계약을 그대로 넘겨받아요: 올해 연봉 %@.", @(money_text(r->cost, 2))]
                  : r->src == SG_MINOR_FA ? [NSString stringWithFormat:@"단년 FA · 제안 연봉 %@. 실제 계약 전 등록 가능 여부와 최종 요구액을 확인하세요.", @(money_text(r->cost, 2))]
                  : @"룰5 드래프트 때만 데려올 수 있어요. 지명하면 다음 시즌 내내 1군 액티브 로스터에 둬야 하고, 아니면 원소속팀에 돌려줘야 해요.";
    self.gapDetail.stringValue = [NSString stringWithFormat:@"%@ (%@, %d세)\n\n%@\n\n이번 시즌 WAR %.1f\n지금 그 자리: %@ (WAR %.1f)\n차이 +%.1f",
                                  S(r->name), S(r->pos), r->age, how, r->war, S(r->over), r->over_war, r->gain];
}

// ---- 프랜차이즈 ----------------------------------------------------------------------------
- (void)buildHome {
    NSView *v = [self tab:@"프랜차이즈"];
    note(v, @"우리 조직에서 시작한 선수를 보여 줘요. 다른 조직을 거친 선수와 입단 기록이 부족한 선수는 별도 표시해요. "
            "WAR는 우리 1군 팀에서 쌓은 값이에요.", NSMakeRect(22, 528, 726, 34));
    self.homeTable = [Table tableIn:v frame:NSMakeRect(20, 46, 856, 474)
                           columns:@[ @[@"선수", @170], @[@"포지션", @60], @[@"나이", @44], @[@"현재", @50], @[@"입단 경로", @150],
                                      @[@"조직 첫 시즌", @90], @[@"조직 시즌", @70], @[[NSString stringWithFormat:@"우리 팀 %@ WAR", top_league()], @120] ]];
    primary(button(v, @"새로고침", NSMakeRect(766, 530, 110, 30), self, @selector(refreshHome:)));
    self.homeNote = note(v, @"", NSMakeRect(22, 6, 850, 34));
}
- (void)refreshHome:(id)s {
    if (!g_solo_db()) { self.homeTable.rows = @[]; self.homeNote.stringValue = S(g_context_problem()); return; }
    enum { HOME_MAX = 120 };
    static HomeRec recs[HOME_MAX];
    int n = record_homegrown(recs, HOME_MAX);
    if (n < 0) { self.homeTable.rows = @[]; self.homeNote.stringValue = @"선수 기록 함수를 찾지 못해 목록을 만들 수 없어요."; return; }
    // most WAR for us first
    qsort_b(recs, (size_t)n, sizeof *recs, ^int(const void *a, const void *b) {
        double x = ((const HomeRec *)a)->war, y = ((const HomeRec *)b)->war; return x < y ? 1 : x > y ? -1 : 0; });
    NSMutableArray *rows = [NSMutableArray array];
    for (int i = 0; i < n; i++) {
        const HomeRec *r = &recs[i];
        NSString *how = r->route == 3 && r->draft_year > 1800 ? [NSString stringWithFormat:@"%d 드래프트", r->draft_year] : S(record_route_kr(r->route));
        if (r->returned) how = [@"복귀 · " stringByAppendingString:how];
        else if (r->estimated) how = @"이력 미확인";
        [rows addObject:@[ S(r->name), position_name(r->pos), @(r->age).stringValue, @(r->ovr).stringValue, how,
                           r->first_year ? @(r->first_year).stringValue : @"–", r->seasons ? [NSString stringWithFormat:@"%d시즌", r->seasons] : @"–",
                           [NSString stringWithFormat:@"%.1f", r->war] ]];
    }
    { NSMutableArray *ids = [NSMutableArray array]; for (int i = 0; i < n; i++) [ids addObject:@(recs[i].id)]; self.homeTable.ids = ids; }
    self.homeTable.rows = rows;
    self.homeNote.stringValue = n ? [NSString stringWithFormat:@"%d명 · 부상자 명단 선수 포함 · 입단 경로에서 복귀·이력 미확인을 구분해요.", n]
                                  : @"신인 때부터 우리 조직에만 있었던 1군 선수가 없어요.";
}

@end
