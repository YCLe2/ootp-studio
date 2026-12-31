#pragma once
#include <stdbool.h>
#include <math.h>

// The same league-relative 20–80 grade is used for planning and application.
static inline int stamina_rating(int raw, double mean, double sd) {
    if (raw <= 0 || !(sd > 0) || !isfinite(mean) || !isfinite(sd)) return 0;
    return (int)fmin(80, fmax(20, round(50 + 10 * (raw - mean) / sd)));
}
enum { STARTER_STAMINA = 50 };   // every feature that picks a starter asks for this much
static inline bool starter_eligible(int grade) { return grade >= STARTER_STAMINA && grade <= 80; }

static inline long long draft_remaining(int available,long long spent) {
    return available>spent && spent>=0 ? available-spent : 0;
}
static inline bool rotation_role(bool starter,int stamina) {
    return starter && starter_eligible(stamina);
}
// Symmetric prior for an observed extension share, not a lab success rate.
static inline double camp_retention(int extensions,int departures) {
    return (extensions+1.0)/(extensions+departures+2.0);
}

static inline bool plan_fits(long long budget, long long reserve, long long committed, long long added) {
    return added <= 0 || added <= budget - reserve - committed;
}
static inline double season_value(double wins, double per_win, double weight, long long cost, int year) {
    return (wins * per_win * weight - cost) / pow(1.05, year);
}

static inline bool starter_ready(int stamina, double ability) {
    return starter_eligible(stamina) && isfinite(ability) && ability > 0;
}

// A major-league deal that runs out is mine to decide wherever he plays, a KBO second team included; a minor-league deal
// off the roster just ends, unless he is worth a place.
static inline bool contract_case(bool active, bool minor_deal, double ovr, double replacement) {
    return active || !minor_deal || ovr >= replacement;
}

// The native net limit already reserves submitted bids. Only gross headroom
// belongs in the annual budget, since the plan also schedules each bid by year.
typedef struct {
    long long budget, reserved, room, payroll;
    bool valid;
} ClubFunds;
static inline ClubFunds club_funds(long long payroll, long long gross, long long net) {
    return (ClubFunds){ payroll+gross, gross-net, net, payroll,
                        payroll>=0 && gross>=net && payroll+gross>0 };
}
