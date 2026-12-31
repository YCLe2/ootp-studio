// Ranking free agents for my club, and the places a league leaves for foreigners (tests/fa-regression.c).
#ifndef OOTP_FA_SUMS_H
#define OOTP_FA_SUMS_H
#include <stdbool.h>
// What a free agent brings: wins a season he is worth, wins a season he adds to my club, and what his wins are worth past what he asks ($ a season).
// margin: his rating past a free replacement's at his spot, below 0 for most of a thin market. shut: he will not sign, so he is not ranked.
typedef struct { double war, gain, surplus, margin; bool shut; } FaMerit;
enum { FA_WAR, FA_GAIN, FA_SURPLUS, FA_PARTS };
typedef struct { int rank, score, part[FA_PARTS]; } FaPlace;   // score 0: no better than a free replacement; part: his percentile among those who are
// Score: the mean of the three percentiles, best first; equal scores go to the better player. The rest follow without a score, nearest to a replacement first; rank 0: shut.
void fa_rank(const FaMerit *m, int n, FaPlace *out);
// How many more foreigners of a kind (pitchers or hitters) fit, as TEAM::matches_foreigner counts; -1 no limit.
// all, limit: every foreigner on the club and the league's most (0 no limit, below 0 none allowed); same, same_limit: those of his kind (0 no limit).
int foreign_room(int all, int limit, int same, int same_limit);
// The foreigners a KBO club is advised to keep: FOREIGN_PITCHERS and FOREIGN_HITTERS, or fewer where the league's own most (all, pitchers, hitters) is lower.
enum { FOREIGN_PITCHERS = 2, FOREIGN_HITTERS = 1 };
void foreign_mix(int most[3]);
// A foreigner of mine on the injured list for LONG_INJURY days in all, and not back yet, asks for a stand-in.
enum { LONG_INJURY = 6 * 7 };
bool needs_stand_in(int length, int left);
bool stands_in(int hurt, int spot);                       // by spot (2-10 hitters, 11 starter, 12 reliever): a man of the second fills in for one of the first
typedef struct { int before, left, whole; } SeasonSpan;   // days until the season opens (0 under way), days of it still to play, days in all
double stand_in_share(int out, SeasonSpan s);             // of a season's days, those that a man out for so many days misses
// A club with its places full takes a foreigner only for one it has. in[i]: wins he adds once my i-th foreigner is gone, was[i]: wins that one adds back.
// The place where the change brings most (*at, -1 none), and what it brings; below 0 when my worst foreigner is still better.
double foreign_swap(const double *in, const double *was, int n, int *at);
#endif
