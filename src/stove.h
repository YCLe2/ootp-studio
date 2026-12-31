// Off-season planning for my team ("스토브리그" tab): finances, my own free agents and
// arbitration cases, positions to strengthen, and the best set of outside free agents.
#ifndef OOTP_STOVE_H
#define OOTP_STOVE_H
#include "evaluation/lab.h"
#include "finance/terms.h"
#include <stdbool.h>
#include "planning/additions.h"
#include "planning/overlap.h"
#include <stdint.h>
bool stove_additions(const int *ids, int n, const int *targets, int count, double *gain, double *price);
uint64_t stove_revision(void);
#include <stddef.h>

enum { SV_FA, SV_ARB, SV_OPT, SV_PRE, SV_KEEP };   // internal case kinds: free agent, arbitration, a team option to decide, a pre-arbitration extension, a man held by the reserve clause

typedef struct {
    long long budget, payroll, room, native_reserved;        // this season: player budget, payroll, budget room
    long long remaining[5], offer_room_left;
    double baseline[5], internal[5], projected[5];
    int slots_left, year, pending_count, roster_limit;
    bool measured_risk;
    double downside;
    char bids[1600];
    long long pending[5];
    long long committed[5];                 // next seasons: salaries already owed (incl. renewals)
    long long arb_total, resign_total, fa_total, reserve, spendable;  // next season
    double dollars_per_war; int min_salary, season_games, kind;       // kind: TP_* (trade.h)
    double wins_before, wins_after, wins_league, playoff_line;
    bool arbitration;                       // the league hears salary cases
    char stance[200];
} StoveFinance;

typedef struct {
    int id; char name[96], pos[8];
    int age, ovr, pot, kind, service, salary, position;
    int dem_years, dem_aav;                 // the game's ask (0 = unknown)
    int first, most;                        // yearly salary to open with, and the most worth paying (0: no offer to make)
    int swap;                               // a foreigner whose place goes to this free agent instead (0: no); first, most and offer are his
    bool keep;                              // re-sign / tender / extend
    double dwins;                           // wins next season he adds to the plan
    char verdict[40], contract[520], why[1600], terms[1400];   // terms: the contract to offer, clause by clause
    char comparison[480];
    char offer[400], advice[240];           // the offer alone ("5년 연 $8.90M · 5년차 팀 옵션 ..."), what to do with it
} StoveInternal;

typedef struct {
    char slot[24], who[96], after[96];
    double mine, league, gap, mine_after, outlook[5];
    int position, level;                    // 0 none, 1 slight, 2 moderate, 3 big
} StoveNeed;

typedef struct {
    int id; char name[96], pos[8], slot[24];
    int age, ovr, pot, dem_years, dem_aav, position, first, most;   // first, most: as in StoveInternal
    char multi[420];
    bool chosen; double dwins;
    char verdict[40], contract[520], why[1600], terms[1400];
    char comparison[480];
    char offer[400], advice[240];
} StoveFA;

typedef struct {
    StoveFinance fin;
    Signings signings[CONTRACT_SETS];
    ContractSet sets[CONTRACT_SETS]; int nsets;
    StoveInternal in[48]; int nin;
    StoveNeed need[11]; int nneed;
    StoveFA fa[40]; int nfa;
    uint64_t market_revision;
    int watched[256], nwatch;
    bool financeUnavailable;
    char summary[1700], error[200];
    double seconds;
} StoveReport;
uint64_t stove_market_revision(const StoveReport *report);

