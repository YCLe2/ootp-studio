// MLB roster management for my organization ("로스터 관리" tab): control years, Rule 5 protection,
// call-up timing, the next free-agent class, deadline buy targets, and the game's own roster builders.
// Decisions come from rosterplan.c; this file reads the save and calls the game.
#pragma once
#include <stdbool.h>
#include "rosterplan.h"

bool roster_install(void);   // resolves symbols; false (with a log line) when this build lacks one

typedef struct {
    char name[64], where[24];
    int id, pos, role, age, ovr, pot;
    bool active, forty, rule5, out_of_options, super2;
    int svc_years, svc_days;      // service years, days in the current service year
    Control ctl;
    int options_left;             // -1: league has no options
    int contract_left;            // seasons under contract after this one
    double callup_gain, wait_cost, fraction;
    bool evaluated, needs_space;
    bool callup_full; int callup_wait;   // can reach the next service year / days from today until a call-up is too late
} CtlRow;
typedef struct {
    int forty, forty_max, days_left, per_year, arb_at, fa_at;
    int out_of_options_down;      // out-of-options players outside the active roster (demoting them needs waivers)
} CtlSummary;
typedef struct { int active, forty, limit, tired, rotation, games[7]; bool schedule_known; } ClubStatus;
bool roster_status(ClubStatus *out);
int roster_control(CtlRow *out, int cap, CtlSummary *sum);   // -1 no save / unavailable

typedef struct { char name[64], team[48]; int id, pos, role, age, ovr, pot, salary; bool extended; } FaRow;
int roster_fa_preview(FaRow *out, int cap);   // other clubs' major leaguers whose contracts end this season

typedef struct { char name[64]; int id, pos, age, ovr, pot; double priority; bool pick; } R5Row;
// Rule 5 candidates (pick: protect them) and the 40-man players outside the active roster (pick: drop
// to make room). *open: free 40-man spots.
int roster_rule5(R5Row *cand, int cap, R5Row *weak, int wcap, int *nweak, int *open);
bool roster_forty(uint8_t *player, void (*tell)(const char *));   // a place on my 40-man for him whatever it takes: when it is full, the least of those off the active roster is designated
int roster_seat(void (*tell)(const char *));   // my designated men who are worth a place get one: a signed free agent arrives so. The least of the 40 makes room. How many were seated
int roster_rule5_apply(char *msg, int cap);   // puts the picks that fit in open spots on the 40-man

typedef struct { char name[64], team[48]; int id, pos, role, age, ovr, mine, salary, contract_left; double gain, net, fraction; long long future_salary, due; int pay[5], ask; double ask_value; char ask_names[200]; } BuyRow;   // ask: what his club wants (ASK_*, asks.h), worth ask_value to me: already off net
// Players on clubs the game calls sellers who beat my starter at their spot. why: my stance.
int roster_buy(BuyRow *out, int cap, char *why, int wcap);

