#include "runs.h"
#include <math.h>
#include <string.h>
enum { STATES = 24, RUNS = 25, MOST_PA = 60, INNINGS = 9, SPAN = 20 };
typedef struct { int to, runs; double p; } Move;           // to 24: the third out
typedef struct { Move m[EV_N * 4]; int n; } Moves;
// Where an event takes the runners. go: the chance a runner takes the base beyond the sure one (second to home on a single, first to
// third on a single or home on a double; a third of it: home from third, or up a base, on an out).
static void move(Moves *o, int outs, int bases, int runs, double p) {
    if (p <= 0) return;
    o->m[o->n++] = (Move){ outs > 2 ? STATES : outs * 8 + bases, runs, p };
}
static void moves_of(int state, const double r[EV_N], double go, Moves *o) {
    int outs = state / 8, b = state % 8, on = (b & 1) + (b >> 1 & 1) + (b >> 2 & 1); o->n = 0;
    bool a = b & 1, s = b & 2, t = b & 4;
    if (outs < 2 && b) {
        int up = (t ? 0 : s ? 4 : 0) | (a && !s ? 2 : a ? 1 : 0), home = t; if (t && s) up = (up & ~4) | 4;   // everybody one base on; a man on first behind one on second stays
        if (t && !s && a) up = 2;
        move(o, outs + 1, up, home, r[EV_OUT] * go / 3); move(o, outs + 1, b, 0, r[EV_OUT] * (1 - go / 3));
    } else move(o, outs + 1, b, 0, r[EV_OUT]);
    move(o, outs, !a ? b | 1 : !s ? b | 2 : !t ? 7 : 7, a && s && t, r[EV_WALK]);
    double p1 = r[EV_1B];                                    // third scores; second scores or stops at third; first to second or third
    if (s) { move(o, outs, 1 | (a ? 2 : 0), 1 + t, p1 * go); move(o, outs, 1 | 4 | (a ? 2 : 0), t, p1 * (1 - go)); }
    else if (a) { move(o, outs, 1 | 4, t, p1 * go / 2); move(o, outs, 1 | 2, t, p1 * (1 - go / 2)); }
    else move(o, outs, 1, t, p1);
    double p2 = r[EV_2B];
    if (a) { move(o, outs, 2, 1 + s + t, p2 * go); move(o, outs, 2 | 4, s + t, p2 * (1 - go)); } else move(o, outs, 2, s + t, p2);
    move(o, outs, 4, on, r[EV_3B]); move(o, outs, 0, on + 1, r[EV_HR]);
}
static void chain(const double r[EV_N], double go, Moves m[STATES]) { for (int s = 0; s < STATES; s++) moves_of(s, r, go, &m[s]); }
// Expected runs to the end of the half-inning from every state, everybody hitting alike.
static void expect(const Moves m[STATES], double re[STATES]) {
    memset(re, 0, sizeof(double) * STATES);
    for (int k = 0; k < 200; k++) {
        double most = 0;
        for (int s = STATES - 1; s >= 0; s--) { double v = 0; for (int i = 0; i < m[s].n; i++) v += m[s].m[i].p * (m[s].m[i].runs + (m[s].m[i].to < STATES ? re[m[s].m[i].to] : 0)); most = fmax(most, fabs(v - re[s])); re[s] = v; }
        if (most < 1e-9) break;
    }
}
static double inning(const double r[EV_N], double go) { Moves m[STATES]; double re[STATES]; chain(r, go, m); expect(m, re); return re[0]; }
LeagueRuns league_runs_of(const double rate[EV_N], double pa_game, double runs_game, const double *weight, double scale) {
    LeagueRuns L = { .pa_game = pa_game, .advance = .5, .measured = true, .glove = { 0, 0, 19, 5.5, 22, 15, 20, 12, 23, 11, 0 },
                     .counted = { 0, 0, .33, .16, .37, .09, .48, .23, .37, .21, 0 }, .usual = { 0, 0, 69, 47, 59, 57, 63, 54, 63, 54, 0 }, .bat_point = 1.55 / 600 };   // glove: until the league's own fielding is measured (league_now); 29 clubs over ten seasons (EXPERIMENTS 11)
    double sum = 0;
    for (int e = 0; e < EV_N; e++) sum += fmax(0, rate[e]);
    for (int e = 0; e < EV_N; e++) L.rate[e] = fmax(0, rate[e]) / sum;
    double innings = pa_game * L.rate[EV_OUT] / 3;           // as the club really bats: outs on the bases and unplayed ninths are in it
    if (runs_game > 0 && innings > 0) {                      // the readiness to run that scores the league's runs
        double lo = 0, hi = 1; for (int k = 0; k < 30; k++) { L.advance = (lo + hi) / 2; if (inning(L.rate, L.advance) * innings < runs_game) lo = L.advance; else hi = L.advance; }
    }
    double base = inning(L.rate, L.advance); L.runs_game = runs_game > 0 ? runs_game : base * innings; L.runs_pa = pa_game > 0 ? L.runs_game / pa_game : 0;
    if (weight && scale > 0) { memcpy(L.weight, weight, sizeof L.weight); L.scale = scale; }
    else {                                                   // each event's runs above an out, scaled so the league's wOBA is its on-base percentage
        Moves m[STATES]; double re[STATES], at[STATES] = { 0 }, now[STATES] = { [0] = 1 }, v[EV_N] = { 0 }, seen = 0; chain(L.rate, L.advance, m); expect(m, re);
        for (int k = 0; k < MOST_PA; k++) { double next[STATES] = { 0 }; for (int s = 0; s < STATES; s++) if (now[s] > 0) { at[s] += now[s]; for (int i = 0; i < m[s].n; i++) if (m[s].m[i].to < STATES) next[m[s].m[i].to] += now[s] * m[s].m[i].p; } memcpy(now, next, sizeof now); }
        for (int s = 0; s < STATES; s++) { seen += at[s]; for (int e = 0; e < EV_N; e++) { double one[EV_N] = { 0 }; Moves q; one[e] = 1; moves_of(s, one, L.advance, &q); for (int i = 0; i < q.n; i++) v[e] += at[s] * q.m[i].p * (q.m[i].runs + (q.m[i].to < STATES ? re[q.m[i].to] : 0) - re[s]); } }
        double worth = 0, reach = 1 - L.rate[EV_OUT]; for (int e = 1; e < EV_N; e++) { v[e] = (v[e] - v[EV_OUT]) / seen; worth += v[e] * L.rate[e]; }
        L.scale = worth > 0 ? reach / worth : 1; for (int e = 1; e < EV_N; e++) L.weight[e] = v[e] * L.scale;
    }
    for (int e = 1; e < EV_N; e++) L.woba += L.weight[e] * L.rate[e];
    return L;
}
static LeagueRuns in_use;
void league_runs_use(const LeagueRuns *L) { in_use = *L; }
const LeagueRuns *league_runs(void) {
    if (!(in_use.scale > 0)) {                               // the majors' usual season, until one is measured
        static const double usual[EV_N] = { .685, .095, .142, .044, .004, .030 }; in_use = league_runs_of(usual, 37.6, 4.45, NULL, 0); in_use.measured = false;
    }
    return &in_use;
}
double field_tools(int pos, const int tool[10]) {   // shares of the runs saved, from the same ten seasons; the same in both halves of them
    static const double share[10][10] = { [2] = { [7] = .07, .24, .69 }, [3] = { .91, .09 }, [4] = { .90, .08, .02 }, [5] = { .46, .10, .44 }, [6] = { .77, .02, .21 }, [7] = { [4] = .76, .11, .13 }, [8] = { [4] = .97, 0, .03 }, [9] = { [4] = .87, .13 } };
    double sum = 0; if (pos < 2 || pos > 9) return 0;
    for (int i = 0; i < 10; i++) sum += share[pos][i] * tool[i];
    return sum;
}
double woba_runs(double woba) { const LeagueRuns *L = league_runs(); return (woba - L->woba) / L->scale; }
double spot_pa(int spot) { return league_runs()->pa_game / 9 + (4 - spot) / 9.0; }

