#pragma once
#include "evaluation/runs.h"
// The league my club plays in, measured: how often each event happens, runs, plate appearances, the game's own wOBA weights and what
// fielding saves by position; this season and the last. Main thread; read again once a day and after a load.
void league_now(LeagueRuns *out);    // also puts it to use here (league_runs)
