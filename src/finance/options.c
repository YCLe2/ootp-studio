#include "options.h"
#include <math.h>
int option_buyout(int salary, int share, int least, int (*round)(int)) {
    if (salary <= 0) return 0;
    int v = round((int)((long long)salary * (share > least ? share : least) / 100));
    return v < 0 ? 0 : v > salary ? salary : v;
}
int money_step(int least, int (*round)(int)) { int v = round(least > 0 ? least : 1); return round(v + 1) - v; }
int option_cheapest(int lo, int hi, double (*cost)(int, void *), void *x) {
    enum { STEP = 10 };
    int best = lo - 1; double c = INFINITY;
    for (int v = lo; v <= hi; v = v < hi && v + STEP > hi ? hi : v + STEP) { double k = cost(v, x); if (k < c) { c = k; best = v; } }
    if (best < lo) return best;
    int a = best - STEP + 1, b = best + STEP - 1, mid = best; if (a < lo) a = lo; if (b > hi) b = hi;
    for (int v = a; v <= b; v++) { if (v == mid) continue; double k = cost(v, x); if (k < c) { c = k; best = v; } }
    return best;
}
int least_taken(int lo, int hi, int guess, bool (*takes)(int, void *), void *x) {
    int at = guess < lo ? lo : guess > hi ? hi : guess; bool took = takes(at, x);
    int side = took ? -1 : 1, end = took ? lo : hi, all = took ? lo : lo - 1;   // the line lies that way; all: every value on the way answers alike
    if (at == end) return all;
    if (takes(at + side, x) != took) return took ? at : at + 1;   // right beside the guess
    at += side; if (at == end || takes(end, x) == took) return all;
    for (int step = 2; (end - at) * side > step; step *= 2) {   // outwards in growing steps, until one is past it
        int next = at + side * step; if (takes(next, x) != took) { end = next; break; }
        at = next;
    }
    int no = took ? end : at, yes = took ? at : end;
    while (yes - no > 1) { int mid = no + (yes - no) / 2; if (takes(mid, x)) yes = mid; else no = mid; }
    return yes;
}
int vest_kinds(int group, int kind[2]) {
    kind[0] = group == 0 ? VEST_PA : group == 1 ? VEST_STARTS : VEST_INNINGS; kind[1] = group == 0 ? VEST_GAMES : group == 1 ? VEST_INNINGS : VEST_FINISHES; return 2;
}
const char *vest_name(int kind) { static const char *const n[VEST_KINDS] = { "타석", "경기 출전", "선발 등판", "이닝", "경기 마무리" }; return kind >= 0 && kind < VEST_KINDS ? n[kind] : ""; }
const char *option_name(int type) { static const char *const n[] = { "", "선수 옵션", "팀 옵션", "베스팅 옵션" }; return type >= 0 && type <= OPT_VESTING ? n[type] : ""; }
int salary_at(int steps, int unit, int least) { long long v = (long long)steps * unit; return v < least ? least : (int)v; }