Hitter hitter_of(double obp, double slg) {
    const LeagueRuns *L = league_runs(); const double *r = L->rate; Hitter h = { { 0 } };
    double reach = 1 - r[EV_OUT], ab = 1 - r[EV_WALK], hits = r[EV_1B] + r[EV_2B] + r[EV_3B] + r[EV_HR], bases = r[EV_1B] + 2 * r[EV_2B] + 3 * r[EV_3B] + 4 * r[EV_HR];
    double k = reach > 0 ? fmin(.95, fmax(.05, obp)) / reach : 1; h.rate[EV_WALK] = r[EV_WALK] * k;
    double got = hits * k, want = fmin(4 * got, fmax(got, slg * (1 - h.rate[EV_WALK]))), usual = hits > 0 ? bases / hits : 1, extra = usual > 1 ? (want / got - 1) / (usual - 1) : 0;   // extra bases a hit, against the league's
    double long_ = (hits - r[EV_1B]) / hits * extra; if (long_ > .95) extra *= .95 / long_;
    for (int e = EV_2B; e <= EV_HR; e++) h.rate[e] = r[e] * k * extra;
    h.rate[EV_1B] = got - h.rate[EV_2B] - h.rate[EV_3B] - h.rate[EV_HR]; h.rate[EV_OUT] = 1 - h.rate[EV_WALK] - got; (void)ab; return h;
}
double lineup_runs(const Hitter h[9]) {
    Moves m[9][STATES]; double go = league_runs()->advance, runs[9] = { 0 }, next[9][9] = { { 0 } }, lead[9] = { 1 }, total = 0;
    for (int b = 0; b < 9; b++) chain(h[b].rate, go, m[b]);
    for (int first = 0; first < 9; first++) {                // an inning begun by each man: its runs, and who begins the next
        double now[STATES] = { [0] = 1 };
        for (int k = 0, b = first; k < MOST_PA; k++, b = (b + 1) % 9) {
            double then[STATES] = { 0 }, left = 0;
            for (int s = 0; s < STATES; s++) if (now[s] > 1e-12) for (int i = 0; i < m[b][s].n; i++) {
                const Move *q = &m[b][s].m[i]; double p = now[s] * q->p; runs[first] += p * q->runs; if (q->to < STATES) { then[q->to] += p; left += p; } else next[first][(b + 1) % 9] += p;
            }
            memcpy(now, then, sizeof now); if (left < 1e-7) break;
        }
    }
    for (int i = 0; i < INNINGS; i++) { double to[9] = { 0 }; for (int b = 0; b < 9; b++) { total += lead[b] * runs[b]; for (int j = 0; j < 9; j++) to[j] += lead[b] * next[b][j]; } memcpy(lead, to, sizeof lead); }
    const LeagueRuns *L = league_runs(); return total * L->pa_game * L->rate[EV_OUT] / 3 / INNINGS;   // outs on the bases and ninths not played, as often as in this league
}

