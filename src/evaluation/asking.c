#include "asking.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

enum { TRIED = 600 };
typedef struct { const AskChip *chips; int n, *order; bool *known; double *upto; int ntried, tried[TRIED][ASK_MEN]; double *pull; } Search;
static bool seen(const Search *s, const int *p) { for (int i = 0; i < s->ntried; i++) if (!memcmp(s->tried[i], p, sizeof s->tried[i])) return true; return false; }
static void note(Search *s, const int *p) { if (s->ntried < TRIED) memcpy(s->tried[s->ntried++], p, sizeof s->tried[0]); }
// The cheapest package not put to the club yet whose pulls add up to need, under a given cost. Picks are places in order, -1 none.
static int cheapest(const Search *s, double need, double under, int *out) {
    double best = under, most = 0; int found = 0; for (int i = 0; i < s->n; i++) { double v = s->pull[s->order[i]]; if (v > most) most = v; s->upto[i] = most; }   // the best pull this cheap or cheaper
    for (int a = 0; a < s->n; a++) {
        int i = s->order[a]; double va = s->chips[i].value, pa = s->pull[i]; if (va >= best) break;
        if (pa + 2 * most < need) continue;
        int one[ASK_MEN] = { i, -1, -1 }; if (pa >= need && !seen(s, one)) { best = va; found = 1; memcpy(out, one, sizeof one); break; }
        for (int b = a + 1; b < s->n; b++) {
            int j = s->order[b]; double vb = va + s->chips[j].value, pb = pa + s->pull[j]; if (vb >= best) break;
            if (pb + most < need) continue;
            int two[ASK_MEN] = { i, j, -1 }; if (pb >= need && !seen(s, two)) { best = vb; found = 2; memcpy(out, two, sizeof two); break; }
            int from = 0, to = s->n; while (from < to) { int mid = (from + to) / 2; if (pb + s->upto[mid] >= need) to = mid; else from = mid + 1; }   // nobody before this place is enough
            for (int c = from > b ? from : b + 1; c < s->n; c++) {
                int k = s->order[c]; double vc = vb + s->chips[k].value; if (vc >= best) break;
                int three[ASK_MEN] = { i, j, k }; if (pb + s->pull[k] >= need && !seen(s, three)) { best = vc; found = 3; memcpy(out, three, sizeof three); break; }
            }
        }
    }
    return found;
}
static const AskChip *by; static int by_value(const void *a, const void *b) { double x = by[*(const int *)a].value, y = by[*(const int *)b].value; return (x > y) - (x < y); }
Asking ask_search(const AskChip *chips, int n, double start, double accept, AskClub club, void *ctx, int calls) {
    Asking r = { 0 }; double need = accept - start - 1e-9, best = INFINITY;
    if (n <= 0 || !isfinite(start)) return r;
    Search *s = calloc(1, sizeof *s); if (!s) return r;
    s->chips = chips; s->n = n; s->order = malloc(n * sizeof *s->order); s->pull = malloc(n * sizeof *s->pull); s->known = calloc(n, sizeof *s->known); s->upto = malloc(n * sizeof *s->upto);
    if (s->order && s->pull && s->known && s->upto) {
        for (int i = 0; i < n; i++) { s->order[i] = i; s->pull[i] = chips[i].pull; }
        by = chips; qsort(s->order, n, sizeof *s->order, by_value);
        int pick[ASK_MEN] = { -1, -1, -1 }, k = 0; double most = 0, ratio;
        for (; k < ASK_MEN && k < n; k++) {   // the three it likes best, first: next to a loss men may count for more than alone
            int top = -1; for (int i = 0; i < n; i++) if (i != pick[0] && i != pick[1] && (top < 0 || chips[i].pull > chips[top].pull)) top = i;
            pick[k] = top; most += chips[top].pull;
        }
        r.calls++; club(ctx, pick, k, &ratio); if (most > 0 && !isnan(ratio) && ratio - start > most) for (int i = 0; i < n; i++) s->pull[i] *= (ratio - start) / most;
        double trust = 1;   // how much of the sum a package has really moved it by, lately
        while (r.calls < calls) {
            if (!(k = cheapest(s, need / trust, best, pick))) {
                if (trust < .99) { trust = trust > .9 ? 1 : (1 + trust) / 2; continue; }   // nothing likely is left: try the less likely
                int m = -1; for (int i = 0; i < n; i++) if (!s->known[i] && chips[i].value < best && (m < 0 || chips[i].pull > chips[m].pull)) m = i;
                if (m < 0) { if (trust > 1.4) break; trust *= 1.1; continue; }   // everyone is measured: what if some do more together
                pick[0] = m; pick[1] = pick[2] = -1; k = 1; trust = 1;           // one not yet seen in this very trade
            }
            double sum = 0; for (int i = 0; i < k; i++) sum += s->pull[pick[i]];
            ratio = NAN; bool yes = club(ctx, pick, k, &ratio); r.calls++; note(s, pick);
            if (yes) { best = 0; for (int i = 0; i < k; i++) best += chips[pick[i]].value; r.n = k; r.value = best; memcpy(r.pick, pick, sizeof pick); continue; }
            bool asked = false;   // refused: what is each of them alone here? one may be the reason, or not allowed at all
            for (int i = 0; i < k && r.calls < calls; i++) {
                int m = pick[i]; if (s->known[m]) continue;
                double alone = k == 1 ? ratio : NAN; if (k > 1) { r.calls++; club(ctx, &m, 1, &alone); }
                s->known[m] = asked = true; s->pull[m] = isnan(alone) ? -INFINITY : alone - start;
            }
            if (!asked && !isnan(ratio) && sum > 0) trust = trust > 1 ? trust : fmax(.2, (trust + fmin(1, fmax(0, ratio - start) / sum)) / 2);
        }
    }
    free(s->order); free(s->pull); free(s->known); free(s->upto); free(s); return r;
}

