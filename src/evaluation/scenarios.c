#include "scenarios.h"
#include <time.h>
static uint64_t rng_next(uint64_t *x) { *x ^= *x >> 12; *x ^= *x << 25; *x ^= *x >> 27; return *x * 2685821657736338717ULL; }
static double rng_u(uint64_t *x) { return ((rng_next(x) >> 11) + 0.5) / 9007199254740992.0; }
static double rng_n(uint64_t *x) { return sqrt(-2 * log(rng_u(x))) * cos(6.283185307179586 * rng_u(x)); }
// lost: a flag per entry, the seasons lost on this draw (NULL none); inside_only: the horizon part alone.
double path_val(const Path *P, double z, const uint8_t *lost, double loss, bool inside_only) {
    double sum = 0, fell = 0;
    for (int j = 0; j < P->n; j++) {
        double off = fell; if (lost && lost[j]) fell += P->drop;
        if (inside_only && !P->inside[j]) continue;
        double x = war_of(P->ws, fmax(P->ws.repl, P->v[j] + z * P->sd[j] - off)) - war_e(P->ws, P->v[j], P->sd[j]);
        double got = war_e(P->ws, P->v[j], P->sd[j]) + x;
        if (lost && lost[j]) x -= loss * fmax(0, got);   // a lost season on this path
        sum += P->wt[j] * x;
    }
    return P->sign * sum;
}
// One world's season value as the rosters make it: Σ weight x season share x $/WAR x team WAR, each
// season's roster re-optimised (the constant parts cancel between the worlds).
static double world_sw(const LineupModel *model, const Cand *T, const uint8_t *side, const int *stay, int nT, int which, const double *w, const double *share, double dpw) {
    int ids[300]; double sum = 0;
    for (int k = 0; k < HY; k++) {
        if (w[k] * share[k] == 0) continue;
        int n = 0;
        for (int i = 0; i < nT && n < 300; i++) if ((which == 0 ? side[i] != 2 : side[i] != 1) && stay[i] > k) ids[n++] = i;
        sum += w[k] * share[k] * dpw * lineup_assign(model,T, ids, n, k, NULL);
    }
    return sum;
}

void trade_scenarios(const LineupModel *model, const TradeAssets *A, TradeEval *E,
    Cand *T, const uint8_t *side, const int *stay, int nT, float (*vs)[SL_N][HY],
    const Path *paths, int np, const double *psd, int npk, const double *w,
    double dpw, double gain, double f, double loss) {
    // scenarios: the same draws for both worlds, Δ per draw. A draw is a z per moved player (his
    // seasons move together) and a lost-season flag per season (his chance). The first R draws also
    // put those ratings on both rosters and re-optimise every season (spec 07); their residual
    // against the per-player model replaces its horizon part there and corrects the other draws by
    // its mean. R fits a time budget measured on one re-optimisation of both worlds.
    uint64_t rng = 0x9e3779b97f4a7c15ULL ^ ((uint64_t)A->seed << 1 | 1);
    double im = 0;
    double share[HY]; for (int k = 0; k < HY; k++) share[k] = k == 0 ? f : 1;
    int R = 0; double base_full = 0, resid[128];
    float tbudget = A->reopt_s == 0 ? 0.6f : A->reopt_s;
    if (tbudget > 0 && np > 0) {
        clock_t c0 = clock();
        base_full = world_sw(model,T, side, stay, nT, 1, w, share, dpw) - world_sw(model,T, side, stay, nT, 0, w, share, dpw);
        double t1 = (double)(clock() - c0) / CLOCKS_PER_SEC;
        R = t1 > 0 ? (int)fmin(128, tbudget / t1) : 128;
        if (R < 8) R = 0;   // too few to tell the residual's spread
    }
    for (int i = 0; i < nT; i++) if (side[i]) for (int k = 0; k < HY; k++) for (int sl = 0; sl < SL_N; sl++) vs[i][sl][k] = T[i].v[sl][k];
    E->nsc = TA_SC;
    for (int s = 0; s < TA_SC; s++) {
        double d = gain, dinj = 0, sep_in = 0;
        for (int j = 0; j < np; j++) {
            const Path *P = &paths[j]; double z = rng_n(&rng); uint8_t lost[PATH_YEARS] = { 0 };
            for (int e = 0; e < P->n; e++) lost[e] = P->q > 0 && rng_u(&rng) < P->q;
            double v0 = path_val(P, z, NULL, 0, false), v1 = path_val(P, z, lost, loss, false);
            d += v1; dinj += v1 - v0;
            if (s >= R) continue;
            sep_in += path_val(P, z, lost, loss, true);
            Cand *c = &T[P->idx];
            double fell = 0;
            for (int e = 0; e < P->n; e++) {
                double off = fell; if (lost[e]) fell += P->drop;
                if (!P->inside[e]) continue;
                int k = P->k[e];
                for (int sl = 0; sl < SL_N; sl++) {
                    double v = c->v[sl][k]; if (v < 0) continue;
                    v = fmax(0, v + z * c->sd[k] - off);
                    WarScale ws = sl == SL_SP ? model->sp : sl == SL_RP ? model->rp : model->hit;
                    if (lost[e] && v > ws.repl) v -= loss * (v - ws.repl);   // the lost share of the season at replacement level
                    c->v[sl][k] = (float)v;
                }
            }
        }
        for (int j = 0; j < npk; j++) d += psd[j] * rng_n(&rng);
        if (s < R) {
            double full = world_sw(model,T, side, stay, nT, 1, w, share, dpw) - world_sw(model,T, side, stay, nT, 0, w, share, dpw) - base_full;
            resid[s] = full - sep_in; d += resid[s];
            for (int j = 0; j < np; j++) { int i = paths[j].idx; for (int k = 0; k < HY; k++) for (int sl = 0; sl < SL_N; sl++) T[i].v[sl][k] = vs[i][sl][k]; }
        }
        E->sc[s] = (float)(d / dpw); im += dinj;
    }
    if (R) {
        double m = 0, v = 0; for (int s = 0; s < R; s++) m += resid[s]; m /= R;
        for (int s = 0; s < R; s++) v += (resid[s] - m) * (resid[s] - m);
        E->nfull = R; E->resid_mean = m / dpw; E->resid_sd = sqrt(v / R) / dpw;
        for (int s = R; s < TA_SC; s++) E->sc[s] += (float)(m / dpw);
    }
    double s1 = 0, s2 = 0; int pos = 0;
    for (int s = 0; s < TA_SC; s++) { double d = E->sc[s] * dpw; s1 += d; s2 += d * d; pos += d > 0; }
    E->inj_mean = im / TA_SC / dpw;
    double mean = s1 / TA_SC;
    E->gain_sd = sqrt(fmax(0, s2 / TA_SC - mean * mean)); E->p_gain = (double)pos / TA_SC;
}
