#ifndef STUDIO_SHARED_SNAPSHOT_TEAM_VIEW_H
#define STUDIO_SHARED_SNAPSHOT_TEAM_VIEW_H

#include "studio/shared/connection/readonly.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * The app's copy of the managed team's players: search, and a selection of up to
 * two. It belongs to one save, team and game date. As soon as an answer has another
 * save or team, is refused, makes no sense or does not come, the players and the
 * selection are dropped together. On another date the players are replaced, and those
 * selected stay if the new roster has them, with the same birth date.
 *
 * It does no IO of its own and is not thread safe.
 */
enum { STUDIO_TEAM_VIEW_MAX_SELECTED = 2 };

typedef enum {
    STUDIO_TEAM_VIEW_SAME = 0,
    STUDIO_TEAM_VIEW_LOADED,       /* There was no team before. */
    STUDIO_TEAM_VIEW_SAVE_CHANGED, /* Another save, or the same one loaded again. */
    STUDIO_TEAM_VIEW_TEAM_CHANGED,
    STUDIO_TEAM_VIEW_DATE_CHANGED, /* All who were selected stay. */
    STUDIO_TEAM_VIEW_PLAYERS_CHANGED, /* A selected player left; the rest stays. The
                                       * date may have changed too. */
    STUDIO_TEAM_VIEW_REFUSED,      /* See code: denied, stale or not readable now. */
    STUDIO_TEAM_VIEW_DISCONNECTED,
    STUDIO_TEAM_VIEW_UNRELIABLE    /* A roster with the same ID twice. */
} StudioTeamViewChange;

/* Sends one request and receives its reply; false without a valid reply. */
typedef bool (*StudioTeamViewAsk)(void *user, const StudioReadonlyRequest *request,
                                  StudioReadonlyReply *reply);

/* Caller-owned; zero it before first use. Read, but change only through here. */
typedef struct {
    /* Changes whenever the players or their identity do. Keep it with anything
     * derived from them, and drop that once it differs. Zero: no players. */
    uint64_t snapshot;
    uint64_t last_snapshot;
    StudioReadonlyCode code; /* Of the last refusal. */
    char team_name[STUDIO_READONLY_NAME_SIZE]; /* Only to be shown; may be empty. */
    char league_name[STUDIO_READONLY_NAME_SIZE];
    StudioReadonlyReply roster;
    int32_t selected[STUDIO_TEAM_VIEW_MAX_SELECTED]; /* Player IDs, in order. */
    size_t selected_count;
} StudioTeamView;

/* Asks for the status and the roster and applies both. Call it before the players
 * are used and regularly while they are shown. */
StudioTeamViewChange studio_team_view_refresh(StudioTeamView *view,
                                              StudioTeamViewAsk ask, void *user);

/* Drops the players and the selection. */
void studio_team_view_clear(StudioTeamView *view);

/*
 * Writes the positions in roster.players that match, in roster order, and returns
 * how many match in all. Every word of the UTF-8 query must be part of the
 * name, of LastFirst without a space, of the original name, or the whole player ID. Case, accents and width
 * do not matter. An empty query matches everyone, an invalid one nobody.
 */
size_t studio_team_view_search(const StudioTeamView *view, const char *query,
                               uint32_t *positions, size_t max);

/* False if the player is not on the roster or two others are selected. */
bool studio_team_view_select(StudioTeamView *view, int32_t player_id);
void studio_team_view_deselect(StudioTeamView *view, int32_t player_id);

#endif