// The same plan as things to do, for the season that plays itself (signings.h). Main thread; -1: no plan, error says why.
typedef enum { DEAL_SIGN, DEAL_QO, DEAL_TENDER, DEAL_CUT, DEAL_OPTION, DEAL_VOID, DEAL_PASS } DealAct;   // PASS: a free agent it looked at and would not sign; CUT: let an arbitration case go; OPTION, VOID: a team option picked up or bought out
enum { PLAN_YEARS = 5 };
typedef struct { double gain; float wins[PLAN_YEARS], war[PLAN_YEARS]; long long room, left[PLAN_YEARS]; int instead; char note[80]; } DealWhy;   // gain: what the plan loses without him, in money (PASS: what it would gain with him, below 0 as a rule); wins: the club's, season by season; war: his own; room: what may be offered today; left: of each season's budget once the plan is carried out; instead: the free agent it would sign in his place, 0 none
typedef struct { int act, id, years, first, most, least, swap, contend; bool ext; Shape shape; DealWhy why; } StoveDeal;   // first, most: a year, bonus included; least: no year under it; ext: he is mine; TENDER: first is the figure that wins the hearing, 0 leaves the game's own; swap: whose place he takes; contend: how far it is worth going against another club, 0 unknown
int stove_deals(StoveDeal *out, int cap, char *error, int size);

// Draft picks each way: round and the club the pick belongs to (valued from the league's drafts).
typedef struct { int round, team; } TradePick;
// One trade, or several made together (trade automation spec 02/11): players each way with the share
// of salary the sending club keeps paying (TRADE +0x60, the game's PLAYER_CONTRACT::reduce_by_retained),
// picks and cash.
enum { TA_MAXP = 30, TA_MAXK = 15, TA_SC = 512, TA_HY = 5 };
typedef struct {
    int in_ids[TA_MAXP], nin, out_ids[TA_MAXP], nout;
    unsigned char in_keep[TA_MAXP], out_keep[TA_MAXP];   // % of his salary his old club keeps paying
    TradePick pin[TA_MAXK], pout[TA_MAXK]; int npin, npout;
    long long cash_in, cash_out;
    int stance;          // -1: the club's own call; else TP_CONTEND / TP_BALANCED / TP_REBUILD
    unsigned seed;       // scenario seed: the same offer draws the same scenarios
    int partner;         // the other club (0: none / several): rival effect on the playoff race
    float reopt_s;       // time for scenarios with both rosters re-optimised (0: the default, < 0: none)
} TradeAssets;
// Trade types (spec 10), bit flags in TradeEval.ttype
enum { TT_RENTAL = 1, TT_PROSPECTS = 2, TT_DUMP = 4, TT_OPTION = 8, TT_DEPTH = 16, TT_N = 5 };
extern const char *const tt_kr[TT_N];

// A trade as a front office weighs it (spec 05-08): my organisation's best use of its players for the
// rest of this season and the next four with and without the trade (each roster re-optimised), the
// stance's season weights, money each season (contracts, retained salary, arbitration, luxury tax),
// players past the horizon, picks and cash, all in dollars; gain_war = gain / $ per WAR.
// Scenarios draw each moved player's rating path and lost seasons once and score both worlds with the
// same draws: sc[] holds Δ in wins per scenario.
typedef struct {
    double gain, gain_war, dpw;
    double reserve_rate, downside, title[2], title_value, flexibility, strength, contention;
    double wins_now[2], wins_next[2];   // [before, after]: this season (incl. games played), next season
    double surplus_in, surplus_out;     // players' own contract surplus over control years
    double value_in, value_out;         // what each side is worth to my team (in $)
    double gain_sd, p_gain;             // spread of the gain (1 sd, $) and the chance it is positive
    bool over_budget;                   // a later season's payroll ends up past the club's budget
    int nsc; float sc[TA_SC];           // Δ per scenario, wins
    double inj_mean;                    // expected effect of lost seasons (in the scenarios, not in gain), wins
    double gap_bad, gap_good;           // re-optimised rosters minus the per-player model at the stress paths, wins
    double yearly[TA_HY];               // Δ by season (weighted wins value), wins
    double pay[2][TA_HY];               // my payroll each season [before, after] ($)
    double retained_out, retained_in;   // salary I keep paying for players I send / the other club keeps paying ($, all seasons)
    double playoff[2];                  // chance of the postseason in the season that counts [before, after] (-1 unknown)
    double coverage;                    // share of the deal's value resting on what the save holds (0..1)
    double star_out;                    // prospects I send: what their good path (90th percentile) is worth beyond the mean, wins
    int ntc_out, ntc_in, inj_in;        // my players with a no-trade clause; incoming with one; incoming injured
    int r40[3];                         // 40-man roster [before, after, limit] (limit 0: none)
    int stance;                         // stance used (TP_*)
    double season_share;                // share of this season's salary still to pay (0 after the season)
    double w[TA_HY];                    // its season weights
    // scenarios with both rosters re-optimised (spec 07): how many, and the residual against the
    // per-player model on the same draws (mean, sd; the mean corrects the other scenarios)
    int nfull; double resid_mean, resid_sd;
    int depth[3][2];                    // C / SS / CF: players at replacement level or better [before, after], this season
    int r5[2], r5_room[2];              // Rule 5 eligible and unprotected (game's own check) [before, after]; free 40-man spots
    int post_locked, post_inelig;       // postseason roster set (my players flagged); incoming not eligible
    int rival;                          // the other club: 1 same division, 2 same sub-league, 0 neither
    double playoff_rival;               // my postseason chance after, with the other club's change too (-1 unknown)
    unsigned ttype;                     // TT_* flags
    double star_p;                      // best chance a prospect I send reaches his potential
    double dump_saved;                  // salary dump: cost I shed (contract less value, $)
    double retrade_cost;                // incoming no-trade clauses: salary I could no longer move in bad seasons ($, in gain)
    double retrade_info;                // incoming long deals without one: the same, shown only ($)
    double buyout_lo, buyout_hi;        // option buyouts of retained players: what I may owe, depending on who pays ($)
    double rebuild_risk;                // rebuild, veterans I send: chance of losing half a season before the deal can wait
    char notes2[700];                   // roster, type and rule notes
    char why[1600];
} TradeEval;
bool stove_trade_projection(const TradeAssets *,TradeEval *,TradeProjection *);
bool stove_trade_eval(const TradeAssets *a, TradeEval *e);

