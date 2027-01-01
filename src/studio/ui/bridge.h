/* What the app's Swift code sees of the C modules. */
#ifndef STUDIO_UI_BRIDGE_H
#define STUDIO_UI_BRIDGE_H

#include "studio/assistant/players/compare.h"
#include "studio/shared/connection/client.h"
#include "studio/shared/connection/league.h"
#include "studio/shared/snapshot/stats_view.h"
#include "studio/shared/snapshot/team_view.h"

/* Swift sees C arrays as tuples, which cannot be indexed. Indexes are not checked.
 * Text lives as long as what it is read from. */
typedef struct {
    int32_t player_id;
    uint32_t birth_date;
    const char *name, *original_name;
} StudioUIPlayer;

typedef struct {
    int32_t kind, league_id;
    bool excluded;
    const char *league_name;
} StudioUILine;

typedef struct {
    uint32_t place;
    int32_t value;
} StudioUIField;

typedef struct {
    int32_t average;
    double spread;
} StudioUIAbility;

/* For the mock editor alone (league.h). */
StudioUIAbility studio_ui_ability(const StudioLeagueScale *league, uint32_t i);
void studio_ui_set_ability(StudioLeagueScale *league, uint32_t i, StudioUIAbility ability);
const char *studio_ui_scale_name(const StudioLeagueScale *league);
void studio_ui_set_scale_name(StudioLeagueScale *league, const char *name);

StudioUIField studio_ui_field(const StudioReadonlyFields *fields, uint32_t i);
StudioUIPlayer studio_ui_player(const StudioTeamView *view, uint32_t i);
StudioUILine studio_ui_line(const StudioStatsView *view, uint32_t i);
int32_t studio_ui_position(const StudioStatsView *view, uint32_t player);
const char *studio_ui_team_name(const StudioTeamView *view);
const char *studio_ui_league_name(const StudioTeamView *view);
const char *studio_ui_compared_league(const StudioComparison *comparison);

/* Selects exactly these players, in this order. */
void studio_ui_select(StudioTeamView *view, const int32_t *ids, size_t count);

#endif
