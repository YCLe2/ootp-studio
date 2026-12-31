// What became of the clubs this save (and the others beside it) has seen, kept for steer.h's model: a club's state is written down once a year, before its season; how the season ended is read from the game's own history.
#pragma once
#include "steer.h"
typedef struct { int clubs, seasons, saves; bool ready; float plain, taught, share; int asked; float weight[STEER_YEARS]; } SteerReport;   // plain, taught: the error in winning rate on clubs it had not seen; asked: the season it last weighed for my club, 0 none
bool steerlog_lacks(int league, int season);                                           // the clubs of that season are not written down yet. Main thread, as all of this
float steerlog_rate(int season, int club);                                                 // its winning rate then, 0 an even one; NAN unknown
void steerlog_add(const ClubYear *, int n);
// The weights of `season` and the four after it for a club; won, played, games as in steer_weights. A season not written down yet is answered from the one before. False: keep the present standard.
bool steerlog_weights(int league, int season, int club, int won, int played, int games, double w[STEER_YEARS]);
void steerlog_report(SteerReport *);
