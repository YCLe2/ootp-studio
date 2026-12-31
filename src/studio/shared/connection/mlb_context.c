#include "studio/shared/connection/mlb_context.h"

/* NULL if the team is missing or has more than one row. */
static const StudioMlbTeam *find_team(const StudioMlbSnapshot *snapshot,
                                      int32_t team_id)
{
    const StudioMlbTeam *found = NULL;
    for (size_t i = 0; i < snapshot->team_count; i++) {
        if (snapshot->teams[i].team_id != team_id)
            continue;
        if (found != NULL)
            return NULL;
        found = &snapshot->teams[i];
    }
    return found;
}

/* The MLB club at the top of the managed team's chain, or zero if unverified. */
static int32_t find_organization(const StudioMlbSnapshot *snapshot)
{
    int32_t team_id = snapshot->managed_team_id;

    if (snapshot->top_league != STUDIO_LEAGUE_MODERN_MLB &&
        snapshot->top_league != STUDIO_LEAGUE_HISTORICAL_MLB)
        return 0;
    if (snapshot->mlb_league_id <= 0 || snapshot->teams == NULL ||
        snapshot->team_count > STUDIO_MLB_MAX_TEAMS)
        return 0;

    /* A cycle never reaches a team without a parent, so the bound ends it. */
    for (int i = 0; i < STUDIO_MLB_MAX_CHAIN; i++) {
        if (team_id <= 0)
            return 0;
        const StudioMlbTeam *team = find_team(snapshot, team_id);
        if (team == NULL || team->league_id <= 0)
            return 0;
        /* Only MLB clubs lack a parent, and an MLB club never has one. */
        const bool is_top = team->parent_id == 0;
        if (is_top != (team->league_id == snapshot->mlb_league_id))
            return 0;
        if (is_top)
            return team_id;
        team_id = team->parent_id;
    }
    return 0;
}

static bool read_context(void *user, StudioReadonlyContext *out)
{
    const StudioMlbSnapshot *snapshot = user;

    if (out == NULL)
        return false;
    *out = (StudioReadonlyContext){0};
    if (snapshot == NULL)
        return false;

    out->eligibility.build = snapshot->build;
    out->eligibility.session = snapshot->session;
    out->eligibility.save = snapshot->save;
    out->eligibility.start = snapshot->start;
    out->eligibility.league = snapshot->top_league;

    /* Without a verified club, team, parent and identity stay unknown. */
    const int32_t organization_id = find_organization(snapshot);
    if (organization_id == 0)
        return true;
    out->eligibility.team = snapshot->managed_team_id == organization_id
                                ? STUDIO_TEAM_MLB_CLUB
                                : STUDIO_TEAM_MLB_AFFILIATE;
    out->eligibility.parent = STUDIO_PARENT_CONFIRMED_MLB;
    out->identity.generation = snapshot->generation;
    out->identity.organization_id = organization_id;
    out->identity.team_id = snapshot->managed_team_id;
    out->identity.date = snapshot->date;
    return true;
}

static StudioReadonlyNext next_player(void *user, uint32_t index,
                                      StudioReadonlyPlayer *out)
{
    const StudioMlbSnapshot *snapshot = user;

    if (out == NULL)
        return STUDIO_READONLY_NEXT_ERROR;
    *out = (StudioReadonlyPlayer){0};
    if (snapshot == NULL || snapshot->players == NULL ||
        snapshot->player_count > STUDIO_MLB_MAX_PLAYERS)
        return STUDIO_READONLY_NEXT_ERROR;
    if (index >= snapshot->player_count)
        return STUDIO_READONLY_NEXT_END;
    *out = snapshot->players[index];
    return STUDIO_READONLY_NEXT_PLAYER;
}

StudioReadonlyProvider
studio_mlb_context_provider(const StudioMlbSnapshot *snapshot)
{
    /* The callbacks only read; the cast fits the provider's untyped pointer. */
    return (StudioReadonlyProvider){(void *)snapshot, read_context, next_player};
}
