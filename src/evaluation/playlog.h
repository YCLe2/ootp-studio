// The seasons this save has played, kept for play.h's network: gathered from the game once a season is over, learned beside the game, asked for every player.
#pragma once
#include "gloves.h"
#include "learn.h"
#include "play.h"
#include "steerlog.h"
#include <stdint.h>
typedef struct {
    int own, other, saves, seasons; float share, plain, taught;   // play.h's network; saves: other saves listened to
    int uses; float well_share, well_plain, well_taught;          // the groups it looks at (PLAY_USES_...); its forecast of time lost to injuries
    PlayYear years[PLAY_YEARS]; int nyears;                       // each season foretold from the ones before it, oldest first
    LearnNote growth; bool grown, busy;                           // learn.h's network (how ratings change), once it has learned; busy: learning now
    SteerReport steer;                                            // steerlog.h's: how a club leans between now and later
} PlayReport;
void playlog_setup(int league, int month, int day, int days, const Gloves *);   // the season's first day and its length.                                 // main thread, before players are judged: gathers, takes over what was learned, starts learning when there is more
const Gloves *playlog_gloves(void);                               // what fielding adds to an overall, as the network now in use was taught (today's until there is one): his rating and its word go together
double playlog_edge(const uint8_t *player, int pos, int age, int ovr, int pot);   // rating points for the season to come; 0: nothing to say of him. pos as in PlayLine
double playlog_health(const uint8_t *player, int pos, int age, int ovr, int pot, int ahead);   // how much of a season he is there for, `ahead` seasons after the coming one; 1: as an average man
void playlog_growth(const LearnNote *);                           // what the other network says of itself
bool play_report(PlayReport *out);                                // false: nothing gathered yet
