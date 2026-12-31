#import "acquisitions.h"
#import "recommendations.h"
#include "../core/calendar.h"
#include "../game.h"
#include "outcomes.h"

// Compare the calendar year after arrival to avoid mixing partial seasons
// at the deadline with a full year. One club/player/cohort observation.
void acquisition_add(NSMutableDictionary *records,int id,int birth,int route,int year,int position) {
    if ((route!=0 && route!=1) || year<1800 || year>=3000 || id<=0 || !birth || position<=0) return;
    if (![records[@"arrivals"] isKindOfClass:NSMutableDictionary.class])
        records[@"arrivals"]=[NSMutableDictionary dictionary];
    NSString *key=[NSString stringWithFormat:@"%d-%d-%d",year,id,birth];
    NSMutableDictionary *items=records[@"arrivals"];
    int y,m,d; g_date(&y,&m,&d);
    long today=days_from_civil(y,m,d);
    NSDictionary *existing=items[key];
    if (existing && (!existing[@"joinedDay"] || [existing[@"joinedDay"] longValue]<=today)) return;
    bool match=recommendations_match(records,id,birth,route,days_from_civil(y,m,d));
    items[key]=[@{@"joinedDay":@(today),@"recommended":@(match),@"id":@(id),@"birth":@(birth),@"route":@(route),
        @"target":@(year+1),@"pitcher":@(position==1)} mutableCopy];
}

bool acquisition_tick(NSMutableDictionary *records,int year,int team,ClubWAR war) {
    if (!war || team<=0 || year<1800 || year>3000) return false;
    bool changed=false;
    for (NSMutableDictionary *e in [records[@"arrivals"] allValues]) {
        int target=[e[@"target"] intValue];
        if (target<1801 || target>=year || (e[@"end"] && [e[@"end"] intValue]<=year)) continue;
        [e removeObjectForKey:@"war"];
        uint8_t *p=g_player([e[@"id"] intValue]);
        if (p && !p[P_DELETED] && rd32(p,P_BIRTH)==[e[@"birth"] intValue]) {
            double value=war(p,target,1,team);
            if (isfinite(value) && fabs(value)<50) e[@"war"]=@(value);
        }
        e[@"end"]=@(year);
        changed=true;
    }
    return changed;
}

typedef struct {
    Observations sample[2][2],total[2];
    double sum[2][2];
    int pending,missing;
} History;
static History collect(NSDictionary *records,int year) {
    Observations sample[2][2]={0}, total[2]={0};
    double sum[2][2]={0};
    int pending=0,missing=0;
    for (NSDictionary *e in [records[@"arrivals"] allValues]) {
        int route=[e[@"route"] intValue],pit=[e[@"pitcher"] boolValue];
        int target=[e[@"target"] intValue];
        if (!e[@"route"] || (unsigned)route>1 || target<1801 || target>year+1) continue;
        if (target>=year || !e[@"end"] || [e[@"end"] intValue]>year) { pending++; continue; }
        if (!acquisition_complete(e,year)) { missing++; continue; }
        double value=[e[@"war"] doubleValue];
        sample[pit][route].count++; total[pit].count++;
        sample[pit][route].positive+=value>0; total[pit].positive+=value>0;
        sum[pit][route]+=value;
    }
    History h={.pending=pending,.missing=missing};
    memcpy(h.sample,sample,sizeof sample); memcpy(h.total,total,sizeof total);
    memcpy(h.sum,sum,sizeof sum);
    return h;
}

void acquisition_weights(NSDictionary *records,int year,double weights[2][2]) {
    History h=collect(records,year);
    for (int pit=0;pit<2;pit++) for (int route=0;route<2;route++)
        weights[pit][route]=observed_factor(h.sample[pit][route],h.total[pit]);
}
NSString *acquisition_history(NSDictionary *records,int year) {
    History h=collect(records,year);
    NSMutableString *s=[NSMutableString stringWithFormat:@"\n\n실제 합류 다음 해 우리 팀 MLB WAR · 대기 %d · 확인 불가 %d",h.pending,h.missing];
    for (int pit=0;pit<2;pit++) for (int route=0;route<2;route++) {
        Observations o=h.sample[pit][route];
        if (!o.count) continue;
        double factor=observed_factor(o,h.total[pit]);
        [s appendFormat:@"\n%@ %@ · 평균 %+.2f WAR · 양수 %d/%d",
            route ? @"트레이드" : @"FA",pit ? @"투수" : @"야수",h.sum[pit][route]/o.count,o.positive,o.count];
        if (factor!=1) [s appendFormat:@" · 후보 순위 보정 %+.1f%%",100*(factor-1)];
    }
    [s appendString:@"\n이탈·미출전 포함 · 후보 선별·정렬에만 반영"];
    [s appendString:recommendations_history(records,year)];
    RouteCheck check=acquisition_check(records,year);
    if (!(check.aligned || check.reversed || check.tied || check.insufficient)) {
        [s appendString:@"\n영입 성과 비교에 필요한 완료 기록이 없습니다."];
        return s;
    }
    [s appendFormat:@"\n합류 당시 순위 보정 방향과 다음 해 양수 WAR 비율 비교 (연도·투타별)\n일치 %d · 반대 %d · 동률 %d · 비교 불가 %d",
        check.aligned,check.reversed,check.tied,check.insufficient];
    [s appendString:@"\n실제 합류한 선수만 집계해 추천 실행 효과는 판단할 수 없습니다."];
    return s;
}
