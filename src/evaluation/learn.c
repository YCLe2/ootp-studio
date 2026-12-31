#include "learn.h"
#include <stdlib.h>
#include <string.h>
#pragma clang fp reassociate(on) contract(fast)

enum { BATCH = 256, STEPS = 4000, MANY = 8, FOLDS = 4, LEAST = 2000, STEP_TRIES = 4 };   // MANY: one in so many of the players who hardly matter is kept
static const float UNIT = 3;                 // rating points a network's output of 1 stands for
typedef struct { float x[NET_IN], y[NET_OUT], gate; bool matters; } Row;
typedef struct { Row *row; int n, cap; } Rows;
struct LearnPool { bool brief; DevFit fit; double pairs; Rows rows; };

// ---- the network ------------------------------------------------------------------------------
static double gate_of(const struct DevNet *n, double now, double pot) { return 1 / (1 + exp(-fmax(now - n->cut_now, pot - n->cut_pot) / 1.5)); }
static void look(const DevFit *fit, double age, double now, double pot, const Dev *dv, float *x) {
    double turns = dv->known ? dv->aging_age : fit->aging_mean, gap = pot - now;
    x[0] = (float)((age - 25) / 6); x[1] = (float)((now - 45) / 12); x[2] = (float)((pot - 50) / 12); x[3] = (float)(gap / 10); x[4] = (float)((age - turns) / 6);
    x[5] = (float)((dev_speed(fit, dv) - 1) * 2); x[6] = age >= turns; x[7] = gap > 0; x[8] = (float)fmin(1, (now - 25) / 10);
}
static inline float bend(float v) { return v > 0 ? v : .01f * v; }
static void think(const Net *n, const float *x, float *h1, float *h2, float *o) {
    memcpy(h1, n->ab, sizeof n->ab); for (int j = 0; j < NET_IN; j++) for (int i = 0; i < NET_H; i++) h1[i] += n->a[j][i] * x[j];
    for (int i = 0; i < NET_H; i++) h1[i] = bend(h1[i]);
    memcpy(h2, n->bb, sizeof n->bb); for (int j = 0; j < NET_H; j++) for (int i = 0; i < NET_H; i++) h2[i] += n->b[j][i] * h1[j];
    for (int i = 0; i < NET_H; i++) h2[i] = bend(h2[i]);
    memcpy(o, n->cb, sizeof n->cb); for (int j = 0; j < NET_H; j++) for (int i = 0; i < NET_OUT; i++) o[i] += n->c[j][i] * h2[j];
}
static void word(const struct DevNet *n, const float *x, float *o) {
    float h1[NET_H], h2[NET_H], r[NET_OUT]; memset(o, 0, sizeof(float) * NET_OUT);
    for (int k = 0; k < NETS; k++) { think(&n->net[k], x, h1, h2, r); for (int i = 0; i < NET_OUT; i++) o[i] += r[i] / NETS; }
}
void net_year(const struct DevNet *n, const DevFit *fit, double now, double pot, double age, const Dev *dv, double *dg, double *dp) {
    double say = n->share * gate_of(n, now, pot); if (say < .01) return;
    float x[NET_IN], o[NET_OUT]; look(fit, age, now, pot, dv, x); word(n, x, o);
    *dg += say * UNIT * o[0]; *dp += say * UNIT * o[1];
}
typedef struct { uint32_t s; } Dice;
static uint32_t roll(Dice *d) { d->s ^= d->s << 13; d->s ^= d->s >> 17; d->s ^= d->s << 5; return d->s; }
static float bell(Dice *d) { double u = (roll(d) + 1.0) / 4294967297.0, v = roll(d) / 4294967296.0; return (float)(sqrt(-2 * log(u)) * cos(2 * M_PI * v)); }

