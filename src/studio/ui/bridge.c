#include "studio/ui/bridge.h"

#include <string.h>

StudioUIPlayer studio_ui_player(const StudioTeamView *view, uint32_t i)
{
    return (StudioUIPlayer){view->roster.players[i].player_id,
                            view->roster.players[i].birth_date,
                            view->roster.players[i].name,
                            view->roster.players[i].original_name};
}

StudioUIField studio_ui_field(const StudioReadonlyFields *fields, uint32_t i)
{
    return (StudioUIField){fields->values[i].place, fields->values[i].value};
}

StudioUILine studio_ui_line(const StudioStatsView *view, uint32_t i)
{
    return (StudioUILine){view->stats.lines[i].kind, view->stats.lines[i].league_id,
                          view->stats.lines[i].status != STUDIO_READONLY_LINE_OK,
                          view->stats.lines[i].league_name};
}

int32_t studio_ui_position(const StudioStatsView *view, uint32_t player)
{
    return view->stats.players[player].position;
}

const char *studio_ui_team_name(const StudioTeamView *view) { return view->team_name; }
const char *studio_ui_league_name(const StudioTeamView *view)
{
    return view->league_name;
}
const char *studio_ui_compared_league(const StudioComparison *comparison)
{
    return comparison->league_name;
}

void studio_ui_select(StudioTeamView *view, const int32_t *ids, size_t count)
{
    if (view->selected_count == count &&
        (count == 0 || memcmp(view->selected, ids, count * sizeof *ids) == 0))
        return;
    while (view->selected_count > 0)
        studio_team_view_deselect(view, view->selected[0]);
    for (size_t i = 0; i < count; i++)
        (void)studio_team_view_select(view, ids[i]);
}

StudioUIAbility studio_ui_ability(const StudioLeagueScale *league, uint32_t i)
{
    return (StudioUIAbility){league->abilities[i].average, league->abilities[i].spread};
}

void studio_ui_set_ability(StudioLeagueScale *league, uint32_t i, StudioUIAbility ability)
{
    league->abilities[i].average = ability.average;
    league->abilities[i].spread = ability.spread;
}

const char *studio_ui_scale_name(const StudioLeagueScale *league) { return league->name; }

void studio_ui_set_scale_name(StudioLeagueScale *league, const char *name)
{
    strlcpy(league->name, name, sizeof league->name);
}
