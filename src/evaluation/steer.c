#include "steer.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
enum { STATE = 2 * STEER_YEARS + 5, FOLDS = 5, EPOCHS = 60, BATCH = 32, SEASONS = 3, TERMS = 3 };   // SEASONS: whose fifth year must be known: one season's thirty ends hang together
typedef struct { const ClubYear *y; int k; float rate; double line; float x[STEER_IN]; } Row;       // one club, one season ahead
static bool ended(const ClubEnd *e, int m, int season, int club, const ClubEnd **out) { for (int i = 0; i < m; i++) if (e[i].season == season && e[i].club == club) { *out = &e[i]; return true; } return false; }

// ---- the line --------------------------------------------------------------------------------
static bool solve(double a[TERMS][TERMS + 1], int n, double *x) {
    for (int i = 0; i < n; i++) {
        int p = i; for (int r = i + 1; r < n; r++) if (fabs(a[r][i]) > fabs(a[p][i])) p = r;
        if (fabs(a[p][i]) < 1e-12) return false;
        for (int c = 0; c <= n; c++) { double t = a[i][c]; a[i][c] = a[p][c]; a[p][c] = t; }
        for (int r = 0; r < n; r++) if (r != i) { double f = a[r][i] / a[i][i]; for (int c = i; c <= n; c++) a[r][c] -= f * a[i][c]; }
    }
    for (int i = 0; i < n; i++) x[i] = a[i][n] / a[i][i];
    return true;
}
static void terms(const ClubYear *y, int k, bool strong, double *t) { t[0] = 1; t[1] = strong && isfinite(y->strong[k]) ? y->strong[k] : 0; t[2] = isfinite(y->was[0]) ? y->was[0] : 0; }
static void fit_line(const Row *r, int n, int skip, bool strong, float line[STEER_YEARS][TERMS]) {   // skip: the clubs left out, -1 none
    memset(line, 0, sizeof(float) * STEER_YEARS * TERMS);
    for (int k = 0; k < STEER_YEARS; k++) {
        double a[TERMS][TERMS + 1] = { { 0 } }, x[TERMS] = { .5 }, xx = 0, left = 0; int c = 0;
        for (int i = 0; i < n; i++) if (r[i].k == k && r[i].y->club % FOLDS != skip) { double t[TERMS]; terms(r[i].y, k, strong, t); for (int p = 0; p < TERMS; p++) { for (int q = 0; q < TERMS; q++) a[p][q] += t[p] * t[q]; a[p][TERMS] += t[p] * r[i].rate; } xx += t[1] * t[1]; c++; }
        a[1][1] += 1e-9; a[2][2] += 1e-9;
        if (c <= TERMS || !solve(a, TERMS, x)) { line[k][0] = .5f; continue; }
        for (int i = 0; i < n; i++) if (r[i].k == k && r[i].y->club % FOLDS != skip) { double t[TERMS], s = r[i].rate; terms(r[i].y, k, strong, t); for (int p = 0; p < TERMS; p++) s -= t[p] * x[p]; left += s * s; }
        double doubt = xx > 0 ? left / (c - TERMS) / xx : 0, sure = x[1] > 0 ? fmax(0, 1 - doubt / (x[1] * x[1])) : 0;   // as much of it as is more than luck
        line[k][0] = (float)x[0]; line[k][1] = (float)(x[1] * sure); line[k][2] = (float)x[2];
    }
}
static double on_line(const float line[STEER_YEARS][TERMS], const ClubYear *y, int k) { double t[TERMS], s = 0; terms(y, k, true, t); for (int p = 0; p < TERMS; p++) s += line[k][p] * t[p]; return s; }

