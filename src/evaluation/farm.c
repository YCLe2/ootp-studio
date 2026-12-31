#include "farm.h"
#include <limits.h>
#include <stdlib.h>
enum { OVERMATCHED = 95, FUTURE = 40 };    // two average tools less a tenth; a potential worth waiting for
void farm_ages(int level, int *from, int *to) {
    static const int a[][2] = { { 23, 26 }, { 22, 25 }, { 19, 22 }, { 19, 22 }, { 18, 21 }, { 18, 20 }, { 16, 18 }, { 16, 17 } };
    int i = level < 2 ? 0 : level > 9 ? 7 : level - 2; *from = a[i][0]; *to = a[i][1];
}
int farm_size(int carries, bool kbo) { return kbo ? 40 : carries; }
int farm_target(int size, int slot) {
    static const int of29[FARM_SLOTS] = { 6, 8, 3, 2, 2, 2, 2, 1, 2, 1 };
    return slot < 0 || slot >= FARM_SLOTS ? 0 : (of29[slot] * size + 14) / 29;
}
bool farm_room(int his, const int *men, int n, int places, int *over) {
    int ahead = 0; *over = -1; for (int i = 0; i < n; i++) ahead += men[i] >= his;
    if (ahead >= places) return false;
    if (n < places) return true;
    for (int i = 0; i < n; i++) {   // the last of those who play
        int before = 0; for (int j = 0; j < n; j++) before += men[j] > men[i] || (men[j] == men[i] && j < i);
        if (before == places - 1) *over = i;
    }
    return true;
}
FarmVerdict farm_verdict(const FarmFact *f) {
    int from, to; farm_ages(f->level, &from, &to);
    if (f->own >= FARM_GROWN) return f->room ? FARM_UP : FARM_WAIT;
    if (f->age > to && f->pot < FUTURE) return FARM_OUT;
    if (f->lowest) return FARM_KEEP;
    return f->now2 < OVERMATCHED ? FARM_DOWN : FARM_KEEP;
}
// ---- the plan: a flow of least cost, man -> a position at a club (a regular's place or the bench) -> the club -> out ----
// Costs in hundredths of a point. A prospect's count more (weight). Past a limit or against a rule is out of reach of all the others together for one man, so it happens only when it is so already.
enum { POINT = 100, STEP_GROWN = 6 * POINT, STEP_OVER = 3 * POINT, GROWN_POINT = POINT / 2, OVER_POINT = POINT, OLD_YEAR = POINT / 2,   // a level that is wrong for him, and by how much
       REGULAR = 4 * POINT, FIRST_REGULAR = 6 * POINT,            // a position's place filled: ten for the first man, falling to over four for the last
       BENCH = 4 * POINT, IDLE = 5 * POINT, CROWD = POINT, CROWDED = 3 * POINT, STEPS = 8,   // no place at his position; off the active list; each more of them, and each above the club's number
       MOVE = 5 * POINT / 2 - POINT, LEVEL = POINT,               // any move, and for every level: two moves always cost more than the one that does the same, so a plan carried out is not reopened
       BROKEN = 200 * POINT, OVERFULL = 1000 * POINT, PLENTY = 100000 };
