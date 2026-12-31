// Career milestones: which round number a man reaches next, and about when (tests/hub-regression.c). Steps and "close" are those of
// the game's own list (LEAGUE_HISTORY_PAGE::write_milestone_row) with the marks in the league's settings; the game only tells
// a man's second step on, here the first counts too.
#ifndef OOTP_MILESTONES_H
#define OOTP_MILESTONES_H
#include <stdbool.h>
typedef enum { MS_HITS, MS_HOMERS, MS_RUNS, MS_RBI, MS_STEALS, MS_WALKS, MS_WINS, MS_SAVES, MS_STRIKEOUTS, MS_KINDS } MilestoneKind;
typedef struct { int step, next, left; bool near, big; } Milestone;   // near: as close as the game wants before it lists him; big: at or past the league's own mark
bool milestone_next(MilestoneKind kind, int mark, int career, Milestone *out);   // mark: the league's setting for it; false: still short of the first one worth telling
// When at this pace (per game of his club): on 0 this season, 1 the next one, ...; game: in this many games, or the game of that season. False: no pace.
bool milestone_when(int left, double per_game, int games_left, int season_games, int *on, int *game);
#endif
