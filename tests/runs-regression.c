#include "../src/evaluation/runs.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
int main(void) {
    const LeagueRuns *L = league_runs(); assert(!L->measured);
    printf("woba %.3f scale %.2f weights %.2f %.2f %.2f %.2f %.2f runs/PA %.3f advance %.2f\n", L->woba, L->scale, L->weight[1], L->weight[2], L->weight[3], L->weight[4], L->weight[5], L->runs_pa, L->advance);
    // published run values for such a season: a walk .69-.72, single .88-.90, double 1.24-1.28, triple 1.57-1.64, homer 2.0-2.15, scale 1.15-1.3
    assert(fabs(L->weight[EV_WALK] - .70) < .08 && fabs(L->weight[EV_1B] - .89) < .08 && fabs(L->weight[EV_2B] - 1.26) < .12 && fabs(L->weight[EV_3B] - 1.6) < .2 && fabs(L->weight[EV_HR] - 2.08) < .2 && fabs(L->scale - 1.22) < .15);
    assert(fabs(L->woba - .315) < 1e-6 && fabs(woba_runs(L->woba)) < 1e-12);
    double pa = 0; for (int s = 0; s < 9; s++) pa += spot_pa(s); assert(fabs(pa - L->pa_game) < 1e-9 && spot_pa(0) > spot_pa(8));
    Hitter a = hitter_of(.315, .400), h[9]; double sum = 0, tb = a.rate[EV_1B] + 2 * a.rate[EV_2B] + 3 * a.rate[EV_3B] + 4 * a.rate[EV_HR]; for (int e = 0; e < EV_N; e++) { assert(a.rate[e] >= 0); sum += a.rate[e]; }
    assert(fabs(sum - 1) < 1e-9 && fabs(1 - a.rate[EV_OUT] - .315) < 1e-9 && fabs(tb / (1 - a.rate[EV_WALK]) - .400) < 1e-9);
    for (int i = 0; i < 9; i++) h[i] = a;
    double even = lineup_runs(h); printf("an average nine: %.2f runs\n", even); assert(fabs(even - L->runs_game) < .5);
    Hitter best = hitter_of(.400, .550), worst = hitter_of(.250, .300); h[1] = best; h[8] = worst; double good = lineup_runs(h); h[1] = worst; h[8] = best; assert(good > lineup_runs(h));   // the best bat up more often
    static WinModel w; win_model(&w);
    printf("home, tied first: %.3f; up one after eight: %.3f; down three: %.3f\n", 1 - w.win[0][0][20], 1 - w.win[0][8][19], w.win[1][8][17]);
    assert(fabs(w.win[0][0][20] - .5) < .02);                                              // equal clubs
    assert(fabs(1 - w.win[0][8][19] - .84) < .05 && fabs(w.win[1][8][17] - .035) < .025);  // a one-run lead is kept about 84-85 times in 100, three down in the ninth won 2-4
    assert(win_at(&w, true, 8, 0, 4) > win_at(&w, true, 8, 0, 1) && win_at(&w, false, 0, 0, 7) > .6);
    double few[EV_N] = { .76, .06, .13, .03, .005, .015 }; LeagueRuns low = league_runs_of(few, 35.5, 3.0, NULL, 0); assert(low.scale > L->scale && low.weight[EV_HR] > L->weight[EV_HR]);   // where runs are scarce a homer counts for more against the rest
    // fielding tools by what they save (infield range, error, arm, double play; outfield range, error, arm; catcher arm, blocking, framing): a center fielder's arm nothing, his range everything
    { const int slow[10] = { 0, 0, 0, 0, 45, 70, 80 }, quick[10] = { 0, 0, 0, 0, 65, 55, 40 }, frames[10] = { [7] = 40, 50, 70 }, short_[10] = { 60, 40, 70, 80 };
      assert(field_tools(8, quick) > field_tools(8, slow) + 15 && fabs(field_tools(8, slow) - 46) < .5); assert(fabs(field_tools(2, frames) - 63.3) < .5); assert(fabs(field_tools(6, short_) - 61.7) < .5);
      for (int p = 2; p < 10; p++) { int all[10]; for (int i = 0; i < 10; i++) all[i] = 57; assert(fabs(field_tools(p, all) - 57) < 1e-9); } assert(field_tools(10, slow) == 0 && field_tools(1, slow) == 0); }
    puts("PASS runs and wins from the league's own rates");
}
