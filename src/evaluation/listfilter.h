// Which rows of a player list the chosen filters keep (tests/list-regression.c).
#pragma once
#include "grades.h"
enum { ROLE_ALL, ROLE_BATTERS, ROLE_PITCHERS, ROLE_STARTERS, ROLE_RELIEF, ROLE_INFIELD, ROLE_OUTFIELD, ROLE_POSITION = 10 };   // ROLE_POSITION + 2..10: one position
typedef struct { int pos, role, age, years_left, pa, outs; bool forty, il, rotation; int level, traits; } ListFact;                 // years_left: this season included, 0 no contract
typedef struct { int role, age, team_games; bool last_year, forty, healthy, qualified, regular; int age_from, age_to, level, trait; } ListFilter;   // age: 0 all, 1 up to 25, 2 26-30, 3 over 30; age_from, age_to, level 0: any; trait: bits of the personality values (profile_persona) that are high
// A regular: in the rotation, the closer, or a hitter with two plate appearances a team game (about half the games from the start).
static inline bool list_regular(const ListFact *p, int team_games) { return p->pos == 1 ? p->rotation || p->role == 13 : team_games > 0 && p->pa >= 2 * team_games; }
static inline bool list_keeps(const ListFilter *f, const ListFact *p) {
    bool pit = p->pos == 1, sp = pit && p->role == 11;
    switch (f->role) {
        case ROLE_ALL: break;
        case ROLE_BATTERS: if (pit) return false; break;
        case ROLE_PITCHERS: if (!pit) return false; break;
        case ROLE_STARTERS: if (!sp) return false; break;
        case ROLE_RELIEF: if (!pit || sp) return false; break;
        case ROLE_INFIELD: if (p->pos < 3 || p->pos > 6) return false; break;
        case ROLE_OUTFIELD: if (p->pos < 7 || p->pos > 9) return false; break;
        default: if (p->pos != f->role - ROLE_POSITION) return false;
    }
    if ((f->age == 1 && p->age > 25) || (f->age == 2 && (p->age < 26 || p->age > 30)) || (f->age == 3 && p->age < 31)) return false;
    if ((f->age_from && p->age < f->age_from) || (f->age_to && p->age > f->age_to) || (f->level && p->level != f->level) || (f->trait & ~p->traits)) return false;
    if (f->regular && !list_regular(p, f->team_games)) return false;
    if ((f->last_year && p->years_left != 1) || (f->forty && !p->forty) || (f->healthy && p->il)) return false;
    return !f->qualified || (pit ? pit_qualified(p->outs, f->team_games) : bat_qualified(p->pa, f->team_games));
}

// The game's prospect ranking (1 the best, 0 not ranked): ranked ones in order, then the rest by potential and rating.
typedef struct { int rank, pot, ovr; } ProspectKey;
static inline int prospect_order(ProspectKey a, ProspectKey b) {
    if (a.rank != b.rank) return !a.rank ? 1 : !b.rank ? -1 : a.rank - b.rank;
    return a.pot != b.pot ? b.pot - a.pot : b.ovr - a.ovr;
}
