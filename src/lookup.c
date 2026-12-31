#include "lookup.h"
#include "core.h"
#include "decision.h"
#include <string.h>

int lookup_players(Scope scope, const int *ids, int n, PlayerRow *out, int cap) {
    int total = scope == SCOPE_IDS ? n : g_player_count(), my = g_my_team(), k = 0;
    for (int i = 0; i < total && k < cap; i++) {
        uint8_t *p = scope == SCOPE_IDS ? g_player(ids[i]) : g_player_at(i);
        if (!p || (scope != SCOPE_IDS && (scope == SCOPE_MAJOR ? rd32(p, P_TEAM) != my : !g_mine(p) || (scope == SCOPE_MINOR && rd32(p, P_TEAM) == my)))) continue;
        PlayerRow *r = &out[k++];
        *r = (PlayerRow){ rd32(p, P_ID), rd32(p, P_BIRTH), rd16(p, P_AGE), p[P_POSITION], rd32(p, P_TEAM), p[P_POSITION] == 1 };
        g_player_name(p, r->name, sizeof r->name);
    }
    return k;
}
bool player_name(int id, char *out, size_t cap) { return g_player_name(g_player(id), out, cap); }
bool player_bars(int id, ProfileBars *out) { uint8_t *p = g_player(id); memset(out, 0, sizeof *out); if (p) profile_bars(p, out); return p != NULL; }
PlayerFacts player_facts(int id) {
    uint8_t *p = g_player(id), *club = g_team(g_my_team()); if (!p) return (PlayerFacts){ 0 };
    return (PlayerFacts){ .known = true, .team = rd32(p, P_TEAM), .birth = rd32(p, P_BIRTH), .salary = g_salary_now(p),
                          .rotation = club && starter_eligible(g_stamina(p, g_stamina_scale(rd32(club, TEAM_LEAGUE)))) };
}
int club_league(int team) { uint8_t *t = g_team(team); return t ? rd32(t, TEAM_LEAGUE) : 0; }
static bool word_at(int team, int at, char *out, size_t cap) {
    uint8_t *t = g_team(team); const char *raw = t ? rdptr(t, at) : NULL;
    g_decode(raw, out, cap); return cap && *out;
}
bool club_nick(int team, char *out, size_t cap) { return word_at(team, 0xd8, out, cap); }
bool club_logo(int team, char *file, size_t cap) { return word_at(team, 0x60, file, cap); }
ClubFunds team_funds(int team) { uint8_t *t = g_team(team); return t ? g_club_funds(t) : (ClubFunds){ 0 }; }
int club_leagues(int *out, int cap) {
    uint8_t *db = g_solo_db(); int my = g_my_team(), n = 0;
    for (int t = 0, teams = db ? rd32(db, DB_TEAM_COUNT) : -1; t <= teams && n < cap; t++) {
        uint8_t *tm = g_team(t ? t : my); if (!tm || (t && rd32(tm, TEAM_PARENT) != my)) continue;
        int lg = rd32(tm, TEAM_LEAGUE), k = 0; while (k < n && out[k] != lg) k++;
        if (lg > 0 && k == n) out[n++] = lg;
    }
    return n;
}
