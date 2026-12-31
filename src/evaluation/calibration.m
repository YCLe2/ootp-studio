#import "outcomes.h"
#include <stdlib.h>

// One query at observation time and one update on completion. Process
// queries first on ties, so same-day results cannot predict one another.
typedef struct { long day; int group,age; bool outcome,update; } Event;
static int chronological(const void *a,const void *b) {
    const Event *x=a,*y=b;
    if (x->day!=y->day) return x->day<y->day ? -1 : 1;
    return x->update-y->update;
}
CalibrationCheck calibration_groups(NSDictionary *records,bool lab,long through,AgeProfile *validation) {
    CalibrationCheck check={0};
    NSDictionary *items=records[lab ? @"labResults" : @"rule5Watch"];
    if (![items isKindOfClass:NSDictionary.class] || !items.count) return check;
    Event *events=calloc(items.count,2*sizeof *events);
    if (!events) return check;
    size_t n=0;
    for (NSDictionary *row in items.allValues) {
        if (![row isKindOfClass:NSDictionary.class] || !row[@"ok"] || !row[@"end"] ||
            (!lab && !row[@"day"])) continue;
        int group=[row[lab ? @"plan" : @"group"] intValue],age=[row[@"age"] intValue];
        long end=[row[@"end"] longValue],start=lab ? end : [row[@"day"] longValue];
        if (end>through || start>end || group<1 || group>(lab ? 25 : 2) || age<15 || age>50) continue;
        check.eligible++;
        bool hit=[row[@"ok"] boolValue];
        events[n++]=(Event){start,group,age,hit,false};
        events[n++]=(Event){end,group,age,hit,true};
    }
    qsort(events,n,sizeof *events,chronological);
    AgeProfile profiles[26]={0};
    for (size_t i=0;i<n;i++) {
        Event e=events[i];
        AgeProfile *p=&profiles[e.group];
        if (e.update) {
            p->all.count++; p->all.positive+=e.outcome;
            p->age[e.age].count++; p->age[e.age].positive+=e.outcome;
            continue;
        }
        int nearby=0;
        double estimate=age_estimate(p,e.age,&nearby);
        if (!isfinite(estimate)) continue;
        double baseline=(double)p->all.positive/p->all.count;
        if (validation) {
            AgeProfile *group=&validation[e.group];
            group->evaluated++;
            group->age_loss+=(estimate-e.outcome)*(estimate-e.outcome);
            group->base_loss+=(baseline-e.outcome)*(baseline-e.outcome);
        }
        check.count++;
        check.age_error+=(estimate-e.outcome)*(estimate-e.outcome);
        check.base_error+=(baseline-e.outcome)*(baseline-e.outcome);
    }
    free(events);
    if (check.count) { check.age_error/=check.count; check.base_error/=check.count; }
    return check;
}

CalibrationCheck calibration_check(NSDictionary *records,bool lab,long through) {
    return calibration_groups(records,lab,through,NULL);
}

// Use a local adjustment only when earlier out-of-time comparisons for
// this program or position group support it. Ties retain the group rate.
double validated_probability(const AgeProfile *p,int age,int *nearby,bool *by_age) {
    double local=age_estimate(p,age,nearby);
    *by_age=isfinite(local) && p->evaluated>=20 && p->age_loss+1e-9<p->base_loss;
    if (*by_age) return local;
    return p->all.count>=20 ? (double)p->all.positive/p->all.count : NAN;
}
