// The three options a contract's last year can carry, by the rules of the game's offer screen (PLAYER_CONTRACT_PAGE):
// a team option has a buyout, from the league's minimum share of that year's salary up to all of it (check_offer,
// handle_page); a player option has nothing to set; a vesting option names what he has to play, and has no buyout.
#pragma once
#include <stdbool.h>
enum { OPT_NONE, OPT_PLAYER, OPT_TEAM, OPT_VESTING };                       // PLAYER_CONTRACT +0xe
enum { VEST_PA, VEST_GAMES, VEST_STARTS, VEST_INNINGS, VEST_FINISHES, VEST_KINDS };   // +0x10
int option_buyout(int salary, int share, int least, int (*round)(int));     // the buyout to type in: share, least: % of the option year's salary
int salary_at(int steps, int unit, int least);   // that many steps of salary, never under the least
int money_step(int least, int (*round)(int));                                // the step salaries are bargained in: the screen's next figure above the league minimum
int option_cheapest(int lo, int hi, double (*cost)(int, void *), void *x);  // the value from lo to hi that costs least (tens first, then ones around the best); lo - 1 when none has a finite cost
int least_taken(int lo, int hi, int guess, bool (*takes)(int, void *), void *x);   // the least from lo to hi that is taken, where more is always taken too; lo - 1 when not even hi is. Looked for from the guess outwards: a near one saves most of the questions
int vest_kinds(int group, int kind[2]);                                     // what can be asked of a hitter (0), starter (1), reliever (2): how many
const char *vest_name(int kind);
const char *option_name(int type);