// My active players whose contract ends with this season and who then become free agents (the
// game's own rules: PLAYER::will_be_free_agent, LEAGUE::is_possibly_fa_eligible on the service he
// will have at the season's end). Returns how many ids were written.
int stove_rentals(int *ids, int cap);
int stove_team_rentals(int team, int *ids, int cap);

// My team's wins next season with the players under contract now (cached per game day).
bool stove_projected_wins(double *wins, double *games);
typedef struct { int club; float war, wins, age, budget, owed[PLAN_YEARS]; } ClubForecast;   // wins: over a whole season with the men it holds now; budget: over the league's mean, 0 the mean; owed: signed pay as a share of the budget
int stove_clubs(ClubForecast *out, int cap);
typedef struct { int id, kind; float rate; } ManRate;   // kind: 0 hitter, 1 starter, 2 reliever; rate: WAR a plate appearance or an inning, at his best position
int stove_rates(ManRate *out, int cap);                 // every man in the save it can judge

// Players today on this model's own scale (roles tab): at each game position code (2-10 fielding/DH,
// 11 SP, 12 RP) his rating with this season's stats worked in and a full season's WAR there
// (now < 0: he can't play there). sc gets the league's bullpen leverage by rank and how many PA / IP
// make a season's stats half as telling as the ratings (INFINITY: not measured).
typedef struct { int id; float now[13], war[13]; int inj; } StoveSlot;
typedef struct { double pen_lev[8], k_bat, k_pit; bool stats; } StoveScale;
int stove_slot_values(const int *ids, int n, StoveSlot *out, StoveScale *sc);   // main thread; players filled

// Draft prospects: what each would be worth to my club over the control years he'd give ($, like a
// draft pick's value; -1 not valued). Returns how many were valued.
#include <stdint.h>
#include "evaluation/fa.h"
int stove_prospect_values(uint8_t *const *players, int n, double *value);

