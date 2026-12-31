#pragma once
#include "../evaluation/lineup.h"
#include "club_policy.h"

enum { IT_RESIGN, IT_TENDER, IT_EXTEND, IT_SIGN, IT_QO, IT_OPTION, MAXI = 384 + 70 * HY, BEAM = 16, MAXU = LINEUP_MEN, FA_SEARCH = 20, FA_TOP = 8 };
typedef struct {
    int u, group, type, years, aav, stay;
    long long cost[HY]; double beyond_value, beyond_cost;   // seasons after the plan's five, discounted $
    int qo;        // IT_QO: 1 he takes the one-year offer, 2 he turns it down (I get a pick)
    int later;     // IT_RESIGN: after this deal he is signed again each season at his projected ask ($ a year at k=1)
    int topt;      // the last year is a team option (exercised in the plan; beyond_value holds what declining saves)
    long long buy; // its buyout (IT_OPTION: the buyout of the option I decide on now)
    int from;      // first planned season this item puts him on the roster (a pre-arbitration extension: after the years he is mine anyway)
    int ctl;       // extensions: seasons of team control the deal replaces
    int share, vkind, vreq;   // ST_TOPT: the buyout, % of the option year; ST_VEST: what he has to play and how much
    double tail, tail_at;     // what the option year is worth to me (ST_TOPT) or costs me (ST_POPT) at this salary, as counted in beyond_value; the season it is, from now
    int st;        // its structure (ST_*): the flat deal or one of the spec 06 variants
    float vp;      // ST_VEST: the chance the option vests (the game's own expectation)
    int einc;      // ST_INC: incentives the game expects him to earn a season
    double ntc;    // ST_NTC: what the clause takes from me (salary I could have moved in his bad seasons)
    int ask, fair, won;   // IT_TENDER: his ask, the game's figure, and whether my lowest winning offer (aav) beats his ask at the hearing
    double held;   // part of beyond_value that only says he is kept whatever else is planned (the same on each of his deals); not shown as his value
    int least;     // the lowest a year I may offer for it (0: the league minimum)
    int resign;    // IT_OPTION: declined, then signed again at his free-agent ask (league share staying: resign_q)
} Item;
typedef struct {
    int step;                    // salaries move by this much (0: $50,000)
    double dpw, G, lgwar, line, wk[HY];
    int slots;
    long long reserve;
    long long budget, spend0, room0, committed[HY];   // room0: what the game lets me offer now (TEAM::get_current_available_money_players)
    long long tax_line; double tax_rate;   // luxury tax: payroll line in season 0 and the rate above it (0 = none)
    double downside, baseline, risk_sd[MAXU][HY];
    bool measured,shortlist,need[SL_N];
    double market_weight[2];
    int foreigners[3];           // the league's places for foreigners: in all, pitchers, hitters (0 no limit, below 0 none)
    ClubField field;             // how the league's clubs stand; rich 0: not read
} Ctx;
typedef struct {
    const Cand *players; int count;
    const Item *items; int options;
    const Ctx *funds;
    const LineupModel *model;
    LineupMemo *cache;   // the lineups met so far in this analysis; none: each is worked out anew
} PlanView;

double plan_title_chance(const Ctx *,double wins);
long long plan_offers(const PlanView *,const uint8_t *);
bool plan_seats(const PlanView *,const uint8_t *);   // the foreigners it adds have places
double plan_evaluate(const PlanView *,const uint8_t *,double *,long long *);
bool plan_optimize(const PlanView *,uint8_t *,double *,int);

typedef struct { double score, wins[HY]; long long cost[HY]; } PlanResult;

// A worker owns one complete search, including alternatives and its WAR cache.
// Native player addresses are discarded when the job is created.
typedef struct {
    Cand players[MAXU];
    Item items[MAXI];
    Ctx funds;
    LineupModel model;
    PlanView view;
    uint8_t selected[MAXI], without[MAXI][MAXI];
    int ceiling[MAXI];
    Lineup future[HY], own, replacement[MAXI];
    PlanResult terms[MAXI];
    PlanResult best, alternative[MAXI], internal, baseline;
    uint8_t no_fa[MAXI];
    LineupMemo cache;
} PlanJob;
PlanJob *plan_copy(const PlanView *source);
int plan_competing_bid(const PlanJob *,int index,double marginal,int ceiling);
bool plan_solve(PlanJob *job);
void plan_lineups(PlanJob *job);
bool plan_shortlist(PlanJob *job);