// ---- the network -------------------------------------------------------------------------------
static void state(const ClubYear *y, float *v) { memcpy(v, y->strong, sizeof y->strong); memcpy(v + STEER_YEARS, y->owed, sizeof y->owed); float *o = v + 2 * STEER_YEARS; o[0] = y->money; o[1] = y->farm; o[2] = y->age; o[3] = y->was[0]; o[4] = y->was[1]; }
static void show(const SteerModel *m, const ClubYear *y, int k, float *x) { state(y, x); for (int j = 0; j < STATE; j++) x[j] = isfinite(x[j]) && m->sd[j] > 0 ? fmaxf(-3, fminf(3, (x[j] - m->mean[j]) / m->sd[j])) : 0; for (int j = 0; j < STEER_YEARS; j++) x[STATE + j] = j == k; }
static double ask(const SteerNet *q, const float *x, float *h) { double o = q->bb; for (int u = 0; u < STEER_H; u++) { float z = q->ab[u]; for (int j = 0; j < STEER_IN; j++) z += q->a[j][u] * x[j]; h[u] = tanhf(z); o += q->b[u] * h[u]; } return o; }
static double says(const SteerNet *q, const float *x) { float h[STEER_H]; double s = 0; for (int i = 0; i < STEER_NETS; i++) s += ask(&q[i], x, h); return s / STEER_NETS; }
static unsigned roll(unsigned *s) { *s ^= *s << 13; *s ^= *s >> 17; return *s ^= *s << 5; }
static void teach(SteerNet *q, const Row *r, int n, int skip, double scale, unsigned seed) {   // Adam on what the line leaves, a weight costing a little
    enum { P = sizeof(SteerNet) / sizeof(float) }; float *w = (float *)q, g[P], m1[P] = { 0 }, m2[P] = { 0 }; SteerNet *G = (SteerNet *)g; unsigned s = seed * 2654435761u | 1; memset(q, 0, sizeof *q);
    for (int j = 0; j < STEER_IN; j++) for (int u = 0; u < STEER_H; u++) q->a[j][u] = (float)((roll(&s) % 2001 / 1000. - 1) / sqrt(STEER_IN));
    int *use = malloc(sizeof *use * (size_t)(n + 1)), c = 0; if (!use) return; for (int i = 0; i < n; i++) if (r[i].y->club % FOLDS != skip) use[c++] = i;
    double c1 = 1, c2 = 1;
    for (int e = 0; e < EPOCHS; e++) {
        for (int i = c - 1; i > 0; i--) { int j = (int)(roll(&s) % (unsigned)(i + 1)), t = use[i]; use[i] = use[j]; use[j] = t; }
        float step = .004f * (float)(1 - e / (double)EPOCHS);
        for (int i = 0; i < c; i += BATCH) {
            int b = c - i < BATCH ? c - i : BATCH; memset(g, 0, sizeof g);
            for (int t = 0; t < b; t++) {
                const Row *a = &r[use[i + t]]; float h[STEER_H], d = (float)((ask(q, a->x, h) - (a->rate - a->line) / scale) / b); G->bb += d;
                for (int u = 0; u < STEER_H; u++) { float z = d * q->b[u] * (1 - h[u] * h[u]); G->b[u] += d * h[u]; G->ab[u] += z; for (int j = 0; j < STEER_IN; j++) G->a[j][u] += z * a->x[j]; }
            }
            c1 *= .9; c2 *= .999; float u1 = (float)(1 / (1 - c1)), u2 = (float)(1 / (1 - c2));
            for (int p = 0; p < P; p++) { float d = g[p] + 1e-2f * w[p]; m1[p] = .9f * m1[p] + .1f * d; m2[p] = .999f * m2[p] + .001f * d * d; w[p] -= step * m1[p] * u1 / (sqrtf(m2[p] * u2) + 1e-8f); }
        }
    }
    free(use);
}

// ---- what a rate is good for -------------------------------------------------------------------
static double chance(const float c[2], double rate) { return 1 / (1 + exp(-(c[0] + c[1] * (rate - .5) * 10))); }
static bool logistic(const ClubEnd *e, int m, int least, float out[2], float *worth) {   // the chance of getting there by the rate; worth: in bits, what is rare is worth more
    int hits = 0; for (int i = 0; i < m; i++) hits += e[i].reached >= least; out[0] = out[1] = *worth = 0; if (!hits || hits == m) return false;
    double b0 = log((double)hits / (m - hits)), b1 = 0; *worth = (float)log2((double)m / hits);
    for (int it = 0; it < 50; it++) {
        double g0 = 0, g1 = -1e-2 * b1, h00 = 0, h01 = 0, h11 = 1e-2; for (int i = 0; i < m; i++) { double x = (e[i].rate - .5) * 10, p = 1 / (1 + exp(-(b0 + b1 * x))), v = p * (1 - p), d = (e[i].reached >= least) - p; g0 += d; g1 += d * x; h00 += v; h01 += v * x; h11 += v * x * x; }
        double det = h00 * h11 - h01 * h01; if (!(det > 1e-12)) break;
        double d0 = (h11 * g0 - h01 * g1) / det, d1 = (h00 * g1 - h01 * g0) / det, big = fmax(fabs(d0), fabs(d1)), cut = big > 2 ? 2 / big : 1; b0 += d0 * cut; b1 += d1 * cut; if (big < 1e-9) break;
    }
    out[0] = (float)b0; out[1] = (float)b1; return b1 > 0;
}
static double good(const SteerModel *m, double rate, double off) {   // of a season expected at `rate`, give or take `off`
    static const double at[] = { -2.8570, -1.3556, 0, 1.3556, 2.8570 }, w[] = { .011257, .222076, .533333, .222076, .011257 }; double s = 0;   // Gauss-Hermite
    for (int i = 0; i < 5; i++) { double r = rate + off * at[i]; s += w[i] * (m->worth[0] * chance(m->october, r) + (m->worth[1] > 0 ? (m->worth[1] - m->worth[0]) * chance(m->title, r) : 0)); } return s;
}

