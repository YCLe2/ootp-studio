#pragma once
#include <stdbool.h>
// What events are worth in the league being played, worked out from how often each happens there: a Markov chain over the 24
// base-out states gives runs by hitter and by batting order, and chances of winning by inning and score.
enum { EV_OUT, EV_WALK, EV_1B, EV_2B, EV_3B, EV_HR, EV_N };
typedef struct {
    double rate[EV_N];               // share of plate appearances ending so (sums to 1)
    double weight[EV_N];             // wOBA weight of each (an out: 0)
    double woba, scale, runs_pa;     // the league's wOBA, wOBA points to a run, runs a plate appearance
    double pa_game, runs_game;       // a club's plate appearances and runs a game
    double advance;                  // how readily runners take the extra base: set so the chain scores the league's runs
    double glove[11];                // by position: runs a full season ten points of fielding (field_tools) are worth
    double counted[11], usual[11];   // by position: points of the game's overall there that a point of fielding already makes; the usual fielder's points
    double bat_point;                // runs a plate appearance a point of the batting overall is worth
    bool measured;                   // false: no season to measure yet, the usual major-league rates
} LeagueRuns;
// weight, scale: the game's own if known (NULL, 0: from the chain). runs_game 0: not known.
LeagueRuns league_runs_of(const double rate[EV_N], double pa_game, double runs_game, const double *weight, double scale);
const LeagueRuns *league_runs(void);           // the league now in use
void league_runs_use(const LeagueRuns *);
double woba_runs(double woba);                 // runs a plate appearance above the league's average hitter
double spot_pa(int spot);                      // plate appearances a game of batting spot 0-8: the last hitter of a game is equally often each of the nine

double field_tools(int pos, const int tool[10]);   // the fielding tools a position uses, each by the runs it saves there: infield range, error, arm, double play; outfield range, error, arm; catcher arm, blocking, framing. 0: no such position

typedef struct { double rate[EV_N]; } Hitter;
Hitter hitter_of(double obp, double slg);      // the mix of hits that gives his on-base and slugging in the shape of this league
double lineup_runs(const Hitter h[9]);         // runs a nine-inning game in this order, inning by inning
// Chances of winning of the club at bat. inning 0 the first; lead: its runs less the other's before this half; state: outs * 8 + bases (1 first, 2 second, 4 third).
typedef struct { double half[25], win[2][12][41], from[24][25]; } WinModel;   // runs in a half-inning; win[1 home bats]; runs to come from each state
void win_model(WinModel *);
double win_at(const WinModel *, bool home, int inning, int lead, int state);
double win_then(const WinModel *, bool home, int inning, int lead, int outs, int bases, int runs);   // with this many runs just in and the half going on from there (outs 3: over)
double win_event(const WinModel *, bool home, int inning, int lead, int state, int event);           // after a plate appearance ending so
double win_swing(const WinModel *, bool home, int inning, int lead);                                 // how far one plate appearance moves the chances, on average
