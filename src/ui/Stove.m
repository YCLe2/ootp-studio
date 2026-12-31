#import "Editor.h"
#import "evaluation/forecast.h"
#import "evaluation/recommendations.h"
#include "planning/additions.h"

@implementation Editor (Stove)
// ---- 스토브리그 ------------------------------------------------------------------------------
- (void)changeStoveStance:(NSPopUpButton *)sender {
    if (![self checkSave]) return;
    SaveOptions o = store_options(g_save_raw());
    o.trade.stance = (int)sender.indexOfSelectedItem;
    store_set_options(g_save_raw(),o);
    [self refreshStove];
}
- (void)buildStove {
    NSView *v = [self tab:@"스토브리그"]; bool kbo = self.leagueEditor == LEAGUE_EDITOR_KBO;   // there other clubs' free agents have pages of their own
    if (!kbo) button(v,@"보강 대안 비교",NSMakeRect(20,530,124,30),self,@selector(compareAdditions:));
    button(v,@"시즌 예측 저장",NSMakeRect(kbo ? 20 : 150,530,124,30),self,@selector(saveProjection:));
    self.forecastButton=button(v,@"예측 기록",NSMakeRect(kbo ? 150 : 280,530,94,30),self,@selector(showProjection:));
    self.stoveStance = popup(v,@[@"게임 기조", @"윈나우", @"균형", @"리빌딩"],NSMakeRect(kbo ? 250 : 380,532,120,26),self,@selector(changeStoveStance:));
    self.stoveStance.toolTip = kbo ? @"이 세이브의 구단 기조" : @"이 세이브의 FA·트레이드 공통 기조";
    self.stoveNote = note(v, @"", NSMakeRect(510, 528, 240, 34));
    primary(button(v, @"분석", NSMakeRect(766, 530, 110, 30), self, @selector(analyzeStove:)));
    NSMutableArray *cards = [NSMutableArray array];
    static NSString *const names[] = { @"예상 승수", @"계획 후 남는 돈", @"내부 계약", @"외부 FA" };
    int n = kbo ? 3 : 4; CGFloat step = 864.0 / n;
    for (int i = 0; i < n; i++) {
        NSView *c = box(v, NSMakeRect(20 + i * step, 436, step - 8, 82));
        note(c, names[i], NSMakeRect(14, 58, 180, 16));
        [cards addObject:label(c, @"–", NSMakeRect(14, 28, 184, 28), [NSFont systemFontOfSize:22 weight:NSFontWeightBold], nil)];
        [cards addObject:note(c, @"", NSMakeRect(14, 9, 188, 16))];
    }
    self.stoveCards = cards;

    NSView *b = box(v, NSMakeRect(20, 20, 856, 406));
    self.stoveTitle = heading(b, @"추천", NSMakeRect(16, 372, 330, 20));
    self.stoveSeg = [Choice choiceOf:kbo ? @[@"재계약·연장", @"포지션별 전력"] : @[@"내부 FA·연봉조정", @"보강 포지션", @"외부 FA 추천", @"국제 아마추어"] target:self action:@selector(stoveSegChanged:)];
    self.stoveSeg.frame = NSMakeRect(354, 368, 490, 28); self.stoveSeg.trailing = YES; [b addSubview:self.stoveSeg];
    NSRect tr = NSMakeRect(12, 146, 832, 214);
    self.stoveIn = [Table tableIn:b frame:tr columns:@[ @[@"선수", @140], @[@"포지션", @46], @[@"나이", @38], @[@"현재/잠재", @70], @[@"구분", @88], @[@"추천", @116],
                                                        @[@"첫 제시", @72], @[@"최대", @72], @[@"올해 연봉", @74], @[@"팀 승수", @60] ]];
    self.stoveNeed = [Table tableIn:b frame:tr columns:@[ @[@"포지션", @76], @[@"내 주전", @150], @[@"내 전력", @56], @[@"리그 평균", @60],
                                                          @[@"격차", @48], @[@"보강 필요", @64], @[kbo ? @"5년 전망" : @"추천 영입 후", @300] ]];
    self.stoveFA = [Table tableIn:b frame:tr columns:@[ @[@"선수", @140], @[@"포지션", @46], @[@"나이", @38], @[@"현재/잠재", @70], @[@"들어갈 자리", @88], @[@"판단", @116],
                                                        @[@"첫 제시", @72], @[@"최대", @72], @[@"요구액", @74], @[@"팀 승수", @60] ]];
    self.stoveIafa = [Table tableIn:b frame:tr columns:@[ @[@"선수", @124], @[@"포지션", @44], @[@"나이", @34], @[@"현재/잠재", @70], @[@"요구액", @64],
                                                          @[@"경쟁 최고", @64], @[@"제시액", @64], @[@"가치", @62], @[@"판단", @76], @[@"비고", @200] ]];
    for (Table *x in @[self.stoveIn, self.stoveFA, self.stoveIafa]) x.badges = [NSSet setWithObject:@3];
    self.stoveIn.labels = [NSSet setWithObjects:@4, @5, nil]; self.stoveFA.labels = [NSSet setWithObject:@5];
    self.stoveNeed.labels = [NSSet setWithObject:@5]; self.stoveIafa.labels = [NSSet setWithObject:@8];
    __weak Editor *weak = self;
    self.stoveIafa.onSelect = ^(NSInteger row) { [weak showStove:row]; };
    self.stoveIn.onSelect = ^(NSInteger row) { [weak showStove:row]; };
    self.stoveNeed.onSelect = ^(NSInteger row) { [weak showStove:row]; };
    self.stoveFA.onSelect = ^(NSInteger row) { [weak showStove:row]; };
    for (Table *x in @[self.stoveIn, self.stoveFA, self.stoveIafa]) x.onName = ^(NSInteger row) { [weak openProfile:row]; };
    {   // detail: scrolls, since a contract runs to a dozen lines
        NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(16, 10, 828, 128)];
        sv.hasVerticalScroller = YES; sv.drawsBackground = NO; sv.borderType = NSNoBorder;
        NSTextView *tv = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 811, 128)];
        tv.editable = NO; tv.selectable = YES; tv.drawsBackground = NO; tv.font = font(12);
        tv.textColor = C_INK; tv.verticallyResizable = YES; tv.horizontallyResizable = NO;
        tv.autoresizingMask = NSViewWidthSizable; tv.textContainer.widthTracksTextView = YES;
        sv.documentView = tv; [b addSubview:sv]; self.stoveDetail = tv;
    }
    [self stoveSegChanged:nil];
}
// The profile window on the clicked player; its arrows walk the list in the order shown.
- (void)openProfile:(NSInteger)row {
    if (self.stoveBusy || ![self checkSave]) return;
    NSInteger s = self.stoveSeg.selectedSegment; StoveReport *R = [self stove]; IafaReport *I = [self iafa];
    Table *t = s == 0 ? self.stoveIn : s == 2 ? self.stoveFA : s == 3 ? self.stoveIafa : nil;
    int n = s == 3 ? (I && self.iafaReady ? I->n : 0) : R && self.stoveReady ? (s == 0 ? R->nin : s == 2 ? R->nfa : 0) : 0;
    NSMutableArray *ids = [NSMutableArray array]; NSInteger at = -1;
    for (NSNumber *o in t.order) {
        int i = o.intValue; if (i >= n) continue;
        if (i == row) at = (NSInteger)ids.count;
        [ids addObject:@(s == 0 ? R->in[i].id : s == 2 ? R->fa[i].id : I->r[i].id)];
    }
    profile_show(ids, at);
}
- (StoveReport *)stove { return self.stoveData ? (StoveReport *)self.stoveData.mutableBytes : NULL; }

