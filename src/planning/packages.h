#pragma once
#include "../stove.h"

enum { PACKAGE_LIMIT=32 };
typedef struct {
    int id;
    uint64_t terms;
    TradeAssets assets;
    char team[64], incoming[10][64], outgoing[10][64];
    int need_registration;
    bool international;
} Package;
typedef struct { Package items[PACKAGE_LIMIT]; int count, skipped; } Packages;

uint64_t trade_snapshot_prices(Addition *,int,Packages *);
typedef enum { PACKAGE_UNKNOWN, PACKAGE_BUDGET, PACKAGE_ROSTER, PACKAGE_ESTIMATE } PackageStatus;
static inline PackageStatus package_status(const Package *p,const TradeEval *e) {
    if (!e || p->international || !isfinite(e->gain) || !isfinite(e->value_out) ||
        !isfinite(e->value_in) || !(e->coverage>=1) ||
        fabs(e->value_in-e->value_out-e->gain)>.01) return PACKAGE_UNKNOWN;
    if (e->over_budget) return PACKAGE_BUDGET;
    if (e->r40[2]>0 && e->r40[1]>e->r40[2]) return PACKAGE_ROSTER;
    return PACKAGE_ESTIMATE;
}

typedef struct {
    AdditionPlan plan;
    unsigned feasible; // contract sets that can fund this trade before optional call-ups
    int package_id, ndrops;
    int original[ADD_POSITIONS+10];
} PackagePlan;
// Market candidates follow the first farm_count call-up rows.
bool package_plan(const Package *,const TradeEval *,const ContractSet *,int,
                  const Addition *,int farm_count,const AdditionRoster *,PackagePlan *);
unsigned package_order(ContractSet *sets,int count,unsigned left,unsigned right);
bool package_pair(const Package *left,const Package *right,Package *joined);

enum { PAIR_LIMIT=8 };
typedef struct { int left,right; double score; } PackagePair;
int package_shortlist(const Packages *,const double scores[PACKAGE_LIMIT],
                      PackagePair out[PAIR_LIMIT],int *eligible);
