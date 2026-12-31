#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <math.h>

typedef struct { int count,positive; } Observations;
// Wilson interval for an observed proportion. No individual prediction.
typedef struct { double low,high; } RateRange;
static inline RateRange observed_range(Observations o) {
    if (o.count<=0 || o.positive<0 || o.positive>o.count) return (RateRange){0,1};
    double n=o.count,p=o.positive/n,z=1.96,den=1+z*z/n;
    double center=(p+z*z/(2*n))/den;
    double radius=z*sqrt((p*(1-p)+z*z/(4*n))/n)/den;
    return (RateRange){fmax(0,center-radius),fmin(1,center+radius)};
}
typedef struct {
    Observations age[51],all;
    int evaluated;
    double age_loss,base_loss;
} AgeProfile;
double validated_probability(const AgeProfile *,int age,int *nearby,bool *by_age);
void age_profiles(bool lab,AgeProfile profiles[26]);
double age_estimate(const AgeProfile *profile,int age,int *nearby);
void rule5_groups(Observations groups[3]);
// Apply only a bounded correction, relative to the same club's base rate.
static inline double observed_factor(Observations group,Observations all) {
    if (group.count<20 || all.count<=group.count || group.positive<0 ||
        group.positive>group.count || all.positive<group.positive || all.positive>all.count) return 1;
    Observations rest={all.count-group.count,all.positive-group.positive};
    if (rest.count<20 || rest.positive>rest.count) return 1;
    RateRange a=observed_range(group),b=observed_range(rest);
    if (a.low<=b.high && b.low<=a.high) return 1;
    double base=(double)all.positive/all.count;
    return 1+fmin(.10,fmax(-.10,(group.positive-base*group.count)/(group.count+20)));
}
void draft_observations(Observations result[6]);
void observe_draft(int id,int grade,int demand);
void observe_lab(int id,int plan,bool reached);
Observations lab_observations(int plan);
void observe_unprotected(const int *ids,int n);
Observations rule5_observations(void);
#ifdef __OBJC__
#import <Foundation/Foundation.h>
void record_access(bool (^update)(NSMutableDictionary *records));
bool outcomes_tick(NSMutableDictionary *records,NSSet *members,int y,int m,int d);
typedef struct { int count,eligible; double age_error,base_error; } CalibrationCheck;
CalibrationCheck calibration_groups(NSDictionary *,bool,long,AgeProfile *);
CalibrationCheck calibration_check(NSDictionary *records,bool lab,long through);
NSString *outcomes_history(NSDictionary *records);
#endif