// Each man after some seasons (steps, 0: today) on the save's development curves, man * years + k in every list; sd and war may be NULL. Main thread.
typedef struct {
    int *spot;                 // 2-10, 11 starter, 12 reliever; 0 not rated
    float *at, *sd, *war;      // rating at his position (-1 unknown), one spread of it, wins a full season of it is worth past a free replacement
    float level[2][13];        // by spot: the league's average regular, and what a free replacement gives
    bool learned;              // the curves come from this save's own seasons; false: the default ones until it has some
    double price; int minimum; // what a win costs on the league's market, and the minimum salary
} StoveForecast;
bool stove_forecast(uint8_t *const *players, int n, const double *steps, int years, StoveForecast *o);
// What a free agent asks of my club: years and salary a season, other clubs' offers counted; false: the game gives none.
bool stove_ask(uint8_t *player, int *years, int *salary);
SeasonSpan stove_season(void);   // my league's season under way, or the coming one

// Development lab ("육성캠프" tab): for each active player, the lab programs whose rating the game
// measures room in (current below potential by more than 5), valued as the WAR it adds over the
// plan's seasons if the program takes him to his potential there. Options best first.
typedef struct { int plan, days; char name[40], stat[24]; double gain; LabOdds odds; } CampOpt;   // days 0: odds unknown; odds: what the game's daily rolls come to
typedef struct { int id; char name[96], pos[8]; int age, years, keep_sample; double keep, base; int nopt; CampOpt opt[7]; } CampRec;
int stove_camp(CampRec *out, int cap);   // main thread; returns players with any option, best first
typedef struct { int id, plan, days, length, progress, goal; LabOdds odds; char name[96]; } LabMan;   // days left; progress towards goal
int stove_lab(LabMan *out, int cap, int *slots);   // who is in my club's development lab now; slots: how many it holds
// His age in the coming season (this one until it starts) and the age his decline starts (the game's
// DEVELOP_PERSON aging age; the league curve when it cannot be read). Old: next >= aging.
int stove_next_age(const uint8_t *player);
int stove_aging_age(uint8_t *player);
int stove_dev_age(uint8_t *player);   // the age he reaches his potential (same source)
// Short-term alternatives sorted by value after cost.
enum { SG_WAIVER, SG_MINOR_FA, SG_RULE5, SG_INTERNAL };
typedef struct { int id, src, age, slot; char name[96], pos[8], over[96]; double war, over_war, gain, cost, value, limit; bool conditional; } StopRec;
int stove_stopgap(StopRec *out, int cap, int *gaps_seen);   // main thread

// International amateur free agents ("국제 아마추어" view): with the bonus money I can still spend
// (pool - spent - my open offers), the set of signings worth the most over their cost. Each
// player's price is what it takes to sign him under the game's own rules, without the editor's
// accept-all option: his bonus demand, or more than the best bonus another club has offered him.
typedef struct {
    int id; char name[96], pos[8];
    int age, ovr, pot, demand, rival, bid;  // $; rival = best other club's open offer (0 none)
    double value;                           // $ over his control years (like a draft pick), -1 not valued
    bool chosen, offered;                   // offered: my club already has an open offer out
    int my_offer;
    char note[160];
} IafaRec;
typedef struct {
    long long pool, spent, pending, avail;
    bool open, hard_cap;
    int n, nchosen; IafaRec r[80];
    double value_total; long long cost_total;
    char summary[1200], error[200];
} IafaReport;
bool stove_iafa(IafaReport *R);   // main thread; false with R->error set

const double *stove_woba(int league);   // the game's: league wOBA, scale, weights of unintentional walk, hit batsman, single, double, triple, homer; NULL unknown
bool stove_init(void);
void stove_warm(void);   // starts learning how this save's players grow, so it is done by the time a page asks; main thread
#ifdef __OBJC__
// Keep r alive until completion. Both callbacks and all game reads run on main.
void stove_analyze_async(StoveReport *r,uint64_t revision,void (^done)(bool ok,bool stale));
#endif
bool stove_analyze(StoveReport *r);   // main thread; false with r->error set
const char *stove_self_test(void);    // preflight
bool is_free_agent(const uint8_t *player);   // on the market for a regular contract
// The game's own answer to a qualifying offer at `qo` from `team` for next season: 1 takes it, 0 turns it down, -1 unknown. Game thread.
int stove_qo_answer(const uint8_t *league, const uint8_t *player, int team, int qo);
#endif
