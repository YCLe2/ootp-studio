#pragma once
#include <stdbool.h>
#include <math.h>

// Remaining resources after one complete contract set.
typedef struct {
    long long cash, remaining[5];
    int open_now, open_plan;
} AdditionRoom;
static inline bool addition_fits(const AdditionRoom *r, long long due,
                                 const int pay[5], bool needs_slot) {
    if (needs_slot && (r->open_now<=0 || r->open_plan<=0)) return false;
    if (due<0 || (due && due>r->cash)) return false;
    for (int k=0;k<5;k++)
        if (pay[k]<0 || (pay[k] && pay[k]>r->remaining[k])) return false;
    return true;
}

enum { ADD_POSITIONS=11, CONTRACT_SETS=22, CONTRACT_IDS=96 };
typedef struct {
    AdditionRoom room;
    double delta; // dollar value versus the original FA plan
    int signed_ids[CONTRACT_IDS], signed_count;
    char changes[2048];
} ContractSet;
typedef struct {
    int id, position, pay[5];
    bool slot;
    long long due;
    double value;
    int ask; // 0 unknown, -1 package only, positive cash offer
    bool priced; // the club takes players of mine for him: give is what they are worth to me (already off value)
    double give;
} Addition;

static inline void addition_package(Addition *a,double give) { // give < 0: nothing I have is enough
    if (give<0) { if (!a->ask) a->ask=-1; return; }
    if (a->ask>0) return;
    a->priced=true; a->give=give; a->value-=give;
}

static inline void addition_quote(Addition *a,int cash) {
    if (cash<=0) {
        if (!a->ask && !a->priced) a->ask=-1;
        return;
    }
    if (a->priced) { a->value+=a->give; a->give=0; a->priced=false; }
    if (a->ask>0 && a->ask<=cash) return;
    int delta=cash-(a->ask>0 ? a->ask : 0);
    a->ask=cash;
    a->due+=delta;
    a->value-=delta;
}
typedef struct {
    int contract, count, picks[ADD_POSITIONS];
    double value;
    double team_war, lost_war;
    int drops, down[ADD_POSITIONS];
    AdditionRoom room;
} AdditionPlan;
bool additions_solve(const ContractSet *sets,int ns,const Addition *a,int n,AdditionPlan *out);

#include "../evaluation/lineup.h"
enum { JOINT_ACTIVE=200, JOINT_CANDIDATES=1300 };
typedef struct {
    LineupModel model;
    int active, count;
    double fraction, price;
    bool enforce_active, can_option[JOINT_ACTIVE];
    int vacancies;
    char names[JOINT_ACTIVE][64];
    Cand players[JOINT_ACTIVE+JOINT_CANDIDATES];
} AdditionRoster;

bool additions_joint(const ContractSet *sets,int ns,const Addition *a,int n,
                     const AdditionRoster *roster,AdditionPlan *out);
bool stove_addition_roster(AdditionRoster *roster,Addition *a,int n);
double additions_ceiling(const ContractSet *sets,int ns,const Addition *a,int n,
                         const AdditionRoster *roster,const AdditionPlan *plan,int index);

void active_costs(const AdditionRoster *,double *);
bool active_make_room(const AdditionRoster *,const double *,AdditionPlan *);
double active_after(const AdditionRoster *,const AdditionPlan *);
bool roster_option_snapshot(AdditionRoster *);
