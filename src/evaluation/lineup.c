#include "lineup.h"
#include <stdlib.h>
#include <string.h>

static int cmp_desc_f(const void *a, const void *b) { float d = ((const float *)b)[0] - ((const float *)a)[0]; return d > 0 ? 1 : d < 0 ? -1 : 0; }

// The nine worth the most together (the Hungarian method, a row a slot): filled slot by slot, one more good
// man could leave a worse nine than before. occ[s]: his place in h, -1 when nobody can play there.
static double at_spot(WarScale w, const ManWorth *known, const Cand *B, int id, int s, int k) { return known ? known[id].at[s][k] : war_e(w, B[id].v[s][k], B[id].sd[k]); }
static double off_bench(const LineupModel *m, const Cand *c, int k) {
    float top = -1; for (int s = 0; s < 9; s++) if (c->v[s][k] > top) top = c->v[s][k];
    return top < 0 ? 0 : fmax(0, war_of(m->hit, top));
}
static void best_nine(const LineupModel *m, const ManWorth *known, const Cand *B, const int *h, int nh, int k, int occ[9]) {
    enum { COLS = 800 + 9 + 1 };
    static _Thread_local double cost[9][COLS]; double u[10] = { 0 }, v[COLS] = { 0 }; int row[COLS] = { 0 }, way[COLS]; int n = nh + 9;   // the last nine: the slot left empty
    double off[COLS];   // what he is worth coming off the bench: of two nines worth the same, the one that leaves the better bench
    for (int j = 0; j < nh; j++) off[j] = known ? known[h[j]].off[k] : off_bench(m, &B[h[j]], k);
    for (int s = 0; s < 9; s++) for (int j = 0; j < n; j++) {
        float r = j < nh ? B[h[j]].v[s][k] : -1;
        cost[s][j] = j >= nh ? 0 : r < 0 ? 1e6 : -at_spot(m->hit, known, B, h[j], s, k) - 1e-6 * (1 + r) + 1e-4 * off[j];   // of two worth nothing, the better one
    }
    for (int i = 1; i <= 9; i++) {
        double least[COLS]; bool done[COLS] = { 0 }; int at = 0; row[0] = i;
        for (int j = 0; j <= n; j++) least[j] = INFINITY;
        do {
            done[at] = true; int from = row[at], next = 0; double d = INFINITY;
            for (int j = 1; j <= n; j++) if (!done[j]) {
                double c = cost[from - 1][j - 1] - u[from] - v[j];
                if (c < least[j]) { least[j] = c; way[j] = at; }
                if (least[j] < d) { d = least[j]; next = j; }
            }
            for (int j = 0; j <= n; j++) if (done[j]) { u[row[j]] += d; v[j] -= d; } else least[j] -= d;
            at = next;
        } while (row[at]);
        for (; at; at = way[at]) row[at] = row[way[at]];
    }
    for (int s = 0; s < 9; s++) occ[s] = -1;
    for (int j = 1; j <= nh; j++) if (row[j]) occ[row[j] - 1] = j - 1;
}

