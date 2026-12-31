// My organization's daily arrival/departure record, and the homegrown list built on it.
#ifndef OOTP_RECORD_H
#define OOTP_RECORD_H
#include <stdbool.h>

// Once a game day (any call on the same date does nothing): note newcomers' routes and departures.
void record_tick(void);
typedef struct { double of[2][2]; } RouteWeights;   // [hitter, pitcher][route]
RouteWeights record_route_weights(void);
bool record_init(void);                 // resolve the game functions; false: the feature is off
const char *record_self_test(void);     // preflight
// Homegrown major leaguers: players on my major-league club whom my organization drafted (or signed as
// international amateurs / found through its scouts) and who never played for another club - every
// stat line of theirs is with my club or its affiliates, and none left in my record. Main thread.
typedef struct { int id, pos, age, ovr, route, draft_year, first_year, seasons; double war; bool estimated, returned; char name[96]; } HomeRec;
int record_homegrown(HomeRec *out, int cap);
const char *record_route_kr(int route);
double record_war(const void *player, int year, int level, int team);   // the game's WAR, batting + pitching; NAN unknown
#ifdef __OBJC__
#import <Foundation/Foundation.h>
bool record_roster_forecast(int year,int games,double roster);
bool record_forecast(int year, int games, double internal, double plan, long long remaining);
NSString *record_forecast_history(void);
#endif
#endif
