#import "Editor.h"
#import "Packages.h"
#import "evaluation/recommendations.h"
#import "evaluation/offer_history.h"

typedef struct {
    CtlRow farm[1000];
    BuyRow market[300];
    Addition candidates[JOINT_CANDIDATES];
    ContractSet sets[CONTRACT_SETS];
    AdditionRoster roster;
    Packages packages;
    uint64_t offerRevision;
    NSInteger focus;
    CtlSummary sum;
    int nf,nm;
    BOOL inSeason;
} CompareInput;

@implementation Editor (Additions)
- (void)compareAdditions:(id)sender {
    if (self.showingForecast) [self stoveSegChanged:nil];
    self.comparingAdditions=YES;
    if (self.stoveBusy || !self.stoveReady || [self stoveChanged]) {
        self.comparePending=YES;
        if (!self.stoveBusy) [self analyzeStove:nil];
        return;
    }
    self.comparePending=NO;
    StoveReport *r=[self stove];
    NSInteger focus=self.stoveSeg.selectedSegment==1 ? self.stoveNeed.selectedIndex : -1;
    NSMutableData *data=[NSMutableData dataWithLength:sizeof(CompareInput)];
    CompareInput *input=data.mutableBytes;
    CtlRow *farm=input->farm; BuyRow *market=input->market;
    input->focus=focus;
    CtlSummary sum={0}; char why[200]={0};
    int nf=roster_control(farm,1000,&sum);
    int nm=roster_buy(market,300,why,sizeof why);
    if ([self stoveChanged]) { self.comparePending=YES; [self analyzeStove:nil]; return; }
    int league=club_league(g_my_team());
    if (!league) return;
    NSMutableString *text=[NSMutableString stringWithString:@"FA는 계획 첫해 예상 승수 변화 · 콜업과 마감 구매는 남은 시즌 추정 WAR"];
    if (nf<0 || nm<0) [text appendString:@"\n로스터 자료 일부를 조회하지 못했어요."];
    else if (!sum.days_left) [text appendString:@"\n남은 정규시즌 일정이 없어 즉시 콜업과 마감 구매 비교는 생략합니다."];
    BOOL inSeason=r->fin.year==g_league_season(league)+1;
    Addition *candidates=input->candidates;
    ContractSet *sets=input->sets;
    input->nf=nf; input->nm=nm; input->sum=sum; input->inSeason=inSeason;
    BOOL joint=nf>=0 && nm>=0 && sum.days_left && r->nsets;
    if (nf>=0 && sum.days_left) {
        for (int i=0;i<nf;i++) {
            const CtlRow *x=&farm[i];
            if (!x->evaluated || x->active || x->needs_space || !(x->callup_gain>0) ||
                !(x->fraction>0 && x->fraction<=1) || r->fin.min_salary<=0) continue;
            PlayerFacts p=player_facts(x->id);
            if (!p.known) continue;
            int pos=x->pos==1 ? (x->role==11 && p.rotation ? 11 : 12) : x->pos;
            long long due=(long long)ceil(fmax(0,r->fin.min_salary-p.salary)*x->fraction);
            input->roster.fraction=x->fraction;
            candidates[i]=(Addition){.id=x->id,.position=pos,.slot=!x->forty,.due=due,
                .value=x->callup_gain*r->fin.dollars_per_war-due};
            if (!inSeason) candidates[i].pay[0]=(int)due;
        }
    }
    if (joint) {
        for (int i=0;inSeason && i<nm;i++) {
            const BuyRow *x=&market[i];
            if (x->salary<=0 || !(x->gain>0)) continue;
            int pos=x->pos==1 ? (x->role==11 ? 11 : 12) : x->pos;
            input->roster.fraction=x->fraction;
            candidates[nf+i]=(Addition){.id=x->id,.position=pos,.slot=true,.due=x->due,
                .value=x->gain*r->fin.dollars_per_war-x->due};
            memcpy(candidates[nf+i].pay,x->pay,sizeof x->pay);
            if (x->ask!=ASK_UNKNOWN) addition_package(&candidates[nf+i],x->ask==ASK_FOUND ? x->ask_value : -1);
        }

        memcpy(sets,r->sets,r->nsets*sizeof *sets);
        for (int i=0;i<r->nsets;i++) sets[i].room.open_now=sum.forty_max-sum.forty;
        input->roster.price=r->fin.dollars_per_war;
        if (!input->roster.fraction) input->roster.fraction=1;
        input->offerRevision=trade_snapshot_prices(candidates+nf,nm,&input->packages);
        if (!stove_addition_roster(&input->roster,candidates,nf+nm) ||
            !roster_option_snapshot(&input->roster)) {
            self.stoveDetail.string=@"현재 라인업을 읽지 못했습니다. 새로고침 후 다시 시도하세요.";
            return;
        }
    }
    NSUInteger generation=++self.compareGeneration;
    if (!input->packages.count && self.compareText && [data isEqualToData:self.compareInput]) {
        self.stoveDetail.string=self.compareText;
        [self.stoveDetail scrollRangeToVisible:NSMakeRange(0,0)];
        return;
    }
    self.stoveDetail.string=@"계약별 라인업과 보강 조합을 계산하고 있습니다…";
    NSData *report=self.stoveData;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
      @autoreleasepool {
      NSMutableArray *legs=[NSMutableArray array];
      NSMutableArray<NSNumber *> *targets=[NSMutableArray array];
      if (joint) {
        AdditionPlan plan;
        if (additions_joint(sets,r->nsets,candidates,nf+nm,&input->roster,&plan)) {
            const ContractSet *set=&sets[plan.contract];
            [text appendString:@"\n\nFA·콜업·단독 구매안 · 포지션별 최대 1명"];
            [text appendString:plan.contract ? S(set->changes) : @"\n기본 FA 계약안 유지"];
            if (!plan.count) [text appendString:@" · 추가 보강 보류"];
            for (int j=0;j<plan.count;j++) {
                int i=plan.picks[j];
                const Addition *x=&candidates[i];
                const char *label="기타";
                for (int k=0;k<r->nneed;k++) if (r->need[k].position==x->position) label=r->need[k].slot;
                [text appendFormat:@"\n%@ · %@ %@ · %+.2f WAR · 올해 추가 급여 %@",
                    S(label),i<nf ? @"콜업" : @"마감 구매",S(i<nf ? farm[i].name : market[i-nf].name),
                    i<nf ? farm[i].callup_gain : market[i-nf].gain,money_m(x->due-(x->ask>0 ? x->ask : 0))];
                if (i>=nf) {
                    [targets addObject:@(x->id)];
                    if (x->ask>0) [text appendFormat:@" · 실제 현금 요구액 %@",money_m(x->ask)];
                    else if (x->priced) [text appendFormat:@" · 대가 %@ (우리 가치 %@)",S(market[i-nf].ask_names),money_m((long long)x->give)];
                    else [text appendString:@" · 대가 미확인"];
                    double ceiling=additions_ceiling(sets,r->nsets,candidates,nf+nm,&input->roster,&plan,j);
                    if (isfinite(ceiling)) [text appendFormat:@" · 차선안 대비 교환 가치 한도 %@",money_m((long long)(ceiling+x->give)+x->ask)];
                }
            }
            [text appendFormat:@"\n액티브 빈자리 %d개 가정 · 명단 이동은 수동",input->roster.vacancies];
            for (int i=0;i<plan.drops;i++)
                [text appendFormat:@"\n마이너 이동 후보 · %@",S(input->roster.names[plan.down[i]])];
            if (plan.drops) [text appendFormat:@"\n명단 정리 영향 %+.2f WAR (팀 변화에 포함)",-plan.lost_war];
            [text appendFormat:@"\n현재 제안 잔액 %@ · %d년 계획 잔액 %@ · 40인 여유 현재 %d / 계획 %d",
                money_m(plan.room.cash),r->fin.year,money_m(plan.room.remaining[0]),
                plan.room.open_now,plan.room.open_plan];
            [text appendFormat:@"\n라인업 재배치 후 잔여 시즌 팀 변화 %+.2f WAR",plan.team_war];
            [text appendString:@"\n콜업은 최저 연봉과 현재 급여 차액 기준 · 교환 한도와 대가는 선수별 단독 비교이며 합산 불가 · 대가 미확인 선수는 급여만 반영 · 선수별 WAR는 단독 영입 기준"];
        }
        if (!append_packages(text,&input->packages,sets,r->signings,r->nsets,candidates,nf,&input->roster,farm,targets,legs,^BOOL{
            if (generation!=self.compareGeneration || report!=self.stoveData) return NO;
            if (![self stoveChanged]) return YES;
            self.comparePending=YES;
            [self analyzeStove:nil];
            return NO;
        })) return;
        [text appendString:@"\n\n아래는 기본 FA 계획 기준의 개별 비교"];
    }
    AdditionRoom room={.cash=r->fin.offer_room_left,
        .open_now=sum.forty_max-sum.forty, .open_plan=r->fin.slots_left};
    memcpy(room.remaining,r->fin.remaining,sizeof room.remaining);
    double solo[JOINT_CANDIDATES]={0};
    if (joint) {
        const AdditionRoster *roster=&input->roster;
        double costs[JOINT_ACTIVE];
        active_costs(roster,costs);
        double base=active_after(roster,&(AdditionPlan){0});
        for (int i=0;i<nf+nm;i++) {
            const Addition *x=&candidates[i];
            if (!x->id || x->ask<0 || !addition_fits(&room,x->due,x->pay,x->slot)) continue;
            AdditionPlan one={.count=1,.picks={i}};
            if (!active_make_room(roster,costs,&one)) continue;
            solo[i]=(active_after(roster,&one)-base)*roster->fraction;
        }
    }
    for (int k=0;k<r->nneed;k++) {
        if (focus>=0 && k!=focus) continue;
        const StoveNeed *n=&r->need[k];
        [text appendFormat:@"\n\n%@ · 내부 결정 후 %.1f → 영입 후 %.1f (리그 %.1f)",S(n->slot),n->mine,n->mine_after,n->league];
        for (int i=0;i<r->nin;i++) {
            const StoveInternal *x=&r->in[i];
            if (x->position==n->position) [text appendFormat:@"\n내부  %@ · %@",S(x->name),S(x->verdict)];
        }
        for (int i=0;i<r->nfa;i++) {
            const StoveFA *x=&r->fa[i];
            if (x->position==n->position) [text appendFormat:@"\n외부  %@ · %@ · %+.2f승",S(x->name),S(x->verdict),x->dwins];
        }
        if (!joint) continue;
        int call=-1,buy=-1;
        double callNet=0,buyNet=0;
        for (int i=0;i<nf+nm;i++) {
            const Addition *x=&candidates[i];
            if (x->position!=n->position || !(solo[i]>0)) continue;
            double net=solo[i]*input->roster.price-x->due-x->give;
            if (i<nf && net>callNet) { call=i; callNet=net; }
            if (i>=nf && net>buyNet) { buy=i; buyNet=net; }
        }
        if (call>=0) [text appendFormat:@"\n콜업  %@ · 정리 후 %+.2f WAR",S(farm[call].name),solo[call]];
        if (buy>=0) {
            const BuyRow *x=&market[buy-nf];
            [text appendFormat:@"\n마감 구매  %@ · 정리 후 %+.2f WAR · 순가치 %@ · 내년 이후 표기 연봉 합계 %@",
                S(x->name),solo[buy],money_m((long long)buyNet),money_m(x->future_salary)];
            if (candidates[buy].ask>0) [text appendFormat:@" · 현금 요구액 %@ 차감",money_m(candidates[buy].ask)];
            else if (candidates[buy].priced) [text appendFormat:@" · 대가 %@ (우리 가치 %@ 차감)",S(x->ask_names),money_m((long long)candidates[buy].give)];
            else [text appendString:@" · 거래 대가 미확인"];
        }
    }
      dispatch_async(dispatch_get_main_queue(), ^{
          if (generation!=self.compareGeneration || report!=self.stoveData) return;
          if ([self stoveChanged]) {
              self.comparePending=YES;
              [self analyzeStove:nil];
              return;
          }
          if (joint && nm>0 && (!input->offerRevision ||
              input->offerRevision!=trade_snapshot_prices(candidates+nf,nm,NULL))) {
              self.compareInput=nil; self.compareText=nil;
              self.stoveDetail.string=@"검토 중 거래 조건이나 기한이 바뀌었습니다. 보강 대안 비교를 다시 눌러 주세요.";
              return;
          }
          offer_watch(legs);
          self.compareInput=data;
          self.compareText=text;
          self.stoveDetail.string=text;
          int ids[ADD_POSITIONS+TA_MAXP],count=0;
          for (NSNumber *target in targets)
              if (count<ADD_POSITIONS+TA_MAXP) ids[count++]=target.intValue;
          recommendations_show(RECOMMEND_TRADE,ids,count);
          [self.stoveDetail scrollRangeToVisible:NSMakeRange(0,0)];
      });
      }
    });
}
@end
