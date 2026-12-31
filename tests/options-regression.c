// The contract options as the game's offer screen takes them.
#include "../src/finance/options.h"
#include <assert.h>
#include <math.h>
#include <stdbool.h>
#include <stdio.h>
static int up(int v) { return (v + 99999) / 100000 * 100000; }   // the screen's figures are rounded up
static int screen(int v) { int d = v > 1000000 ? 100000 : v > 500000 ? 50000 : v > 100000 ? 10000 : v > 50000 ? 5000 : 1000; return (v + d - 1) / d * d; }   // round_money, between $10K and $2M
static int asked;
static double valley(int v, void *x) { asked++; double d = v - *(int *)x; return d * d; }
static double never(int v, void *x) { (void)v; (void)x; return INFINITY; }
static double wall(int v, void *x) { (void)x; return v < 63 ? INFINITY : v; }
static bool from_line(int v, void *x) { asked++; return v >= *(int *)x; }
int main(void) {
    assert(salary_at(40, 1000, 40000) == 40000 && salary_at(15, 50000, 780000) == 780000 && salary_at(16, 50000, 780000) == 800000);   // never under the league's minimum

    // $12M, 10% least: nothing under $1.2M goes through; over it the share asked for; never over the salary
    assert(option_buyout(12000000, 0, 10, up) == 1200000);
    assert(option_buyout(12000000, 25, 10, up) == 3000000);
    assert(option_buyout(12340000, 10, 10, up) == 1300000);
    assert(option_buyout(12000000, 100, 10, up) == 12000000 && option_buyout(780000, 100, 10, up) == 780000);
    assert(option_buyout(12000000, 0, 0, up) == 0);                    // a league without a minimum
    assert(option_buyout(400000000, 100, 50, up) == 400000000);        // no overflow
    for (int want = 10; want <= 100; want++) { asked = 0; assert(option_cheapest(10, 100, valley, &want) == want && asked <= 30); }
    assert(money_step(780000, screen) == 50000);                       // MLB
    assert(money_step(30000, screen) == 1000);                         // KBO: 50000 would be more than the least a man may be paid
    int low = 3; assert(option_cheapest(10, 100, valley, &low) == 10);
    assert(option_cheapest(10, 100, never, 0) == 9 && option_cheapest(10, 100, wall, 0) == 63 && option_cheapest(7, 7, valley, &low) == 7);
    int k[2]; assert(vest_kinds(0, k) == 2 && k[0] == 0 && k[1] == 1); vest_kinds(1, k); assert(k[0] == 2 && k[1] == 3); vest_kinds(2, k); assert(k[0] == 3 && k[1] == 4);
    // the least he takes, from any guess; a guess near it is asked about a few times only
    for (int line = 0; line <= 70; line++) for (int guess = -3; guess <= 75; guess++) { int least = least_taken(8, 64, guess, from_line, &line); assert(least == (line > 64 ? 7 : line < 8 ? 8 : line)); }
    int line = 5000; for (int off = -4; off <= 4; off++) { asked = 0; assert(least_taken(40, 90000, line + off, from_line, &line) == line && asked <= 7); }
    for (int off = 0; off <= 1; off++) { asked = 0; assert(least_taken(40, 90000, line - off, from_line, &line) == line && asked == 2); }   // a guess that is right, or one short
    asked = 0; assert(least_taken(40, 90000, 89000, from_line, &line) == line && asked <= 34);
    int all = 0, none = 90001; asked = 0; assert(least_taken(40, 90000, 5000, from_line, &none) == 39 && asked <= 3);   // nothing would do, or anything: known at once
    asked = 0; assert(least_taken(40, 90000, 5000, from_line, &all) == 40 && asked <= 3);
    puts("options regression ok");
}