// Adam on squared error, the pace falling to nothing by a cosine. A quarter of each batch comes from anyone, a quarter from this
// save's players who matter, the rest from everybody's who matter.
static bool teach(Net *n, const Row *R, int nr, const int *star, int own, int stars, uint32_t seed) {
    enum { NP = sizeof(Net) / sizeof(float) };
    Net *work = calloc(3, sizeof *work); if (!work) return false;
    Net *g = work; float *w = (float *)n, *G = (float *)g, *M = (float *)(work + 1), *V = (float *)(work + 2); Dice d = { seed };
    memset(n, 0, sizeof *n);   // the last layer starts at nothing: at first the curves alone speak
    for (int j = 0; j < NET_IN; j++) for (int i = 0; i < NET_H; i++) n->a[j][i] = bell(&d) * sqrtf(2.f / NET_IN);
    for (int j = 0; j < NET_H; j++) for (int i = 0; i < NET_H; i++) n->b[j][i] = bell(&d) * sqrtf(2.f / NET_H);
    float b1 = 1, b2 = 1;
    for (int t = 0; t < STEPS; t++) {
        memset(g, 0, sizeof *g);
        for (int k = 0; k < BATCH; k++) {
            int part = k & 3; const Row *r = &R[!part || !stars ? (int)(roll(&d) % (uint32_t)nr) : star[roll(&d) % (uint32_t)(part == 1 && own ? own : stars)]];
            float h1[NET_H], h2[NET_H], o[NET_OUT], e[NET_OUT], e2[NET_H] = { 0 }, e1[NET_H] = { 0 }; think(n, r->x, h1, h2, o);
            for (int i = 0; i < NET_OUT; i++) { e[i] = (o[i] - r->y[i]) / BATCH; g->cb[i] += e[i]; }
            for (int j = 0; j < NET_H; j++) { for (int i = 0; i < NET_OUT; i++) { g->c[j][i] += e[i] * h2[j]; e2[j] += e[i] * n->c[j][i]; } if (h2[j] < 0) e2[j] *= .01f; }
            for (int i = 0; i < NET_H; i++) g->bb[i] += e2[i];
            for (int j = 0; j < NET_H; j++) { float s = 0; for (int i = 0; i < NET_H; i++) { g->b[j][i] += e2[i] * h1[j]; s += e2[i] * n->b[j][i]; } e1[j] = h1[j] < 0 ? .01f * s : s; }
            for (int i = 0; i < NET_H; i++) g->ab[i] += e1[i];
            for (int j = 0; j < NET_IN; j++) for (int i = 0; i < NET_H; i++) g->a[j][i] += e1[i] * r->x[j];
        }
        b1 *= .9f; b2 *= .999f; float pace = .001f * (1 + cosf((float)M_PI * t / STEPS)), u1 = 1 / (1 - b1), u2 = 1 / (1 - b2);
        for (int i = 0; i < NP; i++) { M[i] = .9f * M[i] + .1f * G[i]; V[i] = .999f * V[i] + .001f * G[i] * G[i]; w[i] -= pace * M[i] * u1 / (sqrtf(V[i] * u2) + 1e-8f); }
    }
    free(work); return true;
}

