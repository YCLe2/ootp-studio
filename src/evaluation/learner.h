#pragma once
#include "learn.h"
// Learning takes seconds, so it runs beside the game and its result is kept next to the rating notes it came from.
// notes: the save's rating notes; season, today: as the game has them; all on the main thread.
bool learner_ready(void);                                        // something was learned since the last learner_get
bool learner_get(const char *notes, int season, int today, DevFit *fit, LearnNote *note, int *until);   // what was learned from exactly these notes; *until: the first day it is out of date
void learner_start(const char *notes, int season, int today, Ratings own, const int *retired, int nretired);   // takes over own.rows and retired (season by player number, 0: active; NULL: none)
