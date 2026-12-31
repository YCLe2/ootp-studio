#import "Packages.h"

static NSString *terms(const Package *p,bool incoming) {
    const TradeAssets *a=&p->assets;
    NSMutableArray *parts=[NSMutableArray array];
    int n=incoming ? a->nin : a->nout;
    for (int i=0;i<n;i++) {
        NSString *name=S(incoming ? p->incoming[i] : p->outgoing[i]);
        int keep=incoming ? a->in_keep[i] : a->out_keep[i];
        if (keep) name=[name stringByAppendingFormat:@" (%@ 부담 %d%%)",incoming ? @"상대" : @"우리",keep];
        [parts addObject:name];
    }
    for (int i=0;i<(incoming ? a->npin : a->npout);i++) {
        TradePick pick=incoming ? a->pin[i] : a->pout[i];
        [parts addObject:[NSString stringWithFormat:@"%d라운드 지명권 (구단 #%d)",pick.round,pick.team]];
    }
    long long cash=incoming ? a->cash_in : a->cash_out;
    if (cash) [parts addObject:[@"현금 " stringByAppendingString:money_m(cash)]];
    return parts.count ? [parts componentsJoinedByString:@", "] : @"없음";
}

// Called from the comparison worker. Only the game-backed valuation and
// revision checks run on the main queue, one proposal per dispatch.
BOOL append_packages(NSMutableString *text,const Packages *packages,
                     const ContractSet *sets,const Signings *signings,int ns,const Addition *rows,int nf,
                     const AdditionRoster *roster,const CtlRow *farm,NSMutableArray<NSNumber *> *targets,NSMutableArray *legs,BOOL (^current)(void)) {
    if (!packages->count) return YES;
    __attribute__((objc_precise_lifetime)) NSMutableData *storage=[NSMutableData dataWithLength:sizeof(TradeProjection)+ns*sizeof(ContractSet)];
    TradeProjection *projection=storage.mutableBytes;
    ContractSet *adjusted=(ContractSet *)(projection+1);
    AdditionRoster *base=malloc(sizeof *base);
    AdditionPlan without={0};
    BOOL comparable=NO;
    if (base) {
        *base=*roster;
        base->count=nf;
        comparable=additions_joint(sets,ns,rows,nf,base,&without);
        free(base);
    }
    PackagePlan best={0};
    int chosen=-1,second=-1,compared=0;
    unsigned feasible[PACKAGE_LIMIT]={0};
    double scores[PACKAGE_LIMIT];
    for (int i=0;i<PACKAGE_LIMIT;i++) scores[i]=-INFINITY;
    [text appendString:@"\n\n복합 제안별 5시즌 평가 · FA·콜업과 거래 최대 두 건 비교"];
    for (int i=0;i<packages->count;i++) {
        const Package *p=&packages->items[i];
        [text appendFormat:@"\n\n%@ #%d\n받음  %@\n보냄  %@",S(p->team),p->id,terms(p,true),terms(p,false)];
        if (p->international) {
            [text appendString:@"\n국제 계약금 한도 거래 포함 · 평가 보류"];
            continue;
        }
        __block TradeEval e={0};
        __block BOOL valid=NO,ok=NO;
        dispatch_sync(dispatch_get_main_queue(),^{
            valid=current();
            if (valid) ok=stove_trade_projection(&p->assets,&e,projection);
        });
        if (!valid) return NO;
        PackageStatus status=package_status(p,ok ? &e : NULL);
        if (status==PACKAGE_UNKNOWN) {
            [text appendString:@"\n선수 또는 지명권 가치 확인 불가 · 평가 보류"];
            continue;
        }
        [text appendFormat:@"\n받는 가치 %@ · 내주는 가치 %@ · 순가치 %@ · 올해 %+.2f승",
            money_m(llround(e.value_in)),money_m(llround(e.value_out)),money_m(llround(e.gain)),
            e.wins_now[1]-e.wins_now[0]];
        if (e.over_budget) [text appendString:@" · 예산 초과"];
        if (e.r40[2]>0 && e.r40[1]>e.r40[2]) [text appendString:@" · 40인 정리 필요"];
        if (e.ntc_out) [text appendString:@" · 트레이드 거부권 확인"];
        if (ok) for (int k=0;k<ns;k++) {
            adjusted[k]=sets[k];
            adjusted[k].delta+=lineup_overlap(projection,&signings[k]);
        }
        PackagePlan joint;
        if (!comparable || !package_plan(p,&e,adjusted,ns,rows,nf,roster,&joint)) {
            [text appendString:@"\n조합 제외 · 계약 충돌, 예산, 등록 여유 또는 영입 후보 자료 확인 필요"];
            continue;
        }
        feasible[i]=joint.feasible;
        compared++;
        scores[i]=joint.plan.value-without.value;
        [text appendFormat:@"\nFA·콜업 재계산 후 거래 없는 최선안 대비 %@",
            @(money_move((joint.plan.value-without.value), 2))];
        if (joint.plan.value>without.value && (chosen<0 || joint.plan.value>best.plan.value)) {
            best=joint; chosen=i;
        }
    }
    int pairs=0,eligible=0;
    PackagePair shortlist[PAIR_LIMIT];
    int count=package_shortlist(packages,scores,shortlist,&eligible);
    for (int index=0;index<count;index++) {
        int left=shortlist[index].left,right=shortlist[index].right;
        Package combined;
        if (!package_pair(&packages->items[left],&packages->items[right],&combined)) continue;
        __block TradeEval e={0};
        __block BOOL valid=NO,ok=NO;
        dispatch_sync(dispatch_get_main_queue(),^{
            valid=current();
            if (valid) ok=stove_trade_projection(&combined.assets,&e,projection);
        });
        if (!valid) return NO;
        if (ok) for (int k=0;k<ns;k++) {
            adjusted[k]=sets[k];
            adjusted[k].delta+=lineup_overlap(projection,&signings[k]);
        }
        PackagePlan joint;
        if (!ok || !package_order(adjusted,ns,feasible[left],feasible[right]) ||
            !package_plan(&combined,&e,adjusted,ns,rows,nf,roster,&joint)) continue;
        pairs++;
        if (joint.plan.value>without.value && (chosen<0 || joint.plan.value>best.plan.value)) {
            BOOL leftFirst=(feasible[left]&(1u<<joint.plan.contract))!=0;
            best=joint; chosen=leftFirst ? left : right; second=leftFirst ? right : left;
            best.package_id=packages->items[chosen].id;
        }
    }
    if (compared>=2) [text appendFormat:@"\n\n자산 중복 없는 조합 %d개 · 정밀 검토 %d개 · 예산·명단 충족 %d개",eligible,count,pairs];
    if (chosen>=0) {
        for (int k=0;k<2;k++) {
            int index=k ? second : chosen;
            if (index<0) continue;
            const TradeAssets *a=&packages->items[index].assets;
            NSMutableArray *incoming=[NSMutableArray array],*outgoing=[NSMutableArray array];
            for (int j=0;j<a->nin;j++) [incoming addObject:@(a->in_ids[j])];
            for (int j=0;j<a->nout;j++) [outgoing addObject:@(a->out_ids[j])];
            [targets addObjectsFromArray:incoming];
            [legs addObject:@{@"id":@(packages->items[index].id),@"partner":@(a->partner),
                @"terms":@(packages->items[index].terms),@"in":incoming,@"out":outgoing}];
        }
        const AdditionPlan *plan=&best.plan;
        const ContractSet *set=&sets[plan->contract];
        [text appendFormat:@"\n\n복합 거래 추천 · %@ #%d · 거래 없는 안 대비 %@",
            S(packages->items[chosen].team),best.package_id,@(money_move((plan->value-without.value), 2))];
        if (second>=0) [text appendFormat:@"\n이후 검토 · %@ #%d (첫 거래 체결 후 예산·명단·상대 응답 재확인)",
            S(packages->items[second].team),packages->items[second].id];
        [text appendString:plan->contract ? S(set->changes) : @"\n기본 FA 계약안 유지"];
        for (int j=0;j<plan->count;j++)
            [text appendFormat:@"\n콜업 · %@",S(farm[plan->picks[j]].name)];
        for (int j=0;j<best.ndrops;j++)
            [text appendFormat:@"\n마이너 이동 후보 · %@",S(roster->names[best.original[j]])];
        [text appendFormat:@"\n현재 잔액 %@ · 계획 첫해 잔액 %@ · 40인 여유 현재 %d / 계획 %d",
            money_m(plan->room.cash),money_m(plan->room.remaining[0]),plan->room.open_now,plan->room.open_plan];
    } else if (compared) {
        [text appendString:@"\n\n비교 가능한 복합 거래보다 FA·콜업만 진행하는 편이 유리하거나 동등합니다."];
    }
    if (compared) [text appendString:@"\n단독 구매안과 별도 비교 · 거래 후 콜업 효과 재산정 · 향후 4시즌 계약별 라인업 재계산 · 자동 실행 없음"];
    if (packages->skipped) [text appendFormat:@"\n표시 한도 초과 %d건",packages->skipped];
    return YES;
}
