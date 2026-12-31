#include <string.h>
// The rules behind the club pages: batting-order presets, farm verdicts, award races.
#include "../src/rosterplan.h"
#include "../src/evaluation/milestones.h"
#include "../src/evaluation/orders.h"
#include "../src/evaluation/staff.h"
#include "../src/evaluation/farm.h"
#include "../src/evaluation/awards.h"
#include "../src/evaluation/lab.h"
#include "../src/evaluation/injury.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

static bool nine(const int *o) { int seen = 0; for (int i = 0; i < 9; i++) seen |= 1 << o[i]; return seen == 511; }
// ---- the farm plan: every man of the affiliates placed at once ----
// AAA (0), AA (1), A (2), 29 places each. A man is seven points better a level down; his two best tools are twice his overall, so under 48 he is overmatched.
static FarmMove hand(int club, int slot, int own, int pot) {
    FarmMove m = { .club = club, .slot = slot, .pot = pot, .age = 22, .takes = 7, .seated = true };
    for (int k = 0; k < 3; k++) { int v = own + 7 * (k - club); m.own[k] = (unsigned char)v; m.now2[k] = (unsigned char)(2 * v); } return m;
}
static FarmVerdict wanted(const FarmMove *m, const FarmClub *c) {
    FarmFact f = { .level = c[m->club].level, .age = m->age, .own = m->own[m->club], .now2 = m->now2[m->club], .pot = m->pot, .lowest = m->club == 2, .room = !m->top }; return farm_verdict(&f);
}
static int full_farm(FarmMove *m) { int n = 0; for (int k = 0; k < 3; k++) for (int s = 0; s < FARM_SLOTS; s++) for (int i = 0; i < farm_target(29, s); i++) m[n++] = hand(k, s, 55, 45); return n; }   // every club as it should be
static int find(const FarmMove *m, int n, int club, int slot) { for (int i = 0; i < n; i++) if (m[i].club == club && m[i].slot == slot) return i; return -1; }
static int plan_moves(FarmClub *c, FarmMove *m, int n) {   // the clubs counted, everyone's wish asked for, planned; how many move
    int moved = 0; for (int k = 0; k < 3; k++) c[k].active = 0; for (int i = 0; i < n; i++) { c[m[i].club].active += m[i].seated; m[i].want = wanted(&m[i], c); }
    farm_plan(c, 3, m, n); for (int i = 0; i < n; i++) moved += m[i].to >= 0; return moved;
}
static void carry_out(FarmMove *m, int n) { for (int i = 0; i < n; i++) if (m[i].to >= 0) { m[i].club = m[i].to; m[i].seated = true; } }
static void farm_plans(void) {
    static FarmMove m[400]; FarmClub c[3] = { { 2, 29, 0, 29 }, { 3, 29, 0, 29 }, { 5, 29, 0, 29 } }; int n = full_farm(m), i, j;
    assert(n == 87 && plan_moves(c, m, n) == 0);                                            // all as it should be: nobody moves
    // grown out of AA, a place at his position free above: up
    n = full_farm(m); i = find(m, n, 0, FARM_SS); m[i] = m[--n]; i = find(m, n, 1, FARM_SS); m[i] = hand(1, FARM_SS, 67, 50);
    plan_moves(c, m, n); assert(m[i].does == FARM_UP && m[i].to == 0 && m[i].why == FARM_FREE);
    // no place free, but one of the two up there fits below: they change places
    n = full_farm(m); i = find(m, n, 1, FARM_SS); m[i] = hand(1, FARM_SS, 67, 50); assert(plan_moves(c, m, n) == 2); j = m[i].swap;
    assert(m[i].does == FARM_UP && m[i].to == 0 && j >= 0 && m[j].slot == FARM_SS && m[j].club == 0 && m[j].to == 1 && m[j].why == FARM_SWAP && m[j].swap == i);
    // neither may go down (too old for AA): he stays, 65 or not
    for (int k = 0; k < n; k++) if (m[k].club == 0) m[k].takes = 1; assert(plan_moves(c, m, n) == 0 && m[i].does == FARM_WAIT && m[i].why == FARM_FULL);
    // 65 is a guide: AAA without a catcher gets one of AA's who has not reached it, and only one level is touched for it
    n = 0; { static FarmMove all[400]; int a = full_farm(all); for (int k = 0; k < a; k++) if (all[k].club || all[k].slot != FARM_C) m[n++] = all[k]; }
    for (int k = 0; k < n; k++) if (m[k].club == 1 && m[k].slot == FARM_C) m[k] = hand(1, FARM_C, 61, 45);
    m[n++] = hand(1, FARM_C, 61, 45); plan_moves(c, m, n); int up = 0; for (int k = 0; k < n; k++) if (m[k].to == 0) { up++; assert(m[k].slot == FARM_C && m[k].own[m[k].club] < 65 && m[k].does == FARM_UP && m[k].why == FARM_FILL); } assert(up >= 1);
    // but nobody is thrown to the wolves for it: catchers of 35 in AA stay
    for (int k = 0; k < n; k++) if (m[k].slot == FARM_C) m[k] = hand(m[k].club, FARM_C, m[k].club == 1 ? 35 : 42, 45);
    plan_moves(c, m, n); for (int k = 0; k < n; k++) assert(m[k].slot != FARM_C || m[k].to != 0);
    // four shortstops in AAA, none in AA: the clubs share them
    n = full_farm(m); for (int k = 0; k < n; k++) if (m[k].club == 1 && m[k].slot == FARM_SS) m[k] = hand(0, FARM_SS, 55, 45);
    assert(plan_moves(c, m, n) == 2); for (int k = 0; k < n; k++) if (m[k].to >= 0) assert(m[k].slot == FARM_SS && m[k].club == 0 && m[k].to == 1 && m[k].does == FARM_DOWN_POS && m[k].why == FARM_FILL);
    // overmatched: down to where he can play; with every club below closed to him he stays, and the reason says so
    n = full_farm(m); i = find(m, n, 0, FARM_LF); m[i] = hand(0, FARM_LF, 36, 50); j = find(m, n, 1, FARM_LF); m[j] = m[--n];
    plan_moves(c, m, n); assert(m[i].does == FARM_DOWN && m[i].to >= 1); m[i].takes = 1; plan_moves(c, m, n); assert(m[i].does == FARM_KEEP && m[i].to == -1 && m[i].why == FARM_RULE);
    // a league's rules come first: out of a league that no longer has him, never into one that would not
    n = full_farm(m); i = find(m, n, 2, FARM_2B); m[i].takes = 3; plan_moves(c, m, n); assert(m[i].to >= 0 && m[i].to < 2 && m[i].why == FARM_BROKEN); m[i].takes = 0; plan_moves(c, m, n); assert(m[i].to == -1 && m[i].does == FARM_KEEP && m[i].why == FARM_BROKEN);
    // who should go to the first team waits there for the call; who has no future is said so, and neither frees a place that is still taken
    n = full_farm(m); i = find(m, n, 0, FARM_CF); m[i] = hand(0, FARM_CF, 70, 60); m[i].top = true; j = find(m, n, 1, FARM_RP); m[j].pot = 30; m[j].age = 28;
    for (int k = 0; k < 3; k++) c[k].active = 29; for (int k = 0; k < n; k++) m[k].want = wanted(&m[k], c); m[i].want = FARM_UP; farm_plan(c, 3, m, n);
    assert(m[i].does == FARM_UP && m[i].to == FARM_FIRST && m[j].does == FARM_OUT); for (int k = 0; k < n; k++) assert(m[k].to < 0);
    // a man off the active list takes a free place where he fits; hurt men (counted in `active` only) keep theirs
    n = full_farm(m); m[n] = hand(1, FARM_CF, 55, 60); m[n++].seated = false; i = find(m, n, 0, FARM_CF); m[i] = m[--n];
    assert(plan_moves(c, m, n) == 1 && m[i].to == 0);
    // any farm: rules and limits hold, everybody has a reason, and once carried out nothing more is asked for
    unsigned seed = 7; for (int round = 0; round < 60; round++) {
        #define R(k) (seed = seed * 1103515245u + 12345u, (int)(seed >> 16 & 0x7fff) % (k))
        bool open = round % 3 == 2; for (int k = 0; k < 3; k++) c[k].limit = open ? 0 : 29; n = 0;
        for (int k = 0; k < 3; k++) for (int x = 0, most = 22 + R(8); x < most; x++) { int slot = R(FARM_SLOTS), own = 35 + R(38), pot = 25 + R(50); m[n] = hand(k, slot, own, pot); m[n].age = 17 + R(11); m[n].takes = 1 | (m[n].age < 26 ? 2 : 0) | (m[n].age < 23 ? 4 : 0) | (R(9) ? 1u << k : 0); m[n].seated = R(12) > 0; n++; }
        int was[3]; for (int k = 0; k < 3; k++) was[k] = 0; for (int x = 0; x < n; x++) was[m[x].club] += m[x].seated;
        plan_moves(c, m, n); int after[3] = { was[0], was[1], was[2] };
        for (int x = 0; x < n; x++) if (m[x].to >= 0) { assert(m[x].takes >> m[x].to & 1 && (m[x].to != m[x].club || !m[x].seated)); after[m[x].club] -= m[x].seated; after[m[x].to]++; assert(m[x].does != FARM_KEEP && m[x].does != FARM_WAIT); }
        for (int k = 0; k < 3; k++) assert(open || after[k] <= 29);
        carry_out(m, n); assert(plan_moves(c, m, n) == 0);
    }
}
int main(void) {
    // 0 best all round, 1 high on-base and fast, 2 second best, 3 slugger, 4 third best, 5-7 ordinary, 8 weak but reaches base and runs
    OrderBat b[9] = { { .obp = .400, .slg = .600, .woba = .430, .speed = 45, .hand = 1 }, { .obp = .390, .slg = .420, .woba = .365, .speed = 65, .hand = 2 }, { .obp = .360, .slg = .500, .woba = .372, .speed = 50, .hand = 2 },
                      { .obp = .315, .slg = .530, .woba = .360, .speed = 35, .hand = 2 }, { .obp = .340, .slg = .450, .woba = .345, .speed = 50, .hand = 1 }, { .obp = .325, .slg = .400, .woba = .320, .speed = 45, .hand = 1 },
                      { .obp = .315, .slg = .390, .woba = .312, .speed = 40, .hand = 1 }, { .obp = .300, .slg = .380, .woba = .300, .speed = 45, .hand = 3 }, { .obp = .330, .slg = .330, .woba = .298, .speed = 68, .hand = 1 } };
    int o[9];
    order_lineup(ORDER_SABER, b, o); printf("saber %d %d %d %d %d %d %d %d %d %.3f\n", o[0], o[1], o[2], o[3], o[4], o[5], o[6], o[7], o[8], order_runs(b, o));
    { int plain[9] = { 1, 0, 2, 3, 4, 5, 6, 7, 8 }; assert(nine(o) && order_runs(b, o) >= order_runs(b, plain)); }                      // no fewer runs than on-base man, best hitter, second best, slugger
    for (int i = 0; i < 9; i++) for (int j = i + 1; j < 9; j++) { int s[9]; memcpy(s, o, sizeof s); s[i] = o[j]; s[j] = o[i]; assert(order_runs(b, s) <= order_runs(b, o) + 1e-3); }   // and none by trading two places
    order_lineup(ORDER_CLASSIC, b, o); assert(nine(o) && o[0] == 1 && o[2] == 0 && o[3] == 3);                              // fast on-base man first, best hitter third, slugger fourth
    order_lineup(ORDER_BOOK, b, o); assert(nine(o) && o[1] == 0 && o[0] == 1 && o[3] == 3 && o[8] == 8);                    // weakest ninth
    // runs: a league-average nine scores about what a league club does; a better one more; the order matters a little
    OrderBat avg[9]; for (int i = 0; i < 9; i++) avg[i] = (OrderBat){ .obp = .320, .slg = .410, .woba = .320, .speed = 50, .hand = 1 };
    int id[9] = { 0, 1, 2, 3, 4, 5, 6, 7, 8 }, back[9] = { 8, 7, 6, 5, 4, 3, 2, 1, 0 };
    assert(order_runs(avg, id) > 4.2 && order_runs(avg, id) < 4.8); order_lineup(ORDER_SABER, b, o); assert(order_runs(b, o) > order_runs(avg, id));
    int rev[9]; for (int i = 0; i < 9; i++) rev[i] = o[back[i]]; assert(order_runs(b, o) > order_runs(b, rev));
    int from, len; OrderBat h[9]; for (int i = 0; i < 9; i++) h[i] = (OrderBat){ .hand = i >= 2 && i < 6 ? 2 : i % 2 ? 1 : 3 };
    order_same_hand(h, id, &from, &len); assert(from == 2 && len == 4);   // switch hitters break a run

    // farm, every league: from 65 overall against his own league on the game slows his growth, so up he goes if he would play there;
    // an overmatched one down, an old one without a future out
    FarmFact f = { .level = 4, .age = 21, .own = 65, .now2 = 107, .pot = 45, .room = true }; assert(farm_verdict(&f) == FARM_UP);
    f.room = false; assert(farm_verdict(&f) == FARM_WAIT);                               // he would only sit there
    f.room = true; f.own = 64; assert(farm_verdict(&f) == FARM_KEEP);                    // still growing at full speed
    f.own = 40; f.now2 = 80; assert(farm_verdict(&f) == FARM_DOWN);
    f = (FarmFact){ .level = 4, .age = 25, .own = 55, .now2 = 102, .pot = 36 }; assert(farm_verdict(&f) == FARM_OUT); f.pot = 50; assert(farm_verdict(&f) == FARM_KEEP);
    f.pot = 36; f.own = 70; f.room = true; assert(farm_verdict(&f) == FARM_UP);
    f = (FarmFact){ .level = 9, .age = 16, .own = 30, .now2 = 60, .pot = 45, .lowest = true }; assert(farm_verdict(&f) == FARM_KEEP);   // nowhere lower to send him
    farm_plans();
    // staff: the game's own score for a seat. A hitting coach: 2 x (overall / 8 + hitting) + 20 for each step his players like him
    StaffMan him = { .overall = 80, .pitching = 60, .hitting = 100, .scouting = 90, .healing = 110, .bench = 70, .teach = { 60, 60, 60, 60 }, .self = 1, .likes = -1, .dislikes = -1 };
    assert(staff_score(&(StaffSeat){ .job = 5 }, &him, 0) == 220 && staff_score(&(StaffSeat){ .job = 5 }, &him, 3) == 280 && staff_score(&(StaffSeat){ .job = 4 }, &him, 0) == 140);
    assert(staff_score(&(StaffSeat){ .job = 2 }, &him, 0) == 240 && staff_score(&(StaffSeat){ .job = 6 }, &him, 3) == 180 && staff_score(&(StaffSeat){ .job = 12 }, &him, 3) == 220);
    // bench and base coaches also for what the others on the bench cannot teach: a quarter of the points above the best of them
    StaffMan mate = { .teach = { 100, 20, 60, 60 }, .self = 2, .likes = 1, .dislikes = -1 }, foe = { .self = 3, .likes = -1, .dislikes = 1 };
    assert(staff_score(&(StaffSeat){ .job = 3, .bench = { &mate } }, &him, 0) == 220 + 10 && staff_score(&(StaffSeat){ .job = 14, .bench = { &mate } }, &him, 0) == 160 + 10);
    // personalities: five points, times the world's setting, for each who likes his kind; as many off for each who does not
    const StaffMan *with[2] = { &mate, &foe }; assert(staff_score(&(StaffSeat){ .job = 5, .fit = 2, .with = with, .nwith = 1 }, &him, 0) == 230 && staff_score(&(StaffSeat){ .job = 5, .fit = 2, .with = with, .nwith = 2 }, &him, 0) == 220);
    him.dislikes = 2; assert(staff_score(&(StaffSeat){ .job = 5, .fit = 2, .with = with, .nwith = 1 }, &him, 0) == 220); him.dislikes = -1;
    // what the score is worth at a price: the seat's usual pay 100, score 150: 150 + (100 * 100 / 200 + 150) = 350
    assert(fabs(staff_worth(150, 100, 100) - 350) < .5 && staff_worth(150, 200, 100) < 350 && staff_worth(150, 50, 100) > 350 && fabs(staff_worth(150, 10, 100) - staff_worth(150, 50, 100)) < .5);
    assert(staff_worth(50, 100, 100) == 0 && staff_worth(150, 100, 0) == 150);   // no better than nothing; no money in this league
    // one man for one seat, the largest gain first; the seat that loses him takes its next best
    StaffOffer of[5] = { { 0, 7, 40 }, { 1, 7, 60 }, { 0, 8, 30 }, { 1, 8, 55 }, { 2, 9, 0 } }; staff_choose(of, 5);
    assert(!of[0].take && of[1].take && of[2].take && !of[3].take && !of[4].take);
    // call-up timing: 3 service years for arbitration, 6 for free agency. Up all of 2027 he has played six seasons after 2032
    CallupTiming c = callup_timing(2027, 0, 3, 6, true, 15, 2.0, .16); assert(c.matters && c.wait == 15 && c.arb_now == 2029 && c.arb_later == 2030 && c.fa_now == 2032 && c.fa_later == 2033 && c.hold);
    c = callup_timing(2027, 2, 3, 6, true, 40, 2.0, .4); assert(c.arb_now == 2027 && c.arb_later == 2028 && c.fa_now == 2030 && c.fa_later == 2031);
    c = callup_timing(2027, 0, 3, 6, false, 0, 2.0, 0); assert(!c.matters && !c.hold && c.fa_now == 2033 && c.fa_later == 2033);   // too late in the year to earn one: today costs nothing
    c = callup_timing(2027, 4, 3, 6, true, 9, 2.0, .1); assert(c.arb_now == 0 && c.arb_later == 0 && c.fa_now == 2028 && c.fa_later == 2029);   // in arbitration already
    c = callup_timing(2027, 0, 0, 0, true, 15, 2.0, .16); assert(!c.matters && !c.hold);      // nobody becomes a free agent
    c = callup_timing(2027, 6, 3, 6, true, 15, 2.0, .16); assert(!c.matters);                 // free already
    // a season six years off, at 5% a year, is worth 1.49 of today's 2 wins
    c = callup_timing(2027, 0, 3, 6, true, 140, 2.0, 1.45); assert(c.hold); c = callup_timing(2027, 0, 3, 6, true, 150, 2.0, 1.55); assert(!c.hold);
    c = callup_timing(2027, 0, 3, 6, true, 15, -.3, 0); assert(c.hold);                       // no better than who plays now
    // room: fewer better men than places; the one he passes is the worst of those who play
    int up[4] = { 60, 55, 48, 40 }, over;
    assert(farm_room(50, up, 4, 1, &over) == false && farm_room(61, up, 4, 1, &over) && over == 0);
    assert(farm_room(50, up, 4, 3, &over) && over == 2 && !farm_room(48, up, 4, 3, &over));   // as good is not better
    assert(farm_room(20, up, 4, 5, &over) && over == -1 && farm_room(20, up, 0, 1, &over) && over == -1);   // an empty place
    int pit = farm_target(29, FARM_SP) + farm_target(29, FARM_RP), hit = 0; for (int k = FARM_C; k <= FARM_RF; k++) hit += farm_target(29, k);
    assert(pit == 14 && hit == 15 && farm_target(29, FARM_SP) == 6 && farm_target(29, FARM_C) == 3 && farm_target(29, FARM_LF) == 1);
    assert(farm_target(50, FARM_SP) > farm_target(29, FARM_SP));
    assert(farm_size(28, false) == 28 && farm_size(28, true) == 40);   // a league's own number; the KBO has one club under the first team: it carries forty
    int second = 0; for (int k = 0; k < FARM_SLOTS; k++) second += farm_target(40, k); assert(second >= 39 && second <= 41);

    // awards: shares add up to one, follow the points, and nine points are about a factor e
    double p[4] = { 152.5, 132.8, 126.1, 122.5 }, s[4]; award_shares(p, 4, s);
    assert(fabs(s[0] + s[1] + s[2] + s[3] - 1) < 1e-9 && s[0] > .8 && s[1] > s[2] && s[2] > s[3] && fabs(s[1] / s[2] - exp((132.8 - 126.1) / 9)) < 1e-9);
    AwardFact star = { .war = 8.5, .hr = 42, .rbi = 110, .ops = 1.010, .pct = .560 }, ok = { .war = 4.9, .hr = 18, .rbi = 80, .ops = .840, .pct = .560 }, ace = { .war = 8.5, .pitcher = true, .w = 18, .era = 2.10, .k = 240, .ip = 200, .pct = .560 };
    assert(award_mvp(&star) > award_mvp(&ok) && award_mvp(&star) > award_mvp(&ace) && award_cy(&ace) > award_cy(&(AwardFact){ .pitcher = true, .war = 4, .w = 12, .era = 3.4, .k = 170, .ip = 180, .pct = .5 }));
    AwardFact lose = star; lose.pct = .380; assert(award_mvp(&star) > award_mvp(&lose));
    assert(award_relief(&(AwardFact){ .pitcher = true, .s = 40, .era = 2, .war = 2, .k = 80, .ip = 65 }) > award_relief(&(AwardFact){ .pitcher = true, .s = 12, .era = 2.8, .war = 1, .k = 60, .ip = 60 }));

    // a vote: the places on each ballot are worth 14-9-8 ... for the MVP, 7-4-3-2-1 for the pitchers, 5-3-1 and a single name for the rest
    assert(award_place(0, 0) == 14 && award_place(0, 1) == 9 && award_place(0, 9) == 1 && award_place(0, 10) == 0);
    assert(award_place(1, 0) == 7 && award_place(1, 4) == 1 && award_place(1, 5) == 0 && award_place(2, 1) == 3 && award_place(3, 2) == 1 && award_place(3, 3) == 0 && award_place(5, 0) > 0 && award_place(5, 1) == 0);
    { double see[4 * 3] = { 9, 5, 1,  9, 5, 1,  9, 5, 1,  4, 8, 1 }, pt[3], first[3], chance[3];   // four voters, three men; the last voter likes the second man
      award_vote(1, see, 3, 4, 30, pt, first, chance);
      assert(fabs(pt[0] - 30 * (7 * 3 + 4) / 4.0) < 1e-9 && fabs(pt[1] - 30 * (4 * 3 + 7) / 4.0) < 1e-9 && fabs(pt[2] - 90) < 1e-9 && fabs(first[0] - 22.5) < 1e-9);
      assert(chance[0] > .98 && chance[1] < .02 && chance[2] == 0 && fabs(chance[0] + chance[1] + chance[2] - 1) < 1e-9); }
    { double see[2 * 2] = { 2, 1, 1, 2 }, pt[2], first[2], chance[2]; award_vote(5, see, 2, 2, 30, pt, first, chance); assert(chance[0] > .4 && chance[0] < .6); }   // an even race
    { double see[2] = { 0, 0 }, pt[2], first[2], chance[2]; award_vote(0, see, 2, 1, 30, pt, first, chance); assert(pt[0] == 0 && chance[0] == 0); }              // nobody has played

    // the lab: every day adds 1 to 5, one more (or less) when his drive beats the day's roll
    LabOdds l = lab_odds(0, 1, 2, 3, 5, 0); assert(fabs(l.fail - .2) < 1e-9 && fabs(l.partial - .2) < 1e-9 && fabs(l.good - .4) < 1e-9 && fabs(l.great - .2) < 1e-9);
    l = lab_odds(0, 1, 2, 3, 5, 1); assert(fabs(l.fail) < 1e-9 && fabs(l.good + l.great - .8) < 1e-9 && fabs(l.great - .4) < 1e-9);
    l = lab_odds(0, 1, 2, 3, 5, -1); assert(fabs(l.good + l.great - .4) < 1e-9 && fabs(l.great) < 1e-9);
    l = lab_odds(0, 2, 2, 6, 10, 0); assert(fabs(l.good + l.great - .6) < 1e-9 && fabs(l.great - .04) < 1e-9);   // two dice of five: 15 of 25 reach six
    l = lab_odds(7, 0, 2, 6, 10, 0); assert(l.good == 1);                                                       // over: what he has is what he gets
    assert(lab_reach(lab_odds(40, 60, 150, 190, 220, 0)) > lab_reach(lab_odds(30, 60, 150, 190, 220, 0)));
    assert(fabs(lab_push(7250) - 1) < 1e-3 && lab_push(0) == 0 && lab_push(-6000) == -1 && fabs(lab_push(725) - .1) < 1e-3);
    // a long injury may cost him talent (worked by hand from GAME::is_injured): under 28 days never; a pitcher hurt pitching risks more, twice that from 30
    assert(injury_drop_odds(27, 25, true, 1, 101) == 0);
    assert(fabs(injury_drop_odds(100, 25, true, 1, 101) - .400) < 2e-3 && fabs(injury_drop_odds(100, 31, true, 1, 101) - .700) < 2e-3);      // 400 in 1000; 800 held at 700
    assert(fabs(injury_drop_odds(100, 25, false, 1, 101) - .500) < 2e-3 && fabs(injury_drop_odds(100, 31, false, 1, 101) - .275) < 2e-3);     // 500; from 30 half of them fall to 50
    assert(fabs(injury_drop_odds(100, 25, true, 2, 101) - .200) < 2e-3 && fabs(injury_drop_odds(100, 25, true, 1, 51) - .200) < 2e-3);        // rarer injuries, and the league's own setting
    assert(injury_position_cost(.25, 60, 52) == 2 && injury_position_cost(1, 60, 70) == 0 && injury_position_cost(0, 60, 40) == 0);   // a shortstop a quarter likely to end at second
    assert(injury_drop_odds(100, 25, true, 1, 0) == 0 && injury_big_odds(30) == 0 && fabs(injury_big_odds(251) - .5) < 2e-3 && injury_big_odds(900) == 1);

    {   // the game's default marks: 2,000 hits by 500s, 300 home runs by 50s, 500 steals by 50s, 200 wins by 100s, 2,000 strikeouts by 1,000s
        Milestone m;
        assert(milestone_next(MS_HOMERS,300,287,&m) && m.step==50 && m.next==300 && m.left==13 && m.near && m.big);
        assert(milestone_next(MS_HOMERS,300,300,&m) && m.next==350 && m.left==50 && !m.near);       // reached: on to the next
        assert(milestone_next(MS_HOMERS,300,141,&m) && m.next==150 && m.near && !m.big);            // the first one told
        assert(!milestone_next(MS_HOMERS,300,88,&m));                                              // 100 is not one
        assert(milestone_next(MS_HITS,2000,2431,&m) && m.next==2500 && m.left==69 && m.near && m.big);
        assert(milestone_next(MS_HITS,2000,1020,&m) && m.next==1500 && m.left==480 && !m.near && !m.big);
        assert(!milestone_next(MS_HITS,2000,400,&m));
        assert(milestone_next(MS_STEALS,500,231,&m) && m.next==250 && m.near);                     // steals: within 20
        assert(milestone_next(MS_STEALS,500,225,&m) && !m.near);
        assert(milestone_next(MS_WINS,200,96,&m) && m.next==100 && m.near && !m.big);
        assert(milestone_next(MS_STRIKEOUTS,2000,2850,&m) && m.next==3000 && m.near && m.big);
        assert(!milestone_next(MS_WINS,0,96,&m) && !milestone_next(MS_WINS,200,0,&m));              // a league without the mark, a man without one
    }
    {   // thirteen home runs at 40 a season: 53 games
        int on, game;
        assert(milestone_when(13,40/162.,100,162,&on,&game) && on==0 && game==53);
        assert(milestone_when(13,40/162.,52,162,&on,&game) && on==1 && game==1);
        assert(milestone_when(13,40/162.,0,162,&on,&game) && on==1 && game==53);
        assert(milestone_when(100,40/162.,0,162,&on,&game) && on==3 && game==81);                  // 405 games: two seasons and a half
        assert(!milestone_when(13,0,100,162,&on,&game));
    }
    puts("PASS injury setbacks, batting orders, farm verdicts, award races, award votes, lab odds");
}
