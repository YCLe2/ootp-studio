#ifndef STUDIO_SHARED_CONNECTION_TEAM_CONTEXT_H
#define STUDIO_SHARED_CONNECTION_TEAM_CONTEXT_H

#include "studio/shared/connection/readonly.h"

#include <stddef.h>
#include <stdint.h>

/*
 * Adapts a trusted host snapshot to StudioReadonlyProvider.
 *
 * Nothing here reads the game; game_host.h supplies the snapshot. Unconfirmed
 * fields stay zero, and requests are then denied.
 */
enum {
    STUDIO_TEAM_MAX_TEAMS = 16384,
    STUDIO_TEAM_MAX_LEAGUES = 4096,
    /* Teams from the managed team up to its top club, both included. */
    STUDIO_TEAM_MAX_CHAIN = 8,
    /* Leaves room for END within the provider scan limit. */
    STUDIO_TEAM_MAX_PLAYERS = STUDIO_READONLY_MAX_SCAN - 1
};

typedef struct {
    int32_t team_id;
    int32_t parent_id; /* Zero: no parent. */
    int32_t league_id;
} StudioTeamRow;

/* UTF-8 names as the game stores them. NULL means unavailable. */
typedef struct {
    int32_t league_id;
    const char *name;
    const char *abbreviation;
    const char *original_name; /* Optional: the name before it was changed. */
} StudioLeagueRow;

/*
 * Owned by the host. The snapshot, its arrays and names must stay valid and
 * unchanged while any engine started with its provider can handle a request.
 * Generation and date follow StudioReadonlyIdentity.
 */
typedef struct {
    StudioBuildEvidence build;
    StudioSessionEvidence session;
    StudioSaveEvidence save;

    uint64_t generation;
    int32_t managed_team_id; /* The team actually managed, not its parent. */
    uint32_t date;

    const StudioTeamRow *teams;
    size_t team_count;
    const StudioLeagueRow *leagues;
    size_t league_count;
    /* NULL means unavailable and is an error, even with a zero count. */
    const StudioReadonlyPlayer *players;
    size_t player_count;
} StudioTeamSnapshot;

/*
 * Returns a provider that borrows the snapshot; nothing is copied, cached or
 * allocated. A NULL snapshot gives a provider whose callbacks report errors.
 *
 * The context is allowed if the managed team's parents lead to a club without a
 * parent whose league is not the KBO. Each team on the way must have exactly one
 * row and positive team and league IDs, and the club's league exactly one row
 * with a name. Unrelated rows are not validated.
 *
 * The KBO is recognised by name, abbreviation or original name, including names
 * that continue after it, such as a KBO second-team league. A KBO with all three
 * changed is not recognised.
 *
 * next_player returns raw rows of every team. Use the provider only through
 * studio_readonly_handle or studio_readonly_serve, which check eligibility
 * first and select the managed team's players.
 */
StudioReadonlyProvider
studio_team_context_provider(const StudioTeamSnapshot *snapshot);

#endif
