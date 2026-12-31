#include "studio/shared/snapshot/stats_view.h"

#include <string.h>

void studio_stats_view_clear(StudioStatsView *view)
{
    view->revision = 0;
    view->identity = (StudioReadonlyIdentity){0};
    memset(&view->stats, 0, sizeof view->stats);
}

static StudioStatsViewChange drop(StudioStatsView *view, StudioStatsViewChange change,
                                  StudioReadonlyCode code)
{
    studio_stats_view_clear(view);
    view->code = code;
    return change;
}

static bool same_identity(const StudioReadonlyIdentity *a,
                          const StudioReadonlyIdentity *b)
{
    return a->generation == b->generation && a->team_id == b->team_id &&
           a->organization_id == b->organization_id && a->date == b->date;
}

/* An ID with another birth date is another player. */
static bool on_roster(const StudioTeamView *team, int32_t player_id, uint32_t birth_date)
{
    for (uint32_t i = 0; i < team->roster.count; i++)
        if (team->roster.players[i].player_id == player_id)
            return team->roster.players[i].birth_date == birth_date;
    return false;
}

StudioStatsViewChange studio_stats_view_refresh(StudioStatsView *view,
                                                const StudioTeamView *team,
                                                uint32_t seasons_back,
                                                StudioTeamViewAsk ask, void *user)
{
    StudioReadonlyRequest request = {.command = STUDIO_READONLY_STATS};
    StudioReadonlyReply reply;

    if (team->snapshot == 0 || team->selected_count == 0)
        return drop(view, STUDIO_STATS_VIEW_EMPTY, STUDIO_READONLY_NO_REPLY);
    request.identity = team->roster.identity;
    request.stats.seasons_back = seasons_back;
    request.stats.player_count = (uint32_t)team->selected_count;
    for (size_t i = 0; i < team->selected_count; i++)
        request.stats.player_ids[i] = team->selected[i];
    if (!ask(user, &request, &reply))
        return drop(view, STUDIO_STATS_VIEW_DISCONNECTED, STUDIO_READONLY_NO_REPLY);
    if (reply.code != STUDIO_READONLY_OK)
        return drop(view, STUDIO_STATS_VIEW_REFUSED, reply.code);
    if (!same_identity(&reply.identity, &request.identity))
        return drop(view, STUDIO_STATS_VIEW_REFUSED, STUDIO_READONLY_STALE);
    for (uint32_t i = 0; i < reply.stats.player_count; i++)
        if (!on_roster(team, reply.stats.players[i].player_id,
                       reply.stats.players[i].birth_date))
            return drop(view, STUDIO_STATS_VIEW_REFUSED, STUDIO_READONLY_STALE);

    view->code = STUDIO_READONLY_OK;
    /* The client zeroes what follows a name and the unused lines. */
    if (view->revision != 0 && same_identity(&view->identity, &reply.identity) &&
        memcmp(&view->stats, &reply.stats, sizeof view->stats) == 0)
        return STUDIO_STATS_VIEW_SAME;
    view->identity = reply.identity;
    view->stats = reply.stats;
    view->revision = ++view->last_revision;
    return STUDIO_STATS_VIEW_CHANGED;
}
