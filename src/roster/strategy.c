#include "strategy.h"
#include "../evaluation/runs.h"
#include <math.h>
#include <string.h>
#include <stdio.h>
// ---- team strategy: situational, rebuilt from the roster on every analysis -----------------------
// The game reads the team strategy from a cell picked by the inning (1-6 / 7-8 / 9+) and my side's
// score (down 4+ / down 2-3 / tied or +-1 / up 2-3 / up 4+), then adds each player's own adjustment
// (GAME::get_strategy_mod, clamped to +-6). So the team cells carry the situation - how MLB managers
// play by run expectancy and win probability - and the roster's team-wide strengths, while the
// players' adjustments carry each one's own ability.
//
// Situation, from the win model of the league being played (evaluation/runs.h), so a league that scores less bunts more:
//   a gamble (steal, extra base, bunting for a hit, guarding, playing in ...): how good the odds must be for it to pay (break-even);
//     easier than in an early close game: up from the middle, harder: down;
//   giving something up (sacrifice, squeeze, walking a man on purpose): what it does to the chance of winning even when it comes off,
//     for how much a plate appearance matters there;
//   both count for less where little hangs on the play (far ahead or behind);
//   a better man (pinch hitter and runner, hooks): how much a plate appearance matters there (leverage).
typedef double Cells[TS_INN][TS_SCORE];
static const int INN[TS_INN][2] = { { 0, 5 }, { 6, 7 }, { 8, 8 } }, LEAD[TS_SCORE][2] = { { -6, -4 }, { -3, -2 }, { -1, 1 }, { 2, 3 }, { 4, 6 } };
typedef struct { const WinModel *w; bool home; int inn, lead; } Spot;
static double at(Spot s, int outs, int bases, int runs) { return win_then(s.w, s.home, s.inn, s.lead, outs, bases, runs); }
static double ev(Spot s, int outs, int bases, int e) { return win_event(s.w, s.home, s.inn, s.lead, outs * 8 + bases, e); }
static double ratio(double up, double all) { return all > 1e-7 ? fmin(1, fmax(0, up / all)) : 1; }
enum { ON1 = 1, ON2 = 2, ON3 = 4 };
static double steal_even(Spot s) { double v = 0; for (int o = 0; o < 3; o++) { double out = at(s, o + 1, 0, 0); v += ratio(at(s, o, ON1, 0) - out, at(s, o, ON2, 0) - out); } return v / 3; }
static double run_even(Spot s) { double v = 0; for (int o = 0; o < 3; o++) { double out = at(s, o + 1, ON1, 0); v += ratio(at(s, o, ON1 | ON3, 0) - out, at(s, o, ON1, 1) - out); } return v / 3; }
static double bunt_even(Spot s) {
    double v = 0; const double *r = league_runs()->rate;
    for (int o = 0; o < 3; o++) { double out = at(s, o + 1, 0, 0), swing = 0; for (int e = 0; e < EV_N; e++) swing += r[e] * ev(s, o, 0, e); v += ratio(swing - out, at(s, o, ON1, 0) - out); }
    return v / 3;
}
static double give(Spot s, int t) {   // to the club that does it
    if (t == T_SAC) return at(s, 1, ON2, 0) - at(s, 0, ON1, 0);
    if (t == T_SQUEEZE) return (at(s, 1, 0, 1) - at(s, 0, ON3, 0) + at(s, 2, 0, 1) - at(s, 1, ON3, 0)) / 2;
    double v = 0; static const int on[] = { ON2, ON3, ON2 | ON3 };   // first base open: the walk is given by the other side
    for (int o = 1; o < 3; o++) for (int k = 0; k < 3; k++) v += at(s, o, on[k], 0) - at(s, o, on[k] | ON1, 0);
    return v / 6;
}
static double field_even(Spot s, int t) {   // the odds at which the alignment stops paying, seen from the hitters' side
    double v = 0; int n = 0;
    for (int o = 0; o < 3; o++) {
        if (t == T_IF_IN && o < 2) { double stop = at(s, o + 1, 0, 1) - at(s, o + 1, ON3, 0), through = at(s, o, ON1, 1) - at(s, o + 1, 0, 1); v += 1 - ratio(stop, stop + through); n++; }
        if (t == T_GUARD) { double saved = ev(s, o, ON1, EV_2B) - ev(s, o, ON1, EV_1B), lost = ev(s, o, ON1, EV_1B) - ev(s, o, ON1, EV_OUT); v += 1 - ratio(saved, saved + lost); n++; }
        if (t == T_OF_DEPTH) { double saved = at(s, o, ON1, 1) - at(s, o, ON1 | ON3, 0), lost = at(s, o, ON2, 1) - at(s, o, ON1, 1); v += 1 - ratio(saved, saved + lost); n++; }
        if (t == T_HOLD) { double saved = at(s, o, ON2, 0) - at(s, o, ON1, 0), lost = ev(s, o, ON1, EV_1B) - at(s, o, ON1, 0); v += 1 - ratio(saved, saved + lost); n++; }
        if (t == T_PITCH_AROUND) { double walk = at(s, o, ON1 | ON2, 0) - at(s, o, ON2, 0), hit = ev(s, o, ON2, EV_1B) - at(s, o, ON2, 0); v += ratio(walk, hit); n++; }
    }
    return n ? v / n : 0;
}
static bool in_field(int t) { return t == T_IBB || t == T_IF_IN || t == T_GUARD || t == T_OF_DEPTH || t == T_HOLD || t == T_PITCH_AROUND || t == T_CORNERS || t == T_HOOK_SP || t == T_HOOK_RP; }
static double judge(Spot s, int t) {
    switch (t) {
        case T_STEAL: return steal_even(s);
        case T_RUN: return run_even(s);
        case T_HIT_RUN: return (steal_even(s) + run_even(s)) / 2;
        case T_BUNT_HIT: return bunt_even(s);
        case T_SAC: case T_SQUEEZE: case T_IBB: return give(s, t) / win_swing(s.w, s.home, s.inn, s.lead);
        case T_CORNERS: return (give(s, T_SAC) + give(s, T_SQUEEZE)) / 2 / win_swing(s.w, s.home, s.inn, s.lead);
        case T_PR: return at(s, 1, ON1, 1) - at(s, 1, ON1 | ON3, 0);
        case T_PH_POS: case T_PH_P: case T_HOOK_SP: case T_HOOK_RP: return win_swing(s.w, s.home, s.inn, s.lead);
        default: return field_even(s, t);
    }
}
static double SIT[TS_COUNT][TS_INN][TS_SCORE];   // -5..+5, for the league in use
static void situate(void) {
    static LeagueRuns made; const LeagueRuns *L = league_runs(); if (!memcmp(&made, L, sizeof made)) return;
    static WinModel w; win_model(&w); made = *L; memset(SIT, 0, sizeof SIT);
    double swings[2][9][13]; for (int home = 0; home < 2; home++) for (int i = 0; i < 9; i++) for (int l = -6; l <= 6; l++) swings[home][i][l + 6] = home && i == 8 && l > 0 ? 0 : win_swing(&w, home, i, l);
    for (int t = 0; t < TS_COUNT; t++) {
        if (t == T_IF_SHIFT || t == T_OF_SHIFT) continue;
        Cells x, stake; double most = 0;
        for (int a = 0; a < TS_INN; a++) for (int b = 0; b < TS_SCORE; b++) {
            double v = 0, swing = 0; int n = 0;
            for (int i = INN[a][0]; i <= INN[a][1]; i++) for (int l = LEAD[b][0]; l <= LEAD[b][1]; l++) for (int home = 0; home < 2; home++) {
                if (home && i == 8 && l > 0 && !in_field(t)) continue;   // the home club does not bat with a lead in the ninth
                if (!home && i == 8 && l < 0 && in_field(t)) continue;   // nor does it field when it trails
                v += judge((Spot){ &w, in_field(t) ? !home : home, i, in_field(t) ? -l : l }, t); swing += swings[in_field(t) ? !home : home][i][(in_field(t) ? -l : l) + 6]; n++;
            }
            stake[a][b] = swing / n; x[a][b] = v / n; most = fmax(most, fabs(x[a][b]));
        }
        bool gives = t == T_SAC || t == T_SQUEEZE || t == T_IBB || t == T_CORNERS, better = t == T_PR || t == T_PH_POS || t == T_PH_P || t == T_HOOK_SP || t == T_HOOK_RP;
        double mid = x[0][2];
        for (int a = 0; a < TS_INN; a++) for (int b = 0; b < TS_SCORE; b++) {
            double v = x[a][b]; if (most <= 0) continue;
            SIT[t][a][b] = 5 * (gives ? v / most : better ? (v - mid) / most : v > mid ? (mid - v) / fmax(1e-6, 1 - mid) : (mid - v) / fmax(1e-6, mid));
            if (SIT[t][a][b] > 0 && !better) SIT[t][a][b] *= fmin(1, stake[a][b] / stake[0][2]);   // worth doing, but little hangs on it
        }
    }
}
static const char *const SIT_WHY[TS_COUNT] = {
    [T_STEAL] = "뒤질수록 아웃이 귀해 필요한 성공률이 올라가 줄이고, 후반 접전엔 조금 늘림. 개인 능력은 선수별 조정으로",
    [T_RUN] = "후반 접전엔 한 베이스를 더, 크게 뒤질 땐 주루사를 피함. 개인 능력은 선수별 조정으로",
    [T_PR] = "후반 접전에만 대주자",
    [T_PH_POS] = "레버리지가 큰 후반 접전에 대타, 초반엔 수비·타석 유지",
    [T_PH_P] = "투수 타석: 한 타석이 승부를 많이 가르는 후반 접전일수록 대타",
    [T_HOOK_SP] = "타순 세 바퀴째 약해지는 선발, 후반 접전일수록 빨리 교체. 크게 이기거나 지면 선발이 이닝을 먹음",
    [T_HOOK_RP] = "접전일수록 빨리 바꿈",
    [T_BUNT_HIT] = "상황에 따른 차이가 작아 기본값에 가까움. 개인 능력은 선수별 조정으로",
    [T_SAC] = "아웃 하나와 바꾸는 번트는 성공해도 승리 확률이 줄어 전체로 줄이고, 뒤질수록 더 줄임",
    [T_HIT_RUN] = "도루·추가 진루와 같은 기준: 뒤질수록 줄임",
    [T_SQUEEZE] = "한 점이 승부를 가르는 접전에 늘리고, 뒤질 땐 줄임",
    [T_PITCH_AROUND] = "후반 접전에 위험한 타자와 승부를 피함, 앞설 땐 주자를 늘리지 않게 정면 승부",
    [T_IBB] = "평균 타자를 거르는 고의 4구는 어느 상황에서도 손해 → 줄이고, 앞설수록 더 줄임",
    [T_HOLD] = "앞설 땐 주자의 한 베이스보다 아웃이 중요해 덜 묶음",
    [T_GUARD] = "앞설 땐 장타보다 안타로 주자가 쌓이는 게 더 위험해 줄임, 후반 접전엔 기본값",
    [T_IF_IN] = "3루 주자 한 점이 승부를 가르는 후반 접전에 전진, 앞설 땐 정상 수비",
    [T_OF_DEPTH] = "한 점이 급한 후반 접전에 전진, 후반에 앞서면 뒤로(장타 방지)",
    [T_CORNERS] = "상대가 번트를 댈 만한 후반 접전에 코너 전진",
    [T_IF_SHIFT] = "시프트는 게임이 타자별 타구 방향으로 정함 → 기본값",
    [T_OF_SHIFT] = "시프트는 게임이 타자별 타구 방향으로 정함 → 기본값",
};
static double zz(double r) { return (r - 50) / 10; }   // league-relative rating in standard deviations
static int rnd(double v) { return (int)lround(v); }
static int clamp5(int v) { return v < -5 ? -5 : v > 5 ? 5 : v; }

