#include "../src/evaluation/steer.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
// A made-up league of thirty clubs: each has men whose strength comes and goes over the years. What it wins follows the men it holds (truth: how closely),
// and rich clubs mend a weak future with money. The best twelve play in October, one of them wins.
static unsigned s; static double unit(void) { s = s * 1103515245u + 12345u; return (s >> 16 & 0x7fff) / 32768.0; }
static double bell(void) { double t = 0; for (int i = 0; i < 12; i++) t += unit(); return t - 6; }
enum { CLUBS = 30, LONG = 60 };
static ClubYear y[CLUBS * LONG]; static ClubEnd e[CLUBS * LONG]; static double men[CLUBS][LONG + 5], rate[CLUBS][LONG + 5];
static void league(unsigned seed, int seasons, double truth, double rich, int *n, int *m) {
    s = seed; double money[CLUBS]; *n = *m = 0;
    for (int c = 0; c < CLUBS; c++) { double v = bell(); money[c] = bell(); for (int t = 0; t < LONG + 5; t++) { v = .8 * v + .6 * bell(); men[c][t] = .06 * v; } }
    for (int t = 0; t < seasons; t++) {
        for (int c = 0; c < CLUBS; c++) rate[c][t] = .5 + truth * men[c][t] + rich * money[c] + .035 * bell();
        int left[CLUBS]; for (int c = 0; c < CLUBS; c++) left[c] = c;
        for (int i = 0; i < CLUBS; i++) for (int j = i + 1; j < CLUBS; j++) if (rate[left[j]][t] > rate[left[i]][t]) { int x = left[i]; left[i] = left[j]; left[j] = x; }
        int champion = left[(int)(6 * unit() * unit())];
        for (int i = 0; i < CLUBS; i++) e[(*m)++] = (ClubEnd){ 2027 + t, left[i] + 1, left[i] == champion ? 2 : i < 12, (float)rate[left[i]][t] };
    }
    for (int t = 0; t < seasons; t++) for (int c = 0; c < CLUBS; c++) {   // what is known of a later season is known less well
        ClubYear *q = &y[(*n)++]; *q = (ClubYear){ .season = 2027 + t, .club = c + 1, .money = (float)money[c], .farm = (float)bell(), .age = (float)(28 + bell()), .was = { t ? (float)rate[c][t - 1] - .5f : NAN, t > 1 ? (float)rate[c][t - 2] - .5f : NAN } };
        for (int k = 0; k < STEER_YEARS; k++) { q->strong[k] = (float)(men[c][t + k] + .01 * k * bell()); q->owed[k] = (float)(.8 - .15 * k + .05 * bell()); }
    }
}
static double sum(const double *w) { double t = 0; for (int k = 0; k < STEER_YEARS; k++) t += w[k]; return t; }
int main(void) {
    static SteerModel m, again; int n, k; double w[STEER_YEARS], v[STEER_YEARS];
    // the first years teach nothing yet: nobody knows how a plan of five seasons ends
    league(7, 4, 1, 0, &n, &k); assert(!steer_learn(y, n, e, k, &m) && !m.ready);
    ClubYear young = { 2090, 5, { -.09f, -.06f, 0, .06f, .09f }, { .5f, .4f, .3f, .2f, .1f }, 0, 0, 27, { -.09f, -.08f } }, old = { 2090, 6, { .09f, .06f, 0, -.06f, -.09f }, { .9f, .8f, .5f, .3f, .1f }, 0, 0, 31, { .08f, .08f } };
    assert(!steer_weights(&m, &young, 0, 0, 0, w));
    // later it does. A club whose men are still coming looks ahead, one whose men are leaving looks at today; nobody told it which is which
    league(7, 30, 1, 0, &n, &k); assert(steer_learn(y, n, e, k, &m) && m.ready && m.proven && m.seasons == 30); printf("error %.4f, with the line %.4f, with the network %.4f (share %.2f)\n", m.plain, m.lined, m.taught, m.share);
    assert(m.lined < m.plain); assert(steer_weights(&m, &young, 0, 0, 0, w) && steer_weights(&m, &old, 0, 0, 0, v));
    printf("coming men: %.2f %.2f %.2f %.2f %.2f\nleaving men: %.2f %.2f %.2f %.2f %.2f\n", w[0], w[1], w[2], w[3], w[4], v[0], v[1], v[2], v[3], v[4]);
    assert(fabs(sum(w) - STEER_YEARS) < 1e-6 && fabs(sum(v) - STEER_YEARS) < 1e-6); for (int i = 0; i < STEER_YEARS; i++) assert(w[i] >= 0 && v[i] >= 0);
    assert(w[3] > 1.5 * w[0] && v[0] > 1.5 * v[4] && v[0] > w[0]);
    assert(steer_learn(y, n, e, k, &again) && steer_weights(&again, &young, 0, 0, 0, v) && v[2] == w[2]);   // the same seasons, the same answer
    // with the season under way what has been won counts: nothing is to be gained this year by a club long out of it, much by one on the line
    ClubYear even = { 2090, 7, { 0 }, { .5f, .5f, .5f, .5f, .5f }, 0, 0, 28, { 0 } }; double out[STEER_YEARS], in[STEER_YEARS];
    assert(steer_weights(&m, &even, 35, 110, 162, out) && steer_weights(&m, &even, 59, 110, 162, in)); printf("this season: out of it %.2f, on the line %.2f\n", out[0], in[0]); assert(out[0] < .1 && in[0] > .8);
    // what the line cannot say, the network adds: here money makes up for weak men
    float dull[STEER_YEARS], keen[STEER_YEARS]; league(11, 40, 1, .04, &n, &k); assert(steer_learn(y, n, e, k, &m)); printf("money counts: %.4f, line %.4f, network %.4f (share %.2f)\n", m.plain, m.lined, m.taught, m.share);
    assert(m.share > 0 && m.taught < m.lined); ClubYear poor = even, rich = even; poor.money = -1.5f; rich.money = 1.5f; steer_expect(&m, &poor, dull); steer_expect(&m, &rich, keen); printf("four seasons on: the poor %.3f, the rich %.3f\n", dull[4], keen[4]); assert(keen[4] > dull[4] + .04);
    // men who do not foretell results are no reason to change anything
    league(13, 30, 0, 0, &n, &k); assert(!steer_learn(y, n, e, k, &m) && !m.proven);
    bool tried = false; for (int years = 7; years < 16 && !tried; years++) { league(7, years, .35, 0, &n, &k); if (!steer_learn(y, n, e, k, &m) && m.lined < m.plain) { tried = true; assert(m.ready && !m.proven && steer_weights(&m, &young, 0, 0, 0, w)); } }   // it helps, but not for certain: a practice clone may try it, a real save may not
    assert(tried);
    puts("steer regression ok"); return 0;
}
