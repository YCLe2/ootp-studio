// One button plays my club's seasons, a day at a time, winters and all, until it is stopped (planning/season.h has the rules).
#pragma once
#include <stdbool.h>
enum { RUN_IDLE, RUN_PLAYING, RUN_STOPPED, RUN_DONE };
enum { SEASON_EVENTS = 800, SEASON_YEARS = 40 };   // the latest of each are kept
typedef struct { int year, w, l, place; bool champion; } SeasonYear;   // a season played to its end
typedef struct {
    int state, phase, from[3], day[3], days, handed;       // from, day: year, month, day; handed: days the game's staff settled what stood in the way
    int w, l, games, place, lineups, moves, declined;      // games: of a regular season; place: in the division when it ended; lineups: times set; moves: men moved on the farm; declined: offers turned down
    int nevents, hurt, back, called, trades;               // of my club: onto the injured list, back from it, called up, trades made
    int offered, kept, joined, lost; long long spent;      // contracts: offers made, my own men re-signed, free agents signed, gone elsewhere; spent: what the signed ones pay in all
    SeasonYear years[SEASON_YEARS]; int nyears;            // oldest first
    bool champion; double seconds; char why[600], club[96];
} SeasonRun;
typedef enum { EV_HURT, EV_FARM, EV_TRADE, EV_DRAFT, EV_FOCUS, EV_HANDED, EV_MOVED, EV_NOTE, EV_DEAL } SeasonEventKind;
typedef struct { int year, month, day, kind; char text[300]; } SeasonEvent;
bool season_install(void);
bool season_start(char *why, int cap);    // false: why not
void season_stop(void);                   // after the day being played
void season_status(SeasonRun *out);
int season_events(SeasonEvent *out, int cap);   // oldest first
