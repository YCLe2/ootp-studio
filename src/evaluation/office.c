#include "office.h"
#include "runs.h"
#include <math.h>
static double w(int e) { return league_runs()->weight[e]; }   // the league's own
double luxury_line(double players, double staff, int cap) { return cap > 0 ? (players + staff) * cap / 100 : 0; }
double luxury_tax(double spent, double line, int rate) { return line > 0 && spent > line ? (spent - line) * rate / 100 : 0; }
double woba_of(double pa, double free_bases, double s, double d, double t, double hr) { return pa > 0 ? (w(EV_WALK) * fmax(0, free_bases) + w(EV_1B) * s + w(EV_2B) * d + w(EV_3B) * t + w(EV_HR) * hr) / pa : NAN; }
double woba_line(const BatLine *b, int pa) { return woba_of(pa, b->bb + b->hp, b->h - b->d - b->t - b->hr, b->d, b->t, b->hr); }
double luck_bat(const BatLine *b, int pa, double expected) {   // the spread of one plate appearance comes from his own mix of outcomes
    double got = woba_line(b, pa); if (pa < 2 || isnan(got) || isnan(expected)) return 0;
    double n[EV_N] = { 0, b->bb + b->hp, b->h - b->d - b->t - b->hr, b->d, b->t, b->hr }, sq = 0; for (int e = 1; e < EV_N; e++) sq += w(e) * w(e) * n[e];
    double spread = sq / pa - got * got; return spread > 0 ? (got - expected) / sqrt(spread / pa) : 0;
}
double luck_pit(const PitLine *p, double fip) {   // runs come in ones and bunches: at least as spread as their count
    double due = fip * p->outs / 27; return p->outs > 0 && due > 0 ? (due - p->er) / sqrt(due) : 0;
}
int percentile_of(const double *v, int n, double x, bool more) {
    if (n <= 0 || isnan(x)) return 0;
    int below = 0, same = 0; for (int i = 0; i < n && v[i] <= x; i++) { if (v[i] < x) below++; else same++; }
    double p = 100 * (below + same / 2.0) / n; if (!more) p = 100 - p;
    return p < 1 ? 1 : p > 99 ? 99 : (int)lround(p);
}
double club_strength(double r, double ra, int g) {
    if (g <= 0 || r + ra <= 0) return NAN;
    double e = pow((r + ra) / g, .287), a = pow(r, e), b = pow(ra, e); return a / (a + b);   // the exponent grows with the runs scored in a game
}
double match_game(double a, double b) { double up = a * (1 - b), down = b * (1 - a); return isnan(a) || isnan(b) || up + down <= 0 ? NAN : up / (up + down); }
double match_series(double p, int need) {
    double sum = 0, ways = 1; if (isnan(p) || need <= 0) return NAN;
    for (int lost = 0; lost < need; lost++) { sum += ways * pow(p, need) * pow(1 - p, lost); ways = ways * (need + lost) / (lost + 1); }
    return sum;
}
