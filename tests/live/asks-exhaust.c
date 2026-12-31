// Test builds only: added to the end of src/asks.c.
typedef struct { double v; int i; } Cheap;
static int by_price(const void *a, const void *b) { double x = ((const Cheap *)a)->v, y = ((const Cheap *)b)->v; return (x > y) - (x < y); }
void asks_exhaust(const TradeAsk *a, double seconds);
void asks_exhaust(const TradeAsk *a, double seconds) {   // every one and two of my men, cheapest first: is anything cheaper than the answer said yes to?
    static int men[MEN_MAX]; static double worth[MEN_MAX]; static Cheap c[MEN_MAX]; int nm = my_men(men, worth, false), club = rd32(g_player(a->id), P_ORG), nk = 0; Kept *k = keep(club, &nk);
    Table t; sit(&t, club); t.men = men; t.target[0] = a->id; rate(&t, club, k, nk); for (int i = 0; i < nm; i++) c[i] = (Cheap){ worth[i], i }; qsort(c, (size_t)nm, sizeof *c, by_price);
    double best = a->state == ASK_FOUND ? a->value : 1e12, t0 = now_s(), r, top = 0, start; int calls = 0, pick[3], won[3] = { -1, -1, -1 }; bool all = true; lay(&t, NULL, 0); verdict(&t, &start);
    for (int i = 0; i < nm && c[i].v < best; i++) { pick[0] = c[i].i; calls++; if (club_says(&t, pick, 1, &r)) { best = c[i].v; won[0] = c[i].i; won[1] = -1; } else if (r > top) top = r; }
    for (int s = 1; s < 2 * nm && all; s++) for (int i = s >= nm ? s - nm + 1 : 0; i < s - i; i++) { int j = s - i; if (j >= nm || c[i].v + c[j].v >= best) continue; if (now_s() - t0 > seconds) { all = false; break; }
        pick[0] = c[i].i; pick[1] = c[j].i; calls++; if (club_says(&t, pick, 2, &r)) { best = c[i].v + c[j].v; won[0] = pick[0]; won[1] = pick[1]; } else if (r > top) top = r; }
    give_back(k, nk);
    ed_log("probe", "PROBE exhaust #%d: answer state %d n %d %.2fM; starts at %.4f; one or two men: cheapest %.2fM (#%d #%d), best refused ratio %.4f, %d calls, all tried %d", a->id, a->state, a->n, a->value / 1e6, start, best / 1e6, won[0] < 0 ? 0 : men[won[0]], won[1] < 0 ? 0 : men[won[1]], top, calls, all);
}