typedef struct { int to, next, room, cost; } Arc;
typedef struct { Arc *a; int n, cap, *head, nodes; } Flow;
enum { TIE = 1000 };   // of two plans as good the one with fewer moves: every other cost is a multiple of this, a move costs one more
static bool arc(Flow *f, int from, int to, int room, int cost, bool move) {
    cost = cost * TIE + move;
    if (f->n + 2 > f->cap) { int cap = f->cap ? 2 * f->cap : 4096; Arc *a = realloc(f->a, (size_t)cap * sizeof *a); if (!a) return false; f->a = a; f->cap = cap; }
    f->a[f->n] = (Arc){ to, f->head[from], room, cost }; f->head[from] = f->n++; f->a[f->n] = (Arc){ from, f->head[to], 0, -cost }; f->head[to] = f->n++; return true;
}
static bool send_all(Flow *f, int from, int to) {   // as many as get through, each by the cheapest way left
    int N = f->nodes, *dist = malloc(4 * (size_t)N * sizeof *dist); if (!dist) return false;
    int *by = dist + N, *queue = by + N, *in = queue + N;
    for (;;) {
        for (int i = 0; i < N; i++) { dist[i] = INT_MAX; in[i] = 0; }
        int first = 0, waiting = 1; dist[from] = 0; queue[0] = from;
        while (waiting) {
            int u = queue[first]; first = (first + 1) % N; waiting--; in[u] = 0;
            for (int e = f->head[u]; e >= 0; e = f->a[e].next) { const Arc *a = &f->a[e]; if (a->room <= 0 || dist[u] + a->cost >= dist[a->to]) continue; dist[a->to] = dist[u] + a->cost; by[a->to] = e; if (!in[a->to]) { in[a->to] = 1; queue[(first + waiting++) % N] = a->to; } }
        }
        if (dist[to] == INT_MAX) break;
        for (int v = to; v != from; v = f->a[by[v] ^ 1].to) { f->a[by[v]].room--; f->a[by[v] ^ 1].room++; }
    }
    free(dist); return true;
}
static bool takes(const FarmMove *m, int club) { return m->takes >> club & 1; }
static int weight(const FarmMove *m, int cost) { return m->pot < FUTURE ? cost / 2 : cost * (m->pot - 20) / 20; }
static bool grown(const FarmMove *m, int k) { return m->own[k] >= FARM_GROWN; }
static bool over(const FarmMove *m, int k) { return m->now2[k] < OVERMATCHED; }
static int misfit(const FarmClub *c, const FarmMove *m, int k) {
    int from, to; farm_ages(c[k].level, &from, &to);
    return weight(m, (grown(m, k) ? STEP_GROWN + GROWN_POINT * (m->own[k] - FARM_GROWN) : 0) + (over(m, k) ? STEP_OVER + OVER_POINT * (OVERMATCHED - m->now2[k]) : 0)) + (m->age > to ? OLD_YEAR * (m->age - to) : 0);
}
static bool pinned(const FarmMove *m) { return m->want == FARM_UP && m->top; }   // the first team's next man waits where he is
static int place(const FarmMove *m, int club) { return club * FARM_SLOTS + m->slot; }
static bool arrange(const FarmClub *club, int nclubs, FarmMove *m, int n) {   // sets `to`
    int spots = nclubs * FARM_SLOTS, men = 1, regular = men + n, bench = regular + spots, clubs = bench + spots, end = clubs + nclubs, taken[FARM_CLUBS]; bool ok = true;
    Flow f = { .nodes = end + 1, .head = malloc((size_t)(end + 1) * sizeof(int)) }; if (!f.head) return false; for (int i = 0; i <= end; i++) f.head[i] = -1;
    for (int k = 0; k < nclubs; k++) taken[k] = club[k].active; for (int i = 0; i < n; i++) if (m[i].club >= 0 && m[i].club < nclubs) taken[m[i].club] -= m[i].seated;   // the rest: men the plan does not touch
    for (int i = 0; i < n && ok; i++) {
        const FarmMove *q = &m[i]; if (q->club < 0 || q->club >= nclubs) continue; ok = arc(&f, 0, men + i, 1, 0, false);
        if (!q->seated) ok = ok && arc(&f, men + i, end, 1, weight(q, IDLE) + misfit(club, q, q->club) + (takes(q, q->club) ? 0 : BROKEN), false);
        for (int k = 0; k < nclubs && ok; k++) {
            bool here = k == q->club; if (here ? !q->seated && !takes(q, k) : !takes(q, k) || pinned(q)) continue;   // here, off the list: onto it
            bool moves = !here || !q->seated; int cost = misfit(club, q, k) + (!moves ? takes(q, k) ? 0 : BROKEN : MOVE + LEVEL * abs(club[k].level - club[q->club].level));
            if (q->slot >= 0) ok = arc(&f, men + i, regular + place(q, k), 1, cost, moves) && arc(&f, men + i, bench + place(q, k), 1, cost + weight(q, BENCH), moves); else ok = arc(&f, men + i, clubs + k, 1, cost + weight(q, BENCH), moves);
        }
    }
    for (int k = 0; k < nclubs && ok; k++) {
        for (int s = 0; s < FARM_SLOTS && ok; s++) {
            int want = farm_target(club[k].size, s), at = k * FARM_SLOTS + s;
            for (int j = 0; j < want && ok; j++) ok = arc(&f, regular + at, clubs + k, 1, -(REGULAR + FIRST_REGULAR * (want - j) / want), false);
            for (int j = 0; j < STEPS && ok; j++) ok = arc(&f, bench + at, clubs + k, j < STEPS - 1 ? 1 : PLENTY, CROWD * j, false);
        }
        int limit = club[k].limit > 0 ? club[k].limit : PLENTY, fits = (club[k].size < limit ? club[k].size : limit) - taken[k], left = limit - taken[k]; if (fits < 0) fits = 0; if (left < 0) left = 0;
        ok = ok && arc(&f, clubs + k, end, fits, 0, false); left -= fits < left ? fits : left;
        for (int j = 0; j < STEPS && ok && left > 0; j++) { int room = j < STEPS - 1 ? 1 : left; ok = arc(&f, clubs + k, end, room, CROWDED + CROWD * j, false); left -= room; }
        ok = ok && arc(&f, clubs + k, end, PLENTY, OVERFULL, false);
    }
    ok = ok && send_all(&f, 0, end);
    for (int i = 0; i < n && ok; i++) for (int e = f.head[men + i]; e >= 0; e = f.a[e].next) {
        const Arc *a = &f.a[e]; if (e & 1 || a->room || a->to == end) continue;   // the way he went
        int k = a->to >= clubs ? a->to - clubs : (a->to - (a->to >= bench ? bench : regular)) / FARM_SLOTS; if (k != m[i].club || !m[i].seated) m[i].to = k;
    }
    free(f.a); free(f.head); return ok;
}
// ---- what it means for each of them ----
typedef struct { int n[FARM_CLUBS], at[FARM_CLUBS][FARM_SLOTS]; } Count;   // on the active lists, and of them at each position
static FarmWhy hindered(const FarmClub *club, int nclubs, const FarmMove *q, bool up, const Count *after) {   // why he does not leave a level that is wrong for him
    int best = -1; for (int k = 0; k < nclubs; k++) {
        int gap = up ? club[q->club].level - club[k].level : club[k].level - club[q->club].level; if (gap <= 0 || !takes(q, k)) continue;
        if (best < 0 || abs(club[k].level - club[q->club].level) < abs(club[best].level - club[q->club].level)) best = k;
    }
    if (best < 0) return FARM_RULE;
    if (up ? over(q, best) : grown(q, best)) return FARM_UNDONE;
    return club[best].limit > 0 && after->n[best] >= club[best].limit ? FARM_FULL : FARM_SEATS;
}
void farm_plan(const FarmClub *club, int nclubs, FarmMove *m, int n) {
    static Count was, after; if (nclubs > FARM_CLUBS) nclubs = FARM_CLUBS;
    for (int i = 0; i < n; i++) { m[i].does = FARM_KEEP; m[i].to = m[i].swap = -1; m[i].why = FARM_FREE; }
    if (!arrange(club, nclubs, m, n)) for (int i = 0; i < n; i++) m[i].to = -1;
    was = (Count){ 0 }; for (int k = 0; k < nclubs; k++) was.n[k] = club[k].active;
    for (int i = 0; i < n; i++) if (m[i].slot >= 0 && m[i].seated && m[i].club >= 0) was.at[m[i].club][m[i].slot]++;
    after = was; for (int i = 0; i < n; i++) if (m[i].to >= 0) { after.n[m[i].club] -= m[i].seated; after.n[m[i].to]++; if (m[i].slot >= 0) { after.at[m[i].club][m[i].slot] -= m[i].seated; after.at[m[i].to][m[i].slot]++; } }
    for (int i = 0; i < n; i++) for (int j = i + 1; j < n && m[i].to >= 0 && m[i].swap < 0; j++) if (m[j].swap < 0 && m[j].to == m[i].club && m[j].club == m[i].to && m[j].slot == m[i].slot) { m[i].swap = j; m[j].swap = i; }
    for (int i = 0; i < n; i++) {
        FarmMove *q = &m[i]; int k = q->club; if (k < 0 || k >= nclubs) continue; bool broken = !takes(q, k);
        if (q->to < 0) {
            if (pinned(q)) { q->does = FARM_UP; q->to = FARM_FIRST; }
            else if (q->want == FARM_OUT) q->does = FARM_OUT;
            else if (broken) q->why = FARM_BROKEN;
            else if (grown(q, k)) { q->does = FARM_WAIT; if (!q->top) q->why = hindered(club, nclubs, q, true, &after); }
            else if (over(q, k) && q->want == FARM_DOWN) q->why = hindered(club, nclubs, q, false, &after);
            continue;
        }
        int step = club[q->to].level - club[k].level; q->does = step < 0 ? FARM_UP : step == 0 ? FARM_ACROSS : over(q, k) ? FARM_DOWN : FARM_DOWN_POS;
        bool own_reason = q->to != k && (step < 0 ? grown(q, k) : step > 0 && over(q, k)), low = q->slot >= 0 && was.at[q->to][q->slot] < farm_target(club[q->to].size, q->slot);
        q->why = broken ? FARM_BROKEN : own_reason ? FARM_FREE : q->swap >= 0 ? FARM_SWAP : q->to == k || low ? FARM_FILL : FARM_CROWD;
    }
}
