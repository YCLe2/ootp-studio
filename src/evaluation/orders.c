#include "orders.h"
#include "runs.h"
#include <string.h>
enum { BY_WOBA, BY_OBP, BY_SLG, BY_LEADOFF };
static double of(const OrderBat *b, int by) { return by == BY_WOBA ? b->woba : by == BY_OBP ? b->obp : by == BY_SLG ? b->slg : b->obp + .001 * (b->speed - 50); }   // ten points of speed are worth ten of on-base
static int take(const OrderBat *b, int *used, int by, int among) {   // the best still free by one measure, among the `among` best hitters left
    int pool = 0;
    for (int k = 0; k < among; k++) { int m = -1; for (int i = 0; i < 9; i++) if (!((*used | pool) & 1 << i) && (m < 0 || b[i].woba > b[m].woba)) m = i; if (m >= 0) pool |= 1 << m; }
    int best = -1; for (int i = 0; i < 9; i++) if (pool & 1 << i && (best < 0 || of(&b[i], by) > of(&b[best], by))) best = i;
    *used |= 1 << best; return best;
}
void order_lineup(int preset, const OrderBat *b, int o[9]) {
    int used = 0;
    if (preset == ORDER_CLASSIC) {   // table setters, then the heart of the order
        o[2] = take(b, &used, BY_WOBA, 9); o[3] = take(b, &used, BY_SLG, 5); o[0] = take(b, &used, BY_LEADOFF, 7); o[4] = take(b, &used, BY_SLG, 4); o[1] = take(b, &used, BY_OBP, 5);
        for (int s = 5; s < 9; s++) o[s] = take(b, &used, BY_WOBA, 9);
        return;
    }
    o[1] = take(b, &used, BY_WOBA, 9); o[0] = take(b, &used, BY_OBP, 4); o[3] = take(b, &used, BY_SLG, 4);
    if (preset == ORDER_BOOK) { o[4] = take(b, &used, BY_WOBA, 9); o[2] = take(b, &used, BY_SLG, 3); for (int s = 5; s < 9; s++) o[s] = take(b, &used, BY_WOBA, 9); return; }
    o[2] = take(b, &used, BY_WOBA, 9); o[4] = take(b, &used, BY_WOBA, 9);
    int keep = used; o[8] = take(b, &keep, BY_LEADOFF, 9); used |= 1 << o[8];   // a second leadoff man in front of the top
    for (int s = 5; s < 8; s++) o[s] = take(b, &used, BY_WOBA, 9);
    // From there, trade places as long as the league's own run model scores more with it.
    Hitter h[9]; for (int s = 0; s < 9; s++) { if (!(b[s].obp > 0)) return; h[s] = hitter_of(b[s].obp, b[s].slg); }
    Hitter now[9]; for (int s = 0; s < 9; s++) now[s] = h[o[s]];
    double best = lineup_runs(now);
    for (;;) {
        int x = -1, y = -1;
        for (int i = 0; i < 9; i++) for (int j = i + 1; j < 9; j++) {
            Hitter t = now[i]; now[i] = now[j]; now[j] = t; double r = lineup_runs(now); if (r > best + 1e-4) { best = r; x = i; y = j; } t = now[i]; now[i] = now[j]; now[j] = t;
        }
        if (x < 0) return;
        Hitter t = now[x]; now[x] = now[y]; now[y] = t; int k = o[x]; o[x] = o[y]; o[y] = k;
    }
}
double order_runs(const OrderBat *b, const int o[9]) {   // a game's runs, inning by inning
    Hitter h[9]; for (int s = 0; s < 9; s++) h[s] = b[o[s]].obp > 0 ? hitter_of(b[o[s]].obp, b[o[s]].slg) : hitter_of(.12, .13);   // no numbers: the pitcher, where he bats
    return lineup_runs(h);
}
void order_same_hand(const OrderBat *b, const int o[9], int *from, int *len) {
    *from = 0; *len = 0;
    for (int s = 0; s < 9;) {
        int e = s + 1, h = b[o[s]].hand; if (h == 1 || h == 2) while (e < 9 && b[o[e]].hand == h) e++;
        if ((h == 1 || h == 2) && e - s > *len) { *from = s; *len = e - s; }
        s = e;
    }
}
