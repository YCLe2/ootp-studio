// What a long injury does to a player's talent, as the game rolls it the day he is hurt (GAME::is_injured, 27.6.89; tests/hub-regression.c).
#pragma once
#include <stdbool.h>
// The chance that it costs him talent at all. pitching: a pitcher hurt on the mound; rarity: the game's own divisor for the league's
// injury frequency (get_injury_frequency); setting: the save's talent change randomness (WORLD+0x480).
double injury_drop_odds(int days, int age, bool pitching, double rarity, int setting);
double injury_big_odds(int days);   // and then that it is one of the big drops
// An arm injury can cut his catcher's and infield arm (DEVELOP_PERSON::decrease_talent) until he can no longer play his position.
// lose: the chance it does; here: his rating at his position, elsewhere: his best where he can still play. What that costs him, in rating points.
double injury_position_cost(double lose, double here, double elsewhere);