// ---- learning ------------------------------------------------------------------------------------
static bool better(const Row *r, const double *a, const double *b, int n) {   // b by more than three standard errors, the seasons of a club taken together: they are alike
    double gain = 0, var = 0; int clubs = 0, most = 0; for (int i = 0; i < n; i++) if (r[i].y->club > most) most = r[i].y->club;
    double *by = calloc((size_t)most + 1, sizeof *by); bool *is = calloc((size_t)most + 1, sizeof *is); if (!by || !is) { free(by); free(is); return false; }
    for (int i = 0; i < n; i++) { double x = r[i].rate - a[i], z = r[i].rate - b[i]; by[r[i].y->club] += x * x - z * z; is[r[i].y->club] = true; }
    for (int c = 0; c <= most; c++) if (is[c]) { gain += by[c]; var += by[c] * by[c]; clubs++; }
    free(by); free(is); return clubs > 1 && gain > 3 * sqrt(fmax(0, var - gain * gain / clubs)) && gain > 0;
}
static float miss(const Row *r, const double *said, int n) { double s = 0; for (int i = 0; i < n; i++) s += (r[i].rate - said[i]) * (r[i].rate - said[i]); return (float)sqrt(s / n); }
bool steer_learn(const ClubYear *y, int n, const ClubEnd *e, int m, SteerModel *o) {
    memset(o, 0, sizeof *o); Row *r = calloc((size_t)n * STEER_YEARS + 1, sizeof *r); double *plain = NULL, *lined = NULL, *net = NULL, *said = NULL; int c = 0; if (!r) return false;
    for (int i = 0; i < n; i++) for (int k = 0; k < STEER_YEARS; k++) { const ClubEnd *z; if (ended(e, m, y[i].season + k, y[i].club, &z)) { r[c++] = (Row){ .y = &y[i], .k = k, .rate = z->rate }; if (!k) o->clubs++; } }
    for (int i = 0; i < c; i++) { bool first = true; for (int j = 0; first && j < i; j++) first = r[j].k != r[i].k || r[j].y->season != r[i].y->season; o->seasons += first && !r[i].k; o->far += first && r[i].k == STEER_YEARS - 1; }
    bool ok = c && logistic(e, m, 1, o->october, &o->worth[0]); if (ok && !logistic(e, m, 2, o->title, &o->worth[1])) o->worth[1] = 0;
    if (!ok || o->far < SEASONS) { free(r); return false; }
    size_t z = (size_t)c; plain = calloc(z, sizeof *plain); lined = calloc(z, sizeof *lined); net = calloc(z, sizeof *net); said = calloc(z, sizeof *said); if (!plain || !lined || !net || !said) { ok = false; goto end; }
    for (int f = 0; f < FOLDS; f++) {   // every club foretold from the others
        float a[STEER_YEARS][TERMS], b[STEER_YEARS][TERMS]; fit_line(r, c, f, false, a); fit_line(r, c, f, true, b);
        for (int i = 0; i < c; i++) if (r[i].y->club % FOLDS == f) { plain[i] = on_line((const float (*)[TERMS])a, r[i].y, r[i].k); lined[i] = on_line((const float (*)[TERMS])b, r[i].y, r[i].k); }
    }
    o->plain = miss(r, plain, c); o->lined = o->taught = miss(r, lined, c); ok = o->proven = better(r, plain, lined, c); if (!(o->lined < o->plain)) goto end;   // what a club holds says nothing of what becomes of it
    fit_line(r, c, -1, true, o->line);
    for (int j = 0; j < STATE; j++) { double s = 0, q = 0; int k = 0; for (int i = 0; i < n; i++) { float v[STATE]; state(&y[i], v); if (isfinite(v[j])) { s += v[j]; q += (double)v[j] * v[j]; k++; } } if (k) { double a = s / k, var = q / k - a * a; o->mean[j] = (float)a; o->sd[j] = var > 1e-12 ? (float)sqrt(var) : 0; } }
    for (int i = 0; i < c; i++) show(o, r[i].y, r[i].k, r[i].x);
    o->scale = o->lined; static _Thread_local SteerNet q[STEER_NETS];
    for (int f = 0; f < FOLDS; f++) {
        float b[STEER_YEARS][TERMS]; fit_line(r, c, f, true, b); for (int i = 0; i < c; i++) r[i].line = on_line((const float (*)[TERMS])b, r[i].y, r[i].k);
        for (int a = 0; a < STEER_NETS; a++) teach(&q[a], r, c, f, o->scale, (unsigned)(a + 1));
        for (int i = 0; i < c; i++) if (r[i].y->club % FOLDS == f) said[i] = says(q, r[i].x) * o->scale;
    }
    double py = 0, pp = 0; for (int i = 0; i < c; i++) { py += said[i] * (r[i].rate - lined[i]); pp += said[i] * said[i]; }
    double a = pp > 0 ? fmax(0, fmin(1, py / pp)) : 0; for (int i = 0; i < c; i++) net[i] = lined[i] + a * said[i];
    if (a > 0 && better(r, lined, net, c)) {
        o->share = (float)a; o->taught = miss(r, net, c); for (int i = 0; i < c; i++) r[i].line = on_line((const float (*)[TERMS])o->line, r[i].y, r[i].k);
        for (int i = 0; i < STEER_NETS; i++) teach(&o->net[i], r, c, -1, o->scale, (unsigned)(i + 1));
    }
    for (int k = 0; k < STEER_YEARS; k++) { double s = 0; int g = 0; const double *b = o->share > 0 ? net : lined; for (int i = 0; i < c; i++) if (r[i].k == k) { s += (r[i].rate - b[i]) * (r[i].rate - b[i]); g++; } o->off[k] = g ? (float)sqrt(s / g) : o->taught; }
    o->ready = true;
end: free(r); free(plain); free(lined); free(net); free(said); return ok;
}