// ---- what is learned from ------------------------------------------------------------------------
enum { ALL, SEEN, UNSEEN };                  // everybody; all but one player in FOLDS; only him
static bool part(int id, int fold) { bool held = ((uint32_t)id * 2654435761u >> 16) % FOLDS == 0; return fold == ALL || (fold == UNSEEN) == held; }
static bool room(Rows *r) {
    if (r->n < r->cap) return true;
    int cap = r->cap ? r->cap * 2 : 8192; Row *p = realloc(r->row, (size_t)cap * sizeof *p); if (!p) return false;
    r->row = p; r->cap = cap; return true;
}
typedef struct { const Ratings *h; int from, season, (*retired)(int); struct DevNet cut; } Notes;
static bool counts(const Notes *N, const Snap *x, const Snap *y, double *t) {
    if (x->season < N->from || y->season > N->season || !ratings_interval(x, y, t)) return false;
    int left = N->retired ? N->retired(x->id) : 0; return !left || left > y->season;
}
// Each year of change, less what the curves say it should have been.
static void gather(Rows *R, const Notes *N, const DevFit *fit, int fold) {
    for (int i = 0; i + 1 < N->h->count; i++) {
        const Snap *x = N->h->rows + i, *y = x + 1; double t; bool matters = x->ovr >= N->cut.cut_now || x->pot >= N->cut.cut_pot;
        if (!part(x->id, fold) || (!matters && x->id % MANY) || !counts(N, x, y, &t) || !room(R)) continue;
        Row *r = &R->row[R->n++]; Dev dv = { 0, x->aging, x->spd, 0, x->known != 0 }; double gap = x->pot - x->ovr; DevC c = dev_c(fit, dev_age_ix(fit, x->age, &dv), x->ovr);
        look(fit, x->age, x->ovr, x->pot, &dv, r->x); r->matters = matters; r->gate = (float)gate_of(&N->cut, x->ovr, x->pot);
        r->y[0] = (float)((y->ovr - x->ovr) / t - (c.a + c.r * dev_speed(fit, &dv) * gap)) / UNIT; r->y[1] = (float)((y->pot - x->pot) / t - (c.b + c.q * gap)) / UNIT;
    }
}
static double off(const Rows *R, const struct DevNet *net, double share) {   // on the players who matter
    double e = 0; int n = 0;
    for (int i = 0; i < R->n; i++) if (R->row[i].matters) { float o[NET_OUT] = { 0 }; if (share > 0) word(net, R->row[i].x, o); double d = R->row[i].y[0] - share * R->row[i].gate * o[0]; e += d * d; n++; }
    return n ? UNIT * sqrt(e / n) : NAN;
}
// The players who matter: the best twentieth by what they are and by what they may become.
static int top(const Ratings *h, int from, bool pot) {
    int seen[101] = { 0 }, n = 0; for (int i = 0; i < h->count; i++) if (h->rows[i].season >= from) { seen[pot ? h->rows[i].pot : h->rows[i].ovr]++; n++; }
    int up = 0, v = 100; while (v > 0 && (up += seen[v]) < n / 20) v--;
    return v;
}
static Notes notes_of(const Ratings *h, int season, int (*retired)(int)) { int from = ratings_start(h, season); return (Notes){ h, from, season, retired, { .cut_now = top(h, from, false), .cut_pot = top(h, from, true) } }; }
static bool curve(DevFit *fit, const Notes *N, int fold) {
    if (fold == ALL) { ratings_fit(fit, N->h, N->season, N->retired); return fit->ok; }
    Ratings some = { malloc(sizeof(Snap) * (size_t)(N->h->count + 1)), 0, false, 0 }; if (!some.rows) return false;
    for (int i = 0; i < N->h->count; i++) if (part(N->h->rows[i].id, fold)) some.rows[some.count++] = N->h->rows[i];
    ratings_fit(fit, &some, N->season, N->retired); free(some.rows); return fit->ok;
}
static DevFit blend(const DevFit *own, const DevFit *others, double w) {   // the clock's means stay this save's
    if (!others->ok) return *own;
    if (!own->ok) { DevFit f = *others; f.aging_mean = own->aging_mean; f.spd_mean = own->spd_mean; f.pairs = 0; return f; }
    DevFit f = *own; if (w <= 0) return f;
    for (int a = 0; a <= DA_HI; a++) for (int l = 0; l < DL_N; l++) {
        DevC *p = &f.c[a][l]; DevC q = dev_c(others, a, f.lo + (l + .5) * DL_W);
        p->a += w * (q.a - p->a); p->r += w * (q.r - p->r); p->b += w * (q.b - p->b); p->q += w * (q.q - p->q); p->u += w * (q.u - p->u); p->v += w * (q.v - p->v);
    }
    return f;
}
LearnPool *learn_pool(void) { return calloc(1, sizeof(LearnPool)); }
void learn_free(LearnPool *p) { if (p) free(p->rows.row); free(p); }
// Another save's notes say nothing of who retired, but a retired player's ratings stop moving (in the long notes one good
// player in eight stands still for a year in his twenties, two in three past forty): a player past his peak is followed
// only up to the first year in which neither of his ratings moved.
static Ratings working(const Ratings *h) {
    enum { PEAK = 30 };   // where his own ageing clock is not known
    Ratings w = { malloc(sizeof(Snap) * (size_t)(h->count + 1)), 0, false, 0 }; bool gone = false;
    for (int i = 0; w.rows && i < h->count; i++) {
        const Snap *x = h->rows + i, *was = i && x[-1].id == x->id ? x - 1 : NULL; if (!was) gone = false;
        gone |= was && was->age >= (was->known && was->aging > 0 ? fmin(PEAK, was->aging) : PEAK) && was->ovr == x->ovr && was->pot == x->pot;
        if (!gone && x->age <= DA_HI) w.rows[w.count++] = *x;   // older ones, nearly all retired, would count as the last age of the curves
    }
    return w;
}
bool learn_add(LearnPool *p, const Ratings *other) {
    int last = 0, first = 0; for (int i = 0; i < other->count; i++) { int s = other->rows[i].season; if (s > last) last = s; }
    if (!p || !last) return false;
    first = last; int from = ratings_start(other, last); for (int i = 0; i < other->count; i++) { int s = other->rows[i].season; if (s >= from && s < first) first = s; }
    bool brief = last - first < 2; if (brief && p->pairs > 0) return false;       // a single year of change cannot be told from an edited roster: only for want of better
    Ratings w = working(other); Notes N = notes_of(&w, last, NULL); DevFit f; if (!w.rows || !curve(&f, &N, ALL)) { free(w.rows); return false; }
    if (p->brief) { p->pairs = 0; p->rows.n = 0; p->fit = (DevFit){ 0 }; }
    p->brief = brief; p->pairs += f.pairs; DevFit was = p->fit; p->fit = was.ok ? blend(&was, &f, f.pairs / p->pairs) : f;
    gather(&p->rows, &N, &f, ALL); free(w.rows); return !brief;
}

