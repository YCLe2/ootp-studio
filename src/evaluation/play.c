#include "play.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
enum { POSITIONS = PLAY_KINDS + 10, FOLDS = 4, EPOCHS = 60, EPOCHS_LEAST = 8, ENOUGH = 6000, BATCH = 64, KIND_IN = PLAY_PARTS + PLAY_DID + PLAY_ROUND, MISSED_AT = PLAY_ALWAYS + 2 * KIND_IN };   // ENOUGH: rows that are gone over EPOCHS times; more are gone over less often
typedef struct { float x[PLAY_IN], y, w; int id, season; } Row;                      // y: what is to be foretold (rating points above what he is rated); w: trust in the season
static int kind_of(int pos) { return pos == 11 ? 1 : pos == 12 ? 2 : 0; }
static bool usable(const PlayLine *l) { return l->pos >= 2 && l->pos < POSITIONS && l->time > 0 && l->ovr > 0 && isfinite(l->war); }
static int by_man(const void *a, const void *b) { const PlayLine *x = a, *y = b; return x->id != y->id ? (x->id < y->id ? -1 : 1) : x->season - y->season; }
static int by_season(const void *a, const void *b) { const PlayLine *x = a, *y = b; return x->season != y->season ? x->season - y->season : by_man(a, b); }

// ---- what a rating is worth --------------------------------------------------------------
static void regulars(const PlayLine *l, int n, float *out) {   // the playing time behind an average plate appearance or inning
    double t[PLAY_KINDS] = { 0 }, tt[PLAY_KINDS] = { 0 };
    for (int i = 0; i < n; i++) if (usable(&l[i])) { int k = kind_of(l[i].pos); t[k] += l[i].time; tt[k] += (double)l[i].time * l[i].time; }
    for (int k = 0; k < PLAY_KINDS; k++) out[k] = t[k] > 0 ? (float)(tt[k] / t[k]) : 0;
}
static double rate(const PlayModel *m, const PlayLine *l) { return l->war / l->time * m->regular[kind_of(l->pos)]; }
static void season_base(const PlayModel *m, const PlayLine *l, int n, PlayBase *out) {   // lines of one season
    double w[POSITIONS] = { 0 }, s[POSITIONS] = { 0 }; out->season = n ? l->season : 0;
    for (int i = 0; i < n; i++) if (usable(&l[i])) { int p = l[i].pos; w[p] += l[i].time; s[p] += l[i].time * (rate(m, &l[i]) - m->slope[kind_of(p)] * l[i].ovr); }
    for (int p = 0; p < POSITIONS; p++) out->at[p] = w[p] > 0 ? (float)(s[p] / w[p]) : NAN;
}
static int season_end(const PlayLine *l, int n, int i) { int e = i; while (e < n && l[e].season == l[i].season) e++; return e; }
static void worth(PlayModel *m, const PlayLine *l, int n) {   // l by season. One slope a kind over all seasons, within season and position
    double xx[PLAY_KINDS] = { 0 }, xy[PLAY_KINDS] = { 0 }, yy[PLAY_KINDS] = { 0 }; int men[PLAY_KINDS] = { 0 };
    for (int i = 0, e; i < n; i = e) {
        e = season_end(l, n, i); double w[POSITIONS] = { 0 }, x[POSITIONS] = { 0 }, y[POSITIONS] = { 0 };
        for (int j = i; j < e; j++) if (usable(&l[j])) { int p = l[j].pos; w[p] += l[j].time; x[p] += (double)l[j].time * l[j].ovr; y[p] += l[j].time * rate(m, &l[j]); }
        for (int j = i; j < e; j++) if (usable(&l[j])) { int p = l[j].pos, k = kind_of(p); double t = l[j].time / m->regular[k], a = l[j].ovr - x[p] / w[p], b = rate(m, &l[j]) - y[p] / w[p]; xx[k] += t * a * a; xy[k] += t * a * b; yy[k] += t * b * b; men[k]++; }
    }
    for (int k = 0; k < PLAY_KINDS; k++) {
        m->slope[k] = 0; if (men[k] < 3 || xx[k] <= 0) continue;
        double b = xy[k] / xx[k], left = fmax(0, yy[k] - b * xy[k]) / (men[k] - 2), se = sqrt(left / xx[k]); if (b > 2 * se) m->slope[k] = (float)b;   // else ratings and results have nothing clear to do with each other yet
    }
}
static void bases(PlayModel *m, const PlayLine *l, int n) {   // the latest PLAY_YEARS seasons
    m->nbase = 0;
    for (int i = 0, e; i < n; i = e) { e = season_end(l, n, i); if (m->nbase == PLAY_YEARS) { memmove(m->base, m->base + 1, sizeof *m->base * (PLAY_YEARS - 1)); m->nbase--; } season_base(m, l + i, e - i, &m->base[m->nbase++]); }
}
static int whole(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }
static bool above(const PlayModel *m, const PlayBase *extra, const PlayLine *l, double *points, double *trust) {   // extra: a season the model has not seen
    if (!usable(l)) return false;
    int k = kind_of(l->pos); if (m->slope[k] <= 0) return false;
    const PlayBase *b = extra && extra->season == l->season ? extra : NULL; for (int i = 0; !b && i < m->nbase; i++) if (m->base[i].season == l->season) b = &m->base[i];
    if (!b || !isfinite(b->at[l->pos])) return false;
    *points = (rate(m, l) - b->at[l->pos]) / m->slope[k] - l->ovr; *trust = l->time / (l->time + m->regular[k] * m->noise[k]); return true;
}