static double won(const WinModel *w, bool home, int inning, int lead) {   // before a half begins; lead of the club about to bat
    if (lead > SPAN) lead = SPAN;
    if (lead < -SPAN) lead = -SPAN;
    if (home && inning >= INNINGS - 1 && lead > 0) return 1;
    return w->win[home][inning > INNINGS ? INNINGS : inning][lead + SPAN];
}
static double after(const WinModel *w, bool home, int inning, int lead) {   // this club's chance once its half is over with this lead
    if (home && inning >= INNINGS - 1 && lead != 0) return lead > 0;
    return 1 - won(w, !home, home ? inning + 1 : inning, -lead);
}
double win_at(const WinModel *w, bool home, int inning, int lead, int state) {
    double v = 0; for (int r = 0; r < RUNS; r++) v += w->from[state][r] * after(w, home, inning, home && inning >= INNINGS - 1 && lead + r > 0 ? 1 : lead + r); return v;
}
void win_model(WinModel *w) {
    const LeagueRuns *L = league_runs(); Moves m[STATES]; chain(L->rate, L->advance, m); memset(w, 0, sizeof *w);
    for (int s = 0; s < STATES; s++) {
        double now[STATES][RUNS] = { { 0 } }; now[s][0] = 1;
        for (int k = 0; k < MOST_PA; k++) {
            double then[STATES][RUNS] = { { 0 } }; double left = 0;
            for (int a = 0; a < STATES; a++) for (int r = 0; r < RUNS; r++) if (now[a][r] > 1e-12) for (int i = 0; i < m[a].n; i++) {
                int to = m[a].m[i].to, q = r + m[a].m[i].runs; if (q >= RUNS) q = RUNS - 1;
                double p = now[a][r] * m[a].m[i].p; if (to < STATES) { then[to][q] += p; left += p; } else w->from[s][q] += p;
            }
            memcpy(now, then, sizeof now); if (left < 1e-9) break;
        }
    }
    memcpy(w->half, w->from[0], sizeof w->half);
    for (int l = -SPAN; l <= SPAN; l++) for (int home = 0; home < 2; home++) w->win[home][INNINGS][l + SPAN] = l > 0 ? 1 : l < 0 ? 0 : .5;
    for (int k = 0; k < 40; k++) for (int home = 1; home >= 0; home--) for (int l = -SPAN; l <= SPAN; l++) w->win[home][INNINGS][l + SPAN] = home && l > 0 ? 1 : win_at(w, home, INNINGS, l, 0);   // extra innings: over and over
    for (int i = INNINGS - 1; i >= 0; i--) for (int home = 1; home >= 0; home--) for (int l = -SPAN; l <= SPAN; l++) w->win[home][i][l + SPAN] = home && i == INNINGS - 1 && l > 0 ? 1 : win_at(w, home, i, l, 0);
}
double win_then(const WinModel *w, bool home, int inning, int lead, int outs, int bases, int runs) {
    if (home && inning >= INNINGS - 1 && lead + runs > 0) return 1;   // walked off
    return outs > 2 ? after(w, home, inning, lead + runs) : win_at(w, home, inning, lead + runs, outs * 8 + bases);
}
double win_event(const WinModel *w, bool home, int inning, int lead, int state, int event) {
    double one[EV_N] = { 0 }, v = 0; Moves q; one[event] = 1; moves_of(state, one, league_runs()->advance, &q);
    for (int i = 0; i < q.n; i++) v += q.m[i].p * win_then(w, home, inning, lead, q.m[i].to < STATES ? q.m[i].to / 8 : 3, q.m[i].to % 8, q.m[i].runs);
    return v;
}
double win_swing(const WinModel *w, bool home, int inning, int lead) {
    const LeagueRuns *L = league_runs(); Moves m[STATES]; double now[STATES] = { [0] = 1 }, seen = 0, sum = 0; chain(L->rate, L->advance, m);
    for (int k = 0; k < 12; k++) {
        double then[STATES] = { 0 };
        for (int s = 0; s < STATES; s++) if (now[s] > 1e-9) {
            double here = win_at(w, home, inning, lead, s); seen += now[s];
            for (int e = 0; e < EV_N; e++) sum += now[s] * L->rate[e] * fabs(win_event(w, home, inning, lead, s, e) - here);
            for (int i = 0; i < m[s].n; i++) if (m[s].m[i].to < STATES) then[m[s].m[i].to] += now[s] * m[s].m[i].p;
        }
        memcpy(now, then, sizeof now);
    }
    return sum / seen;
}
