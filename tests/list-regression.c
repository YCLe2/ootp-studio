// Filters of the player lists: which rows a choice of role, age, contract and sample keeps.
#include "../src/evaluation/listfilter.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    ListFact ss = { .pos = 6, .age = 25, .years_left = 1, .pa = 520 }, sp = { .pos = 1, .role = 11, .age = 31, .years_left = 3, .outs = 486, .il = true },
             rp = { .pos = 1, .role = 12, .age = 26, .years_left = 2, .outs = 180, .forty = true }, dh = { .pos = 10, .age = 36, .years_left = 0, .pa = 100 };
    ListFilter all = { .team_games = 162 };
    assert(list_keeps(&all, &ss) && list_keeps(&all, &sp) && list_keeps(&all, &rp) && list_keeps(&all, &dh));
    // roles
    ListFilter f = all; f.role = ROLE_BATTERS; assert(list_keeps(&f, &ss) && list_keeps(&f, &dh) && !list_keeps(&f, &sp));
    f.role = ROLE_PITCHERS; assert(list_keeps(&f, &sp) && list_keeps(&f, &rp) && !list_keeps(&f, &ss));
    f.role = ROLE_STARTERS; assert(list_keeps(&f, &sp) && !list_keeps(&f, &rp));
    f.role = ROLE_RELIEF; assert(!list_keeps(&f, &sp) && list_keeps(&f, &rp));
    f.role = ROLE_INFIELD; assert(list_keeps(&f, &ss) && !list_keeps(&f, &dh) && !list_keeps(&f, &sp));
    f.role = ROLE_OUTFIELD; assert(!list_keeps(&f, &ss));
    f.role = ROLE_POSITION + 6; assert(list_keeps(&f, &ss) && !list_keeps(&f, &dh));
    // ages: up to 25, 26-30, 31 and over
    f = all; f.age = 1; assert(list_keeps(&f, &ss) && !list_keeps(&f, &rp));
    f.age = 2; assert(!list_keeps(&f, &ss) && list_keeps(&f, &rp) && !list_keeps(&f, &sp));
    f.age = 3; assert(list_keeps(&f, &sp) && list_keeps(&f, &dh));
    // last year of the contract, 40-man roster, healthy, qualified for the rate titles
    f = all; f.last_year = true; assert(list_keeps(&f, &ss) && !list_keeps(&f, &sp) && !list_keeps(&f, &dh));
    f = all; f.forty = true; assert(list_keeps(&f, &rp) && !list_keeps(&f, &ss));
    f = all; f.healthy = true; assert(!list_keeps(&f, &sp) && list_keeps(&f, &ss));
    f = all; f.qualified = true; assert(list_keeps(&f, &ss) && list_keeps(&f, &sp) && !list_keeps(&f, &rp) && !list_keeps(&f, &dh));
    // an age range typed in: both ends count, 0 leaves an end open
    f = all; f.age_from = 26; f.age_to = 31; assert(list_keeps(&f, &rp) && list_keeps(&f, &sp) && !list_keeps(&f, &ss) && !list_keeps(&f, &dh));
    f = all; f.age_from = 30; assert(list_keeps(&f, &dh) && !list_keeps(&f, &rp));
    // regulars: a hitter who plays half the games, a rotation starter, the closer
    ListFact cl = { .pos = 1, .role = 13, .age = 30, .outs = 120 }; f = all; f.regular = true;
    assert(list_keeps(&f, &ss) && list_keeps(&f, &cl) && !list_keeps(&f, &dh) && !list_keeps(&f, &rp));
    sp.rotation = true; assert(list_keeps(&f, &sp)); sp.rotation = false; assert(!list_keeps(&f, &sp));
    // level and personality: greed (bit 5 of the traits) high
    f = all; f.level = 2; ss.level = 1; rp.level = 2; assert(!list_keeps(&f, &ss) && list_keeps(&f, &rp));
    f = all; f.trait = 1 << 5; ss.traits = 1 << 5 | 1 << 1; assert(list_keeps(&f, &ss) && !list_keeps(&f, &rp));
    // prospects: the game's ranking first (1 on top), then those it doesn't rank, best potential first
    ProspectKey first = { 1, 60, 45 }, tenth = { 10, 80, 50 }, none = { 0, 75, 40 }, lesser = { 0, 75, 35 }, last = { 0, 50, 49 };
    assert(prospect_order(first, tenth) < 0 && prospect_order(tenth, first) > 0 && prospect_order(tenth, none) < 0 && prospect_order(none, tenth) > 0);
    assert(prospect_order(none, lesser) < 0 && prospect_order(lesser, last) < 0 && prospect_order(last, last) == 0);
    puts("PASS list filters");
}
