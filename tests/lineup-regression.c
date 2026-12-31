// One more man on the roster never makes the club worse: the best nine are found whatever order they come in.
#include "../src/evaluation/lineup.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
int main(void) {
    LineupModel m = { .hit = { .b = .2, .repl = 42 }, .sp = { .b = .06, .repl = 43 }, .rp = { .b = .06, .repl = 42 }, .games = 144,
        .leverage = { 1.6, 1.4, 1.3, 1.2, 1.1, 1, .9, .8 }, .bench = { .45, .34, .26, .21 } };
    static Cand c[40]; int ids[40], drops = 0; double worst = 0; srand(7);
    for (int trial = 0; trial < 4000; trial++) {
        int n = 14 + rand() % 12; double last = 0;
        for (int i = 0; i < n; i++) {
            c[i] = (Cand){ .pitcher = false }; ids[i] = i; int skill = 38 + rand() % 25;
            for (int s = 0; s < SL_N; s++) c[i].v[s][0] = s == SL_DH ? skill : s > SL_DH || rand() % 3 ? -1 : skill - rand() % 12;
        }
        for (int k = 9; k <= n; k++) { double w = lineup_assign(&m, c, ids, k, 0, NULL); if (k > 9 && w < last - 1e-3) { drops++; if (last - w > worst) worst = last - w; } last = w; }
    }
    printf("lineup: %d drops, worst %.2f wins\n", drops, worst);
    assert(!drops);
    // nor does one more arm for the bullpen, sure of his rating or not
    for (int trial = 0; trial < 4000; trial++) {
        int n = 9 + rand() % 8; double last = 0;
        for (int i = 0; i < n; i++) { c[i] = (Cand){ .pitcher = true, .sd = { rand() % 8 } }; ids[i] = i; for (int s = 0; s < SL_N; s++) c[i].v[s][0] = s == SL_RP ? 36 + rand() % 25 : -1; }
        for (int k = 1; k <= n; k++) { double w = lineup_assign(&m, c, ids, k, 0, NULL); if (w < last - 1e-3) { drops++; if (last - w > worst) worst = last - w; } last = w; }
    }
    printf("bullpen: %d drops, worst %.2f wins\n", drops, worst);
    assert(!drops);
    // the shortstop who can also catch goes behind the plate when that is worth more to the nine
    static Cand t[2]; for (int i = 0; i < 2; i++) for (int s = 0; s < SL_N; s++) t[i].v[s][0] = -1;
    t[0].v[SL_C][0] = 60; t[0].v[SL_SS][0] = 59; t[1].v[SL_C][0] = 58; Lineup L; int two[2] = { 0, 1 };
    lineup_assign(&m, t, two, 2, 0, &L); assert(L.hit[SL_C] == 1 && L.hit[SL_SS] == 0);
    puts("lineup ok"); return 0;
}
