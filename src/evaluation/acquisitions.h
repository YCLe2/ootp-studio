#pragma once
#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <math.h>

// Keep rank weights, comparisons and replay on the same finished sample.
static inline bool acquisition_complete(NSDictionary *entry,int year) {
    int target=[entry[@"target"] intValue],end=[entry[@"end"] intValue];
    NSNumber *war=entry[@"war"];
    return target>=1801 && target<=3000 && end>target && end<=year &&
        [war isKindOfClass:NSNumber.class] && isfinite(war.doubleValue) && fabs(war.doubleValue)<50;
}
typedef double (*ClubWAR)(const uint8_t *,int,int,int);
void acquisition_add(NSMutableDictionary *records,int id,int birth,int route,int year,int position);
bool acquisition_tick(NSMutableDictionary *records,int year,int team,ClubWAR war);
void acquisition_weights(NSDictionary *records,int year,double weights[2][2]);
NSString *acquisition_history(NSDictionary *records,int year);

typedef struct { int aligned,reversed,tied,insufficient; } RouteCheck;
RouteCheck acquisition_check(NSDictionary *records,int year);
