#pragma once
#include "../roles.h"
enum { T_STEAL, T_RUN, T_PR, T_PH_POS, T_PH_P, T_HOOK_SP, T_HOOK_RP, T_BUNT_HIT, T_SAC, T_HIT_RUN,
       T_SQUEEZE, T_PITCH_AROUND, T_IBB, T_HOLD, T_GUARD, T_IF_IN, T_OF_DEPTH, T_CORNERS, T_IF_SHIFT, T_OF_SHIFT };

typedef struct {
    int nb, np, good, rested;
    double bspd, bbat, lmin_spd, worst, penq, rotq, rotstm, ctl, carm, ifd;
    double steal, running, speed, contact, power, outfield;
    int hitters, outfielders;
    bool dh;
} StrategyInput;
void strategy_compute(TeamPlan *plan,StrategyInput input);
const char *strategy_check(void);