#define WHY(i, ...) do { size_t _l = strlen(plan->why[i]); snprintf(plan->why[i] + _l, sizeof plan->why[i] - _l, __VA_ARGS__); } while (0)
void strategy_compute(TeamPlan *plan,StrategyInput input) {
    situate();
    int add_all[TS_COUNT] = { 0 }, add_late[TS_COUNT] = { 0 };   // to every cell / to innings 7+ when within three runs
    for (int i = 0; i < TS_COUNT; i++) plan->why[i][0] = 0;
    for (int i = 0; i < TS_COUNT; i++) WHY(i, "%s", SIT_WHY[i]);
    // Small team adjustments because each player also has his own tactics.
    if (input.hitters>=6) {
        int steal=rnd(zz(input.steal)), run=rnd(zz(input.running));
        int speed=rnd(zz(input.speed)), contact=rnd(zz(input.contact));
        int small=rnd((input.speed-input.power)/15);
        add_late[T_STEAL]=(steal>0)-(steal<0);
        add_late[T_RUN]=(run>0)-(run<0);
        add_all[T_BUNT_HIT]=(speed>0)-(speed<0);
        add_late[T_HIT_RUN]=(contact>0)-(contact<0);
        add_late[T_SAC]=add_late[T_SQUEEZE]=(small>0)-(small<0);
        WHY(T_STEAL," · 선발 타자 도루 %.0f",input.steal);
        WHY(T_RUN," · 선발 타자 주루 %.0f",input.running);
        WHY(T_BUNT_HIT," · 주력 %.0f",input.speed);
        WHY(T_HIT_RUN," · 삼진 회피 %.0f",input.contact);
        WHY(T_SAC," · 주력 %.0f, 파워 %.0f",input.speed,input.power);
        WHY(T_SQUEEZE," · 주력 %.0f, 파워 %.0f",input.speed,input.power);
    }
    if (input.outfielders>=3) {
        int range=rnd(zz(input.outfield));
        add_late[T_OF_DEPTH]=(range>0)-(range<0);
        WHY(T_OF_DEPTH," · 외야 범위 %.0f",input.outfield);
    }
    // pinch runner: how much faster the bench's fastest runner is than the lineup's slowest
    if (input.nb) { add_late[T_PR] = rnd(zz(50 + input.bspd - input.lmin_spd)); WHY(T_PR, " · 벤치 최고 스피드 %.0f vs 주전 최저 %.0f", input.bspd, input.lmin_spd); }
    else { add_all[T_PR] = -2; WHY(T_PR, " · 벤치에 야수 없음"); }
    // pinch hitter: the best bench bat against the bottom of the order
    if (input.nb) { add_late[T_PH_POS] = rnd(zz(50 + input.bbat - input.worst)); WHY(T_PH_POS, " · 벤치 최고 타격 %.0f vs 하위 타선 %.0f", input.bbat, input.worst); }
    else { add_all[T_PH_POS] = -2; WHY(T_PH_POS, " · 벤치에 야수 없음"); }
    // starter's hook: bullpen's best four against the rotation, and how long the starters last
    add_all[T_HOOK_SP] = rnd(zz(50 + input.penq - input.rotq) - zz(input.rotstm));
    WHY(T_HOOK_SP, " · 필승조 %.0f vs 선발 %.0f, 선발 체력 %.0f", input.penq, input.rotq, input.rotstm);
    // reliever's hook: how many input.good arms there are to go to (half the bullpen is average)
    add_all[T_HOOK_RP] = clamp5(rnd((input.good - input.np / 2.0) / 2));
    WHY(T_HOOK_RP, " · 리그 평균 이상 가용 불펜 %d/%d명", input.good, input.rested);
    if (input.rested<input.np) {
        if (input.rested<4) {
            add_all[T_HOOK_SP]=(int)fmin(add_all[T_HOOK_SP],-1);
            add_all[T_HOOK_RP]=(int)fmin(add_all[T_HOOK_RP],-1);
        }
        WHY(T_HOOK_SP," · 휴식 충분한 구원 %d명",input.rested);
        WHY(T_HOOK_RP," · 피로 투수 %d명 제외",input.np-input.rested);
    }
    // pitching around: a staff with control can work the edges without walking the park
    add_all[T_PITCH_AROUND] = rnd(zz(input.ctl));
    WHY(T_PITCH_AROUND, " · 투수진 평균 제구 %.0f", input.ctl);
    // holding runners: a strong-armed catcher stops the running game on his own
    add_all[T_HOLD] = -rnd(zz(input.carm));
    WHY(T_HOLD, " · 주전 포수 송구 %.0f", input.carm);
    // infield/corners in: rangy infielders give up fewer hits playing in
    add_all[T_IF_IN] = add_all[T_CORNERS] = rnd(zz(input.ifd));
    WHY(T_IF_IN, " · 주전 내야 수비 범위·송구 %.0f", input.ifd); WHY(T_CORNERS, " · 주전 내야 수비 범위·송구 %.0f", input.ifd);
    // Reduce aggressive late moves if the bench cannot cover substitutions.
    if (!input.nb) {
        add_all[T_PH_P]=-2;
        WHY(T_PH_P," · 가용 야수 없음");
    }
    add_late[T_GUARD]=input.ifd<45 ? -1 : 0;
    WHY(T_GUARD," · 내야 수비 %.0f",input.ifd);
    // no DH: the pitcher bats - bunting him and walking the eighth hitter to get to him pay
    if (!input.dh) {
        add_all[T_SAC] = add_all[T_SQUEEZE] = 1; add_all[T_IBB] = 1;
        WHY(T_SAC, " · 지명타자 없음: 투수 타석 번트"); WHY(T_IBB, " · 지명타자 없음: 8번 거르고 투수 상대");
    } else WHY(T_PH_P, " · 지명타자 리그라 쓰이지 않음");

    for (int t = 0; t < TS_COUNT; t++)
        for (int a = 0; a < TS_INN; a++)
            for (int b = 0; b < TS_SCORE; b++) {
                int v = rnd(SIT[t][a][b]) + add_all[t] + (a > 0 && b >= 1 && b <= 3 ? add_late[t] : 0);
                if (t == T_PH_P && input.dh) v = 0;
                plan->grid[a][b][t] = clamp5(v) + 5;
            }
    for (int t = 0; t < TS_COUNT; t++) plan->value[t] = plan->grid[0][2][t];
}

const char *strategy_check(void) {
    situate();
    static const int one_run[] = { T_SAC, T_SQUEEZE, T_IF_IN, T_IBB, T_PR };
    for (unsigned i = 0; i < sizeof one_run / sizeof *one_run; i++) {
        int t = one_run[i];
        if (!(SIT[t][2][2] > SIT[t][1][2] - .1 && SIT[t][1][2] > SIT[t][0][2] - .1)) return "한 점 작전이 후반 접전에서 줄어듦";
        for (int a = 0; a < TS_INN; a++) if (SIT[t][a][0] > SIT[t][a][2] + 1 || SIT[t][a][4] > SIT[t][a][2] + 1) return "크게 뒤지거나 앞설 때 한 점 작전이 더 많음";
    }
    return NULL;
}