- (void)setForecastLayout:(BOOL)expanded {
    self.showingForecast=expanded;
    self.forecastButton.title=expanded ? @"기록 닫기" : @"예측 기록";
    self.stoveDetail.enclosingScrollView.frame=NSMakeRect(16,10,828,expanded ? 350 : 128);
    NSInteger selected=self.stoveSeg.selectedSegment;
    self.stoveIn.scroll.hidden=expanded || selected!=0;
    self.stoveNeed.scroll.hidden=expanded || selected!=1;
    self.stoveFA.scroll.hidden=expanded || selected!=2;
    self.stoveIafa.scroll.hidden=expanded || selected!=3;
    if (expanded) self.stoveTitle.stringValue=@"시즌 예측과 추천 성과";
}
- (void)stoveSegChanged:(id)sender {
    [self setForecastLayout:NO];
    if (sender) self.comparePending=self.comparingAdditions=NO;
    self.compareGeneration++;
    if (sender && !self.stoveBusy && [self stoveChanged]) { [self analyzeStove:nil]; return; }
    NSInteger s = self.stoveSeg.selectedSegment;
    if (s == 3) { if (sender && !self.stoveBusy) [self analyzeIafa]; [self showIafa]; return; }
    BOOL kbo = self.leagueEditor == LEAGUE_EDITOR_KBO;
    NSString *const hint[] = { @"이름을 누르면 선수 프로필이 새 창으로 열려요. 줄을 고르면 판단 근거가 나와요.\n첫 제시는 협상 시작액, 최대는 이 금액을 넘으면 포기하는 선이에요.",
                                      kbo ? @"내 전력은 재계약·연장·외인 교체 추천을 반영한 다음 시즌 예상 레이팅(20–80), 리그 평균은 리그 팀들의 같은 자리 평균이에요. 다른 구단에서 나온 선수는 국내 FA·외인 FA 탭에 있어요." : @"내 전력은 내부 FA·연봉조정 추천을 반영한 다음 시즌 예상 레이팅(20–80), 리그 평균은 리그 팀들의 같은 자리 평균이에요.",
                                      @"이름을 누르면 선수 프로필이 새 창으로 열려요. 위쪽이 추천 조합이고, 다른 선수는 왜 빠졌는지 고르면 나와요." };
    self.stoveDetail.string = self.stoveReady ? hint[s] : @"";
    StoveReport *R = [self stove];
    if (!R || !self.stoveReady) return;
    const StoveFinance *f=&R->fin;
    NSMutableString *overview=[NSMutableString stringWithFormat:@"%@\n계약별 시나리오  ·  신규 결정 없음 → 내부 계약 반영%@  /  예상 잔액",hint[s],kbo ? @" → 외인 교체까지" : @" → 외부 FA 포함"];
    for (int k=0;k<5;k++) {
        [overview appendFormat:@"\n%d년     %.1f → %.1f → %.1f승    /    %@",f->year+k,f->baseline[k],f->internal[k],f->projected[k],money_m(f->remaining[k])];
    }
    [overview appendFormat:@"\n%d년 기본 예측 %.1f승 · 내부 계약 기준%@ · 5할 승수에 20%% 가중",
        f->year,forecast_team(f->internal[0],f->season_games),kbo ? @", 외인 교체 제외" : @", 외부 FA 제외"];
    [overview appendString:@"\n현재 예산과 보유 선수 기준 추정치 · 미래 추가 영입 제외"];
    [overview appendFormat:@"\n게임 예약액 %@ · 첫해 미결 제안 %@ · 지금 추가 제안 가능 %@",money_m(f->native_reserved),money_m(f->pending[0]),money_m(MAX(0LL,f->room))];
    if (f->native_reserved!=f->pending[0]) [overview appendString:@"\n예약액과 첫해 제안액 차이로 큰 금액 기준 적용"];
    [overview appendFormat:@"\n\n%@\n\n%@",self.stoveSummary ?: @"",S(R->summary)];
    self.stoveDetail.string=overview;
    self.stoveTitle.stringValue = s == 0 ? [NSString stringWithFormat:kbo ? @"재계약·연장 · %d명" : @"내부 FA·연봉조정 · %d명 · 외부 FA와 통합 비교", R->nin]
                                : s == 1 ? (kbo ? @"포지션별 전력 (다음 시즌)" : @"보강 포지션 (다음 시즌)") : [NSString stringWithFormat:@"외부 FA · 추천 %d명 · 1~5년 · 내부 FA와 예산 공유", (int)({ int c = 0; for (int i = 0; i < R->nfa; i++) c += R->fa[i].chosen; c; })];
}
- (IafaReport *)iafa { return self.iafaData ? (IafaReport *)self.iafaData.mutableBytes : NULL; }
- (void)analyzeIafa {
    if (!g_solo_db()) { self.iafaReady = NO; return; }
    if (!self.iafaData) self.iafaData = [NSMutableData dataWithLength:sizeof(IafaReport)];
    IafaReport *R = [self iafa];
    self.iafaReady = stove_iafa(R);
    NSMutableArray *rows = [NSMutableArray array], *colors = [NSMutableArray array];
    for (int i = 0; self.iafaReady && i < R->n; i++) {
        const IafaRec *x = &R->r[i];
        [rows addObject:@[ S(x->name), S(x->pos), @(x->age).stringValue, [NSString stringWithFormat:@"%d/%d", x->ovr, x->pot], money_m(x->demand),
                           x->rival ? money_m(x->rival) : @"-", x->bid>0 ? money_m(x->bid) : @"-", x->value >= 0 ? [NSString stringWithFormat:@"%@", @(money_text(x->value, 1))] : @"-",
                           x->chosen ? @"영입 추천" : x->offered ? @"제안 중" : @"제외", S(x->note) ]];
        [colors addObject:@{ @8: x->chosen ? C_GOOD : x->offered ? C_SELECT : C_MUTED }];
    }
    self.stoveIafa.colors = colors; self.stoveIafa.rows = rows;
}
- (void)showIafa {
    if (self.showingForecast) return;
    if (!self.iafaData && self.stoveBusy && !self.stoveReady) { self.stoveDetail.string=@"분석 중…"; return; }
    if (!self.iafaData) [self analyzeIafa];
    IafaReport *R = [self iafa];
    self.stoveTitle.stringValue = self.iafaReady ? [NSString stringWithFormat:@"국제 아마추어 · 추천 %d명 · 남은 한도 %@", R->nchosen, money_m(R->avail)] : @"국제 아마추어";
    self.stoveDetail.string = R ? (self.iafaReady ? S(R->summary) : S(R->error)) : S(g_context_problem());
}
- (void)clearStove {
    [self setForecastLayout:NO];
    self.compareGeneration++;
    self.compareInput=nil; self.compareText=nil;
    self.stoveReady = self.iafaReady = NO;
    self.iafaData=nil;
    self.stoveIn.rows = @[]; self.stoveNeed.rows = @[]; self.stoveFA.rows = @[]; self.stoveIafa.rows = @[];
    self.stoveSummary = @""; for (NSUInteger i = 0; i < self.stoveCards.count; i++) self.stoveCards[i].stringValue = i % 2 ? @"" : @"–";
    self.stoveTitle.stringValue = @""; self.stoveDetail.string = @"";
}
- (BOOL)stoveChanged {
    return self.stoveRevision != stove_revision() ||
        (self.stoveReady && self.marketRevision != stove_market_revision([self stove]));
}
- (void)showProjection:(id)sender {
    if (sender && self.showingForecast) { [self stoveSegChanged:sender]; return; }
    self.comparePending=self.comparingAdditions=NO;
    [self setForecastLayout:YES];
    self.compareGeneration++;
    self.stoveDetail.string=record_forecast_history();
    [self.stoveDetail scrollRangeToVisible:NSMakeRange(0,0)];
}
- (void)saveProjection:(id)sender {
    if (sender) self.comparePending=self.comparingAdditions=NO;
    self.compareGeneration++;
    self.projectionPending=YES;
    if (self.stoveBusy) return;
    StoveReport *report=[self stove];
    BOOL rosterOnly=!self.stoveReady && report && report->financeUnavailable &&
        self.stoveRevision && self.stoveRevision==stove_revision();
    if (!rosterOnly && (!self.stoveReady || [self stoveChanged])) { [self analyzeStove:nil]; return; }
    self.projectionPending=NO;
    if (![self checkSave] || g_league_editor()==LEAGUE_EDITOR_GENERAL) return;
    const StoveFinance *f=&report->fin;
    double roster=0,games=0;
    if (rosterOnly && (!stove_projected_wins(&roster,&games) || games!=f->season_games ||
                       self.stoveRevision!=stove_revision())) {
        self.stoveDetail.string=@"계약 선수 명단을 확인할 수 없어 예측을 저장하지 않았습니다.";
        return;
    }
    self.comparePending=self.comparingAdditions=NO;
    [self setForecastLayout:YES];
    BOOL saved=rosterOnly ? record_roster_forecast(f->year,f->season_games,roster) : record_forecast(f->year,f->season_games,f->internal[0],f->projected[0],f->remaining[0]);
    self.stoveDetail.string=[NSString stringWithFormat:@"%d년 · %@\n%@",f->year,saved ? @"첫 예측을 저장했어요." : @"이미 기록된 시즌이거나 저장할 수 없어요.",record_forecast_history()];
    [self.stoveDetail scrollRangeToVisible:NSMakeRange(0,0)];
}
- (void)refreshStove {
    if (!self.stoveReady || [self stoveChanged]) [self analyzeStove:nil];
}
- (void)pollStove {
    if (self.showingForecast || self.stoveBusy || ![self.tabs.selectedTabViewItem.identifier isEqual:@"스토브리그"]) return;
    // Avoid scanning the entire database on every timer tick.
    if (++self.pollCount % 5 == 0) [self refreshStove];
}
- (void)analyzeStove:(id)sender {
    if (self.stoveBusy) return;
    if (self.comparingAdditions) self.comparePending=YES;
    [self clearStove];
    self.stoveRevision=stove_revision();
    if (!self.stoveRevision || ![self checkSave] || !feature_state(F_STOVE)->ok) {
        self.projectionPending=self.comparePending=NO; self.stoveNote.stringValue=@"구단 로스터 또는 재정 확인 불가"; return;
    }
    self.stoveBusy=YES;
    self.stoveStance.enabled=NO;
    [self.stoveStance selectItemAtIndex:store_options(g_save_raw()).trade.stance];
    self.stoveNote.stringValue=@"계약 조합 계산 중…";
    [self.stoveNote displayIfNeeded];
    self.iafaData=nil;
    if (self.stoveSeg.selectedSegment==3) [self analyzeIafa];
    NSMutableData *data=[NSMutableData dataWithLength:sizeof(StoveReport)];
    self.stoveData=data;
    stove_analyze_async(data.mutableBytes,self.stoveRevision,^(bool ok,bool stale) {
        self.stoveBusy=NO;
        self.stoveStance.enabled=YES;
        self.pollCount=0;
        BOOL saveRequested=self.projectionPending;
        self.projectionPending=NO;
        if (data!=self.stoveData) return;
        StoveReport *report=data.mutableBytes;
        if (stale || self.stoveRevision!=stove_revision()) {
            [self clearStove];
            self.stoveNote.stringValue=@"구단 정보 변경 · 갱신 대기";
            self.pollCount=4;
            return;
        }
        if (!ok) {
            self.comparePending=NO;
            [self clearStove];
            self.stoveNote.stringValue=S(report->error);
            if (report->financeUnavailable) {
                self.stoveDetail.string=self.leagueEditor==LEAGUE_EDITOR_KBO ? @"재정 확인 전에는 재계약 추천을 중단합니다. 시즌 예측 저장은 현재 계약 선수만 반영합니다." : @"재정 확인 전에는 FA 추천을 중단합니다. 시즌 예측 저장은 현재 계약 선수만 반영합니다.";
                if (saveRequested) [self saveProjection:nil];
            }
            return;
        }
        self.marketRevision=report->market_revision;
        self.stoveBusy=YES;
        [self buildStoveReport];
        int selected[40],count=0;
        for (int i=0;i<report->nfa && i<40;i++)
            if (report->fa[i].chosen) selected[count++]=report->fa[i].id;
        if (self.leagueEditor!=LEAGUE_EDITOR_KBO) recommendations_show(RECOMMEND_FA,selected,count);
        self.stoveBusy=NO;
        if (saveRequested) [self saveProjection:nil];
        else if (self.comparePending) [self compareAdditions:nil];
    });
}
- (void)buildStoveReport {
    StoveReport *R=[self stove];
    self.stoveReady = YES;
    const StoveFinance *F = &R->fin;
    long long delta=F->resign_total+F->arb_total+F->fa_total;
    NSString *(^change)(long long)=^NSString *(long long amount) {
        if (!amount) return @"변동 없음";
        return [NSString stringWithFormat:@"%@ %@",money_m(llabs(amount)),amount<0 ? @"절감" : @"지출"];
    };
    BOOL kbo = self.leagueEditor == LEAGUE_EDITOR_KBO;
    if (kbo) self.stoveSummary = [NSString stringWithFormat:
        @"선수 예산 %@ · 페이롤 %@ · 미결 제안 반영 후 여유 %@\n"
         "%d년 계약 등 반영액 %@ · 예비비 %@ · 계획 전 잔액 %@\n"
         "재계약·연장 %@ · 외인 교체 %@%@ · 계획 잔액 %@ · 현재 추가 제안 한도 %@\n"
         "기본 예측 %.1f승 · PS 경계 %.1f승 · 1 WAR당 %@",
        money_m(F->budget),money_m(F->payroll),money_m(F->room),F->year,money_m(F->committed[0]),
        money_m(F->reserve),money_m(F->spendable),change(F->resign_total),change(F->fa_total),F->arbitration ? [NSString stringWithFormat:@" · 연봉조정 %@",change(F->arb_total)] : @"",
        money_m(F->remaining[0]),money_m(MAX(F->room,0LL)),forecast_team(F->internal[0],F->season_games),F->playoff_line,money_m((long long)F->dollars_per_war)];
    else self.stoveSummary = [NSString stringWithFormat:
        @"선수 예산 %@ · 페이롤 %@ · 미결 제안 반영 후 여유 %@\n"
         "%d년 계약 등 반영액 %@ · 예비비 %@ · 계획 전 잔액 %@\n"
         "내부 계약 %@ · 연봉조정 %@ · 외부 FA %@\n"
         "합계 %@ · 계획 잔액 %@ · 현재 추가 제안 한도 %@\n"
         "기본 예측 %.1f승 · 외부 FA 포함안 %.1f승 · PS 경계 %.1f승 · 1 WAR당 %@",
        money_m(F->budget),money_m(F->payroll),money_m(F->room),F->year,money_m(F->committed[0]),
        money_m(F->reserve),money_m(F->spendable),change(F->resign_total),change(F->arb_total),change(F->fa_total),
        change(delta),money_m(F->remaining[0]),money_m(MAX(F->room,0LL)),forecast_team(F->internal[0],F->season_games),F->projected[0],
        F->playoff_line,money_m((long long)F->dollars_per_war)];
    self.stoveNote.stringValue = [NSString stringWithFormat:@"%.1f초 · 자동 갱신 · 미결 제안 %d건\n%@", R->seconds,F->pending_count,F->roster_limit ? [NSString stringWithFormat:@"40인 여유 %d자리",F->slots_left] : @"40인 제한 없음"];
    int kept=0,signings=0;
    int swaps=0; for (int i=0;i<R->nin;i++) { kept+=R->in[i].keep; swaps+=R->in[i].swap>0; }
    for (int i=0;i<R->nfa;i++) signings+=R->fa[i].chosen;
    NSArray *cards=@[ [NSString stringWithFormat:@"%.1f승",F->projected[0]], [NSString stringWithFormat:@"지금 %.1f · PS 경계 %.1f",F->baseline[0],F->playoff_line],
                      money_m(F->remaining[0]), [NSString stringWithFormat:@"예비비 %@ 제외",money_m(F->reserve)],
                      kbo ? [NSString stringWithFormat:@"계약 %d명 · 교체 %d명",kept,swaps] : [NSString stringWithFormat:@"%d명 계약 · %d명 결별",kept,R->nin-kept], change(F->resign_total+F->arb_total+(kbo ? F->fa_total : 0)),
                      [NSString stringWithFormat:@"%d명 영입",signings], change(F->fa_total) ];
    for (NSUInteger i=0;i<self.stoveCards.count;i++) self.stoveCards[i].stringValue=cards[i];
    self.stoveCards[2].textColor=F->remaining[0]<0 ? C_BAD : C_INK;
    NSString *(^paid)(int)=^NSString *(int amount) { return amount>0 ? money_m(amount) : @"-"; };
    NSMutableArray *rows = [NSMutableArray array], *colors = [NSMutableArray array];
    for (int i = 0; i < R->nin; i++) {
        const StoveInternal *x = &R->in[i];
        [rows addObject:@[ S(x->name), S(x->pos), @(x->age).stringValue, [NSString stringWithFormat:@"%d/%d", x->ovr, x->pot],
                           x->kind == SV_ARB ? @"연봉조정" : x->kind == SV_OPT ? @"팀 옵션" : x->kind == SV_KEEP ? @"계약 만료" : x->kind == SV_PRE ? (F->arbitration ? @"조정 전 연장" : @"FA 전 연장") : @"내부 FA", S(x->verdict), paid(x->first), paid(x->most), money_m(x->salary), x->keep || x->swap ? [NSString stringWithFormat:@"%+.1f", x->dwins] : @"-" ]];
        [colors addObject:@{ @5: x->keep ? C_GOOD : x->swap ? C_ORANGE : C_BAD }];
    }
    self.stoveIn.colors = colors; self.stoveIn.rows = rows;
    static NSString *const lv[] = { @"없음", @"약간", @"보통", @"큼" };
    rows = [NSMutableArray array]; colors = [NSMutableArray array];
    for (int i = 0; i < R->nneed; i++) {
        const StoveNeed *n = &R->need[i];
        NSString *after = kbo ? [NSString stringWithFormat:@"%.0f → %.0f → %.0f → %.0f → %.0f", n->outlook[0], n->outlook[1], n->outlook[2], n->outlook[3], n->outlook[4]] : n->after[0] ? [NSString stringWithFormat:@"%@ → %.0f", S(n->after), n->mine_after]
                        : fabs(n->mine_after - n->mine) > 0.5 ? [NSString stringWithFormat:@"%.0f", n->mine_after] : @"-";
        [rows addObject:@[ S(n->slot), S(n->who), [NSString stringWithFormat:@"%.0f", n->mine], [NSString stringWithFormat:@"%.0f", n->league],
                           [NSString stringWithFormat:@"%+.0f", -n->gap], lv[n->level < 0 ? 0 : n->level > 3 ? 3 : n->level], after ]];
        [colors addObject:@{ @5: n->level >= 3 ? C_BAD : n->level == 2 ? C_ORANGE : n->level == 1 ? C_POT : C_GOOD }];
    }
    self.stoveNeed.colors = colors; self.stoveNeed.rows = rows;
    rows = [NSMutableArray array]; colors = [NSMutableArray array];
    for (int i = 0; i < R->nfa; i++) {
        const StoveFA *x = &R->fa[i];
        [rows addObject:@[ S(x->name), S(x->pos), @(x->age).stringValue, [NSString stringWithFormat:@"%d/%d", x->ovr, x->pot], S(x->slot),
                           S(x->verdict), paid(x->first), paid(x->most), paid(x->dem_aav), [NSString stringWithFormat:@"%+.1f", x->dwins] ]];
        [colors addObject:@{ @5: x->chosen ? C_GOOD : C_MUTED }];
    }
    self.stoveFA.colors = colors; self.stoveFA.rows = rows;
    [self stoveSegChanged:nil];
}
- (void)showStove:(NSInteger)row {
    if (self.showingForecast) return;
    NSInteger s = self.stoveSeg.selectedSegment;
    StoveReport *R = [self stove];
    if (s != 3 && (!R || !self.stoveReady || row < 0)) return;
    if (self.stoveBusy && self.comparingAdditions) return;
    self.comparingAdditions=self.comparePending=NO;
    self.compareGeneration++;
    if (!self.stoveBusy && [self stoveChanged]) { [self analyzeStove:nil]; return; }
    if (s == 0 && row < R->nin) {
        const StoveInternal *x = &R->in[row];
        self.stoveDetail.string = [NSString stringWithFormat:@"%@ (%@ · %d세 · 현재 %d 잠재 %d) — %@\n\n제안: %@%@",
            S(x->name), S(x->pos), x->age, x->ovr, x->pot, S(x->verdict), x->offer[0] ? S(x->offer) : S(x->contract),
            x->advice[0] ? [NSString stringWithFormat:@"\n%@", S(x->advice)] : @""];
    } else if (s == 1 && row < R->nneed) {
        const StoveNeed *n = &R->need[row];
        self.stoveDetail.string = [NSString stringWithFormat:@"%@: 내 전력 %.1f (%@) · 리그 평균 %.1f · 격차 %+.1f%@",
            S(n->slot), n->mine, S(n->who), n->league, -n->gap,
            n->after[0] ? [NSString stringWithFormat:@"\n추천 영입 후: %@ → %.1f", S(n->after), n->mine_after] : @""];
        NSMutableString *projection=[self.stoveDetail.string mutableCopy];
        [projection appendString:@"\n계약 반영 후 포지션 전력 · 현재 리그 평균 대비"];
        for (int k=0;k<5;k++) [projection appendFormat:@"\n%d년   %.1f  (%+.1f)",R->fin.year+k,n->outlook[k],n->outlook[k]-n->league];
        self.stoveDetail.string=projection;
    } else if (s == 3) {
        IafaReport *I = [self iafa]; if (!I || !self.iafaReady || row < 0 || row >= I->n) return;
        const IafaRec *x = &I->r[row];
        self.stoveDetail.string = [NSString stringWithFormat:@"%@ (%@ · %d세 · 현재 %d 잠재 %d) — %@\n요구액 %@ · 다른 팀 최고 제안 %@ · 제시할 금액 %@ · 보유 기간 가치 %@%@\n%@",
            S(x->name), S(x->pos), x->age, x->ovr, x->pot, x->chosen ? @"영입 추천" : x->offered ? @"제안 중" : @"제외", money_m(x->demand),
            x->rival ? money_m(x->rival) : @"없음", x->bid>0 ? money_m(x->bid) : @"-", x->value >= 0 ? [NSString stringWithFormat:@"%@", @(money_text(x->value, 1))] : @"-",
            x->offered ? [NSString stringWithFormat:@" · 내 제안 %@", money_m(x->my_offer)] : @"", S(x->note)];
    } else if (s == 2 && row < R->nfa) {
        const StoveFA *x = &R->fa[row];
        self.stoveDetail.string = [NSString stringWithFormat:@"%@ (%@ · %d세 · 현재 %d 잠재 %d) — %@\n\n제안: %@%@",
            S(x->name), S(x->pos), x->age, x->ovr, x->pot, S(x->verdict), x->offer[0] ? S(x->offer) : S(x->contract),
            x->advice[0] ? [NSString stringWithFormat:@"\n%@", S(x->advice)] : @""];
    }
    if (row >= 0 && ((s == 0 && row < R->nin) || (s == 2 && row < R->nfa))) {
        const StoveFinance *f = &R->fin;
        NSMutableString *detail = [self.stoveDetail.string mutableCopy];
        NSString *alternative = s == 0 ? S(R->in[row].comparison) : S(R->fa[row].comparison);
        if (alternative.length) [detail appendFormat:@"\n%@",alternative];
        int position=s==0 ? R->in[row].position : R->fa[row].position;
        for (int i=0;i<R->nneed;i++) {
            const StoveNeed *need=&R->need[i];
            if (need->position!=position) continue;
            [detail appendFormat:@"\n%@ · 추천 계약 반영 후 현재 리그 평균 대비",S(need->slot)];
            for (int k=0;k<3;k++)
                [detail appendFormat:@"  %d년 %+.1f",f->year+k,need->outlook[k]-need->league];
            break;
        }
        if (s==2 && R->fa[row].multi[0]) [detail appendFormat:@"\n계약 기간별 비교 · %@",S(R->fa[row].multi)];
        [detail appendFormat:@"\n%@\n\n통합 계획 · 예비비 %@ 차감 후 예상 잔액 (현재 예산 기준)", s == 0 ? S(R->in[row].why) : S(R->fa[row].why), money_m(f->reserve)];
        for (int k = 0; k < 5; k++) [detail appendFormat:@"\n%d년  %@", f->year + k, money_m(f->remaining[k])];
        [detail appendString:f->measured_risk ? [NSString stringWithFormat:@"\n예비비 %.1f%% · 하위 10%% 추정 손실의 %.1f%% 반영",100.0*f->reserve/f->budget,100*f->downside] : @"\n잠정 평가 · 성장 이력이 부족해 하방 손실 미반영"];
        if (s==2 || R->in[row].kind==SV_FA)
            [detail appendString:self.leagueEditor==LEAGUE_EDITOR_KBO ? @"\n상한은 이 선수를 놓쳤을 때 남는 우리 선수와 연도별 예산을 기준으로 정합니다." : @"\n경쟁 입찰액은 대체 영입에 실패할 때 최대 3년간 잃는 전력을 반영합니다. 상한은 대체 계약과 연도별 예산을 기준으로 정합니다. 우승 가능성은 진출선과 3개 시리즈를 가정한 추정치입니다."];
        if (f->pending_count) [detail appendFormat:@"\n미결 제안 %d건 · 첫 시즌 %@ 예약 · 계약할 것으로 보고 전력에 넣었어요 · %@", f->pending_count, money_m(f->pending[0]), S(f->bids)];
        if (f->roster_limit && f->slots_left < 0) [detail appendFormat:@"\n40인 명단 %d자리 부족 · 정리 전 추가 등록 불가", -f->slots_left];
        else if (f->roster_limit) [detail appendFormat:@"\n계약 반영 후 40인 예상 빈자리 %d개 · 추가 콜업·Rule 5 보호 전", f->slots_left];
        self.stoveDetail.string = detail;
    }
}

