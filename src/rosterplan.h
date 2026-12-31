// Roster decisions for my club, free of the game: control years, Rule 5 protection and call-up
// timing. roster.c feeds them from the save and applies the result.
#pragma once
#include <stdbool.h>

// Control: seasons until arbitration and free agency. arb_at / fa_at: the league's service years for
// each (0 = none); super2: the game's Super Two answer for a player one year short of arbitration.
// to_arb 0 = eligible now, -1 = no arbitration ahead (none in the league, or past it); to_fa 0 = free
// agent eligible, -1 = no free agency in the league.
typedef struct { int to_arb, to_fa; } Control;
Control control_years(int svc_years, int arb_at, int fa_at, bool super2);

// Rule 5: candidates (unprotected eligible prospects) and the 40-man players that could make room, each
// with a value. The open spots go to the best candidates; then a candidate worth more than the weakest
// droppable player takes his place. Returns the number protected; drops gets the ids that make room.
typedef struct { int id; double value; } Valued;
int rule5_protect(const Valued *cand, int nc, const Valued *weak, int nw, int open,
                  int *protect, int *drops, int *ndrops);

// Call-up timing: a season credits a full service year at per_year days. With days_left days of the
// season to go (today included) and have days already this season, does a call-up today give the full
// year, and how many days must pass before it no longer does (0 = it already does not).
int service_days_remainder(int total, int per_year);
// Number of eligible call-up days starting on the first remaining service day.
int callup_wait(int days_left, int service_remainder, int earned_this_season, int per_year);

// What a call-up today does to his control against one `wait` days later, when he no longer earns a service year in `season`
// (reaches: today he still would). The years are the seasons after which he is first eligible; 0: already, or never in this league.
// gain: what he adds in a full season up here; wait_cost: what waiting loses. hold: the season won at the end, discounted, is worth more.
typedef struct { bool matters, hold; int wait, arb_now, arb_later, fa_now, fa_later; } CallupTiming;
CallupTiming callup_timing(int season, int svc_years, int arb_at, int fa_at, bool reaches, int wait, double gain, double wait_cost);

// A prospect: still developing (younger than his own developing age) and expected to peak (the save's
// growth curve run to that age) at least at the league's average regular for his role.
bool is_prospect(double peak, int age, int dev_age, double regular);
// A player worth planning for: at least the league's replacement level now, or a prospect.
bool cand_worth(int ovr, double peak, int age, int dev_age, double repl, double regular);

// Where the league is in its year, from its phase (0 new season, 1 spring, 2 regular season, 3 playoffs,
// 4 after the playoffs) and season number: planning before a season (pre: the league has rolled over, so
// contracts already sit in the planned season's slot), the season planned, and the last completed season.
typedef struct { bool pre; int plan, last_done; } SeasonPlan;
SeasonPlan season_plan(int phase, int season);

// Qualifying-offer compensation for losing a player, as a draft position in rounds (1.5 = after the first
// round). comp 2: the old system (a first-round pick); 3: the 2017 CBA - after the fourth round for a
// club that paid the luxury tax, after the first for a contract of $50M or more, else after round B.
double qo_comp_round(int comp, double total, bool tax_payer);

// An arbitration hearing as LEAGUE::rule_arbitration_offers rules it: with the game's figure `fair` (the arbitration
// screen's), the player's ask and his season performance, the club wins when ask / fair - 3 * perf / 100 is at least 1
// and its excess over 1 is at least 1.1 - offer / fair. The club's best: the lowest offer that still wins, no lower
// than `least` (the screen's floor: the league minimum and 80% of this year's pay). Returns what he gets paid, and
// whether the club's offer wins (false: he gets his ask).
// My draft pick, looking one pick ahead: the man whose value now plus the best of those still there at my next pick is
// largest. rank: his place among the men still on the board in the game's own mock draft (DRAFT::run_mock_draft), -1 not
// in it; he is still there when at least `gap` of them go first (gap: other clubs' picks before my next one, < 0 none).
int draft_pick_now(const double *value, const int *rank, int n, int gap);
long long arb_hearing(long long ask, long long fair, double perf, long long least, bool switched, bool *club_wins);

const char *rosterplan_self_test(void);   // preflight
