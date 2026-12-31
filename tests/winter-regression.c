// Which decisions belong to a winter in the majors and in the KBO.
#include "../src/evaluation/winter.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
int main(void) {
    WinterRules mlb = winter_rules(false, 3, 6);
    assert(mlb.outside && mlb.offers && mlb.super2 && mlb.arbitration && mlb.early == 2);   // his last season before free agency is an arbitration case already
    WinterRules kbo = winter_rules(true, 0, 8);
    assert(!kbo.outside && !kbo.offers && !kbo.super2 && !kbo.arbitration && kbo.early == 1);   // nobody hears his case: the last season before free agency is the last chance to extend him
    WinterRules heard = winter_rules(true, 3, 8);   // a KBO save set up with arbitration keeps it, without the majors' extra year
    assert(heard.arbitration && !heard.super2 && !heard.outside && heard.early == 2);
    assert(!winter_rules(false, 6, 6).arbitration && winter_rules(false, 3, 0).arbitration);   // no season left for a case; no free agency at all
    assert(kbo.ladder && heard.ladder && !mlb.ladder);
    // the lengths this KBO save's 254 players before free agency are signed for: 44 for more than a year, 4 years as a rule, 18 of them longer
    int years[16] = { [1] = 210, [2] = 3, [3] = 5, [4] = 18, [5] = 14, [6] = 1, [7] = 1, [10] = 2 };
    DealLadder l = deal_ladder(years);
    assert(l.usual == 4 && l.longest == 5);
    assert(deal_most(l, .50) == 1 && deal_most(l, .20) == 1);   // most players: one year at a time
    assert(deal_most(l, .15) == 4 && deal_most(l, .08) == 4);   // a good one: a few years
    assert(deal_most(l, .05) == 5 && deal_most(l, 0) == 5);   // the best alone: as long as the longer deals usually are, not the two ten-year ones
    int single[16] = { [1] = 30 }; assert(deal_most(deal_ladder(single), 0) == 1);   // a league that signs nobody for longer
    int none[16] = { 0 }; assert(deal_most(deal_ladder(none), 0) == 1);
    // free agents under contract: a six-year deal is on the books six times as long as a one-year one, so 10 one-year, 10 two-year and 6 six-year deals on the books are signed 10 : 5 : 1
    int books[16] = { [1] = 10, [2] = 10, [6] = 6 };
    assert(deal_length(books, 0) == 6 && deal_length(books, .05) == 6 && deal_length(books, .07) == 2 && deal_length(books, .37) == 2 && deal_length(books, .38) == 1 && deal_length(books, 1) == 1);
    assert(deal_length(none, 0) == 1);
    // runs into wins: a whole season of the majors (TRAIN 2028: won, lost, scored, allowed). The clubs scored 4.35 a game; the runs guessed from wOBA and earned runs said 4.18 and an exponent of 1.24.
    static const ClubRuns y28[] = { {77,85,614,697}, {92,70,782,675}, {84,78,717,671}, {91,71,753,642}, {90,72,762,668}, {86,76,739,650}, {83,79,696,701}, {79,83,687,834}, {82,80,728,740}, {80,82,639,728}, {76,86,720,754}, {78,84,668,612}, {75,87,713,756}, {72,90,661,770}, {73,89,745,755}, {94,68,732,606}, {92,70,752,671}, {94,68,750,600}, {71,91,685,766}, {91,71,752,583}, {89,73,735,723}, {70,92,677,822}, {83,79,697,697}, {90,72,707,597}, {76,86,652,653}, {82,80,746,742}, {69,93,668,797}, {72,90,703,800}, {70,92,622,714}, {69,93,660,739} };
    double x = 0, r = 0; assert(runs_fit(y28, 30, &x, &r) && fabs(r - 4.35) < .01 && x > 1.3 && x < 1.45);
    ClubRuns made[4] = { { 100, 62, 800, 800 / 1.2701705922 }, { 62, 100, 800 / 1.2701705922, 800 }, { 81, 81, 700, 700 }, { 81, 81, 650, 650 } };   // (100/62) = 1.27017^2
    assert(runs_fit(made, 4, &x, &r) && fabs(x - 2) < .006);
    ClubRuns torn[4] = { { 100, 62, 800, 300 }, { 62, 100, 700, 300 }, { 81, 81, 700, 300 }, { 81, 81, 650, 300 } }; assert(!runs_fit(torn, 4, &x, &r));   // what one club scores another allows: these are not runs
    assert(!runs_fit(made, 2, &x, &r) && !runs_fit((ClubRuns[3]){ { 0 } }, 3, &x, &r));
    // how far a fit is believed: before a game the exponent goes with the runs scored (1.86 at 4.35 a game), a season's fit is met half way, three seasons' three quarters
    assert(fabs(run_exponent(0, 4.35, 0, 162) - 1.86) < .005);
    assert(fabs(run_exponent(1.36, 4.35, 162, 162) - 1.61) < .005 && fabs(run_exponent(1.36, 4.35, 486, 162) - 1.485) < .005);
    // the notes kept per season: earlier versions guessed the runs, so their exponent is not believed and gives way to the usual one; the runs a game stay
    EnvRec e;
    assert(env_line("2029 1.240000 3.680000 4860 162.00\n", &e) && e.season == 2029 && fabs(e.x - 1.773) < .002 && fabs(e.r - 3.68) < 1e-9 && e.games == 4860 && e.rer == 0);
    assert(env_line("2026 0.927755 3.562500\n", &e) && fabs(e.x - 1.757) < .002 && e.games == 0 && e.gp == 0);
    assert(env_line("2029 1.240000 4.320000 4860 162.00 1.0850\n", &e) && fabs(e.x - 1.24) < 1e-9 && fabs(e.rer - 1.085) < 1e-9);
    assert(!env_line("2029 0 4.3 4860 162 1.08", &e) && !env_line("junk", &e));
    puts("winter ok"); return 0;
}