// ---- how wide a forecast has to be ----------------------------------------------------------------
static int up(const void *a, const void *b) { float x = *(const float *)a, y = *(const float *)b; return (x > y) - (x < y); }
static void widths(DevFit *fit, const Notes *N, int fold) {
    float *miss = malloc(sizeof(float) * (size_t)(N->h->count + 1)); if (!miss) return;
    for (int k = 1; k <= WIDE_YEARS; k++) {
        int n = 0; fit->wide[k] = k > 1 ? fit->wide[k - 1] : 1;
        for (int i = 0; i + k < N->h->count; i++) {
            const Snap *x = N->h->rows + i, *y = x; if (x->season < N->from || !part(x->id, fold) || !(x->ovr >= N->cut.cut_now || x->pot >= N->cut.cut_pot)) continue;
            for (int j = 1; j <= k; j++) if (x[j].id == x->id && x[j].season == x->season + k) y = x + j;
            double t = (y->day - x->day) / 365.25; if (y == x || y->season > N->season || fabs(t - k) > .5 || abs(y->age - x->age - k) > 1) continue;
            int left = N->retired ? N->retired(x->id) : 0; if (left && left <= y->season) continue;
            Dev dv = { 0, x->aging, x->spd, 0, x->known != 0 }; Cand c = { .ovr0 = x->ovr, .pot0 = x->pot, .age = x->age, .dv = dv };
            DevFit plain = *fit; memset(plain.wide, 0, sizeof plain.wide);
            double sd = sd_at(&plain, &c, t); if (sd > 0) miss[n++] = (float)(fabs(y->ovr - proj_d(fit, x->ovr, x->pot, x->age, t, &dv)) / sd);
        }
        if (n < DEV_MIN * 4) continue;
        qsort(miss, (size_t)n, sizeof *miss, up); fit->wide[k] = (float)fmax(1, miss[n * 4 / 5] / 1.2816);   // 80% of a bell curve lies within 1.2816 deviations; never narrower than the curves say, the seasons to come hold more surprises than the ones judged on
    }
    fit->wide[0] = 1; free(miss);
}

