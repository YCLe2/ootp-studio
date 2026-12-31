// What the editor's lists and league pages show, read from the running game: clubs and their season, the
// schedule, and player lists (roster, farm, league, free agents, trade block, waivers, injuries). Main thread.
#ifndef OOTP_CLUB_H
#define OOTP_CLUB_H
#include <stdbool.h>
#include "profile.h"

void club_init(void);      // resolve game functions (before the symbol table is released)
void club_view(int season); // season the lists show from now on; 0: the current one
int club_viewed(void);
int club_season(void);     // the season whose games my league played last (the coming one before its first game)

// One club of my league. Rates are NAN before its first game.
typedef struct {
    int id, sub, div, g, w, l, pos, streak, r, ra, hr, sb;     // pos: place in the division; ra: runs allowed
    double pct, gb, avg, obp, slg, ops, era, whip;
    bool mine; char abbr[16], name[96], group[64];             // group: division name
} ClubLine;
enum { CLUB_MAX = 64 };
int club_lines(ClubLine *out, int cap);                        // by division, then place
bool club_park(char *name, int cap, int *seats);               // my ballpark; seats 0: unknown
void club_abbr(int team, char *out, int cap);

typedef struct { int id, home, away, year, month, day, time, hr, ar, hh, ah, innings, win, lose, save, sp_home, sp_away; bool played; } ClubGame;
int club_games(ClubGame *out, int cap, bool mine);             // my league's games in date order; mine: only my club's

typedef enum { LIST_ACTIVE, LIST_FARM, LIST_LEAGUE, LIST_PROSPECTS, LIST_FREE, LIST_MOVES, LIST_BLOCK, LIST_INJURED, LIST_ORG, LIST_KINDS } ListKind;   // LIST_ORG: my club and its farm
enum { PR_ACTIVE = 1, PR_FORTY = 2, PR_IL = 4, PR_IL60 = 8, PR_DFA = 16, PR_WAIVER = 32, PR_BLOCK = 64, PR_FREE = 128, PR_MINE = 256, PR_EXPIRES = 512, PR_ROTATION = 1024 };
typedef struct {
    int id, pos, role, team, org, age, service, bats, throws_, ovr, pot, flags;
    ProfileBars bars; ProfileSeason now; double war, war3;
    double raa, raa3[3], wrc, erap; int level, rung, traits, low; bool rotation; char lvl[12];   // raa: runs saved in the field that season and the last three, newest first (NAN none); wrc: wRC+, erap: ERA+; rung, lvl: g_league_rung; traits, low: bits of profile_persona that are high or low
    // now: this season in my league's level; war3: the last three seasons together
    int rank;                                                  // his number on the game's prospect page for my league, 0 not on it or another list
    int salary, years_left, days;                              // days: injury, waivers or DFA days left
    char name[96], abbr[16], note[96];                         // note: injury
} ListRow;
// Rows best overall rating first (prospects: the game's ranking first). *total: how many fit before the cap.
int club_list(ListKind kind, ListRow *out, int cap, int *total);
int club_org(int team, ListRow *out, int cap, int *total);   // any club of my league with its farm, as LIST_ORG
void club_sample(ListRow *rows, int n, ClubLine *clubs, int nclubs);   // made-up rows for the preflight snapshot
#endif