enum { MAXR = 800 };
static double hitters_war(const LineupModel *m, const ManWorth *known, const Cand *B, const int *h, int nh, int k, Lineup *L) {
    int occ[9]; bool used[MAXR] = { 0 };
    #define VAL(j, s) ((j) < 0 ? m->hit.repl : B[h[j]].v[s][k] < 0 ? -1e9 : (double)B[h[j]].v[s][k])
    best_nine(m, known, B, h, nh, k, occ);
    for (int s = 0; s < 9; s++) if (occ[s] >= 0) used[occ[s]] = true;
    double war = 0;
    for (int s = 0; s < 9; s++) {
        double v = occ[s] >= 0 ? VAL(occ[s], s) : m->hit.repl;
        war += occ[s] >= 0 ? at_spot(m->hit, known, B, h[occ[s]], s, k) : 0;
        if (L) { L->hit[s] = occ[s] >= 0 ? h[occ[s]] : -1; L->hv[s] = (float)v; }
    }
    // Depth: the bench plays what injuries and rest leave over (m->bench, measured in the league).
    float bench[4] = { -1, -1, -1, -1 };
    for (int j = 0; j < nh; j++) if (!used[j]) {
        float bv = -1; for (int s = 0; s < 9; s++) if (B[h[j]].v[s][k] > bv) bv = B[h[j]].v[s][k];
        for (int i = 0; i < 4; i++) if (bv > bench[i]) { memmove(bench + i + 1, bench + i, (3 - i) * sizeof *bench); bench[i] = bv; break; }
    }
    for (int i = 0; i < 4; i++) if (bench[i] > 0) war += m->bench[i] * fmax(0, war_of(m->hit,bench[i]));
    #undef VAL
    return war;
}
// What the staff adds, arm by arm in the order it is summed (a sum of the parts alone would round otherwise).
static int staff_parts(const LineupModel *m, const ManWorth *known, const Cand *B, const int *pp, int np, int k, Lineup *L, double part[STAFF_PARTS]) {
    int parts = 0;
    // Rank starters by the expected gain over using the same arm in relief.
    float key[MAXR][2]; int nk = 0;
    for (int j = 0; j < np; j++) {
        const Cand *p = &B[pp[j]];
        if (p->v[SL_SP][k] < 0) continue;
        double start = at_spot(m->sp, known, B, pp[j], SL_SP, k);
        double relief = p->v[SL_RP][k] < 0 ? 0 : at_spot(m->rp, known, B, pp[j], SL_RP, k);
        key[nk][0] = (float)(start - relief); key[nk++][1] = (float)pp[j];
    }
    qsort(key, nk, sizeof key[0], cmp_desc_f);
    bool in_rot[MAXR] = { 0 }; int nr = 0;
    for (int j = 0; j < nk && nr < ROT; j++) {
        int id = (int)key[j][1];
        float grade = B[id].v[SL_SP][k];
        part[parts++] = at_spot(m->sp, known, B, id, SL_SP, k);
        if (L) { L->sp[nr] = id; L->spv[nr] = grade; }
        nr++; for (int q = 0; q < np; q++) if (pp[q] == id) in_rot[q] = true;
    }
    for (int j = nr; j < ROT; j++) { if (L) { L->sp[j] = -1; L->spv[j] = (float)m->sp.repl; } }
    nk = 0;
    for (int j = 0; j < np; j++) if (!in_rot[j]) {   // by what he is worth there; of the same worth, the better one
        const Cand *p = &B[pp[j]]; float r = p->v[SL_RP][k]; key[nk][0] = r < 0 ? -1 : (float)(at_spot(m->rp, known, B, pp[j], SL_RP, k) + 1e-6 * r); key[nk][1] = (float)pp[j]; nk++;
    }
    qsort(key, nk, sizeof key[0], cmp_desc_f);
    int npn = 0, nx = 0; float sp6[2] = { -1, -1 };
    for (int j = 0; j < nk; j++) {
        float r = B[(int)key[j][1]].v[SL_RP][k];
        if (npn < PEN && r >= 0) {
            part[parts++] = m->leverage[npn] * at_spot(m->rp, known, B, (int)key[j][1], SL_RP, k);
            if (L) { L->rp[npn] = (int)key[j][1]; L->rpv[npn] = r; }
            npn++;
            continue;
        }
        // the rest: the sixth and seventh starters (a rotation loses ~25 starts a year to injury)
        // and the next arms for the bullpen's ups and downs
        float s6 = B[(int)key[j][1]].v[SL_SP][k];
        if (s6 > sp6[0]) { sp6[1] = sp6[0]; sp6[0] = s6; } else if (s6 > sp6[1]) sp6[1] = s6;
        if (nx < 2 && r > m->rp.repl) { part[parts++] = m->relief[nx] * war_of(m->rp,r); nx++; }
    }
    for (int j = npn; j < PEN; j++) { if (L) { L->rp[j] = -1; L->rpv[j] = (float)m->rp.repl; } }
    for (int i = 0; i < 2; i++) if (sp6[i] > 0) part[parts++] = m->starters[i] * fmax(0, war_of(m->sp,sp6[i]));
    return parts;
}