// ---- asked --------------------------------------------------------------------------------------
void steer_expect(const SteerModel *m, const ClubYear *y, float rate[STEER_YEARS]) {
    for (int k = 0; k < STEER_YEARS; k++) { double v = on_line((const float (*)[TERMS])m->line, y, k); if (m->share > 0) { float x[STEER_IN]; show(m, y, k, x); v += m->share * says(m->net, x) * m->scale; } rate[k] = (float)v; }
}
static double all(const SteerModel *m, const ClubYear *y, int won, int played, int games) {   // what the five seasons are good for
    float r[STEER_YEARS]; steer_expect(m, y, r); double s = 0;
    for (int k = 0; k < STEER_YEARS; k++) {
        double rate = r[k], off = m->off[k];
        if (!k && games > 0 && played > 0) { double left = fmax(0, games - played) / games, luck = .25 / games, club = fmax(0, off * off - luck); rate = (double)won / games + left * rate; off = sqrt(left * left * club + left * luck); }   // what is won is won
        s += good(m, rate, off);
    }
    return s;
}
bool steer_weights(const SteerModel *m, const ClubYear *y, int won, int played, int games, double w[STEER_YEARS]) {
    if (!m->ready) return false;
    double sum = 0, was = all(m, y, won, played, games), left = games > 0 && played > 0 ? fmax(0, games - played) / games : 1;
    for (int k = 0; k < STEER_YEARS; k++) { const double one = 1. / 162; ClubYear z = *y; if (!isfinite(z.strong[k])) z.strong[k] = 0; z.strong[k] += (float)one; double got = all(m, &z, won, played, games) - was; w[k] = fmax(0, k ? got : left > 0 ? got / left : 0); sum += w[k]; }   // a win of this season is a whole one however little of it is left
    if (!(sum > 0)) return false;
    for (int k = 0; k < STEER_YEARS; k++) w[k] *= STEER_YEARS / sum;
    return true;
}
