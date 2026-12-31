#include "grades.h"
#include "../decision.h"
#include <math.h>

int grade_score(int raw, double mean, double sd) {
    if (raw <= 0 || !(sd > 0)) return 0;
    long s = lround(50 + 10 * (raw - mean) / sd);
    return s < 20 ? 20 : s > 80 ? 80 : (int)s;
}
int grade_top(const short *league, int n, int raw) {
    if (n <= 0 || raw <= 0) return 0;
    int above = 0, same = 0;
    for (int i = 0; i < n; i++) { above += league[i] > raw; same += league[i] == raw; }
    double place = above + (same + 1) / 2.0;
    int top = (int)lround(100 * (same ? place : above) / n);
    return top < 1 ? 1 : top > 100 ? 100 : top;
}
static double ratio(double a, double b) { return b > 0 ? a / b : NAN; }
BatRate bat_rate(const BatLine *b) {
    return (BatRate){ ratio(b->h, b->ab), ratio(b->h + b->bb + b->hp, b->ab + b->bb + b->hp + b->sf),
                      ratio(b->h + b->d + 2 * b->t + 3 * b->hr, b->ab), ratio(b->h - b->hr, b->ab - b->k - b->hr + b->sf) };
}
PitRate pit_rate(const PitLine *p) {
    double ip = p->outs / 3.0;
    return (PitRate){ ratio(9.0 * p->er, ip), ratio(p->h + p->bb, ip), ratio(9.0 * p->k, ip), ratio(9.0 * p->bb, ip) };
}
const char *grade_word(int top) {   // fifths of the league, and its best twentieth
    return top <= 0 ? "-" : top <= 5 ? "최상급" : top <= 20 ? "우수" : top <= 40 ? "평균 이상" : top <= 60 ? "평균" : top <= 80 ? "평균 이하" : "약점";
}
int injury_level(int prone) {       // PLAYER::get_injury_rating_detailed, 27.6.89
    static const int from[] = { 6, 18, 31, 53, 76, 98, 121, 141, 161, 180 };
    int l = 1;
    for (unsigned i = 0; i < sizeof from / sizeof *from; i++) l += prone >= from[i];
    return l;
}
int value_rank(const double *v, int n, double mine, bool high) {
    if (isnan(mine)) return 0;
    int place = 1;
    for (int i = 0; i < n; i++) place += high ? v[i] > mine : v[i] < mine;
    return place;
}
bool bat_qualified(int pa, int team_games) { return team_games > 0 && pa >= team_games * 31 / 10; }
bool pit_qualified(int outs, int team_games) { return team_games > 0 && outs >= 3 * team_games; }
bool rookie_line(int ab, int outs) { return ab <= 130 && outs <= 150; }
int persona_step(int v) { return v <= 40 ? 0 : v <= 80 ? 1 : v <= 120 ? 2 : v <= 160 ? 3 : 4; }
const char *persona_word(int v) { static const char *const w[] = { "매우 낮음", "낮음", "보통", "높음", "매우 높음" }; return w[persona_step(v)]; }
bool suits_rotation(int stamina, int sp, int rp) { return starter_eligible(stamina) && sp >= rp; }
