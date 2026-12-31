// Pure rules of the player profile window (src/profile.c): no game access, tested in tests/grades-regression.c.
#pragma once
#include <stdbool.h>
// A raw rating on the 20-80 scale: league average 50, one standard deviation ten points. 0: no rating or no league.
int grade_score(int raw, double mean, double sd);
// How far up the league a rating is, in percent ("top 14 %"): league sorted ascending. 0: unknown.
int grade_top(const short *league, int n, int raw);
typedef struct { int ab, h, d, t, hr, bb, hp, sf, k; } BatLine;
typedef struct { double avg, obp, slg, babip; } BatRate;     // NAN where nothing was played
typedef struct { int outs, er, h, bb, k; } PitLine;
typedef struct { double era, whip, k9, bb9; } PitRate;
BatRate bat_rate(const BatLine *b);
PitRate pit_rate(const PitLine *p);
const char *grade_word(int top);    // name of a place in the league ("top N %")
int injury_level(int prone);        // the game's own step for an injury proneness of 0-200: 1 (hardly ever hurt) to 11
int value_rank(const double *v, int n, double mine, bool high);   // place of a value in a league table, 1 = best, ties share it, 0 unknown
bool bat_qualified(int pa, int team_games);      // enough for a rate title: 3.1 plate appearances a team game
bool pit_qualified(int outs, int team_games);    // an inning a team game
bool rookie_line(int ab, int outs);              // career major-league at-bats and outs still within the rookie limits
int persona_step(int v);                         // a 0-200 personality value in fifths: 0 very low ... 4 very high
const char *persona_word(int v);
bool suits_rotation(int stamina, int as_starter, int as_reliever);   // enough stamina (decision.h), and no better out of the bullpen
