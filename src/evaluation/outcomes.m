#import "outcomes.h"
#include "../game.h"
#include "../core/calendar.h"

static long today(int *year) {
    int m,d; g_date(year,&m,&d);
    return days_from_civil(*year,m,d);
}
static NSMutableDictionary *table(NSMutableDictionary *j,NSString *key) {
    if (![j[key] isKindOfClass:NSMutableDictionary.class]) j[key]=[NSMutableDictionary dictionary];
    return j[key];
}
static NSMutableDictionary *event(int id,long day,int year) {
    uint8_t *p=g_player(id);
    if (!p || p[P_DELETED]) return nil;
    return [@{@"id":@(id),@"birth":@(rd32(p,P_BIRTH)),@"day":@(day),@"year":@(year)} mutableCopy];
}
static NSString *key(int year,int id,int group) {
    return [NSString stringWithFormat:@"%d-%d-%d",year,id,group];
}
static void add(Observations *o,bool positive) {
    o->count++; o->positive+=positive;
}
static bool completed(NSDictionary *e,long day) {
    return e[@"end"] && [e[@"end"] longValue]<=day && e[@"ok"]!=nil;
}

void observe_draft(int id,int grade,int demand) {
    if (grade<1 || grade>5) return;
    record_access(^bool(NSMutableDictionary *j) {
        int year; long day=today(&year);
        NSMutableDictionary *t=table(j,@"draftOrganization");
        NSString *k=key(year,id,0);
        NSMutableDictionary *e=event(id,day,year);
        if (!e || t[k]) return false;
        e[@"grade"]=@(grade); e[@"demand"]=@(demand); t[k]=e;
        return true;
    });
}
void draft_observations(Observations result[6]) {
    memset(result,0,6*sizeof *result);
    record_access(^bool(NSMutableDictionary *j) {
        int year; long day=today(&year);
        for (NSDictionary *e in [j[@"draftOrganization"] allValues]) {
            int grade=[e[@"grade"] intValue];
            if (!completed(e,day) || [e[@"year"] intValue]>=year || grade<1 || grade>5) continue;
            add(result,[e[@"ok"] boolValue]); add(&result[grade],[e[@"ok"] boolValue]);
        }
        return false;
    });
}
void observe_lab(int id,int plan,bool reached) {
    record_access(^bool(NSMutableDictionary *j) {
        int year; long day=today(&year);
        NSMutableDictionary *t=table(j,@"labResults");
        NSString *k=[NSString stringWithFormat:@"%ld-%d-%d",day,id,plan];
        if (t[k]) return false;
        uint8_t *p=g_player(id);
        t[k]=@{@"plan":@(plan),@"ok":@(reached),@"end":@(day),@"age":@(p ? p[P_AGE] : 0)};
        return true;
    });
}
static Observations stats(NSString *name,int plan) {
    __block Observations o={0};
    record_access(^bool(NSMutableDictionary *j) {
        int year; long day=today(&year);
        for (NSDictionary *e in [j[name] allValues])
            if (completed(e,day) && (!plan || [e[@"plan"] intValue]==plan)) add(&o,[e[@"ok"] boolValue]);
        return false;
    });
    return o;
}
Observations lab_observations(int plan) { return stats(@"labResults",plan); }
Observations rule5_observations(void) { return stats(@"rule5Watch",0); }

void observe_unprotected(const int *ids,int n) {
    if (!n) return;
    record_access(^bool(NSMutableDictionary *j) {
        int year,m,d; g_date(&year,&m,&d);
        if (m<10 || m>11) return false;
        NSMutableDictionary *t=table(j,@"rule5Watch");
        bool changed=false;
        for (int i=0;i<n;i++) {
            NSString *k=key(year,ids[i],0);
            if (t[k]) continue;
            NSMutableDictionary *e=event(ids[i],days_from_civil(year,m,d),year);
            if (!e) continue;
            uint8_t *p=g_player(ids[i]);
            if (p) e[@"age"]=@(p[P_AGE]);
            if (p && p[P_POSITION]) e[@"group"]=@(p[P_POSITION]==1 ? 1 : 2);
            t[k]=e; changed=true;
        }
        return changed;
    });
}

// Entries without an observed endpoint stay out of all denominators.
bool outcomes_tick(NSMutableDictionary *j,NSSet *members,int y,int m,int d) {
    long day=days_from_civil(y,m,d);
    bool changed=false;
    for (NSString *name in @[@"draftOrganization",@"rule5Watch"]) {
        bool rule=[name isEqual:@"rule5Watch"];
        for (NSMutableDictionary *e in [j[name] allValues]) {
            long age=day-[e[@"day"] longValue];
            if (e[@"end"] || age<0 || (!rule && age<90)) continue;
            int id=[e[@"id"] intValue];
            uint8_t *p=g_player(id);
            bool valid=p && !p[P_DELETED] && rd32(p,P_BIRTH)==[e[@"birth"] intValue];
            bool member=[members containsObject:@(id).stringValue];
            if (rule && valid) {
                uint8_t *club=g_team(g_my_team());
                if (!club) continue;
                bool protected=false;
                for (int k=0;k<200;k++) if (rd32(club,0x2dc0+4*k)==id) { protected=true; break; }
                if (!protected && !member) {
                    if (rd16(p,0x1088)==4) e[@"ok"]=@YES;
                } else if (!protected) {
                    if (y==[e[@"year"] intValue]) continue;
                    if (m==1 && y==[e[@"year"] intValue]+1) e[@"ok"]=@NO;
                }
            } else if (valid && age<=120 && !rule) {
                e[@"ok"]=@(member);
            }
            e[@"end"]=@(day); changed=true;
        }
    }
    return changed;
}