static bool study(struct DevNet *net, const Rows *own, const LearnPool *P, int turn) {
    int other = P ? P->rows.n : 0, n = own->n + other, no = 0, stars = 0; if (n < LEAST) return false;
    Row *R = malloc(sizeof *R * (size_t)n); int *star = malloc(sizeof *star * (size_t)n); bool ok = R && star;
    if (ok) {
        if (own->n) memcpy(R, own->row, sizeof *R * (size_t)own->n);
        if (other) memcpy(R + own->n, P->rows.row, sizeof *R * (size_t)other);
        for (int i = 0; i < n; i++) { if (i == own->n) no = stars; if (R[i].matters) star[stars++] = i; }
        if (!other) no = stars;
        for (int k = 0; ok && k < NETS; k++) ok = teach(&net->net[k], R, n, star, no, stars, 7u + (uint32_t)(turn * NETS + k));
    }
    free(R); free(star); return ok;
}
bool learn_growth(DevFit *fit, struct DevNet *net, LearnNote *note, const LearnPool *P, const Ratings *own, int season, int (*retired)(int)) {
    static const DevFit none; const DevFit *others = P ? &P->fit : &none; *note = (LearnNote){ .other = P ? P->rows.n : 0 }; memset(net, 0, sizeof *net);
    Notes N = notes_of(own, season, retired); net->cut_now = N.cut.cut_now; net->cut_pot = N.cut.cut_pot;
    DevFit seen, f; Rows R = { 0 }, H = { 0 }; bool mine = curve(&seen, &N, SEEN);
    if (mine) {   // how much of the others' curve helps with players this save's curve has not seen
        double best = INFINITY;
        for (int k = 0; k <= STEP_TRIES && (!k || others->ok); k++) {
            f = blend(&seen, others, (double)k / STEP_TRIES); H.n = 0; gather(&H, &N, &f, UNSEEN); double e = off(&H, net, 0);
            if (!k) note->plain = e;
            if (e < best) { best = e; note->blend = (double)k / STEP_TRIES; }
        }
        note->blended = note->taught = best; for (int i = 0; i < H.n; i++) note->unseen += H.row[i].matters;
        f = blend(&seen, others, note->blend); gather(&R, &N, &f, SEEN); H.n = 0; gather(&H, &N, &f, UNSEEN);
        if (note->unseen >= DEV_MIN && study(net, &R, P, 0))
            for (int k = 1; k <= STEP_TRIES; k++) { double e = off(&H, net, (double)k / STEP_TRIES); if (e < note->taught) { note->taught = e; note->share = (double)k / STEP_TRIES; } }
        net->share = (float)note->share; f.net = note->share > 0 ? net : NULL; widths(&f, &N, UNSEEN);
    }
    DevFit all; bool ok = curve(&all, &N, ALL); if (!ok && !others->ok) { *fit = all; free(R.row); free(H.row); return false; }
    float wide[WIDE_YEARS + 1] = { 0 }; if (mine) memcpy(wide, f.wide, sizeof wide);
    if (!mine) note->blend = 1;   // nothing of its own to go by yet: the others' curve
    f = blend(&all, others, note->blend); memcpy(f.wide, wide, sizeof wide); if (ok) { f.ent_ok = all.ent_ok; f.ent_n = all.ent_n; memcpy(f.ent, all.ent, sizeof f.ent); }
    R.n = 0; if (ok) gather(&R, &N, &f, ALL);
    note->own = all.ok ? all.pairs : 0; f.net = NULL;
    if (note->share > 0) { if (study(net, &R, P, 1)) f.net = net; else note->share = net->share = 0; }
    *fit = f; free(R.row); free(H.row); return true;
}
