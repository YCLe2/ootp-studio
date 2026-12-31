// What the farm page advises and its one button carries out: the same for the page (the app) and for a season played by the button (the game).
#include "hub.h"
#include <string.h>
int hub_slot(const ListRow *r) { return r->pos == 1 ? (r->role == 11 ? FARM_SP : FARM_RP) : r->pos >= 2 && r->pos <= 9 ? FARM_C + r->pos - 2 : -1; }
static int club_of(const HubClub *c, int n, int team) { for (int k = 0; k < n; k++) if (c[k].team == team) return k; return -1; }
void hub_plan(const HubFarm *men, int nmen, const HubClub *clubs, int nclubs, bool kbo, FarmVerdict *v, FarmMove *moves) {
    int low = 0; for (int i = 0; i < nmen; i++) { int k = men[i].r.rung; if (k >= 2 && k <= 10 && k > low) low = k; }
    for (int i = 0; i < nmen; i++) {
        const HubFarm *m = &men[i]; int k = m->r.rung; if (k < 2 || k > 10) { v[i] = FARM_KEEP; continue; }
        FarmFact f = { .level = k, .age = m->r.age, .own = m->own, .now2 = m->now2, .pot = m->r.pot, .lowest = k == low, .room = m->room }; v[i] = farm_verdict(&f); if (m->rehab || (m->hurt && !(m->r.pot < 40 && v[i] == FARM_OUT))) v[i] = FARM_KEEP;
    }
    // every affiliate at once: what is said of each man here is what the one button does
    int who[HUB_FARM], n = 0; FarmClub club[FARM_CLUBS]; static FarmMove mv[HUB_FARM]; for (int k = 0; k < nclubs; k++) club[k] = (FarmClub){ clubs[k].rung, clubs[k].limit, clubs[k].active, farm_size(clubs[k].size, kbo) };
    for (int i = 0; i < nmen; i++) {
        const HubFarm *m = &men[i]; int at = club_of(clubs, nclubs, m->r.team); moves[i] = (FarmMove){ .club = at, .does = v[i], .to = -1, .swap = -1 }; if (at < 0 || m->rehab || m->hurt) continue;
        mv[n] = (FarmMove){ .club = at, .slot = hub_slot(&m->r), .age = m->r.age, .pot = m->r.pot, .takes = m->takes, .seated = m->seated, .top = m->top, .want = v[i] }; memcpy(mv[n].own, m->own_at, sizeof mv[n].own); memcpy(mv[n].now2, m->now2_at, sizeof mv[n].now2); who[n++] = i;
    }
    farm_plan(club, nclubs, mv, n); for (int j = 0; j < n; j++) { moves[who[j]] = mv[j]; if (mv[j].swap >= 0) moves[who[j]].swap = who[mv[j].swap]; v[who[j]] = mv[j].does; }
}
int hub_plan_moves(const HubFarm *men, int nmen, const HubClub *clubs, const FarmMove *moves, FarmGo *go) {
    int n = 0; for (int i = 0; i < nmen; i++) if (moves[i].to >= 0) { if (go) go[n] = (FarmGo){ men[i].r.id, clubs[moves[i].club].team, clubs[moves[i].to].team }; n++; } return n;
}
