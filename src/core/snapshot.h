#pragma once
#include "../game.h"

enum { CLUB_ROSTER_CAP=200 };
// Value snapshot. No game pointer may outlive the call that reads it.
typedef struct {
    int team,league,year,month,day;
    int active[CLUB_ROSTER_CAP],forty[CLUB_ROSTER_CAP];
    int active_count,forty_count,limit;
    long long payroll;
    ClubFunds funds;
    uint64_t revision;
} ClubSnapshot;
bool club_read(ClubSnapshot *snapshot);
