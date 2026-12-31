// Money as the editor writes it: millions, or whole dollars in a league that pays thousands. The text lives until some dozens of others are made.
#pragma once
#include <stdbool.h>
extern bool money_small;                       // whole dollars (LeagueRules.small_money)
const char *money_text(double v, int places);    // "$1.23M", "$42,800"
const char *money_move(double v, int places);    // "+1.2M", "+$1,200"
const char *money_plain(double v, int places);   // "1.2M", "$1,200"
double money_ceil(double v);                     // up to the next amount worth naming in talks: 100,000, or 100
const char *money_exact(double v);               // "$780,000" in any league
