// Award races: points from a season, and each man's share of the chances (tests/hub-regression.c).
#pragma once
#include <stdbool.h>
typedef struct { bool pitcher; double war, ops, era, ip, pct; int hr, rbi, r, w, s, k; } AwardFact;   // pct: his club's
double award_mvp(const AwardFact *f);       // wins above replacement, the classic numbers, his club; pitchers count 0.68
double award_cy(const AwardFact *f);
double award_relief(const AwardFact *f);
void award_shares(const double *points, int n, double *share);

// The game's own vote (LEAGUE::get_award_winners): every voter ranks the men by PLAYER::get_award_performance as he sees them.
int award_place(int award, int place);       // points for a place (0 the first) on a ballot; award: the game's AW_AWARDS number
// see[v * n + i]: man i in the eyes of voter v (0 or less: not on the ballot). Points and first places expected from `ballots`
// ballots, and how often each man wins when that many voters are drawn from these.
void award_vote(int award, const double *see, int n, int voters, int ballots, double *points, double *firsts, double *chance);