NSString *outcomes_history(NSDictionary *j) {
    int year; long day=today(&year);
    NSMutableString *s=[NSMutableString string];
    NSArray *labels=@[@"지명 90~120일 후 조직 소속 확인",@"캠프 일반 목표 점수 도달",@"미보호 관찰 중 룰5 이탈"];
    int i=0;
    for (NSString *name in @[@"draftOrganization",@"labResults",@"rule5Watch"]) {
        Observations o={0}; int pending=0,missing=0;
        for (NSDictionary *e in [j[name] allValues]) {
            if ([e[@"day"] longValue]>day) continue;
            if (!e[@"end"] || [e[@"end"] longValue]>day) { pending++; continue; }
            if (completed(e,day)) add(&o,[e[@"ok"] boolValue]);
            else missing++;
        }
        if (pending || o.count || missing) {
            [s appendFormat:@"\n%@ %d/%d · 관찰 중 %d명",labels[i],o.positive,o.count,pending];
            if (missing) [s appendFormat:@" · 확인 불가 %d명",missing];
        }
        if (i==1 && !o.count) [s appendString:@"\n캠프 일반 결과 표본 대기 · 대성공 강제 결과 제외"];
        i++;
    }
    for (int lab=0;lab<=1;lab++) {
        CalibrationCheck check=calibration_check(j,lab,day);
        if (!check.eligible) continue;
        [s appendFormat:@"\n%@ · 비교 가능 %d/%d건",lab ? @"캠프 목표 도달" : @"룰5 이탈",
            check.count,check.eligible];
        if (!check.count) {
            [s appendString:@" · 관찰 전 같은 그룹에서 나이 ±2세 결과 20건 필요"];
            continue;
        }
        double delta=check.base_error-check.age_error;
        [s appendFormat:@" · 연령별 %.4f / 그룹 전체 %.4f · 오차 %@ %.4f (브라이어 점수, 낮을수록 정확)",
            check.age_error,check.base_error,fabs(delta)<.00005 ? @"차이" : delta>0 ? @"감소" : @"증가",fabs(delta)];
    }
    return s;
}

void rule5_groups(Observations groups[3]) {
    memset(groups,0,3*sizeof *groups);
    record_access(^bool(NSMutableDictionary *j) {
        int year; long day=today(&year);
        for (NSDictionary *e in [j[@"rule5Watch"] allValues]) {
            if (!completed(e,day)) continue;
            int group=[e[@"group"] intValue];
            add(groups,[e[@"ok"] boolValue]);
            if (group==1 || group==2) add(&groups[group],[e[@"ok"] boolValue]);
        }
        return false;
    });
}

// Keep the age at observation, never the player's age at query time.
// Old records lacking age remain available for the general statistics.
void age_profiles(bool lab,AgeProfile profiles[26]) {
    memset(profiles,0,26*sizeof *profiles);
    record_access(^bool(NSMutableDictionary *j) {
        int year; long day=today(&year);
        for (NSDictionary *e in [j[lab ? @"labResults" : @"rule5Watch"] allValues]) {
            if (!completed(e,day)) continue;
            int age=[e[@"age"] intValue],group=[e[lab ? @"plan" : @"group"] intValue];
            if (age<15 || age>50 || group<1 || group>(lab ? 25 : 2)) continue;
            add(&profiles[group].age[age],[e[@"ok"] boolValue]);
            add(&profiles[group].all,[e[@"ok"] boolValue]);
        }
        calibration_groups(j,lab,day,profiles);
        return false;
    });
}

double age_estimate(const AgeProfile *p,int age,int *nearby) {
    *nearby=0;
    if (age<15 || age>50) return NAN;
    int hits=0;
    for (int i=age-2;i<=age+2 && i<=50;i++) {
        *nearby+=p->age[i].count;
        hits+=p->age[i].positive;
    }
    if (*nearby<20 || p->all.count<*nearby) return NAN;
    // Shrink toward the other ages in the same program or player type.
    int rest=p->all.count-*nearby,weight=rest<20 ? rest : 20;
    double prior=rest ? (double)(p->all.positive-hits)/rest : 0;
    return (hits+weight*prior)/(*nearby+weight);
}
