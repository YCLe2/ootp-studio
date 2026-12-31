#include "awards.h"
#include "runs.h"
#include <math.h>
#include <stdint.h>
#include <string.h>
static double era(void) { return league_runs()->runs_game * .93; }   // the league's: about 7% of runs are unearned
static double club(const AwardFact *f) { return 60 * (f->pct - .5); }
double award_cy(const AwardFact *f) { return 60 + 9 * f->war + 1.2 * f->w + .08 * f->k + (f->ip > 0 ? 10 * fmin(3, fmax(-3, era() - f->era)) * fmin(1, f->ip / 160) : 0) + .3 * club(f); }
double award_mvp(const AwardFact *f) { return f->pitcher ? .68 * award_cy(f) + club(f) : 50 + 7 * f->war + .35 * f->hr + .12 * (f->rbi + f->r) + 60 * (f->ops - .7) + club(f); }
double award_relief(const AwardFact *f) { return 40 + 1.1 * f->s + 12 * f->war + .08 * f->k + (f->ip > 0 ? 6 * fmin(4, fmax(-3, era() - f->era)) : 0); }
void award_shares(const double *p, int n, double *s) {
    double top = -INFINITY, sum = 0; for (int i = 0; i < n; i++) top = fmax(top, p[i]);
    for (int i = 0; i < n; i++) sum += s[i] = exp((p[i] - top) / 9);
    for (int i = 0; i < n; i++) s[i] /= sum;
}

int award_place(int award, int place) {
    static const int mvp[] = { 14, 9, 8, 7, 6, 5, 4, 3, 2, 1 }, cy[] = { 7, 4, 3, 2, 1 }, three[] = { 5, 3, 1 }, one[] = { 5 };
    const int *v = award == 0 ? mvp : award == 1 ? cy : award >= 5 ? one : three; int n = award == 0 ? 10 : award == 1 ? 5 : award >= 5 ? 1 : 3;
    return place >= 0 && place < n ? v[place] : 0;
}
void award_vote(int award, const double *see, int n, int voters, int ballots, double *points, double *firsts, double *chance) {
    enum { MEN = 16, VOTERS = 128, DRAWS = 2000 }; int got[VOTERS][MEN];
    for (int i = 0; i < n; i++) points[i] = firsts[i] = chance[i] = 0;
    if (n > MEN) n = MEN;
    if (voters > VOTERS) voters = VOTERS;
    if (n <= 0 || voters <= 0 || ballots <= 0) return;
    for (int v = 0; v < voters; v++) for (int i = 0; i < n; i++) {
        int place = 0; double me = see[v * n + i]; for (int j = 0; j < n; j++) place += see[v * n + j] > me || (see[v * n + j] == me && j < i);
        got[v][i] = me > 0 ? award_place(award, place) : 0; points[i] += (double)got[v][i] * ballots / voters; firsts[i] += me > 0 && !place ? (double)ballots / voters : 0;
    }
    uint32_t r = 2463534242u; int wins = 0;   // the same draws every time, so a page does not flicker
    for (int d = 0; d < DRAWS; d++) {
        int sum[MEN] = { 0 }, best = 0;
        for (int b = 0; b < ballots; b++) { r ^= r << 13; r ^= r >> 17; r ^= r << 5; const int *g = got[r % (uint32_t)voters]; for (int i = 0; i < n; i++) sum[i] += g[i]; }
        for (int i = 1; i < n; i++) if (sum[i] > sum[best] || (sum[i] == sum[best] && points[i] > points[best])) best = i;
        if (sum[best] > 0) { chance[best]++; wins++; }
    }
    if (wins) for (int i = 0; i < n; i++) chance[i] /= wins;
}
