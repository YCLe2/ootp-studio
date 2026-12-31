#pragma once
#include "additions.h"
enum { TRADE_POOL=300 };
typedef struct {
    int id,from,stay;
    bool pitcher;
    float ratings[SL_N][HY],sd[HY];
} Signing;
typedef struct { int count; Signing players[CONTRACT_IDS]; } Signings;
typedef struct {
    int count,stay[TRADE_POOL];
    uint8_t side[TRADE_POOL];
    LineupModel model;
    Cand players[TRADE_POOL+CONTRACT_IDS];
    double original[HY],price[HY];
} TradeProjection;
double lineup_overlap(TradeProjection *,const Signings *);
