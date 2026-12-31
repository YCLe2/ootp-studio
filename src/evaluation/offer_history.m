#import "offer_history.h"
#import "outcomes.h"
#import "../core/calendar.h"
#import "../game.h"

// Snapshot the exact displayed order only after the UI revision check.
// Never infer an opponent's rejection from an offer disappearing.
void offer_watch(NSArray<NSDictionary *> *legs) {
    if (!legs.count || legs.count>2) return;
    NSMutableArray *snapshot=[NSMutableArray array];
    for (NSDictionary *leg in legs) {
        NSMutableDictionary *entry=[leg mutableCopy];
        for (NSString *side in @[@"in",@"out"]) {
            NSMutableArray *players=[NSMutableArray array];
            for (NSNumber *idNumber in leg[side]) {
                uint8_t *p=g_player(idNumber.intValue);
                if (!p || p[P_DELETED] || !rd32(p,P_BIRTH)) return;
                [players addObject:@[idNumber,@(rd32(p,P_BIRTH))]];
            }
            entry[side]=players;
        }
        [snapshot addObject:entry];
    }
    int y,m,d; g_date(&y,&m,&d);
    long day=days_from_civil(y,m,d);
    record_access(^bool(NSMutableDictionary *records) {
        NSMutableArray *plans=records[@"offerPlans"];
        if (!plans) plans=records[@"offerPlans"]=[NSMutableArray array];
        for (NSDictionary *plan in plans) {
            long age=day-[plan[@"day"] longValue];
            if (age>=0 && age<=90 && [plan[@"legs"] isEqual:snapshot]) return false;
        }
        [plans addObject:[@{@"day":@(day),@"legs":[snapshot copy],@"events":[NSMutableDictionary dictionary]} mutableCopy]];
        return true;
    });
}

bool offer_update(NSMutableDictionary *records,long today,OfferLookup lookup) {
    if (!lookup) return false;
    bool changed=false;
    for (NSDictionary *plan in records[@"offerPlans"]) {
        long start=[plan[@"day"] longValue];
        if (today<start) continue;
        NSMutableDictionary *events=plan[@"events"];
        for (NSDictionary *leg in plan[@"legs"]) {
            NSString *key=[leg[@"id"] stringValue];
            if (!key || (events[key] && [events[key][@"day"] longValue]<=today)) continue;
            OfferState state=today-start>90 ? OFFER_UNKNOWN :
                lookup([leg[@"id"] intValue],[leg[@"partner"] intValue],
                    [leg[@"terms"] unsignedLongLongValue],leg[@"in"],leg[@"out"]);
            if (state==OFFER_OPEN || (state==OFFER_UNKNOWN && today-start<=90)) continue;
            events[key]=@{@"day":@(today),@"state":@(state)};
            changed=true;
        }
    }
    return changed;
}

NSString *offer_history(NSDictionary *records,long today) {
    NSMutableString *text=[NSMutableString string];
    NSArray *labels=@[@"확인 불가",@"응답 대기",@"조건 변경",@"선수 이동 확인",@"종료 · 사유 미확인"];
    int displayed=0;
    for (NSDictionary *plan in [records[@"offerPlans"] reverseObjectEnumerator]) {
        long start=[plan[@"day"] longValue];
        if (start>today) continue;
        if (!displayed) [text appendString:@"\n\n최근 복합 거래안 · 추천 순서와 실제 선수 이동"];
        if (++displayed>5) break;
        [text appendString:@"\n"];
        int i=0;
        long first=-1;
        for (NSDictionary *leg in plan[@"legs"]) {
            NSDictionary *event=plan[@"events"][[leg[@"id"] stringValue]];
            long day=[event[@"day"] longValue];
            int state=event && day<=today ? [event[@"state"] intValue] : OFFER_OPEN;
            if ((unsigned)state>=labels.count) state=OFFER_UNKNOWN;
            if (i++) [text appendString:@" → "];
            [text appendFormat:@"#%@ %@",leg[@"id"],labels[state]];
            if (state!=OFFER_OPEN && state!=OFFER_UNKNOWN) [text appendFormat:@" (%ld일 후)",day-start];
            if (state==OFFER_MOVED) {
                if (i==1) first=day;
                else if (first<0 || day<first) [text appendString:@" · 선행 거래 확인 필요"];
                else if (day==first) [text appendString:@" · 당일 순서 미확인"];
            }
        }
    }
    return text;
}
