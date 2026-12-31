#import "Editor.h"

@implementation Editor (Trade)
// ---- 트레이드 -----------------------------------------------------------------------------
- (void)buildTrades {
    NSView *v = [self tab:@"트레이드"];
    NSView *t = box(v, NSMakeRect(20, 330, 856, 230));
    heading(t, @"트레이드 제안 자동 판단", NSMakeRect(16, 196, 300, 22));
    self.tradeVersion = note(t, @"", NSMakeRect(250, 196, 520, 20));
    self.tradeAuto = toggle(t, NSMakeRect(790, 194, 44, 24), self, @selector(tradeChanged:));
    label(t, @"켜면 다른 팀이 보낸 제안에 모두 바로 답해요. 메일로 넘기는 제안은 없어요. 구단 상황에 따라 제안을 평가해요.\n"
             @"· 게임에서 허용한 제안은 시기에 관계없이 검토해요. 불펜도 실제 연봉 부담과 기존 전력 대비 기여도를 비교해요.\n"
             @"· 우승 가능성 변화를 반영한 5년 가치에서 하위 10% 손실의 일부와 모델 차이, 표준오차의 두 배를 차감해도 이득인 조합을 찾아요.\n"
             @"· 재정 여유와 전력, 우승 가능성에 따라 손실 반영률을 15~40%로 조절해요.\n"
             @"· 마감 주간에는 계약 만료 선수가 빠질 때의 승수와 진출 가능성 하락, 절감액을 비교해 매물로 올려요.\n"
             @"· 거절: 그 밖의 모든 제안. 보내는 선수 거부권, 로스터 정리(DFA)가 필요함, 예산 초과, 제안을 읽지 못함, "
             @"가치를 모르는 지명권을 보냄, 보호 선수 포함도 거절.\n"
             @"· 현금·보장액·유망주 수 같은 한도는 두지 않아요. 돈과 선수 가치는 모두 계산 안에 들어가요.\n"
             @"· 스토브리그에서 기조를 정해요. 자동은 매달 게임 판단을 써요. 실행 실패·대조 불일치가 2번 이어지면 멈추고, 멈춘 동안은 모두 거절해요.",
          NSMakeRect(16, 40, 820, 150), font(12.5), nil);
    self.tradeStance = label(t, @"", NSMakeRect(16, 2, 670, 30), font(11.5), C_MUTED);
    self.tradeResume = button(t, @"자동 처리 재개", NSMakeRect(704, 8, 140, 30), self, @selector(tradeResume:));

    NSView *pb = box(v, NSMakeRect(20, 222, 856, 100));
    heading(pb, @"보호 선수", NSMakeRect(16, 72, 200, 20));
    self.protTable = [Table tableIn:pb frame:NSMakeRect(12, 6, 530, 64) columns:@[ @[@"선수", @400], @[@"등급", @120] ]];
    self.protName = [[NSTextField alloc] initWithFrame:NSMakeRect(556, 46, 292, 24)];
    self.protName.placeholderString = @"내 조직 선수 이름"; [pb addSubview:self.protName];
    button(pb, @"추가", NSMakeRect(554, 10, 70, 28), self, @selector(protAdd:));
    button(pb, @"선택 해제", NSMakeRect(626, 10, 90, 28), self, @selector(protRemove:));
    self.protNote = note(pb, @"보호 선수가 든 제안은 거절해요.", NSMakeRect(720, 4, 130, 40));

    NSView *b = box(v, NSMakeRect(20, 20, 856, 194));
    self.tradeTitle = heading(b, @"판단 기록", NSMakeRect(16, 166, 300, 22));
    self.tradeBacktest = label(b, @"", NSMakeRect(316, 164, 528, 28), font(10.5), C_MUTED);
    self.tradeLog = [Table tableIn:b frame:NSMakeRect(12, 84, 832, 80)
                           columns:@[ @[@"날짜", @80], @[@"상대 팀", @110], @[@"판정", @40], @[@"처리", @150], @[@"받는 선수", @202], @[@"주는 선수", @202] ]];
    self.tradeLog.wraps = YES; self.tradeLog.view.toolTip = @"기록을 고르면 아래에 결과 카드가 나와요";
    __weak Editor *weak = self;
    self.tradeLog.onSelect = ^(NSInteger row) { [weak showTrade:row]; };
    {
        NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(12, 22, 772, 60)];
        sv.hasVerticalScroller = YES; sv.drawsBackground = NO; sv.borderType = NSNoBorder;
        NSTextView *tv = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 755, 60)];
        tv.editable = NO; tv.selectable = YES; tv.drawsBackground = NO; tv.font = font(11.5);
        tv.textColor = C_INK; tv.verticallyResizable = YES; tv.horizontallyResizable = NO;
        tv.autoresizingMask = NSViewWidthSizable; tv.textContainer.widthTracksTextView = YES;
        sv.documentView = tv; [b addSubview:sv]; self.tradeDetail = tv; sv.identifier = @"stretch";
    }
    self.tradeClose = button(b, @"닫기", NSMakeRect(788, 54, 56, 26), self, @selector(closeTrade:));
    self.tradeNote = note(b, @"", NSMakeRect(16, 2, 824, 18));
    [self layoutDecisions:NO];
}
// The record takes the whole box; a chosen decision's card takes the lower part, as tall as its text, at most half.
- (void)layoutDecisions:(BOOL)card {
    NSScrollView *log = self.tradeLog.scroll, *detail = self.tradeDetail.enclosingScrollView; const CGFloat top = 164, floor = 22;
    CGFloat low = self.tradeNote.stringValue.length ? floor : 10;
    detail.hidden = self.tradeClose.hidden = !card;
    rebuild_frame(detail, NSMakeRect(12, floor, 772, 1));   // out of the way: the record alone shows how much the box has grown
    rebuild_frame(log, NSMakeRect(12, low, 832, top - low));
    if (!card) return;
    CGFloat grown = log.frame.size.height - (top - low), room = top - floor;
    [self.tradeDetail.layoutManager ensureLayoutForTextContainer:self.tradeDetail.textContainer];
    CGFloat h = ceil([self.tradeDetail.layoutManager usedRectForTextContainer:self.tradeDetail.textContainer].size.height + 2 * self.tradeDetail.textContainerInset.height);
    h = fmin(room / 2, ceil(fmax(h, 30) * room / (room + grown)));   // the page stretches it with the box; 30 for the close button beside it
    rebuild_frame(self.tradeClose, NSMakeRect(788, floor + h - 26, 56, 26));
    rebuild_frame(detail, NSMakeRect(12, floor, 772, h));
    rebuild_frame(log, NSMakeRect(12, floor + h + 2, 832, top - floor - h - 2));
}
- (void)closeTrade:(id)s { [self.tradeLog.view deselectAll:nil]; [self layoutDecisions:NO]; }
static NSString *trade_people(NSArray *list, NSNumber *picks) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSDictionary *p in [list isKindOfClass:NSArray.class] ? list : @[]) [a addObject:p[@"name"] ?: @"?"];
    if (picks.intValue > 0) [a addObject:[NSString stringWithFormat:@"지명권 %d", picks.intValue]];
    return a.count ? [a componentsJoinedByString:@", "] : @"없음";
}
- (void)refreshTrades {
    BOOL ok = g_solo_db() != NULL && feature_state(F_TRADE)->ok;
    SaveOptions o = g_solo_db() ? store_options(g_save_raw()) : (SaveOptions){ .trade_salary_k = 5000, .trade = store_trade_policy_default() };
    trade_fixed_policy(&o);
    self.tradeAuto.state = o.trade_auto; self.tradeAuto.enabled = ok;
    NSString *mode = !o.trade_auto ? @"꺼짐" : @"모두 수락 또는 거절";
    self.tradeVersion.stringValue = [NSString stringWithFormat:@"모드 %@ · 정책 버전 %08x%@", mode, trade_policy_version(&o.trade),
                                     o.trade.paused ? @" · ⚠︎ 대조 불일치·연속 실패로 자동 처리 정지됨" : @""];
    self.tradeResume.hidden = !o.trade.paused;
    { char *bt = ok ? trade_backtest_text() : NULL; self.tradeBacktest.stringValue = bt ? S(bt) : @""; free(bt); }
    static NSString *const kind_kr[] = { @"윈나우", @"균형", @"리빌딩" };
    TradePhilosophy ph;
    if (ok && trade_philosophy(&ph))
        self.tradeStance.stringValue = [NSString stringWithFormat:@"팀 기조: %@ — %@", kind_kr[ph.kind], S(ph.why)];
    else self.tradeStance.stringValue = @"";
    NSMutableArray *prow = [NSMutableArray array];
    for (int i = 0; i < o.trade.nprotect; i++)
        [prow addObject:@[ S(o.trade.protect[i].name), @"트레이드 금지" ]];
    self.protTable.rows = prow;
    self.tradeNote.stringValue = !feature_state(F_TRADE)->ok ? S(feature_state(F_TRADE)->why) : !g_solo_db() ? S(g_context_problem()) : @"";
    NSArray *recs = @[];
    char *json = ok ? trade_log_json() : NULL;
    if (json) {
        id v = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:strlen(json)] options:0 error:NULL];
        free(json);
        if ([v isKindOfClass:NSArray.class]) recs = [[(NSArray *)v reverseObjectEnumerator] allObjects]; // newest first
    }
    [self showDecisions:recs];
}
- (void)showDecisions:(NSArray *)recs {   // newest first
    self.tradeRecs = recs;
    NSMutableArray *rows = [NSMutableArray array], *colors = [NSMutableArray array];
    int acc = 0, rej = 0, hol = 0;
    for (NSDictionary *r in recs) {
        if (![r isKindOfClass:NSDictionary.class]) continue;
        NSString *res = r[@"result"] ?: @"-";
        BOOL yes = [res isEqual:@"수락"], no = [res isEqual:@"거절"];
        acc += yes; rej += no; hol += [res isEqual:@"보류"];
        [rows addObject:@[ r[@"date"] ?: @"", r[@"team"] ?: @"", res, r[@"action"] ?: r[@"reason"] ?: @"", trade_people(r[@"in"], r[@"picks_in"]), trade_people(r[@"out"], r[@"picks_out"]) ]];
        [colors addObject:@{ @2: yes ? C_GOOD : no ? C_BAD : C_ORANGE }];
    }
    self.tradeLog.colors = colors; self.tradeLog.rows = rows;
    self.tradeTitle.stringValue = [NSString stringWithFormat:@"판단 기록 · 수락 %d · 거절 %d · 보류 %d", acc, rej, hol];
    if (!rows.count && !self.tradeNote.stringValue.length) self.tradeNote.stringValue = @"아직 판단한 트레이드 제안이 없어요.";
    [self closeTrade:nil];
}
- (void)tradePreview {   // made-up decisions for the snapshot: the longest texts a row has to hold
    NSArray *(^men)(int) = ^(int n) { NSMutableArray *a = [NSMutableArray array]; for (int i = 0; i < n; i++) [a addObject:@{ @"name": @"Christopher Encarnacion-Strand" }]; return a; };
    NSDictionary *quiet = @{ @"date": @"2031-07-28", @"team": @"Chicago Cubs", @"result": @"종료", @"action": @"메일에서 거절·만료 (선수 이동 없음)" };
    [self showDecisions:@[ @{ @"date": @"2031-07-30", @"team": @"Arizona Diamondbacks", @"result": @"거절", @"action": @"게임에서 제안을 거절했어요 (로스터 정리 필요)", @"in": men(3), @"out": men(2), @"picks_in": @2 },
                           @{ @"date": @"2031-07-29", @"team": @"San Diego Padres", @"result": @"수락", @"action": @"적용 완료", @"in": men(1), @"out": men(1) },
                           quiet, quiet, quiet, quiet, quiet, quiet, quiet, quiet ]];
}
static NSString *num2(id v) { return [v isKindOfClass:NSNumber.class] ? [NSString stringWithFormat:@"%+.2f", [v doubleValue]] : @"?"; }
- (void)showTrade:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.tradeRecs.count) { [self layoutDecisions:NO]; return; }
    NSDictionary *r = self.tradeRecs[row];
    static NSDictionary *exec_kr;
    if (!exec_kr) exec_kr = @{ @"disabled": @"자동 적용 안 함", @"eligible": @"적용 가능", @"stale": @"오래된 제안", @"applying": @"적용 중", @"verified": @"적용·대조 완료",
                               @"uncertain": @"결과 불확실", @"failed": @"적용 실패", @"closed": @"종료" };
    NSMutableString *s = [NSMutableString string];
    NSDictionary *o = [r[@"offer"] isKindOfClass:NSDictionary.class] ? r[@"offer"] : @{};
    NSDictionary *d = [r[@"delta"] isKindOfClass:NSDictionary.class] ? r[@"delta"] : nil;
    NSArray *reasons = [r[@"reasons"] isKindOfClass:NSArray.class] ? r[@"reasons"] : @[];
    // top line: what can be applied, the verdict, its main reasons, deadline, confidence, data date
    [s appendFormat:@"[%@] %@ · %@%@%@%@ · 기준일 %@\n", exec_kr[r[@"exec"]] ?: r[@"exec"] ?: @"-", r[@"result"] ?: @"-", r[@"action"] ?: @"",
     reasons.count ? [NSString stringWithFormat:@" — %@", [reasons componentsJoinedByString:@", "]] : @"",
     [o[@"deadline"] length] ? [NSString stringWithFormat:@" · 마감 %@", o[@"deadline"]] : @"",
     d ? [NSString stringWithFormat:@" · 데이터 비중 %.0f%%", [d[@"coverage"] doubleValue] * 100] : @"", r[@"date"] ?: @""];
    [s appendFormat:@"%@ · 기조 %@ (%@)%@\n", r[@"team"] ?: @"", r[@"stance"] ?: @"", r[@"stance_why"] ?: @"",
     o[@"id"] ? [NSString stringWithFormat:@" · 제안 #%@ 버전 %@", o[@"id"], o[@"rev"] ?: @"-"] : @""];
    if (r[@"problem"]) [s appendFormat:@"읽기 문제: %@\n", r[@"problem"]];
    if (d) {
        NSArray *pl = r[@"playoff"], *wn = r[@"wins_now"], *wx = r[@"wins_next"];
        [s appendFormat:@"수락 vs 거절: 이번 시즌 %@→%@승 · 다음 시즌 %@→%@승%@\n", wn[0], wn[1], wx[0], wx[1],
         [pl isKindOfClass:NSArray.class] ? [NSString stringWithFormat:@" · 진출 확률 %.0f%%→%.0f%%", [pl[0] doubleValue] * 100, [pl[1] doubleValue] * 100] : @""];
        [s appendFormat:@"5년 팀 가치 Δ (시나리오 %@개, 같은 난수로 두 세계): 평균 %@승 · 10%% %@ · 50%% %@ · 90%% %@ · 손실 확률 %.0f%% · 하위 10%% 평균 손실 %.2f승 · 위험조정 %@ (보수적 하한 %@ · 낙관적 상한 %@) · 표준오차 %.3f\n",
         d[@"n"], num2(d[@"mean"]), num2(d[@"q10"]), num2(d[@"q50"]), num2(d[@"q90"]), [d[@"p_loss"] doubleValue] * 100, [d[@"tail"] doubleValue],
         num2(d[@"score"]), num2(d[@"lo"]), num2(d[@"hi"]), [d[@"se"] doubleValue]];
        if (r[@"downside"] && [r[@"title"] count]==2)
            [s appendFormat:@"\n하방 손실 반영 %.1f%% · 우승 가능성 추정 %.1f%% → %.1f%%\n",
                100*[r[@"downside"] doubleValue],100*[r[@"title"][0] doubleValue],100*[r[@"title"][1] doubleValue]];
        if (r[@"title_value"]) [s appendFormat:@"진출·우승 가능성과 다음 시즌 전력 공백을 반영한 가치 조정 %+.2f승 상당\n",[r[@"title_value"] doubleValue]];
        NSDictionary *ro = [r[@"reopt"] isKindOfClass:NSDictionary.class] ? r[@"reopt"] : nil;
        if ([ro[@"n"] intValue] > 0)
            [s appendFormat:@"시나리오별 재최적화: %@개 시나리오에서 두 로스터를 다시 짬 · 선수별 모델과의 차이 평균 %@승 (나머지 시나리오에 보정) · 편차 %.2f승\n",
             ro[@"n"], num2(ro[@"resid_mean"]), [ro[@"resid_sd"] doubleValue]];
        [s appendFormat:@"스트레스 검산: 불리 경로 %@승 · 유리 경로 %@승 (선수별 모델과의 차이) · 부상 시즌 손실 반영 %@승%@\n", num2(d[@"gap_bad"]), num2(d[@"gap_good"]), num2(d[@"injury"]),
         [d[@"star_out"] doubleValue] > 0.005 ? [NSString stringWithFormat:@" · 보내는 유망주의 스타 경로 손실 %.2f승", [d[@"star_out"] doubleValue]] : @""];
        NSArray *yd = r[@"yearly"], *pb = r[@"pay_before_m"], *pa = r[@"pay_after_m"];
        NSMutableArray *ys = [NSMutableArray array];
        for (NSUInteger k = 0; k < yd.count && k < pb.count && k < pa.count; k++)
            [ys addObject:[NSString stringWithFormat:@"%lu년차 %@승 · 급여 %@→%@", (unsigned long)k + 1, num2(yd[k]), @(money_text(([pb[k] doubleValue]) * 1e6, 1)), @(money_text(([pa[k] doubleValue]) * 1e6, 1))]];
        [s appendFormat:@"연도별: %@\n", [ys componentsJoinedByString:@" | "]];
        NSArray *r40 = r[@"r40"], *ret = r[@"retained_m"];
        [s appendFormat:@"40인 %@→%@%@ · 연봉 보조 받음 %@ / 내가 계속 부담 %@ · 이번 시즌 연봉 변화 %@ · 새 보장액 %@\n",
         r40[0], r40[1], [r40[2] intValue] > 0 ? [NSString stringWithFormat:@" (한도 %@)", r40[2]] : @"", @(money_text(([ret[0] doubleValue]) * 1e6, 1)), @(money_text(([ret[1] doubleValue]) * 1e6, 1)),
         @(money_text([r[@"salary_delta"] doubleValue], 2)), @(money_text([r[@"new_guarantee"] doubleValue], 1))];
        NSArray *dp = r[@"depth"], *r5 = r[@"rule5"];
        if ([dp isKindOfClass:NSArray.class] && dp.count == 3)
            [s appendFormat:@"필수 포지션 (대체 수준 이상): 포수 %@→%@ · 유격수 %@→%@ · 중견수 %@→%@", dp[0][0], dp[0][1], dp[1][0], dp[1][1], dp[2][0], dp[2][1]];
        if ([r5 isKindOfClass:NSArray.class] && r5.count == 4) [s appendFormat:@" · Rule 5 보호 대상 %@→%@ (40인 빈자리 %@→%@)", r5[0], r5[1], r5[2], r5[3]];
        if (r[@"rival"]) [s appendFormat:@" · 상대가 %@%@", r[@"rival"], r[@"playoff_rival"] ? [NSString stringWithFormat:@" (상대 전력 변화까지 넣은 진출 확률 %.0f%%)", [r[@"playoff_rival"] doubleValue] * 100] : @""];
        [s appendString:@"\n"];
        if ([r[@"types"] isKindOfClass:NSArray.class] && [r[@"types"] count]) [s appendFormat:@"거래 유형: %@\n", [r[@"types"] componentsJoinedByString:@", "]];
        if (r[@"notes"]) [s appendFormat:@"로스터·유형·규칙:%@\n", r[@"notes"]];
    }
    if (r[@"manual"]) [s appendFormat:@"메일에서 내 답: %@ · 당시 권고 %@\n", r[@"manual"], r[@"recommended"] ?: @"?"];
    if ([r[@"baseline"] isKindOfClass:NSDictionary.class]) {
        NSDictionary *bl = r[@"baseline"];
        [s appendFormat:@"기준선 비교: 레이팅 합 %@ → %@%@\n", num2(bl[@"ovr_pot"]), bl[@"ovr_pot_result"],
         bl[@"surplus_m"] ? [NSString stringWithFormat:@" · 계약 잉여 %@ → %@", @(money_text([bl[@"surplus_m"] doubleValue] * 1e6, 2)), bl[@"surplus_result"]] : @""];
    }
    NSString *(^side)(NSString *, NSArray *) = ^(NSString *title, NSArray *list) {
        NSMutableArray *a = [NSMutableArray array];
        for (NSDictionary *p in [list isKindOfClass:NSArray.class] ? list : @[])
            [a addObject:[NSString stringWithFormat:@"%@(%@ %@세 %@/%@ %@%@%@%@%@)", p[@"name"], position_name([p[@"pos"] intValue]), p[@"age"],
                          p[@"ovr"], p[@"pot"], @(money_text([p[@"salary"] doubleValue], 2)),
                          [p[@"years_left"] intValue] > 1 ? [NSString stringWithFormat:@"·%d년", [p[@"years_left"] intValue]] : @"",
                          [p[@"keep"] intValue] ? [NSString stringWithFormat:@"·보조 %@%%", p[@"keep"]] : @"",
                          [p[@"ntc"] boolValue] ? @"·거부권" : @"", [p[@"starter"] boolValue] ? @"·주전" : @""]];
        return [NSString stringWithFormat:@"%@: %@", title, a.count ? [a componentsJoinedByString:@", "] : @"없음"];
    };
    [s appendFormat:@"%@\n%@\n", side(@"받는 쪽", r[@"in"]), side(@"주는 쪽", r[@"out"])];
    if ([r[@"cash_in"] longLongValue] || [r[@"cash_out"] longLongValue] || [r[@"picks_in"] intValue] || [r[@"picks_out"] intValue])
        [s appendFormat:@"지명권 +%@/-%@ · 현금 +%@/-%@\n", r[@"picks_in"], r[@"picks_out"], @(money_text([r[@"cash_in"] doubleValue], 2)), @(money_text([r[@"cash_out"] doubleValue], 2))];
    NSArray *dv = r[@"drivers"];
    if ([dv isKindOfClass:NSArray.class] && dv.count) {
        NSMutableArray *a = [NSMutableArray array];
        for (NSDictionary *x in dv) [a addObject:[NSString stringWithFormat:@"%@ %@승", x[@"name"], num2(x[@"war"])]];
        [s appendFormat:@"가장 큰 요인 (자산을 하나씩 빼고 다시 최적화한 차이): %@\n", [a componentsJoinedByString:@" · "]];
    }
    NSArray *ct = r[@"counters"];
    if ([ct isKindOfClass:NSArray.class] && ct.count) [s appendFormat:@"판정이 바뀌는 조건 (계산만, 상대에게 보내지 않음): %@\n", [ct componentsJoinedByString:@" "]];
    if ([r[@"conflicts"] isKindOfClass:NSArray.class]) [s appendFormat:@"충돌: %@\n", [r[@"conflicts"] componentsJoinedByString:@" · "]];
    if ([r[@"best_set"] isKindOfClass:NSArray.class]) [s appendFormat:@"같이 들어온 제안 중 최선 조합: %@\n", [r[@"best_set"] count] ? [r[@"best_set"] componentsJoinedByString:@" + "] : @"없음"];
    if (r[@"reconcile"]) [s appendFormat:@"체결 후 대조: %@\n", r[@"reconcile"]];
    [s appendFormat:@"출처: %@ · 내 설정: %@ (정책 %@)%@\n", o[@"source"] ?: @"-", r[@"mode"] ?: @"-", r[@"policy_version"] ?: @"-",
     [r[@"build"] isKindOfClass:NSDictionary.class] ? [NSString stringWithFormat:@" · 게임 빌드 %@ · 에디터 %@", r[@"build"][@"game"], r[@"build"][@"editor"]] : @""];
    if ([r[@"fields"] isKindOfClass:NSDictionary.class]) {
        static NSDictionary *fk; if (!fk) fk = @{ @"players": @"선수", @"ratings": @"레이팅", @"contracts": @"계약", @"cash": @"현금", @"retained_pct": @"보조 비율",
            @"retained_pay": @"보조 금액", @"option_years": @"옵션 해", @"deadline": @"마감", @"picks": @"지명권 가치", @"pick_owner": @"지명권 소속",
            @"injuries": @"부상", @"projection": @"투영", @"playoff": @"진출 확률", @"stance": @"기조", @"roster40": @"40인", @"rule5": @"Rule 5",
            @"postseason": @"포스트시즌 등록", @"ntc": @"거부권", @"offer": @"제안" };
        NSMutableArray *a = [NSMutableArray array];
        for (NSString *k in [[r[@"fields"] allKeys] sortedArrayUsingSelector:@selector(compare:)]) [a addObject:[NSString stringWithFormat:@"%@ %@", fk[k] ?: k, r[@"fields"][k]]];
        [s appendFormat:@"필드 품질: %@\n", [a componentsJoinedByString:@" · "]];
    } else if (o[@"quality"]) [s appendFormat:@"데이터: %@\n", o[@"quality"]];
    if (r[@"why"]) [s appendFormat:@"모델: %@\n", r[@"why"]];
    else if (r[@"reason"]) [s appendFormat:@"%@\n", r[@"reason"]];
    if (r[@"codes"]) [s appendFormat:@"코드: %@", [r[@"codes"] componentsJoinedByString:@", "]];
    self.tradeDetail.string = s;
    [self.tradeDetail scrollPoint:NSZeroPoint]; [self layoutDecisions:YES]; [self.tradeLog.view scrollRowToVisible:self.tradeLog.view.selectedRow];
}
- (void)tradeChanged:(id)sender {
    if (![self checkSave]) { [self refreshTrades]; return; }
    SaveOptions o = store_options(g_save_raw());
    o.trade_auto = (int)self.tradeAuto.state;
    store_set_options(g_save_raw(), o);
    [self refreshTrades];
}
- (void)tradeResume:(id)sender {
    if (![self checkSave]) return;
    trade_resume();
    [self refreshTrades];
}
- (void)protAdd:(id)sender {
    if (![self checkSave]) return;
    NSString *q = [self.protName.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!q.length) { self.protNote.stringValue = @"선수 이름을 적어 주세요."; return; }
    SaveOptions o = store_options(g_save_raw());
    if (o.trade.nprotect >= TRADE_PROTECT_MAX) { self.protNote.stringValue = @"보호 선수는 40명까지예요."; return; }
    int found = 0, id = 0; char name[64] = "";
    for (NSValue *v in collect_players(SCOPE_ORG, q, nil)) {
        PlayerRow r; [v getValue:&r]; BOOL exact = [S(r.name) compare:q options:NSCaseInsensitiveSearch] == NSOrderedSame;
        if (!found++ || exact) { id = r.id; strlcpy(name, r.name, sizeof name); }
        if (exact) { found = 1; break; }
    }
    if (!id) { self.protNote.stringValue = @"내 조직에서 그 이름을 찾지 못했어요."; return; }
    int level = TPROT_NEVER, at = o.trade.nprotect;
    for (int i = 0; i < o.trade.nprotect; i++) if (o.trade.protect[i].id == id) at = i;
    o.trade.protect[at] = (TradeProtect){ .id = id, .level = level }; strlcpy(o.trade.protect[at].name, name, sizeof o.trade.protect[at].name);
    if (at == o.trade.nprotect) o.trade.nprotect++;
    store_set_options(g_save_raw(), o);
    self.protNote.stringValue = found > 1 ? [NSString stringWithFormat:@"%@ 추가 (비슷한 이름 %d명 중 첫 번째)", S(name), found] : [NSString stringWithFormat:@"%@ 추가", S(name)];
    self.protName.stringValue = @"";
    [self refreshTrades];
}
- (void)protRemove:(id)sender {
    if (![self checkSave]) return;
    NSInteger row = self.protTable.selectedIndex;
    SaveOptions o = store_options(g_save_raw());
    if (row < 0 || row >= o.trade.nprotect) { self.protNote.stringValue = @"목록에서 선수를 먼저 골라 주세요."; return; }
    memmove(&o.trade.protect[row], &o.trade.protect[row + 1], (o.trade.nprotect - row - 1) * sizeof o.trade.protect[0]);
    o.trade.nprotect--;
    store_set_options(g_save_raw(), o);
    [self refreshTrades];
}

@end
