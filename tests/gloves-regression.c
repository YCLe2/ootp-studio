#include "../src/evaluation/gloves.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
int main(void) {
    LeagueRuns L = *league_runs(); ToolScale t; for (int i = 0; i < 10; i++) t.mean[i] = 100, t.sd[i] = 20;
    // raw tools against the league, each by the runs it saves; no rating at all is the bottom of the scale
    const float good[10] = { 140, 100, 100, 100 }, none[10] = { 0 }, even[10] = { 100, 100, 100, 100, 100, 100, 100, 100, 100, 100 };
    assert(fabs(tools_field(&t, 8, even) - 50) < 1e-9 && fabs(tools_field(&t, 8, none) - 20) < 1e-9 && fabs(tools_field(&t, 6, good) - 65.4) < .01 && tools_field(&t, 10, even) == 0);
    // a man who fields as his position usually does is worth his overall; pitchers and the DH have no glove to add
    for (int p = 2; p < 10; p++) assert(fabs(glove_points(&L, p, L.usual[p])) < 1e-9);
    assert(glove_points(&L, 10, 80) == 0 && glove_points(&L, 1, 80) == 0 && glove_points(&L, 12, 80) == 0 && glove_points(&L, 6, 0) == 0);
    // a shortstop ten points surer than usual saves 20 runs, as much as 12.9 points of bat at 1.55 runs a point; his overall already counts 4.8 of them
    L.glove[6] = 20; L.counted[6] = .48; L.usual[6] = 63; L.bat_point = 1.55 / 600; assert(fabs(glove_points(&L, 6, 73) - 8.1) < .1 && fabs(glove_points(&L, 6, 53) + 8.1) < .1);
    L.glove[6] = 7.44; assert(fabs(glove_points(&L, 6, 73)) < .01);   // where the overall counts it all there is nothing to add
    // a first baseman's glove is worth little, a center fielder's much
    L = *league_runs(); assert(fabs(glove_points(&L, 3, L.usual[3] + 10)) < 3 && glove_points(&L, 8, L.usual[8] + 10) > 8);
    // what an overall counts, from the ratings themselves: overall = 3 + 1.1 bat + .4 field
    double bat[60], field[60], all[60]; for (int i = 0; i < 60; i++) { bat[i] = 35 + i * 7 % 31; field[i] = 40 + i * 11 % 37; all[i] = 3 + 1.1 * bat[i] + .4 * field[i]; }
    double counts = 0, usual = 0; assert(overall_counts(bat, field, all, 60, &counts, &usual) && fabs(counts - .4) < 1e-6 && usual > 40 && usual < 77);
    assert(!overall_counts(bat, field, all, 12, &counts, &usual)); for (int i = 0; i < 60; i++) field[i] = 50; assert(!overall_counts(bat, field, all, 60, &counts, &usual));   // too few men, or all alike
    // a season's line keeps the tools by position in an order of its own; its points are those of the man himself
    Gloves g = { t, *league_runs() }; const float man[10] = { 150, 90, 110, 80, 145, 95, 120, 85, 105, 150 };
    const float kept[3][4] = { { 150, 105, 85 }, { 150, 90, 110, 80 }, { 145, 95, 120 } };
    for (int p = 2; p < 10; p++) { double own = gloves_add(&g, p, man); assert(gloves_kept(&g, p, kept[p == 2 ? 0 : p < 7 ? 1 : 2]) == (int)lround(own)); }
    const float turned[4] = { 85, 105, 150 }; assert(abs(gloves_kept(&g, 2, turned) - gloves_kept(&g, 2, kept[0])) > 5 && gloves_kept(&g, 11, kept[0]) == 0 && gloves_add(&g, 10, man) == 0);
    // a point of bat: 500 regulars at .004 runs a plate appearance against the usual .0026; nobody yet: as usual
    static double pa[500], b[500], r[500]; for (int i = 0; i < 500; i++) { pa[i] = 600; b[i] = 40 + i % 21; r[i] = .004 * (b[i] - 50); }
    double point = bat_point_of(pa, b, r, 500, .0026); assert(point > .003 && point < .004 && bat_point_of(pa, b, r, 0, .0026) == .0026);
    puts("PASS what fielding adds to an overall");
}
