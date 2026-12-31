#include "../src/evaluation/runs.h"
// The sums behind the front-office pages, against worked examples.
#include "../src/evaluation/nine.h"
#include "../src/evaluation/office.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#define NEAR(a, b, e) assert(fabs((a) - (b)) < (e))
// who plays where: the nine worth most runs, bat and field together, among men who know their positions well enough
static HubBat fielder(int pos, int at, double woba, const char *full) {   // full: the positions he knows through and through
    HubBat b = { .pos = pos, .ovr = at, .hand = 1, .known = { true, true }, .spd = 50 };
    for (int k = 0; k < 2; k++) { b.woba[k] = woba; b.obp[k] = woba; b.slg[k] = woba + .09; }
    for (int s = 2; s <= 10; s++) { b.at[s] = at; b.glove[s] = b.field[s] = 50; b.raa[s] = NAN; b.can[s] = s == 10 || s == pos; }
    for (; *full; full++) b.can[*full - '0'] = b.xp[*full - '0'] = 1; b.can[10] = b.xp[10] = 1; return b;
}
static int at_field(const Nine *q, int man) { for (int i = 0; i < 9; i++) if (q->man[i] == man) return q->field[i]; return 0; }
static void who_plays_where(void) {
    enum { BETTS, FREELAND, ROJAS, SMITH, FREEMAN, MUNCY, LEFT, CENTER, RIGHT, OHTANI, MEN };
    HubBat b[MEN + 1] = { fielder(4, 59, .354, "69"), fielder(4, 50, .335, "46"), fielder(6, 47, .300, "46"), fielder(2, 71, .367, "2"), fielder(3, 65, .392, "3"), fielder(5, 56, .362, "5"), fielder(7, 49, .336, "79"), fielder(8, 60, .355, "8"), fielder(9, 56, .359, "9"), fielder(10, 80, .453, "") };
    b[BETTS].at[6] = 56; b[BETTS].glove[4] = b[BETTS].glove[6] = 60; b[FREELAND].at[6] = 49; b[FREELAND].glove[4] = b[FREELAND].glove[6] = 64; b[ROJAS].glove[4] = b[ROJAS].glove[6] = 67;
    for (int i = 0; i < 3; i++) b[i].field[4] = b[i].field[6] = b[i].glove[4];
    for (int preset = 0; preset < ORDER_COUNT; preset++) for (int side = 0; side < 2; side++) {   // listed at second with a quarter of the experience: he plays short, where he has it all
        Nine q = club_nine(b, MEN, side, preset, true); assert(q.ok && at_field(&q, BETTS) == 6 && at_field(&q, FREELAND) == 4 && at_field(&q, ROJAS) == 0 && at_field(&q, OHTANI) == 10);
    }
    // a man better against left-handers than he usually is, but no surer in the field and still behind with the bat, does not take the place; with the surer glove he does
    b[ROJAS].field[4] = 64; b[ROJAS].woba[1] = .324; b[FREELAND].woba[1] = .338; { Nine q = club_nine(b, MEN, 1, ORDER_SABER, true); assert(at_field(&q, FREELAND) == 4 && at_field(&q, ROJAS) == 0); b[ROJAS].field[4] = 70; q = club_nine(b, MEN, 1, ORDER_SABER, true); assert(at_field(&q, ROJAS) == 4); b[ROJAS].field[4] = 67; }
    // of two alike with the bat the one who saves more runs plays, whatever the game's overall says; an arm that saves none is no reason
    b[MEN] = fielder(8, 52, .350, "8"); b[MEN].field[8] = 65; Nine q = club_nine(b, MEN + 1, 0, ORDER_SABER, true); assert(at_field(&q, MEN) == 8 && at_field(&q, CENTER) == 0);
    b[MEN].field[8] = 50; b[MEN].glove[8] = 75; q = club_nine(b, MEN + 1, 0, ORDER_SABER, true); assert(at_field(&q, CENTER) == 8 && at_field(&q, MEN) == 0);
    // three quarters of the experience cost nothing in the field: he is not passed over for a worse player who has it all
    b[MEN] = fielder(8, 60, .375, ""); b[MEN].xp[8] = .75; q = club_nine(b, MEN + 1, 0, ORDER_SABER, true); assert(at_field(&q, MEN) == 8);
    b[MEN] = fielder(8, 60, .357, ""); q = club_nine(b, MEN + 1, 0, ORDER_SABER, true); assert(at_field(&q, CENTER) == 8);   // none at all does
    b[MEN].xp[8] = .7; b[MEN].woba[0] = .400; q = club_nine(b, MEN + 1, 0, ORDER_SABER, true); assert(at_field(&q, CENTER) == 8);   // nor just short of enough
    // the fielding-first order takes a glove the other one leaves on the bench; late in a game he comes in, though he has less of the experience, and a strong arm alone does not
    b[MEN] = fielder(8, 60, .300, ""); b[MEN].xp[8] = .8; b[MEN].field[8] = 59; q = club_nine(b, MEN + 1, 0, ORDER_SABER, true); assert(at_field(&q, MEN) == 0);
    Depth late = club_depth(b, MEN + 1, &q, 0); assert(late.sub[8] == MEN); q = club_nine(b, MEN + 1, 0, ORDER_GLOVE, true); assert(at_field(&q, MEN) == 8);
    b[MEN].field[8] = 51; b[MEN].glove[8] = 75; q = club_nine(b, MEN + 1, 0, ORDER_SABER, true); late = club_depth(b, MEN + 1, &q, 0); assert(late.sub[8] == -1);
    // against the hand he hits far better the lesser one may still start: the platoon stays
    b[MEN] = fielder(8, 57, .350, "8"); b[MEN].woba[0] = .310; b[MEN].woba[1] = .390; q = club_nine(b, MEN + 1, 0, ORDER_SABER, true); assert(at_field(&q, CENTER) == 8); q = club_nine(b, MEN + 1, 1, ORDER_SABER, true); assert(at_field(&q, MEN) == 8);
    // nobody has it all: then who has most of it, not an empty position
    b[CENTER].xp[8] = .9; q = club_nine(b, MEN, 0, ORDER_SABER, true); assert(q.ok && at_field(&q, CENTER) == 8);
    // nobody has played first enough: the man who has played there most, not the best hitter in the club out of the DH
    b[FREEMAN].pos = 7; b[FREEMAN].can[3] = false; b[FREEMAN].xp[3] = 0; b[FREEMAN].can[7] = true; b[FREEMAN].xp[7] = 1; b[OHTANI].xp[3] = 28 / 200.; b[ROJAS].xp[3] = 117 / 200.;
    q = club_nine(b, MEN, 0, ORDER_SABER, true); assert(q.ok && at_field(&q, ROJAS) == 3 && at_field(&q, OHTANI) == 10 && at_field(&q, BETTS) == 6 && at_field(&q, FREELAND) == 4);
    b[FREEMAN] = fielder(3, 65, .392, "3"); b[OHTANI].xp[3] = b[ROJAS].xp[3] = 0;
    // a man locked to a position plays there all the same
    b[BETTS].lock = 4; q = club_nine(b, MEN, 0, ORDER_SABER, true); assert(q.ok && !q.clash && at_field(&q, BETTS) == 4 && at_field(&q, FREELAND) == 6); b[BETTS].lock = 0;
    // the backup too: first those who know the position through and through
    b[MEN] = fielder(5, 54, .300, ""); b[MEN].can[4] = true; q = club_nine(b, MEN + 1, 0, ORDER_SABER, true); Depth d = club_depth(b, MEN + 1, &q, 0); assert(d.back[4][0] == ROJAS && d.back[4][1] == MEN);
}
int main(void) {
    static const double usual[EV_N] = { .685, .095, .142, .044, .004, .030 }, weight[EV_N] = { 0, .70, .89, 1.27, 1.62, 2.10 }; LeagueRuns L = league_runs_of(usual, 37.6, 4.45, weight, 1.25); league_runs_use(&L);
    who_plays_where();
    // an average club spends 200 on players and 10 on staff; at 140 % the line is 294, and 30 % of the 26 past it is 7.8
    NEAR(luxury_line(200e6, 10e6, 140), 294e6, 1); NEAR(luxury_tax(320e6, 294e6, 30), 7.8e6, 1);
    assert(luxury_tax(294e6, 294e6, 30) == 0 && luxury_tax(100e6, 294e6, 30) == 0 && luxury_line(200e6, 10e6, 0) == 0 && luxury_tax(9e9, 0, 30) == 0);
    // 100 PA: 10 walks, 15 singles, 5 doubles, 1 triple, 4 homers = 7 + 13.35 + 6.35 + 1.62 + 8.4 = 36.72
    BatLine b = { .ab = 90, .h = 25, .d = 5, .t = 1, .hr = 4, .bb = 10 }; NEAR(woba_line(&b, 100), .3672, 1e-9); assert(isnan(woba_line(&b, 0)));
    // the same gap says more over a full season than over a month, and its sign says which way
    BatLine full = { .ab = 540, .h = 150, .d = 30, .t = 6, .hr = 24, .bb = 60 }; double z = luck_bat(&full, 600, .33), y = luck_bat(&b, 100, .33);
    assert(z > 0 && y > 0 && z > 2 * y && luck_bat(&full, 600, .42) < 0 && luck_bat(&full, 0, .3) == 0 && luck_bat(&full, 600, NAN) == 0);
    NEAR(y, .6615, .001);   // squares 45.1104 a hundred, less .3672 squared, over a hundred and rooted: .0562 of spread; .0372 past what was expected
    // 180 innings with a 4.00 FIP stand for 80 earned runs: 62 allowed is two spreads of luck, 98 two of misfortune
    NEAR(luck_pit(&(PitLine){ .outs = 540, .er = 62 }, 4), 2.012, 1e-3); NEAR(luck_pit(&(PitLine){ .outs = 540, .er = 98 }, 4), -2.012, 1e-3); assert(luck_pit(&(PitLine){ 0 }, 4) == 0);
    double v[10] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }; assert(percentile_of(v, 10, 10, true) == 95 && percentile_of(v, 10, 10, false) == 5 && percentile_of(v, 10, 99, true) == 99 && percentile_of(v, 10, 0, true) == 1);
    double tie[4] = { 5, 5, 5, 5 }; assert(percentile_of(tie, 4, 5, true) == 50 && percentile_of(v, 0, 5, true) == 0 && percentile_of(v, 10, NAN, true) == 0);
    // even clubs split a game; a .600 club beats a .400 one 69 % of the time; a seven-game series stretches an edge
    NEAR(club_strength(700, 700, 162), .5, 1e-9); assert(club_strength(800, 650, 162) > .58 && club_strength(800, 650, 162) < .62 && isnan(club_strength(0, 0, 0)));
    NEAR(match_game(.5, .5), .5, 1e-9); NEAR(match_game(.6, .4), .6923, 1e-4); NEAR(match_series(.5, 4), .5, 1e-9); NEAR(match_series(.55, 4), .6083, 1e-4); NEAR(match_series(.55, 3), .5931, 1e-4);
    // twelve hitters, the three best able to play only at first: one of them plays there, one hits for the pitcher, the third sits
    HubBat h[12] = { 0 }; for (int i = 0; i < 12; i++) { h[i] = (HubBat){ .id = i + 1, .hand = 1, .known = { true, true }, .spd = 50 }; for (int k = 0; k < 2; k++) { h[i].woba[k] = i < 3 ? .400 - .01 * i : .320; h[i].obp[k] = .33; h[i].slg[k] = .42; } h[i].can[10] = true; for (int q = 2; q < 10; q++) { h[i].glove[q] = 50; h[i].raa[q] = NAN; } if (i < 3) h[i].can[3] = true; else if (i < 11) h[i].can[i < 4 ? 2 : i == 4 ? 4 : i == 5 ? 5 : i == 6 ? 6 : i < 11 ? i : 9] = true; else h[i].can[9] = true; }
    Nine q = club_nine(h, 12, 0, ORDER_SABER, true); assert(q.ok && q.runs > 0); int seen = 0, field = 0, star = 0; for (int i = 0; i < 9; i++) { assert(!(seen & 1 << q.man[i])); seen |= 1 << q.man[i]; field |= 1 << q.field[i]; star += q.man[i] < 3; if (q.man[i] < 3) assert(q.field[i] == 3 || q.field[i] == 10); }
    assert(field == 0x7fc && star == 2 && !(seen & 4)); assert(!club_nine(h, 8, 0, ORDER_SABER, true).ok);
    // without the DH eight bat and the pitcher is ninth
    q = club_nine(h, 12, 0, ORDER_SABER, false); assert(q.ok && !q.clash && q.man[8] == -1 && q.field[8] == 1); field = 0; for (int i = 0; i < 8; i++) { assert(q.man[i] >= 0); field |= 1 << q.field[i]; } assert(field == 0x3fc);
    // locks: man 3 (the odd first baseman out) takes the DH and bats sixth; two men locked to one spot, or one with no way to play his position, are a clash
    h[2].lock = 10; h[2].spot = 6; q = club_nine(h, 12, 0, ORDER_CLASSIC, true); assert(q.ok && !q.clash && q.man[5] == 2 && q.field[5] == 10);
    seen = 0; for (int i = 0; i < 9; i++) seen |= 1 << q.man[i]; assert(__builtin_popcount((unsigned)seen) == 9);
    q = club_nine(h, 12, 0, ORDER_SABER, false); assert(q.ok && q.clash);   // no DH to play there
    h[1].spot = 6; q = club_nine(h, 12, 0, ORDER_SABER, true); assert(q.ok && q.clash && q.man[5] == 1); h[1].spot = 0;
    h[2].lock = 6; assert(club_nine(h, 12, 0, ORDER_SABER, true).clash); h[2].lock = h[2].spot = 0;
    h[2].spot = 9; assert(!club_nine(h, 12, 0, ORDER_SABER, false).clash); h[2].spot = 0;   // ninth is the pitcher's without the DH: that lock waits
    // the depth chart: two spare catchers, the better one every sixth game; a glove eight points surer comes in late; the bench by bat, then by legs
    HubBat g[14]; memcpy(g, h, sizeof h); for (int i = 0; i < 12; i++) for (int p = 2; p < 10; p++) g[i].at[p] = g[i].can[p] ? 60 : 0;
    g[12] = (HubBat){ .id = 13, .known = { true, true }, .woba = { .250, .270 }, .spd = 40 }; g[12].can[2] = g[12].can[10] = true; g[12].at[2] = 45; g[12].glove[2] = 58; for (int p = 0; p < 11; p++) g[12].raa[p] = NAN;
    g[13] = g[12]; g[13].id = 14; g[13].at[2] = 50; g[13].glove[2] = 57; g[13].woba[0] = .260; g[13].woba[1] = .260; g[13].spd = 70; g[13].can[8] = true; g[13].at[8] = 40; g[13].glove[8] = 57;
    for (int i = 0; i < 14; i++) for (int p = 2; p < 10; p++) g[i].field[p] = g[i].glove[p];
    q = club_nine(g, 14, 0, ORDER_SABER, true); assert(q.ok); Depth d = club_depth(g, 14, &q, 0);
    assert(d.back[2][0] == 13 && d.every[2][0] == 6 && d.back[2][1] == 12 && d.every[2][1] == 1 && d.sub[2] == 12);
    assert(d.back[8][0] == 13 && d.every[8][0] == 1 && d.sub[8] == -1 && d.back[4][0] == -1 && d.every[4][0] == 0);
    assert(d.back[3][0] == 2 && d.back[3][1] >= 0 && d.back[3][1] < 3 && d.back[3][0] != d.back[3][1]);   // the third first baseman off the bench, then the one at DH
    assert(d.hit[0] == 2 && g[d.hit[1]].woba[0] == .320 && g[d.hit[2]].woba[0] == .320 && d.hit[3] == 13 && d.run[0] == 13 && d.run[1] == -1);
    assert(club_depth(g, 14, &q, 1).hit[3] == 12); g[13].farm = true; d = club_depth(g, 14, &q, 0); assert(d.back[2][0] == 12 && d.run[0] == -1);   // the better bat against left-handers; farmhands never
    puts("office regression ok"); return 0;
}
