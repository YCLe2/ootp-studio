#pragma once
#include "lineup.h"
#include "../stove.h"
// One moved player's seasons as the scenarios see them: weight (stance x share of the season x $/WAR),
// projected rating (availability in it) and its spread, at his own slot.
// q: his chance of losing a season; drop: the rating points one takes from the seasons after it.
// k: the season of each entry; inside: within the horizon and with me (the rosters carry it).
enum { PATH_YEARS = 26 };
typedef struct { int n, idx, k[PATH_YEARS]; bool inside[PATH_YEARS]; double wt[PATH_YEARS], v[PATH_YEARS], sd[PATH_YEARS]; WarScale ws; double q, drop, sign; } Path;
double path_val(const Path *P, double z, const uint8_t *lost, double loss, bool inside_only);
void trade_scenarios(const LineupModel *model, const TradeAssets *A, TradeEval *E,
    Cand *T, const uint8_t *side, const int *stay, int nT, float (*vs)[SL_N][HY],
    const Path *paths, int np, const double *psd, int npk, const double *w,
    double dpw, double gain, double f, double loss);
