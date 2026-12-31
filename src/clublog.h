// How far my club's record is from what its men should have made of it, written down for later (the save's .seasons file); no decision reads it.
//   opening   what every club was expected to win with the men it held, what I pay and what is left
//   hold      a man who was well but stayed on the injured list: how long, why, and what it cost next to the one who played
//   season    runs, the Pythagorean record, the wins; what the men who really played, as much as they played, should have won, for every club; who played where in mine
//   october   how far it went
#pragma once
#include <stdint.h>
void clublog_day(uint8_t *league, uint8_t *team, int phase);   // once a day, before anything is done
void clublog_end(int season, int won, int lost, int place, int champion);