static void luck(PlayModel *m, const PlayLine *l, int n) {   // his result strays by (what sets men apart) + (luck) x (a regular's time / his own): fitted over everybody
    double w[PLAY_KINDS] = { 0 }, x[PLAY_KINDS] = { 0 }, y[PLAY_KINDS] = { 0 }, xx[PLAY_KINDS] = { 0 }, xy[PLAY_KINDS] = { 0 }, p, t;
    for (int i = 0; i < PLAY_KINDS; i++) m->noise[i] = 1;
    for (int i = 0; i < n; i++) if (above(m, NULL, &l[i], &p, &t)) { int k = kind_of(l[i].pos); double q = m->regular[k] / l[i].time, u = 1 / (q * q), e = p * p; w[k] += u; x[k] += u * q; y[k] += u * e; xx[k] += u * q * q; xy[k] += u * q * e; }
    for (int k = 0; k < PLAY_KINDS; k++) {
        double d = w[k] * xx[k] - x[k] * x[k]; if (w[k] <= 0 || d <= 0) continue;
        double chance = (w[k] * xy[k] - x[k] * y[k]) / d, own = (y[k] - chance * x[k]) / w[k]; if (chance <= 0) continue;
        m->noise[k] = (float)(own > chance / 100 ? chance / own : 100);
    }
}
static bool lived(const PlayLine *l) { return l->pos >= 2 && l->pos < POSITIONS && l->ovr > 0 && isfinite(l->missed[0]); }   // a season to learn injuries from: one lost whole counts too
static void ranges(PlayModel *m, const PlayLine *l, int n) {   // how good the men seen were, and how much of a season they lost
    int *o = malloc(sizeof *o * (size_t)(n + 1));
    for (int k = 0; k < PLAY_KINDS; k++) {
        int c = 0, h = 0; double lost = 0;
        for (int i = 0; i < n; i++) if (kind_of(l[i].pos) == k) { if (usable(&l[i]) && o) o[c++] = l[i].ovr; if (lived(&l[i])) lost += l[i].missed[0], h++; }
        m->lost[k] = h ? (float)(lost / h) : 0;
        if (c) { qsort(o, (size_t)c, sizeof *o, whole); m->low[k] = (float)o[c / 10]; } else m->low[k] = INFINITY;
    }
    free(o);
}

