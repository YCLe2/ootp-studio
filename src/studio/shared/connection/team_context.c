#include "studio/shared/connection/team_context.h"

#include <string.h>
#include <strings.h>

/* NULL if the team is missing or has more than one row. */
static const StudioTeamRow *find_team(const StudioTeamSnapshot *snapshot,
                                      int32_t team_id)
{
    const StudioTeamRow *found = NULL;
    for (size_t i = 0; i < snapshot->team_count; i++) {
        if (snapshot->teams[i].team_id != team_id)
            continue;
        if (found != NULL)
            return NULL;
        found = &snapshot->teams[i];
    }
    return found;
}

static bool is_kbo_name(const char *name)
{
    static const char *const prefixes[] = {
        "KBO", "Korean Baseball Organization", "Korea Baseball Organization",
        "한국 프로야구", "한국프로야구"
    };
    if (name == NULL)
        return false;
    name += strspn(name, " \t");
    for (size_t i = 0; i < sizeof prefixes / sizeof prefixes[0]; i++)
        if (strncasecmp(name, prefixes[i], strlen(prefixes[i])) == 0)
            return true;
    return false;
}

static StudioLeagueEvidence find_league(const StudioTeamSnapshot *snapshot,
                                        int32_t league_id)
{
    const StudioLeagueRow *found = NULL;

    if (snapshot->leagues == NULL ||
        snapshot->league_count > STUDIO_TEAM_MAX_LEAGUES)
        return STUDIO_LEAGUE_UNKNOWN;
    for (size_t i = 0; i < snapshot->league_count; i++) {
        if (snapshot->leagues[i].league_id != league_id)
            continue;
        if (found != NULL)
            return STUDIO_LEAGUE_UNKNOWN;
        found = &snapshot->leagues[i];
    }
    if (found == NULL)
        return STUDIO_LEAGUE_UNKNOWN;
    if (is_kbo_name(found->name) || is_kbo_name(found->abbreviation) ||
        is_kbo_name(found->original_name))
        return STUDIO_LEAGUE_KBO;
    if (found->name == NULL || found->name[strspn(found->name, " \t")] == '\0')
        return STUDIO_LEAGUE_UNKNOWN;
    return STUDIO_LEAGUE_SUPPORTED;
}

const char *studio_team_league_name(const StudioTeamSnapshot *snapshot,
                                    int32_t league_id)
{
    if (find_league(snapshot, league_id) != STUDIO_LEAGUE_SUPPORTED)
        return NULL;
    size_t i = 0;
    while (snapshot->leagues[i].league_id != league_id)
        i++;
    return snapshot->leagues[i].name;
}

static bool read_context(void *user, StudioReadonlyContext *out)
{
    const StudioTeamSnapshot *snapshot = user;

    if (out == NULL)
        return false;
    *out = (StudioReadonlyContext){0};
    if (snapshot == NULL)
        return false;

    out->eligibility.build = snapshot->build;
    out->eligibility.session = snapshot->session;
    out->eligibility.save = snapshot->save;

    /* Without a verified club, the league and identity stay unknown. */
    if (snapshot->teams == NULL || snapshot->team_count > STUDIO_TEAM_MAX_TEAMS ||
        snapshot->managed_team_id <= 0)
        return true;
    const StudioTeamRow *team = find_team(snapshot, snapshot->managed_team_id);
    if (team == NULL || team->league_id <= 0)
        return true;
    if (team->parent_id != 0) {
        out->eligibility.team = STUDIO_TEAM_AFFILIATE; /* refused */
        return true;
    }
    out->eligibility.team = STUDIO_TEAM_CLUB;
    out->eligibility.league = find_league(snapshot, team->league_id);
    out->identity.generation = snapshot->generation;
    out->identity.organization_id = team->team_id;
    out->identity.team_id = team->team_id;
    out->identity.date = snapshot->date;
    if (snapshot->managed_team_name != NULL)
        strlcpy(out->team_name, snapshot->managed_team_name, sizeof out->team_name);
    const char *league = studio_team_league_name(snapshot, team->league_id);
    if (league != NULL)
        strlcpy(out->league_name, league, sizeof out->league_name);
    return true;
}

static StudioReadonlyNext next_player(void *user, uint32_t index,
                                      StudioReadonlyPlayer *out)
{
    const StudioTeamSnapshot *snapshot = user;

    if (out == NULL)
        return STUDIO_READONLY_NEXT_ERROR;
    *out = (StudioReadonlyPlayer){0};
    if (snapshot == NULL || snapshot->players == NULL ||
        snapshot->player_count > STUDIO_TEAM_MAX_PLAYERS)
        return STUDIO_READONLY_NEXT_ERROR;
    if (index >= snapshot->player_count)
        return STUDIO_READONLY_NEXT_END;
    *out = snapshot->players[index];
    return STUDIO_READONLY_NEXT_PLAYER;
}

StudioReadonlyProvider
studio_team_context_provider(const StudioTeamSnapshot *snapshot)
{
    /* The callbacks only read; the cast fits the provider's untyped pointer. */
    return (StudioReadonlyProvider){
        .user = (void *)snapshot,
        .read_context = read_context,
        .next_player = next_player
    };
}
