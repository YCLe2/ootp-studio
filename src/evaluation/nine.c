#include "nine.h"
#include "runs.h"
#include "../roster/lineup.h"
#include <math.h>
#include <stdlib.h>
static const int field_pos[9] = { 2, 3, 4, 5, 6, 7, 8, 9, 10 };
enum { PITCHER = 8, LOCKED = 100000, SEAT = 10000, GREEN = 1000 };   // the pitcher's place among the nine without the DH; over any man's value, so a locked one starts; every value stays above nothing; what lacking all the experience costs: short of enough, the man with most of it
static const double KNOWS = .75;   // the share of the experience from which a man fields as his tools say (588 such seasons, EXPERIMENTS 11.1); short of it they lose a few runs, but men with none at all are hardly ever seen
static double green(double xp) { return xp >= KNOWS ? 0 : GREEN * (1 - xp); }
static double bat_runs(double woba) { return woba_runs(woba) * spot_pa(4) * 1300 / 9; }   // over the innings a fielder's worth is counted for (LeagueRuns.glove)
static bool fits(const HubBat *b, int pos) { return b->can[pos] || b->at[pos] > 0; }
Nine club_nine(const HubBat *bats, int nbats, int side, int preset, bool dh) {
    Nine o = { .ok = false }; int ns = dh ? 9 : 8; if (nbats < ns || nbats > HUB_BATS) return o;
    const double *worth = league_runs()->glove;
    double *val = malloc(sizeof *val * (size_t)nbats * 9); int slot[HUB_BATS], at[9]; bool can[9] = { false }; if (!val) return o;
    for (int s = 0; s < 9; s++) for (int i = 0; i < nbats; i++) can[s] |= bats[i].can[field_pos[s]] && bats[i].known[side];
    for (int i = 0; i < nbats; i++) for (int s = 0; s < 9; s++) {
        const HubBat *b = &bats[i]; int p = field_pos[s]; double glove = p < 10 ? worth[p] * (b->field[p] - 50) / 10.0 : 0;   // runs a season over the average fielder's tools
        double runs = bat_runs(b->woba[side]) + (preset == ORDER_GLOVE ? 1.5 * glove : glove);   // fielding first: a run saved counts for half as much again
        bool open = b->lock ? b->lock == p : b->can[p] || !can[s];
        val[i * 9 + s] = b->known[side] && open ? SEAT + runs - (b->lock ? 0 : green(b->xp[p])) + (b->lock || b->spot ? LOCKED : 0) : NO_SLOT;
    }
    pick_lineup(val, nbats, ns, slot); free(val); for (int s = 0; s < 9; s++) at[s] = -1;
    for (int i = 0; i < nbats; i++) {
        if (slot[i] >= 0) at[slot[i]] = i;
        if ((bats[i].lock || bats[i].spot) && slot[i] < 0) o.clash = true;
        if (bats[i].lock && slot[i] >= 0 && !fits(&bats[i], bats[i].lock)) o.clash = true;
    }
    OrderBat b[9] = { { 0 } }; int first[9], ord[9], n = 0;
    for (int s = 0; s < ns; s++) { if (at[s] < 0) return o; const HubBat *h = &bats[at[s]]; b[s] = (OrderBat){ h->obp[side], h->slg[side], h->woba[side], h->spd, h->hand == 3 ? (side ? 1 : 2) : h->hand }; }
    order_lineup(preset, b, first); for (int s = 0; s < 9; s++) ord[s] = -1;
    if (!dh) ord[8] = PITCHER;
    for (int s = 0; s < ns; s++) {   // men locked to a spot first, the better hitter where two want one
        int want = bats[at[s]].spot - 1; if (want < 0 || want >= ns) continue;
        if (ord[want] >= 0) o.clash = true;
        if (ord[want] < 0 || b[s].woba > b[ord[want]].woba) ord[want] = s;
    }
    for (int k = 0; k < 9; k++) {    // the others in the order's own turn
        bool set = false; for (int s = 0; s < 9; s++) set |= ord[s] == first[k];
        if (set) continue;
        while (ord[n] >= 0) n++;
        ord[n] = first[k];
    }
    double tools = 0;
    for (int s = 0; s < 9; s++) {
        if (!dh && ord[s] == PITCHER) { o.man[s] = -1; o.field[s] = 1; continue; }
        o.man[s] = at[ord[s]]; o.field[s] = field_pos[ord[s]]; const HubBat *h = &bats[o.man[s]]; tools += (h->con + h->pow + h->eye) / 27.0; if (o.field[s] < 10 && !isnan(h->raa[o.field[s]])) o.raa += h->raa[o.field[s]];
    }
    o.runs = order_runs(b, ord); o.index = tools; o.ok = true; return o;
}
Depth club_depth(const HubBat *bats, int nbats, const Nine *q, int side) {
    enum { SURER = 8, QUICK = 50 };   // fielding tools a late-inning glove has to be ahead by; more speed than the league's average
    Depth d; bool starts[HUB_BATS] = { false }, used[HUB_BATS]; for (int p = 0; p < 11; p++) d.sub[p] = d.back[p][0] = d.back[p][1] = -1, d.every[p][0] = d.every[p][1] = START_NEVER;
    for (int r = 0; r < 4; r++) d.hit[r] = d.run[r / 2] = -1;
    if (!q->ok || nbats > HUB_BATS) return d;
    for (int s = 0; s < 9; s++) if (q->man[s] >= 0) starts[q->man[s]] = true;
    for (int s = 0; s < 9; s++) {
        int p = q->field[s], st = q->man[s]; if (p < 2 || p > 9) continue;
        for (int r = 0; r < 2; r++) {   // the bench first, then starters who can cover
            int best = -1;
            for (int i = 0; i < nbats; i++) {
                if (i == st || (r && i == d.back[p][0]) || bats[i].farm || !bats[i].can[p] || bats[i].at[p] <= 0) continue;
                if (best < 0 || (starts[i] != starts[best] ? starts[i] < starts[best] : (bats[i].xp[p] >= KNOWS) != (bats[best].xp[p] >= KNOWS) ? bats[i].xp[p] >= KNOWS : bats[i].at[p] > bats[best].at[p])) best = i;
            }
            d.back[p][r] = best; if (best >= 0) d.every[p][r] = p == 2 && !r ? CATCHER_RESTS : START_TIRED;
        }
        for (int i = 0; i < nbats; i++) if (!starts[i] && !bats[i].farm && bats[i].can[p] && green(bats[i].xp[p]) <= green(bats[st].xp[p]) && bats[i].field[p] >= bats[st].field[p] + SURER && (d.sub[p] < 0 || bats[i].field[p] > bats[d.sub[p]].field[p])) d.sub[p] = i;
    }
    for (int run = 0; run < 2; run++) {
        for (int i = 0; i < HUB_BATS; i++) used[i] = starts[i];
        for (int r = 0; r < (run ? 2 : 4); r++) {
            int best = -1; for (int i = 0; i < nbats; i++) if (!used[i] && !bats[i].farm && (!run || bats[i].spd > QUICK) && (best < 0 || (run ? bats[i].spd > bats[best].spd : bats[i].woba[side] > bats[best].woba[side]))) best = i;
            if (best < 0) break;
            used[best] = true; (run ? d.run : d.hit)[r] = best;
        }
    }
    return d;
}
