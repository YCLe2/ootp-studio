// Small questions the editor's pages ask about players and clubs, by number: the pages live in another program
// (src/remote), so nothing here hands out an address inside the game.
#pragma once
#include "game.h"
#include "profile.h"

typedef struct { int id; int32_t birth; int age, pos, team; bool pitcher; char name[96]; } PlayerRow;
typedef enum { SCOPE_MAJOR, SCOPE_MINOR, SCOPE_ORG, SCOPE_IDS } Scope;
int lookup_players(Scope scope, const int *ids, int n, PlayerRow *out, int cap);   // major: on my team's own roster; minor: my affiliates
bool player_name(int id, char *out, size_t cap);
bool player_bars(int id, ProfileBars *out);
typedef struct { bool known, rotation; int team, birth, salary; } PlayerFacts;   // rotation: stamina enough to start in my league
PlayerFacts player_facts(int id);
int club_league(int team);                                // 0: no such club
bool club_nick(int team, char *out, size_t cap);
bool club_logo(int team, char *file, size_t cap);         // file name in the save's web pages
ClubFunds team_funds(int team);
int club_leagues(int *out, int cap);                      // leagues my clubs play in, mine first
