#include "../src/evaluation/learn.h"
#include "../src/core/calendar.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
// A made-up world: prospects close a quarter of their gap a year, veterans past 30 lose two points, and - what curves by age and
// rating cannot tell - men whose clock runs fast gain two more a year. Every number has a little noise.
static unsigned s = 5; static double unit(void) { s = s * 1103515245u + 12345u; return (s >> 16 & 0x7fff) / 32768.0; }
static Ratings world(int first, int seasons, int men, double extra) {
    Ratings h = { malloc(sizeof(Snap) * (size_t)(men * seasons)), 0, true, 0 };
    for (int id = 1; id <= men; id++) {
        double now = 30 + 25 * unit(), pot = now + 25 * unit(); int age = 18 + (int)(18 * unit()); float turn = 30, spd = (float)(.6 + .8 * unit());
        for (int k = 0; k < seasons; k++) {
            h.rows[h.count++] = (Snap){ first + k, days_from_civil(first + k, 4, 1), id, age + k, (int)lround(now), (int)lround(fmax(now, pot)), turn, spd, 1 };
            now += age + k >= 30 ? -2 : .25 * fmax(0, pot - now) + (spd > 1.15 ? extra : 0); now += 2 * unit() - 1; now = fmax(20, fmin(80, now));
        }
    }
    return h;
}
int main(void) {
    static struct DevNet net, again; DevFit fit, plain, twin; LearnNote n, m;
    Ratings own = world(2026, 4, 3000, 2), kin = world(2026, 4, 3000, 2), none = { 0 };
    LearnPool *P = learn_pool(); learn_add(P, &kin);
    assert(learn_growth(&fit, &net, &n, P, &own, 2029, NULL) && fit.ok);
    assert(n.unseen > 100 && n.blended <= n.plain && n.taught <= n.blended);
    assert(n.share > 0 && fit.net == &net && n.taught < n.plain - .1);          // the pattern the curves cannot hold
    ratings_fit(&plain, &own, 2029, NULL); Dev fast = { 29, 30, 1.3f, 0, true };
    double due = 60 + .25 * 10 + 2, by = proj_d(&fit, 60, 70, 24, 1, &fast), was = proj_d(&plain, 60, 70, 24, 1, &fast);
    printf("fast man: due %.1f, curves %.1f, taught %.1f\n", due, was, by); assert(fabs(by - due) < fabs(was - due));
    Cand c = { .age = 24, .ovr0 = 60, .pot0 = 70, .dv = fast }; assert(sd_at(&fit, &c, 3) > sd_at(&fit, &c, 1) && sd_at(&fit, &c, 1) > .2);
    assert(learn_growth(&twin, &again, &m, P, &own, 2029, NULL) && m.taught == n.taught && proj_d(&twin, 60, 70, 24, 3, &fast) == proj_d(&fit, 60, 70, 24, 3, &fast));   // same notes, same answer
    Ratings first = world(2026, 1, 500, 0);                                     // a new save: the others' curve, unjudged, so no network
    assert(learn_growth(&fit, &net, &n, P, &first, 2026, NULL) && fit.ok && !fit.net && n.own == 0);
    // the other save's notes keep its retired players, whose ratings never move again: they are no sign that veterans hold up
    double falls = proj_d(&fit, 55, 55, 33, 3, &fast); Ratings old = world(2026, 5, 3000, 0); old.rows = realloc(old.rows, sizeof(Snap) * (size_t)(old.count + 5 * 9000));
    for (int id = 5000; id < 14000; id++) for (int k = 0; k < 5; k++) old.rows[old.count++] = (Snap){ 2026 + k, days_from_civil(2026 + k, 4, 1), id, 30 + id % 10 + k, 45 + id % 20, 45 + id % 20, 30, 1, 1 };
    LearnPool *Q = learn_pool(); assert(learn_add(Q, &old) && learn_growth(&fit, &net, &n, Q, &first, 2026, NULL));
    double with = proj_d(&fit, 55, 55, 33, 3, &fast); printf("veteran in three years: %.1f, with retired men in the notes %.1f\n", falls, with); assert(falls < 51 && with < 51);
    learn_free(Q); free(old.rows);
    // one year of change may be an edited roster: such notes teach only until longer ones turn up
    Ratings odd = world(2026, 2, 3000, 0); for (int i = 0; i < odd.count; i++) if (odd.rows[i].season == 2027) { odd.rows[i].ovr = odd.rows[i].ovr > 85 ? 100 : odd.rows[i].ovr + 15; odd.rows[i].pot = odd.rows[i].ovr > odd.rows[i].pot ? odd.rows[i].ovr : odd.rows[i].pot; }
    Q = learn_pool(); assert(!learn_add(Q, &odd) && learn_growth(&fit, &net, &n, Q, &first, 2026, NULL) && proj_d(&fit, 55, 55, 33, 1, &fast) > 60);
    assert(learn_add(Q, &kin) && learn_growth(&fit, &net, &n, Q, &first, 2026, NULL) && proj_d(&fit, 55, 55, 33, 1, &fast) < 55); assert(!learn_add(Q, &odd)); learn_free(Q); free(odd.rows);
    assert(!learn_growth(&fit, &net, &n, NULL, &first, 2026, NULL) && !fit.ok);
    learn_add(P, &none); learn_free(P); free(own.rows); free(kin.rows); free(first.rows);
    puts("PASS growth learned: curves, other saves, network, spread");
}
