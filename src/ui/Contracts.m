#import "Editor.h"

@implementation Editor (Contracts)
// ---- 계약 ---------------------------------------------------------------------------
- (void)buildContracts {
    NSView *v = [self tab:@"계약·육성"];
    note(v, @"내 팀(과 산하 팀)에만 적용돼요. 세이브마다 따로 저장되고, 켜고 끄면 바로 반영돼요.", NSMakeRect(22, 540, 850, 18));
    struct { NSString *title, *desc; } items[] = {
        { @"FA·연장 제안 무조건 수락", @"내 팀이 낸 FA 제안과 연장 제안을 선수가 받아들여요. ‘요구 조건 묻기’에도 역제안 없이 수락해요. 이미 협상을 끊은 선수와 예산을 넘는 제안은 제외해요. 국제 아마추어는 아래 따로." },
        { @"국제 아마추어 FA 제안 무조건 수락", @"내 팀이 국제 아마추어 FA에게 낸 계약금 제안을 선수가 받아들여요(다른 팀 제안보다 우선). 게임이 계약을 허락하지 않는 제안(국제 계약금 한도 초과 등)은 제외해요." },
        { @"연봉조정은 구단 제시액으로", @"연봉조정 청문회에서 내 조직 선수는 구단이 제시한 금액으로 결정돼요." },
        { @"마이너 강등 거부 막기", @"내 조직 선수가 마이너 강등을 거부하지 않아요." },
        { @"육성센터 프로그램 대성공", @"내 팀 선수의 육성센터 프로그램이 끝날 때 항상 대성공으로 판정돼요." },
        { @"육성 포커스 매달 자동 배정", @"매달 첫 진행일에 내 팀과 산하 마이너 선수 전체의 육성 포커스를 정해요. 성장 여지가 크고 그 역할의 종합 평가를 많이 올리는 능력치에 점수를 더 줘요. 게임에서 직접 바꾼 포커스도 다음 달에 다시 정해져요." },
        { @"웨이버 클레임 막기", @"내 조직 선수를 웨이버에 올려도 다른 팀이 클레임하지 않아요. 옵션이 없는 선수를 마이너로 내릴 때 잃지 않아요." },
        { @"드래프트 자동 지명", @"아마추어 드래프트에서 내 차례가 오면 스토브리그 모델이 가장 가치 있는 선수를 지명해요(성장 불확실성 포함, 보유 기간 동안의 가치). ‘내 차례까지 진행’을 누르면 끝까지 진행돼요. 룰5 드래프트는 손대지 않아요." },
        { @"부상자 명단 자동 관리", @"시즌 중 매일, IL 최소 기간 이상 다친 1군 선수를 IL에 올리고 마이너에서 대체 선수를 콜업해요. 기간을 채운 선수는 IL에서 빼서 로스터를 최적화하고, 장기 부상(31일 이상·60일 IL)인 투수는 재활 경기를 먼저 거치고, 야수는 바로 복귀해요. 방출·DFA는 하지 않아요." },
    };
    enum { N = sizeof items / sizeof *items }; NSSwitch *boxes[N]={nil};
    bool mlb = self.leagueEditor == LEAGUE_EDITOR_MLB;
    int row = 0;
    for (int i = 0; i < N; i++) {
        if (!mlb && (i == 1 || i == 7 || (i == 8 && self.leagueEditor != LEAGUE_EDITOR_KBO))) continue;
        if (self.leagueEditor == LEAGUE_EDITOR_GENERAL && i == 0) continue;
        NSView *b = box(v, NSMakeRect(20, 478 - row++ * 57, 856, 54));
        heading(b, items[i].title, NSMakeRect(16, 30, 700, 20));
        note(b, items[i].desc, NSMakeRect(16, 0, 740, 30));
        boxes[i] = toggle(b, NSMakeRect(790, 15, 44, 24), self, @selector(contractChanged:));
    }
    self.fa=boxes[0]; self.iafaSwitch=boxes[1]; self.arb=boxes[2]; self.demotion=boxes[3];
    self.lab=boxes[4]; self.focusAuto=boxes[5]; self.waiver=boxes[6]; self.draftAuto=boxes[7]; self.ilAuto=boxes[8];
    self.contractNote = note(v, @"", NSMakeRect(22, 2, 850, 18));
}
- (void)refreshContracts {
    BOOL ok = g_solo_db() != NULL;
    SaveOptions o = ok ? store_options(g_save_raw()) : (SaveOptions){ 0 };
    NSSwitch *b[] = { self.fa, self.iafaSwitch, self.arb, self.demotion, self.lab, self.focusAuto, self.waiver, self.draftAuto, self.ilAuto };
    int vals[] = { o.fa_accept, o.iafa_accept, o.arbitration_club, o.no_demotion_refusal, o.lab_critical, o.focus_auto, o.no_waiver_claims, o.draft_auto, o.il_auto };
    FeatureId f[] = { F_FA, F_FA, F_ARBITRATION, F_DEMOTION, F_LAB, F_FOCUS, F_WAIVER, F_DRAFT, F_IL };
    NSMutableString *bad = [NSMutableString string];
    for (size_t i = 0; i < sizeof b / sizeof *b; i++) {
        if (!b[i]) continue;
        b[i].state = vals[i]; b[i].enabled = ok && feature_state(f[i])->ok;
        if (!feature_state(f[i])->ok && i != 1) [bad appendFormat:@"%@: %@  ", S(feature_state(f[i])->name), S(feature_state(f[i])->why)];
    }
    if (o.focus_auto) [bad insertString:o.focus_day ? [NSString stringWithFormat:@"육성 포커스: %d년 %d월 %d일에 배정했어요.  ", o.focus_day / 10000, o.focus_day / 100 % 100, o.focus_day % 100] : @"육성 포커스: 다음에 하루를 진행할 때 배정해요.  " atIndex:0];
    self.contractNote.stringValue = ok ? bad : S(g_context_problem());
}
- (void)contractChanged:(id)s {
    if (![self checkSave]) { [self refreshContracts]; return; }
    SaveOptions o = store_options(g_save_raw());
    if (self.fa) o.fa_accept = (int)self.fa.state;
    o.arbitration_club = (int)self.arb.state; o.no_demotion_refusal = (int)self.demotion.state;
    o.lab_critical = (int)self.lab.state; o.no_waiver_claims = (int)self.waiver.state;
    if (self.draftAuto) o.draft_auto = (int)self.draftAuto.state;
    if (self.iafaSwitch) o.iafa_accept = (int)self.iafaSwitch.state;
    if (self.ilAuto) o.il_auto = (int)self.ilAuto.state;
    if (o.focus_auto != (int)self.focusAuto.state) { o.focus_auto = (int)self.focusAuto.state; o.focus_day = 0; }   // switched on: the next day played, not the next month
    store_set_options(g_save_raw(), o); [self refreshContracts];
}

@end
