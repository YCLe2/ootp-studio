// The sums behind the front-office pages (tests/office-regression.c): luxury tax, results against ratings, percentiles, a series between two clubs.
#ifndef OOTP_OFFICE_SUMS_H
#define OOTP_OFFICE_SUMS_H
#include <stdbool.h>
#include "grades.h"
// Luxury tax as TEAM::set_tax_sharing works it out: the line is a share of what the league's average club spends on players and staff, and
// the tax a share of everything past it.
double luxury_line(double average_players, double average_staff, int cap_percent);
double luxury_tax(double spent, double line, int rate_percent);   // 0 under the line
// The usual linear weights, for a season line and for the game's expected one alike.
double woba_of(double pa, double free_bases, double singles, double doubles, double triples, double homers);
double woba_line(const BatLine *b, int pa);                         // NAN without a plate appearance
// How far a result is from what was expected, in spreads of pure chance over that much playing time: above 0 he did better. 0: nothing to judge.
double luck_bat(const BatLine *b, int pa, double expected);         // expected: wOBA
double luck_pit(const PitLine *p, double fip);                       // earned runs against those his FIP stands for
// Share (1-99) of the sorted values below v, ties counted half; more: larger is better.
int percentile_of(const double *sorted, int n, double v, bool more);
// A club against another from runs scored and allowed: win share of one game, then of a series the first to `need` wins.
double club_strength(double runs, double allowed, int games);       // win share against an average club; NAN before its first game
double match_game(double mine, double theirs);
double match_series(double game, int need);
#endif