// Team WAR of a roster in season k. ids index into B.
double lineup_assign(const LineupModel *m, const Cand *B, const int *ids, int n, int k, Lineup *L) {
    int h[MAXR], nh = 0, pp[MAXR], np = 0; double part[STAFF_PARTS];
    for (int i = 0; i < n && i < MAXR; i++) { if (B[ids[i]].pitcher) pp[np++] = ids[i]; else h[nh++] = ids[i]; }
    double war = hitters_war(m, NULL, B, h, nh, k, L); int parts = staff_parts(m, NULL, B, pp, np, k, L, part);
    for (int i = 0; i < parts; i++) war += part[i];
    return war;
}

static size_t memo_at(const uint64_t men[LINEUP_WORDS], int k) {
    uint64_t h = (uint64_t)k + 1; for (int i = 0; i < LINEUP_WORDS; i++) h = (h ^ men[i]) * UINT64_C(1099511628211);
    h ^= h >> 32; h *= UINT64_C(0xff51afd7ed558ccd); h ^= h >> 33; return h % LINEUP_MEMO;
}
bool lineup_ready(LineupMemo *q, const LineupModel *m, const Cand *B, int all) {
    if (q->ready || all > LINEUP_MEN) return q->ready;
    for (int i = 0; i < all; i++) for (int y = 0; y < HY; y++) {
        for (int s = 0; s < SL_N; s++) if (B[i].v[s][y] >= 0) q->man[i].at[s][y] = war_e(s == SL_SP ? m->sp : s == SL_RP ? m->rp : m->hit, B[i].v[s][y], B[i].sd[y]);
        q->man[i].off[y] = off_bench(m, &B[i], y);
        if (B[i].stay <= y) continue;
        typeof(q->stay[0]) *r = &q->stay[y]; r->ids[r->n++] = i; (B[i].pitcher ? r->arm : r->bat)[i / 64] |= UINT64_C(1) << i % 64;
        if (B[i].foreign) { r->foreign[0]++; r->foreign[B[i].pitcher ? 1 : 2]++; }
    }
    return q->ready = true;
}
// The men of one kind, in the order lineup_assign would take them.
static int of_kind(const LineupMemo *q, const Cand *B, const int *others, int n, int k, bool pitcher, int *out) {
    int c = 0; if (n > MAXR - q->stay[k].n) n = MAXR - q->stay[k].n;
    for (int i = 0; i < q->stay[k].n; i++) if (B[q->stay[k].ids[i]].pitcher == pitcher) out[c++] = q->stay[k].ids[i];
    for (int i = 0; i < n; i++) if (B[others[i]].pitcher == pitcher) out[c++] = others[i];
    return c;
}
double lineup_recall(LineupMemo *q, const LineupModel *m, const Cand *B, const int *others, int n, int k) {
    uint64_t bat[LINEUP_WORDS], arm[LINEUP_WORDS]; memcpy(bat, q->stay[k].bat, sizeof bat); memcpy(arm, q->stay[k].arm, sizeof arm); int men[MAXR];
    for (int i = 0; i < n; i++) (B[others[i]].pitcher ? arm : bat)[others[i] / 64] |= UINT64_C(1) << others[i] % 64;
    typeof(q->nine[0]) *a = &q->nine[memo_at(bat, k)]; typeof(q->staff[0]) *b = &q->staff[memo_at(arm, k)];
    if (a->season != k + 1 || memcmp(a->men, bat, sizeof bat)) { a->war = hitters_war(m, q->man, B, men, of_kind(q, B, others, n, k, false, men), k, NULL); memcpy(a->men, bat, sizeof bat); a->season = k + 1; }
    if (b->season != k + 1 || memcmp(b->men, arm, sizeof arm)) { b->parts = staff_parts(m, q->man, B, men, of_kind(q, B, others, n, k, true, men), k, NULL, b->part); memcpy(b->men, arm, sizeof arm); b->season = k + 1; }
    double war = a->war; for (int i = 0; i < b->parts; i++) war += b->part[i];
    return war;
}