// ---- what the network is shown ------------------------------------------------------------
static int group_of(int j) {   // of an input
    if (j < PLAY_ALWAYS) return 0;
    if (j >= MISSED_AT) return PLAY_USES_MISSED;
    j = (j - PLAY_ALWAYS) % KIND_IN; return j < PLAY_RATED ? PLAY_USES_RATED : j < PLAY_BODY ? PLAY_USES_SIDES : j < PLAY_PARTS ? PLAY_USES_BODY : j < PLAY_PARTS + PLAY_DID ? PLAY_USES_DID : PLAY_USES_ROUND;
}
static void raw(const PlayLine *man, const PlayLine *before, double trust, float *v) {   // as the game has it; NAN: not known
    memcpy(v, man->part, sizeof man->part); for (int j = 0; j < PLAY_DID; j++) v[PLAY_PARTS + j] = before && trust > 0 ? before->did[j] : NAN; memcpy(v + PLAY_PARTS + PLAY_DID, man->round, sizeof man->round);
}
static void features(const PlayModel *m, const PlayLine *l, int n, const PlayLine *man, float *x) {
    double one = 0, t1 = 0, two = 0, t2 = 0, p, t; const PlayLine *before = NULL;
    for (int i = 0; i < n; i++) {
        int back = man->season - l[i].season; if (l[i].id != man->id || back < 1 || back > 2 || !above(m, NULL, &l[i], &p, &t)) continue;
        if (back == 1) { one = p * t; t1 = t; before = &l[i]; } else { two = p * t; t2 = t; }
    }
    int pos = man->pos; memset(x, 0, sizeof *x * PLAY_IN);
    x[0] = (float)((man->age - 27) / 5.); x[1] = (float)((man->ovr - 50) / 10.); x[2] = (float)((man->pot - man->ovr) / 10.);
    x[3] = pos == 2 || pos == 4 || pos == 6 || pos == 8; x[4] = pos == 11; x[5] = pos == 12;   // up the middle, starters, relievers; the rest: corners
    int k = kind_of(pos), at = PLAY_ALWAYS + (k ? KIND_IN : 0); float v[KIND_IN]; raw(man, before, t1, v);
    for (int j = 0; j < KIND_IN; j++) if (m->sd[k][j] > 0 && isfinite(v[j])) {
        double z = fmax(-3, fmin(3, (v[j] - m->mean[k][j]) / m->sd[k][j])); if (j >= PLAY_PARTS && j < PLAY_PARTS + PLAY_DID) z *= 2 * t1;   // a few games say little; an average man's season counts whole
        x[at + j] = (float)z;
    }
    for (int j = 0; j < 2; j++) if (m->sd[k][KIND_IN + j] > 0 && isfinite(man->missed[1 + j])) x[MISSED_AT + j] = (float)((man->missed[1 + j] - m->mean[k][KIND_IN + j]) / m->sd[k][KIND_IN + j]);
    x[6] = (float)(one / 10); x[7] = (float)t1; x[8] = (float)(two / 10); x[9] = (float)t2;
}
static void scales(PlayModel *m, const PlayLine *l, int n) {   // l by man, from every save: a year's batted balls are told by the season after it, but their scale is that of all seasons
    static _Thread_local double s[PLAY_KINDS][KIND_IN + 2], q[PLAY_KINDS][KIND_IN + 2]; static _Thread_local int c[PLAY_KINDS][KIND_IN + 2]; memset(s, 0, sizeof s); memset(q, 0, sizeof q); memset(c, 0, sizeof c);
    for (int i = 0; i < n; i++) if (l[i].pos >= 2 && l[i].pos < POSITIONS && l[i].ovr > 0) {
        float v[KIND_IN + 2]; raw(&l[i], usable(&l[i]) ? &l[i] : NULL, 1, v); v[KIND_IN] = l[i].missed[1]; v[KIND_IN + 1] = l[i].missed[2]; int k = kind_of(l[i].pos);
        for (int j = 0; j < KIND_IN + 2; j++) if (isfinite(v[j])) { s[k][j] += v[j]; q[k][j] += (double)v[j] * v[j]; c[k][j]++; }
    }
    for (int k = 0; k < PLAY_KINDS; k++) for (int j = 0; j < KIND_IN + 2; j++) if (c[k][j]) { double a = s[k][j] / c[k][j], var = q[k][j] / c[k][j] - a * a; m->mean[k][j] = (float)a; m->sd[k][j] = var > 1e-9 * (a * a + 1e-9) ? (float)sqrt(var) : 0; }
}
static int rows_of(const PlayModel *m, const PlayLine *l, int n, bool health, Row *out) {   // l by man
    int c = 0;
    for (int i = 0, e; i < n; i = e) {
        e = i; while (e < n && l[e].id == l[i].id) e++;
        for (int j = i; j < e; j++) {
            double p, t; Row *r = &out[c]; if (health ? !lived(&l[j]) : !above(m, NULL, &l[j], &p, &t)) continue;
            c++; features(m, l + i, e - i, &l[j], r->x); r->y = health ? l[j].missed[0] - m->lost[kind_of(l[j].pos)] : (float)p; r->w = health ? 1 : (float)t; r->id = l[j].id; r->season = l[j].season;
        }
    }
    return c;
}
static int look(int uses, const float *x, float *out) { int c = 0; for (int j = 0; j < PLAY_IN; j++) { int g = group_of(j); if (!g || g & uses) out[c++] = x[j]; } return c; }   // only what it uses, side by side

