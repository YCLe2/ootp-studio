// What a winter plan deals with in each league (tests/winter-regression.c).
#ifndef OOTP_WINTER_H
#define OOTP_WINTER_H
#include <stdbool.h>
// outside: free agents of other clubs are part of the plan (the KBO has pages of its own for them); offers: qualifying offers; super2: arbitration a year early;
// arbitration: the league hears salary cases before free agency; early: the fewest seasons before free agency at which an extension is worth weighing
// ladder: a deal's length follows how good he is (below); a schedule of uneven salaries is not proposed
typedef struct { bool outside, offers, super2, arbitration, ladder; int early; } WinterRules;
WinterRules winter_rules(bool kbo, int arbitration_years, int free_agent_years);
// Who gets more than a year at a time, as this league does it: of its players before free agency, the share signed for several years (many),
// the length usual among those, the share signed for longer than that (lengthy) and the longest deal there is.
typedef struct { double many, lengthy; int usual, longest; } DealLadder;
DealLadder deal_ladder(const int years[16]);         // years[y]: players signed for y seasons
int deal_length(const int years[16], double above);  // the same from the contracts on the books, a deal of y years being there y times as long as one of a single year: how long the man who stands there signs for
int deal_most(DealLadder l, double above);           // the longest deal for a player with this share of his kind above him; 1: a year at a time
// Runs into wins. The Pythagorean exponent that best fits the clubs' records (least squares on the winning percentages, weighted by games) and the runs a club scores in a game;
// false when there are too few clubs or the runs scored and allowed are not the same runs.
typedef struct { double won, lost, scored, allowed; } ClubRuns;
bool runs_fit(const ClubRuns *club, int n, double *x, double *r);
// The exponent to use: a fit swings by .13 from one season to the next by chance alone, so it is met by what the runs scored in a game say, which counts as one more season.
double run_exponent(double fit, double r, double played, double season);   // played: games per club behind the fit
// What is noted of a season's runs, one line of the save's env file: season, exponent, runs per game, the games they rest on, games per club, runs per earned run (0: not known yet).
// Lines without that last number come from versions that guessed the runs: their exponent is replaced by the usual one.
typedef struct { int season; double x, r, games, gp, rer; } EnvRec;
bool env_line(const char *line, EnvRec *out);
#endif
