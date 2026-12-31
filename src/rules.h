// The rules of my league in the open save, read anew every time, and those of the season before (evaluation/rules.h). Main thread.
#pragma once
#include "evaluation/rules.h"
bool league_rules(LeagueRules *now, LeagueRules *before);   // before.season 0: no earlier season was seen; false: no save
void rules_tick(void);                                      // once a game day: keeps the season's rules, logs what a new season changed
