#include "../src/evaluation/learn.h"
#include <stdio.h>
#include <stdlib.h>
#include <limits.h>
#include <string.h>
#include <time.h>
// Read-only: learn as of `back` seasons before the notes end, then foretell the seasons that followed. learn-replay <back> <notes> [other saves' notes ...]
static Ratings load(const char *path) { Ratings h = { 0 }; FILE *f = fopen(path, "r"); if (f) { ratings_read(f, 3000, INT_MAX, &h); fclose(f); } return h; }
static double now(void) { return (double)clock() / CLOCKS_PER_SEC; }
int main(int argc, char **argv) {
    if (argc < 3) return 1;
    Ratings h = load(argv[2]); int last = 0; for (int i = 0; i < h.count; i++) if (h.rows[i].season > last) last = h.rows[i].season;
    int cut = last - atoi(argv[1]), from = ratings_start(&h, last); if (from > cut) return 2;
    Ratings own = { malloc(sizeof(Snap) * (size_t)h.count), 0, false, 0 }; for (int i = 0; i < h.count; i++) if (h.rows[i].season <= cut) own.rows[own.count++] = h.rows[i];
    double t0 = now(); LearnPool *P = learn_pool(); for (int i = 3; i < argc; i++) { Ratings o = load(argv[i]); learn_add(P, &o); free(o.rows); }
    double t1 = now(); static struct DevNet net; DevFit was, is; LearnNote n; ratings_fit(&was, &own, cut, NULL); bool ok = learn_growth(&is, &net, &n, P, &own, cut, NULL);
    printf("%.8s as of %d: ok %d, others read %.1fs, learned %.1fs, own %d other %d unseen %d, error %.3f > %.3f > %.3f, blend %.2f share %.2f, wide %.2f %.2f %.2f %.2f %.2f, from %.0f/%.0f\n",
           strrchr(argv[2], '/') + 1, cut, ok, t1 - t0, now() - t1, n.own, n.other, n.unseen, n.plain, n.blended, n.taught, n.blend, n.share, is.wide[1], is.wide[2], is.wide[3], is.wide[4], is.wide[5], net.cut_now, net.cut_pot);
    for (int k = 1; k <= 5; k += 2) {
        double e[2] = { 0 }, a[2] = { 0 }, in[2] = { 0 }; int m = 0;
        for (int i = 0; i < h.count; i++) {
            const Snap *x = h.rows + i, *y = NULL; if (x->season < cut || (x->ovr < 45 && x->pot < 50)) continue;
            for (int j = 1; j <= k && i + j < h.count; j++) if (x[j].id == x->id && x[j].season == x->season + k) y = x + j;
            double t = y ? (y->day - x->day) / 365.25 : 0; if (!y || fabs(t - k) > .5 || abs(y->age - x->age - k) > 1) continue;
            Dev dv = { 29, x->aging, x->spd, 0, x->known != 0 }; Cand c = { .ovr0 = x->ovr, .pot0 = x->pot, .age = x->age, .dv = dv }; m++;
            for (int w = 0; w < 2; w++) { const DevFit *f = w ? &is : &was; double d = proj_d(f, x->ovr, x->pot, x->age, t, &dv) - y->ovr; e[w] += d * d; a[w] += fabs(d); in[w] += fabs(d) <= 1.2816 * sd_at(f, &c, t); }
        }
        if (m) printf("  %d year: %6d players, error before %.3f after %.3f (mean %.3f > %.3f), inside the 80%% range %.0f%% > %.0f%%\n", k, m, sqrt(e[0] / m), sqrt(e[1] / m), a[0] / m, a[1] / m, 100 * in[0] / m, 100 * in[1] / m);
    }
}
