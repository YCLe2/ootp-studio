#include "fa.h"
#include "office.h"
#include <math.h>
#include <stdbool.h>
#include <stdlib.h>
static double part_of(const FaMerit *m, int k) { return k == FA_WAR ? m->war : k == FA_GAIN ? m->gain : m->surplus; }
static int rising(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
typedef struct { double score, war, margin; int i; } Place;
static bool counts(const FaMerit *m) { return m->war > 0 && !m->shut; }
static int best_first(const void *a, const void *b) {
    const Place *x = a, *y = b;
    return x->score != y->score ? x->score < y->score ? 1 : -1 : x->war != y->war ? x->war < y->war ? 1 : -1 : x->margin != y->margin ? x->margin < y->margin ? 1 : -1 : x->i - y->i;
}
void fa_rank(const FaMerit *m, int n, FaPlace *out) {
    for (int i = 0; i < n; i++) out[i] = (FaPlace){ 0 };
    if (n <= 0) return;
    double *v = malloc((size_t)n * sizeof *v); Place *p = calloc((size_t)n, sizeof *p); int *seen = calloc((size_t)n, sizeof *seen), k = 0;
    if (v && p && seen) {
        for (int j = 0; j < FA_PARTS; j++) {
            int c = 0; for (int i = 0; i < n; i++) if (counts(&m[i]) && !isnan(part_of(&m[i], j))) v[c++] = part_of(&m[i], j);
            qsort(v, (size_t)c, sizeof *v, rising);
            for (int i = 0; i < n; i++) if (counts(&m[i]) && !isnan(part_of(&m[i], j))) { out[i].part[j] = percentile_of(v, c, part_of(&m[i], j), true); p[i].score += out[i].part[j]; seen[i]++; }
        }
        for (int i = 0; i < n; i++) { if (counts(&m[i])) out[i].score = (int)lround(p[i].score / seen[i]); if (!m[i].shut) p[k++] = (Place){ out[i].score, fmax(0, m[i].war), m[i].margin, i }; }
        qsort(p, (size_t)k, sizeof *p, best_first);
        for (int i = 0; i < k; i++) out[p[i].i].rank = i + 1;
    }
    free(v); free(p); free(seen);
}
void foreign_mix(int most[3]) {
    static const int want[3] = { FOREIGN_PITCHERS + FOREIGN_HITTERS, FOREIGN_PITCHERS, FOREIGN_HITTERS };
    for (int i = 0; i < 3; i++) if (!most[i] || most[i] > want[i]) most[i] = want[i];
}
bool needs_stand_in(int length, int left) { return length >= LONG_INJURY && left > 0; }
bool stands_in(int hurt, int spot) { return hurt > 10 ? spot == 11 || spot == hurt : spot <= 10; }
double stand_in_share(int out, SeasonSpan s) {
    int d = out - s.before; if (d > s.left) d = s.left;
    return d > 0 && s.whole > 0 ? (double)d / s.whole : 0;
}
double foreign_swap(const double *in, const double *was, int n, int *at) {
    double best = NAN; *at = -1;
    for (int i = 0; i < n; i++) { double g = in[i] - was[i]; if (!isnan(g) && (*at < 0 || g > best)) { best = g; *at = i; } }
    return best;
}
int foreign_room(int all, int limit, int same, int same_limit) {
    int left = limit < 0 ? 0 : limit ? limit - all : -1, kind = same_limit ? same_limit - same : -1;
    if (left < 0 && limit) left = 0;
    if (kind < 0 && same_limit) kind = 0;
    return left < 0 ? kind : kind < 0 ? left : left < kind ? left : kind;
}
