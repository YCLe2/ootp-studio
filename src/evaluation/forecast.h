#pragma once
#include <math.h>
#include <stdbool.h>

// Forecast the internal roster scenario, without assuming any outside FA
// signs. A neutral quarter-season prior gives the roster 80% weight.
// This is a fixed assumption, independent of the observed test outcomes.
static inline double forecast_team(double internal,int games) {
    if (games<=0 || !isfinite(internal) || internal<0 || internal>games) return NAN;
    return games*.5 + .8*(internal-games*.5);
}

// Aggregate only completed predictions before the target season, per save/team.
// Rate units keep shortened seasons comparable.
typedef struct { int n; double bias, absolute; } ForecastErrors;
static inline void forecast_observe(ForecastErrors *f, int year, int target,
                                    int games, int played, double expected, int actual) {
    if (year<1800 || year>=target || games<=0 || games!=played ||
        !isfinite(expected) || expected<0 || expected>games || actual<0 || actual>games) return;
    double error=(actual-expected)/games;
    f->n++; f->bias+=error; f->absolute+=fabs(error);
}
static inline double forecast_adjust(ForecastErrors f, double wins, int games) {
    if (f.n<3 || games<=0) return wins;
    // Three neutral seasons temper small samples. Limit changes to 3% of a season.
    double shift=fmax(-.03,fmin(.03,f.bias/(f.n+3)));
    return fmax(0,fmin(games,wins+games*shift));
}

#ifdef __OBJC__
#import <Foundation/Foundation.h>
NSString *forecast_summary(NSDictionary *records,int current,NSString *today);
bool forecast_update(NSMutableDictionary *entry,NSString *today,int played,int wins);
#endif
