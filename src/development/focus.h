// Development focus: a player's points over his ratings, and when the club's monthly assignment is due (tests/focus-regression.c).
#pragma once
#include <stdbool.h>
// Shares budget over n sliders (at most 100 each) by the room each rating has left, times gain (what a point of it is worth) where given.
// What is left goes evenly to the sliders with no room, lowest tier first. The parts always add up to budget.
void focus_allocate(const int *room, const int *tier, const double *gain, int n, int budget, int *out);
// Dates are yyyymmdd; last: the day of the last assignment (0: never). same_load: the game has been open on this save since then.
// Due in a new month, and when the save was opened again from before the assignment could be kept.
bool focus_due(int last, int today, bool same_load);
