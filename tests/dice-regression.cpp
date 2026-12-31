// Held dice against the C++ library's own generator, the one the game rolls with.
extern "C" {
#include "../src/dice.h"
}
#include <cassert>
#include <cstdio>
#include <random>
static std::mt19937 game(99);
static void *his(void) { return &game; }
static void *none(void) { return nullptr; }
int main() {
    Dice d, e; dice_init(his); game.discard(700); std::mt19937 was = game;
    dice_hold(&d, 5489); game.discard(9999); assert(game() == 4123659995u);   // the standard's own check value
    dice_hold(&e, 7); std::mt19937 seven(7); for (int i = 0; i < 2000; i++) assert(game() == seven());
    std::mt19937 outer(5489); outer.discard(10000); dice_give(&e); assert(game == outer);
    dice_give(&d); assert(game == was); dice_give(&d); assert(game == was);
    dice_init(none); dice_hold(&d, 1); dice_give(&d);
    dice_init(nullptr); dice_hold(&d, 1); dice_give(&d); assert(game == was);
    puts("PASS held dice: the library's generator, nested, given back");
}
