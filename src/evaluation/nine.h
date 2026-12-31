// A club's best nine against one hand, the order they bat in and the depth chart behind them: the one calculation the
// batting-order page shows and the game is given (tests/office-regression.c).
#pragma once
#include "../hub.h"
#include "orders.h"
typedef struct { int man[9], field[9]; double runs, raa, index; bool ok, clash; } Nine;   // man: index into bats by batting spot, field: his position; runs a game; index: his three tools; clash: a man locked to a position or spot could not have it
// side: 0 against right-handers, 1 left. Without the DH the pitcher bats ninth: man -1, field 1. ok false: a position nobody can fill.
Nine club_nine(const HubBat *bats, int nbats, int side, int preset, bool dh);
enum { START_NEVER = 0, START_TIRED = 1, CATCHER_RESTS = 6 };                             // the game's start option for a backup; from 2 up: every so many games
typedef struct { int back[11][2], every[11][2], sub[11], hit[4], run[2]; } Depth;         // men are indices into bats, -1 none; back and sub by position 2-9, in the order the game asks them
Depth club_depth(const HubBat *bats, int nbats, const Nine *q, int side);