@end

@implementation Editor (StovePreview)
- (void)stovePreview {
    NSMutableData *data=[NSMutableData dataWithLength:sizeof(StoveReport)]; self.stoveData=data;
    StoveReport *r=data.mutableBytes; StoveFinance *f=&r->fin;
    f->budget=265000000; f->payroll=241000000; f->room=24000000; f->year=2028; f->reserve=12000000; f->season_games=162; f->playoff_line=88.5;
    f->roster_limit=40; f->slots_left=3; f->resign_total=21500000; f->arb_total=8200000; f->fa_total=16400000; f->dollars_per_war=8100000;
    for (int k=0;k<5;k++) { f->baseline[k]=86-k; f->internal[k]=89-k; f->projected[k]=93.4-k; f->remaining[k]=10500000+k*9000000; }
    static const char *const names[]={ "예시 선수 하나","예시 선수 둘","예시 선수 셋","예시 선수 넷" },*const verdicts[]={ "재계약","연봉조정 제시","조정 전 연장","결별" };
    static const int kinds[]={ SV_FA,SV_ARB,SV_PRE,SV_FA };
    for (int i=0;i<4;i++) {
        StoveInternal *x=&r->in[r->nin++]; StoveFA *y=&r->fa[r->nfa++];
        strlcpy(x->name,names[i],sizeof x->name); strlcpy(x->pos,i%2 ? "P" : "LF",sizeof x->pos); strlcpy(x->verdict,verdicts[i],sizeof x->verdict);
        x->age=25+2*i; x->ovr=66-9*i; x->pot=72-9*i; x->kind=kinds[i]; x->salary=4200000+i*1000000; x->keep=i<3; x->dwins=2.1-.5*i;
        if (i<3) { x->first=12400000-i*3000000; x->most=15800000-i*3000000; }
        if (i==3 && (self.leagueEditor == LEAGUE_EDITOR_KBO)) { x->swap=900; x->first=960000; x->most=1250000; x->dwins=2.4; strlcpy(x->verdict,"외인 교체",sizeof x->verdict); }
        strlcpy(y->name,names[i],sizeof y->name); strlcpy(y->pos,x->pos,sizeof y->pos); strlcpy(y->slot,i%2 ? "선발" : "좌익수",sizeof y->slot);
        strlcpy(y->verdict,i ? "제외" : "영입 추천",sizeof y->verdict);
        y->age=x->age; y->ovr=x->ovr; y->pot=x->pot; y->chosen=!i; y->dem_aav=18000000; y->dwins=1.8; if (!i) { y->first=16400000; y->most=19900000; }
    }
    [self buildStoveReport];
}
@end