// ---- the network ---------------------------------------------------------------------------
static float ask(const PlayNet *q, const float *x, int in, float *h) {   // by input, so that a whole layer goes in one step
    float z[PLAY_H], o = q->bb; memcpy(z, q->ab, sizeof z); for (int j = 0; j < in; j++) { float v = x[j]; if (v != 0) for (int i = 0; i < PLAY_H; i++) z[i] += q->a[j][i] * v; }
    for (int i = 0; i < PLAY_H; i++) { h[i] = tanhf(z[i]); o += q->b[i] * h[i]; } return o;
}
static double says(const PlayNet *q, const float *x, int in) { float h[PLAY_H]; double s = 0; for (int k = 0; k < PLAY_NETS; k++) s += ask(&q[k], x, in, h); return s / PLAY_NETS; }
static unsigned roll(unsigned *s) { *s ^= *s << 13; *s ^= *s >> 17; return *s ^= *s << 5; }
static void teach(PlayNet *q, const Row *r, const float *x, int in, const int *use, int n, float scale, float hold, unsigned seed) {   // x: in of them a row. Adam on the weighted squared error; hold: what a weight costs
    enum { P = sizeof(PlayNet) / sizeof(float) }; float *w = (float *)q; static _Thread_local float m1[P], m2[P], g[P]; unsigned s = seed * 2654435761u | 1;
    memset(m1, 0, sizeof m1); memset(m2, 0, sizeof m2); memset(q, 0, sizeof *q);
    for (int i = 0; i < PLAY_H; i++) for (int j = 0; j < in; j++) q->a[j][i] = (float)((roll(&s) % 2001 / 1000. - 1) / sqrt(in));
    PlayNet *G = (PlayNet *)g; int *order = malloc(sizeof *order * (size_t)n); if (!order) return; memcpy(order, use, sizeof *order * (size_t)n); double c1 = 1, c2 = 1; int epochs = n > ENOUGH ? (int)fmax(EPOCHS_LEAST, (double)EPOCHS * ENOUGH / n) : EPOCHS;
    for (int e = 0; e < epochs; e++) {
        for (int i = n - 1; i > 0; i--) { int j = (int)(roll(&s) % (unsigned)(i + 1)), t = order[i]; order[i] = order[j]; order[j] = t; }
        float step = .004f * (float)(1 - e / (double)epochs);
        for (int i = 0; i < n; i += BATCH) {
            int b = n - i < BATCH ? n - i : BATCH; float sum = 0, h[PLAY_H]; memset(g, 0, sizeof g);
            for (int k = 0; k < b; k++) {
                const Row *a = &r[order[i + k]]; const float *in_x = x + (size_t)order[i + k] * (size_t)in; float d = (ask(q, in_x, in, h) - a->y / scale) * a->w; sum += a->w; G->bb += d; float z[PLAY_H];
                for (int u = 0; u < PLAY_H; u++) { G->b[u] += d * h[u]; z[u] = d * q->b[u] * (1 - h[u] * h[u]); G->ab[u] += z[u]; }
                for (int j = 0; j < in; j++) { float v = in_x[j]; if (v != 0) for (int u = 0; u < PLAY_H; u++) G->a[j][u] += z[u] * v; }
            }
            if (sum <= 0) continue;
            c1 *= .9; c2 *= .999; float u1 = (float)(1 / (1 - c1)), u2 = (float)(1 / (1 - c2));
            for (int k = 0; k < P; k = k + 1 == in * PLAY_H ? PLAY_IN * PLAY_H : k + 1) { float d = g[k] / sum + hold * w[k]; m1[k] = .9f * m1[k] + .1f * d; m2[k] = .999f * m2[k] + .001f * d * d; w[k] -= step * m1[k] * u1 / (sqrtf(m2[k] * u2) + 1e-8f); }
        }
    }
    free(order);
}
static double loss(const Row *r, double said) { return r->w * (r->y - said) * (r->y - said); }
static bool better(const Row *r, const double *a, const double *b, int n, double errors) {   // b foretells them better than a by more than so many standard errors; r by man: his seasons go together
    double gain = 0, var = 0; int men = 0; for (int i = 0, e; i < n; i = e) { double d = 0; for (e = i; e < n && r[e].id == r[i].id; e++) d += loss(&r[e], a ? a[e] : 0) - loss(&r[e], b[e]); gain += d; var += d * d; men++; }
    return men && gain > errors * sqrt(fmax(0, var - gain * gain / men)) && gain > 0;
}
static unsigned fold(int id) { return (unsigned)id * 2654435761u >> 16 & (FOLDS - 1); }
typedef struct { const Row *r; int n; float *x; int *use; float scale, hold; } Lesson;
static int pack(const Lesson *t, int uses) { int in = 0; for (int i = 0; i < t->n; i++) in = look(uses, t->r[i].x, t->x + (size_t)i * (size_t)in); return in; }
static void trial(const Lesson *t, int uses, double *said) {   // every man foretold by networks that were not shown him
    static _Thread_local PlayNet q[PLAY_NETS]; int in = pack(t, uses);
    for (int f = 0; f < FOLDS; f++) {
        int m = 0; for (int i = 0; i < t->n; i++) if (fold(t->r[i].id) != (unsigned)f) t->use[m++] = i;
        for (int a = 0; a < PLAY_NETS; a++) teach(&q[a], t->r, t->x, in, t->use, m, t->scale, t->hold, (unsigned)(a + 1));
        for (int i = 0; i < t->n; i++) if (fold(t->r[i].id) == (unsigned)f) said[i] = says(q, t->x + (size_t)i * (size_t)in, in) * t->scale;
    }
}
static bool make_up(PlayMind *m, const Row *r, int n, int uses, const int *more, int nmore) {   // r by man, own first; more: groups tried one after the other, each kept if it helps
    *m = (PlayMind){ .uses = uses }; double ww = 0, yy = 0; for (int i = 0; i < n; i++) { ww += r[i].w; yy += r[i].w * r[i].y * r[i].y; }
    if (n < PLAY_LEAST || ww <= 0) return false;
    m->plain = m->taught = m->scale = (float)sqrt(yy / ww); if (!(m->scale > 0)) return false;
    Lesson t = { r, n, malloc(sizeof(float) * (size_t)n * PLAY_IN), malloc(sizeof(int) * (size_t)n), m->scale, 0 }; double *said = calloc((size_t)n, sizeof *said), *with = calloc((size_t)n, sizeof *with), *best = calloc((size_t)n, sizeof *best); bool ok = t.x && t.use && said && with && best;
    if (ok) {
        static const float holds[] = { 1e-3f, 3e-2f }; float hold = 0;   // on a short rein too: where luck is most of it a free net learns the luck
        for (int h = 0; h < 2; h++) {
            t.hold = holds[h]; int u = uses; trial(&t, u, said); for (int i = 0; i < nmore; i++) { trial(&t, u | more[i], with); if (better(r, said, with, n, 2)) { u |= more[i]; double *s = said; said = with; with = s; } }
            double py = 0, pp = 0, left = 0; for (int i = 0; i < n; i++) { py += r[i].w * said[i] * r[i].y; pp += r[i].w * said[i] * said[i]; }
            double a = pp > 0 ? fmax(0, fmin(1, py / pp)) : 0; for (int i = 0; i < n; i++) { said[i] *= a; left += loss(&r[i], said[i]); }
            if (!h) m->uses = u;
            if (!(a > 0 && better(r, NULL, said, n, 3)) || (hold > 0 && !better(r, best, said, n, 2))) continue;   // three: this is asked every winter
            hold = t.hold; m->uses = u; m->share = (float)a; m->taught = (float)sqrt(left / ww); double *s = best; best = said; said = s;
        }
        if (hold > 0) {
            int in = pack(&t, m->uses); for (int i = 0; i < n; i++) t.use[i] = i;
            for (int q = 0; q < PLAY_NETS; q++) teach(&m->net[q], r, t.x, in, t.use, n, m->scale, hold, (unsigned)(q + 1));
        }
    }
    free(t.x); free(t.use); free(said); free(with); free(best); return ok;
}
static double word(const PlayMind *m, const float *x) { float v[PLAY_IN]; int in = look(m->uses, x, v); return m->share * says(m->net, v, in) * m->scale; }
bool play_learn(const PlayLine *own, int n, const PlayLine *other, int k, PlayModel *out) {
    memset(out, 0, sizeof *out); out->own = n; out->other = k; if (n < 0 || k < 0) return false;
    int all = n + k; PlayLine *l = malloc(sizeof *l * (size_t)(all + 1)); Row *r = malloc(sizeof *r * (size_t)(all + 1)); PlayModel *kin = calloc(1, sizeof *kin); bool ok = false;
    if (!l || !r || !kin) goto end;
    if (n) memcpy(l, own, sizeof *l * (size_t)n); if (k) memcpy(l + n, other, sizeof *l * (size_t)k);
    qsort(l, (size_t)n, sizeof *l, by_season); qsort(l + n, (size_t)k, sizeof *l, by_season); for (int i = 0; i < n; i++) out->seasons += !i || l[i].season != l[i - 1].season;
    if (all < PLAY_LEAST) goto end;
    regulars(l, all, out->regular); *kin = *out; worth(out, l, n); worth(kin, l + n, k);
    for (int i = 0; i < PLAY_KINDS; i++) { if (out->slope[i] <= 0) out->slope[i] = kin->slope[i]; if (kin->slope[i] <= 0) kin->slope[i] = out->slope[i]; }
    bases(out, l, n); bases(kin, l + n, k); ranges(out, l, all); scales(out, l, all); memcpy(kin->mean, out->mean, sizeof out->mean); memcpy(kin->sd, out->sd, sizeof out->sd); memcpy(kin->lost, out->lost, sizeof out->lost);
    luck(n >= k ? out : kin, n >= k ? l : l + n, n >= k ? n : k); if (n >= k) memcpy(kin->noise, out->noise, sizeof out->noise); else memcpy(out->noise, kin->noise, sizeof out->noise);
    qsort(l, (size_t)n, sizeof *l, by_man); qsort(l + n, (size_t)k, sizeof *l, by_man);
    static const int plays[] = { PLAY_USES_SIDES, PLAY_USES_BODY, PLAY_USES_DID, PLAY_USES_ROUND, PLAY_USES_MISSED }, lasts[] = { PLAY_USES_BODY, PLAY_USES_RATED, PLAY_USES_SIDES, PLAY_USES_DID };
    int c = rows_of(out, l, n, false, r); c += rows_of(kin, l + n, k, false, r + c); ok = make_up(&out->edge, r, c, PLAY_USES_RATED, plays, 5);
    c = rows_of(out, l, n, true, r); c += rows_of(kin, l + n, k, true, r + c); make_up(&out->well, r, c, PLAY_USES_MISSED, lasts, 4);
end: free(l); free(r); free(kin); return ok;
}
double play_edge(const PlayModel *m, const PlayLine *l, int n, const PlayLine *man) {
    if (m->share <= 0 || man->pos < 2 || man->pos >= POSITIONS || m->slope[kind_of(man->pos)] <= 0 || man->ovr < m->low[kind_of(man->pos)]) return 0;
    float x[PLAY_IN]; features(m, l, n, man, x); return word(&m->edge, x);
}
static double will_miss(const PlayModel *m, const PlayLine *l, int n, const PlayLine *man) { float x[PLAY_IN]; features(m, l, n, man, x); return fmax(0, fmin(1, m->lost[kind_of(man->pos)] + word(&m->well, x))); }
double play_health(const PlayModel *m, const PlayLine *l, int n, const PlayLine *man) {
    if (m->well.share <= 0 || man->pos < 2 || man->pos >= POSITIONS || man->ovr < m->low[kind_of(man->pos)] || m->lost[kind_of(man->pos)] >= 1) return 1;
    return (1 - will_miss(m, l, n, man)) / (1 - m->lost[kind_of(man->pos)]);
}
bool play_judge(const PlayModel *m, const PlayLine *lines, int n, int season, PlayYear *out) {
    PlayLine *l = malloc(sizeof *l * (size_t)(n > 0 ? n : 1)); if (!l) return false;
    int c = 0; for (int i = 0; i < n; i++) if (lines[i].season == season) l[c++] = lines[i];
    PlayBase now; season_base(m, l, c, &now); int past = c; for (int i = 0; i < n; i++) if (lines[i].season < season && lines[i].season >= season - 2) l[past++] = lines[i];
    qsort(l + c, (size_t)(past - c), sizeof *l, by_man); double ww = 0, a = 0, b = 0, ha = 0, hb = 0, p, t; int men = 0, whole_men = 0;
    for (int i = 0; i < c; i++) {
        int lo = c, hi = past; while (lo < hi) { int mid = (lo + hi) / 2; if (l[mid].id < l[i].id) lo = mid + 1; else hi = mid; }
        int e = lo; while (e < past && l[e].id == l[i].id) e++;
        if (above(m, &now, &l[i], &p, &t)) { double d = p - play_edge(m, l + lo, e - lo, &l[i]); ww += t; a += t * p * p; b += t * d * d; men++; }
        if (lived(&l[i])) { double mean = m->lost[kind_of(l[i].pos)], d = l[i].missed[0] - mean, g = l[i].missed[0] - (m->well.share > 0 ? will_miss(m, l + lo, e - lo, &l[i]) : mean); ha += d * d; hb += g * g; whole_men++; }
    }
    free(l); if (!men) return false;
    *out = (PlayYear){ season, men, (float)sqrt(a / ww), (float)sqrt(b / ww), whole_men ? (float)sqrt(ha / whole_men) : 0, whole_men ? (float)sqrt(hb / whole_men) : 0 }; return true;
}