typedef struct { double pull, cost; } Cover;
static int by_pull(const void *a, const void *b) { double x = ((const Cover *)a)->pull, y = ((const Cover *)b)->pull; return (x < y) - (x > y); }
static int by_net(const void *a, const void *b) { double x = ((const Swap *)a)->net, y = ((const Swap *)b)->net; return (x < y) - (x > y); }
int swap_plan(const AskChip *mine, int n, const SwapMan *his, int m, double margin, Swap *out, int cap) {
    if (n <= 0 || m <= 0 || cap <= 0) return 0;
    enum { THIRD = 60 };   // threes: among the men it likes best
    int like[THIRD], nl = 0; for (int i = 0; i < n; i++) { int at = nl; while (at > 0 && mine[like[at - 1]].pull < mine[i].pull) at--; if (at >= THIRD) continue; if (nl < THIRD) nl++; memmove(like + at + 1, like + at, (size_t)(nl - 1 - at) * sizeof *like); like[at] = i; }
    size_t nc = (size_t)n * ((size_t)n + 1) / 2 + (size_t)nl * (size_t)(nl > 1 ? nl - 1 : 0) * (size_t)(nl > 2 ? nl - 2 : 0) / 6, ns = (size_t)m * ((size_t)m + 1) / 2, k = 0, got = 0;
    Cover *c = malloc(nc * sizeof *c); Swap *s = malloc(ns * sizeof *s); if (!c || !s) { free(c); free(s); return 0; }
    for (int a = 0; a < n; a++) for (int b = a; b < n; b++) c[k++] = a == b ? (Cover){ mine[a].pull, mine[a].value } : (Cover){ mine[a].pull + mine[b].pull, mine[a].value + mine[b].value };
    for (int x = 0; x < nl; x++) for (int y = x + 1; y < nl; y++) for (int z = y + 1; z < nl; z++) { const AskChip *p = &mine[like[x]], *q = &mine[like[y]], *r = &mine[like[z]]; c[k++] = (Cover){ p->pull + q->pull + r->pull, p->value + q->value + r->value }; }
    qsort(c, nc, sizeof *c, by_pull); for (size_t i = 1; i < nc; i++) c[i].cost = fmin(c[i].cost, c[i - 1].cost);   // the cheapest that moves it this much or more
    for (int a = 0; a < m; a++) for (int b = a; b < m; b++) {
        double la = his[a].lift > 0 ? his[a].lift : 1, lb = his[b].lift > 0 ? his[b].lift : 1, need = his[a].push / la + (a == b ? 0 : his[b].push / lb) + margin / fmax(la, lb) - 1e-12, worth = his[a].value + (a == b ? 0 : his[b].value);
        size_t from = 0, to = nc; while (from < to) { size_t mid = (from + to) / 2; if (c[mid].pull >= need) from = mid + 1; else to = mid; }
        if (from && worth - c[from - 1].cost > 0) s[got++] = (Swap){ a == b ? 1 : 2, { a, a == b ? -1 : b }, worth - c[from - 1].cost };
    }
    qsort(s, got, sizeof *s, by_net); int give = got < (size_t)cap ? (int)got : cap; memcpy(out, s, (size_t)give * sizeof *s); free(c); free(s); return give;
}
