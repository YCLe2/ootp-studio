#import "recommendations.h"
#import "outcomes.h"
#import "acquisitions.h"
#include "../game.h"
#include "../core/calendar.h"

static long current_day(void) {
    int y,m,d;
    g_date(&y,&m,&d);
    return days_from_civil(y,m,d);
}
static NSString *identity(int id,int birth,int route) {
    return [NSString stringWithFormat:@"%d/%d/%d",route,id,birth];
}

// One observation window per player and route. Reopening a report does
// not extend the deadline. Never write a recommendation from a worker.
void recommendations_show(int route,const int *ids,int count) {
    if ((unsigned)route>1 || !ids || count<=0) return;
    long day=current_day();
    record_access(^bool(NSMutableDictionary *records) {
        NSMutableDictionary *items=records[@"recommended"];
        if (!items) items=[NSMutableDictionary dictionary];
        bool changed=false;
        for (int i=0;i<count;i++) {
            uint8_t *p=ids[i]>0 ? g_player(ids[i]) : NULL;
            if (!p || p[P_DELETED] || !rd32(p,P_BIRTH)) continue;
            int birth=rd32(p,P_BIRTH);
            NSString *key=identity(ids[i],birth,route);
            NSMutableArray *windows=items[key];
            if (!windows) windows=items[key]=[NSMutableArray array];
            BOOL active=NO;
            for (NSDictionary *w in windows) {
                long start=[w[@"day"] longValue];
                if (start<=day && day-start<=RECOMMEND_DAYS) { active=YES; break; }
            }
            if (active) continue;
            [windows addObject:[@{@"day":@(day),@"route":@(route)} mutableCopy]];
            changed=true;
        }
        if (changed) records[@"recommended"]=items;
        return changed;
    });
}

bool recommendations_match(NSMutableDictionary *records,int id,int birth,int route,long day) {
    NSMutableDictionary *latest=nil;
    for (NSMutableDictionary *w in records[@"recommended"][identity(id,birth,route)]) {
        long start=[w[@"day"] longValue];
        if (start>day || day-start>RECOMMEND_DAYS) continue;
        if (!latest || start>[latest[@"day"] longValue]) latest=w;
    }
    if (latest && (!latest[@"joined"] || [latest[@"joined"] longValue]>day))
        latest[@"joined"]=@(day);
    return latest && [latest[@"joined"] longValue]==day;
}

NSString *recommendations_history(NSDictionary *records,int year) {
    long day=current_day();
    int joined[2]={0},pending[2]={0},expired[2]={0},completed[2]={0};
    double war[2]={0};
    int evaluating[2]={0},missing[2]={0},positive[2]={0};
    long delay[2]={0};
    for (NSArray *windows in [records[@"recommended"] allValues]) for (NSDictionary *w in windows) {
        int r=[w[@"route"] intValue];
        long start=[w[@"day"] longValue];
        if ((unsigned)r>1 || start>day) continue;
        if (w[@"joined"] && [w[@"joined"] longValue]>=start && [w[@"joined"] longValue]<=day) {
            joined[r]++;
            delay[r]+=[w[@"joined"] longValue]-start;
        }
        else if (day-start<=RECOMMEND_DAYS) pending[r]++;
        else expired[r]++;
    }
    // Match by target season, route and pitching role. Weight differences
    // by recommended arrivals so large comparison groups do not dominate.
    typedef struct { int n[2]; double sum[2]; } Cohort;
    NSMutableDictionary<NSNumber *,NSMutableData *> *groups=[NSMutableDictionary dictionary];
    for (NSDictionary *e in [records[@"arrivals"] allValues]) {
        int r=[e[@"route"] intValue],target=[e[@"target"] intValue];
        if (!e[@"route"] || (unsigned)r>1 || !e[@"recommended"] ||
            target<1801 || target>year+1 || (e[@"joinedDay"] && [e[@"joinedDay"] longValue]>day)) continue;
        int picked=[e[@"recommended"] boolValue] ? 1 : 0;
        if (!acquisition_complete(e,year)) {
            if (picked) {
                if (target>=year || !e[@"end"] || [e[@"end"] intValue]>year) evaluating[r]++;
                else missing[r]++;
            }
            continue;
        }
        double value=[e[@"war"] doubleValue];
        if (picked) { war[r]+=value; completed[r]++; positive[r]+=value>0; }
        if (!e[@"pitcher"]) continue;
        NSNumber *key=@((long)target*4+2*[e[@"pitcher"] boolValue]+r);
        if (!groups[key]) groups[key]=[NSMutableData dataWithLength:sizeof(Cohort)];
        Cohort *c=groups[key].mutableBytes;
        c->n[picked]++; c->sum[picked]+=value;
    }
    double delta[2]={0};
    int matched[2]={0},others[2]={0};
    for (NSNumber *key in groups) {
        const Cohort *c=groups[key].bytes;
        if (!c->n[0] || !c->n[1]) continue;
        int r=key.intValue&1;
        matched[r]+=c->n[1]; others[r]+=c->n[0];
        delta[r]+=c->sum[1]-c->sum[0]*c->n[1]/c->n[0];
    }
    NSMutableString *s=[NSMutableString string];
    for (int r=0;r<2;r++) if (joined[r]+pending[r]+expired[r]) {
        [s appendFormat:@"\n%@ 추천 후 90일 내 같은 경로 합류 %d · 기간 종료 미확인 %d · 대기 %d",
            r ? @"트레이드" : @"FA",joined[r],expired[r],pending[r]];
        if (completed[r]) [s appendFormat:@" · 다음 해 평균 %+.2f WAR (%d건)",war[r]/completed[r],completed[r]];
        if (joined[r]) [s appendFormat:@"\n합류까지 %.1f일 · WAR 양수 %d/%d · 평가 대기 %d · 확인 불가 %d",
            (double)delay[r]/joined[r],positive[r],completed[r],evaluating[r],missing[r]];
        if (matched[r]) [s appendFormat:@"\n같은 시즌·역할의 다른 영입 대비 %+.2f WAR (추천 %d명 · 비교 %d명)",
            delta[r]/matched[r],matched[r],others[r]];
        else if (completed[r]) [s appendString:@" · 같은 경로·시즌·역할 비교 표본 대기"];
    }
    if (s.length) [s appendString:@"\n선수 합류 기준으로 집계하며 계약 조건과 거래 패키지 일치는 확인하지 않습니다."];
    return s;
}
