#include "lab.h"
enum { UP_ROLL = 7250, DOWN_ROLL = 6000, FACES = 5, SUMS = 4096 };   // random(7250) or random(6000) against his drive
double lab_push(int drive) { double p = drive < 0 ? drive / (double)DOWN_ROLL : drive / (double)UP_ROLL; return p > 1 ? 1 : p < -1 ? -1 : p; }
double lab_reach(LabOdds o) { return o.good + o.great; }
LabOdds lab_odds(int progress, int days, int fail_goal, int goal, int great_goal, double push) {
    static _Thread_local double now[SUMS], next[SUMS]; enum { TOP = FACES + 1 };   // a day adds 0-6
    double day[TOP + 1] = { 0 }, p = push < 0 ? -push : push; LabOdds o = { 0 };
    for (int f = 1; f <= FACES; f++) { day[f] += (1 - p) / FACES; day[f + (push < 0 ? -1 : 1)] += p / FACES; }
    if (days < 0) days = 0;
    if (days * TOP >= SUMS) days = (SUMS - 1) / TOP;
    for (int i = 0; i <= days * TOP; i++) now[i] = 0;
    now[0] = 1;
    for (int d = 0; d < days; d++) {
        for (int i = 0; i <= (d + 1) * TOP; i++) next[i] = 0;
        for (int i = 0; i <= d * TOP; i++) if (now[i] > 0) for (int k = 0; k <= TOP; k++) next[i + k] += now[i] * day[k];
        for (int i = 0; i <= (d + 1) * TOP; i++) now[i] = next[i];
    }
    for (int i = 0; i <= days * TOP; i++) { int s = progress + i; *(s < fail_goal ? &o.fail : s < goal ? &o.partial : s < great_goal ? &o.good : &o.great) += now[i]; }
    return o;
}
