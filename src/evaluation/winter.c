#include "winter.h"
#include <stdio.h>
#include <math.h>
WinterRules winter_rules(bool kbo, int arbitration_years, int free_agent_years) {
    bool heard = arbitration_years > 0 && (free_agent_years == 0 || arbitration_years < free_agent_years);
    return (WinterRules){ .outside = !kbo, .offers = !kbo, .super2 = !kbo, .arbitration = heard, .ladder = kbo, .early = heard ? 2 : 1 };
}
DealLadder deal_ladder(const int years[16]) {
    int all = 0, many = 0, seen = 0, lengthy = 0; DealLadder l = { .usual = 1, .longest = 1 };
    for (int y = 1; y < 16; y++) { all += years[y]; if (y > 1) many += years[y]; }
    if (!many) return (DealLadder){ .usual = 1, .longest = 1 };
    for (int y = 2; y < 16 && 2 * seen < many; y++) { seen += years[y]; l.usual = y; }
    for (int y = l.usual + 1; y < 16; y++) lengthy += years[y];
    l.longest = l.usual; for (int y = l.usual + 1, up = 0; y < 16 && 2 * up < lengthy; y++) { up += years[y]; l.longest = y; }   // what the longer deals usually are: a couple of ten-year ones are no yardstick
    l.many = (double)many / all; l.lengthy = (double)lengthy / all; return l;
}
int deal_most(DealLadder l, double above) { return above < l.lengthy ? l.longest : above < l.many ? l.usual : 1; }
int deal_length(const int years[16], double above) {
    double all = 0, seen = 0; for (int y = 1; y < 16; y++) all += (double)years[y] / y;
    for (int y = 15; y > 1; y--) { seen += (double)years[y] / y; if (all > 0 && above * all < seen) return y; }
    return 1;
}
bool runs_fit(const ClubRuns *club, int n, double *x, double *r) {
    double games = 0, scored = 0, allowed = 0, best = INFINITY; int used = 0;
    for (int i = 0; i < n; i++) if (club[i].won + club[i].lost > 0 && club[i].scored > 0 && club[i].allowed > 0) { used++; games += club[i].won + club[i].lost; scored += club[i].scored; allowed += club[i].allowed; }
    if (used < 3 || fabs(scored - allowed) > .02 * scored) return false;
    for (double t = .5; t <= 4 + 1e-9; t += .005) {   // search range of the exponent, not a prior
        double e = 0;
        for (int i = 0; i < n; i++) {
            const ClubRuns *c = &club[i]; double g = c->won + c->lost; if (g <= 0 || c->scored <= 0 || c->allowed <= 0) continue;
            double d = c->won / g - 1 / (1 + pow(c->allowed / c->scored, t)); e += g * d * d;
        }
        if (e < best) best = e, *x = t;
    }
    *r = scored / games; return true;
}
double run_exponent(double fit, double r, double played, double season) {
    double usual = pow(2 * r, .287);   // as in office.c
    return season > 0 && played > 0 ? (usual * season + fit * played) / (season + played) : usual;
}
bool env_line(const char *line, EnvRec *out) {
    EnvRec e = { 0 }; int k = sscanf(line, "%d %lf %lf %lf %lf %lf", &e.season, &e.x, &e.r, &e.games, &e.gp, &e.rer);
    if (k < 3 || !(e.x > 0) || !(e.r > 0)) return false;
    if (k < 6) e.x = run_exponent(0, e.r, 0, 0);
    *out = e; return true;
}
