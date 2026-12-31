#ifndef STUDIO_SHARED_CONNECTION_MLB_CONTEXT_H
#define STUDIO_SHARED_CONNECTION_MLB_CONTEXT_H

#include "studio/shared/connection/readonly.h"

#include <stddef.h>
#include <stdint.h>

/*
 * Adapts a trusted host snapshot to StudioReadonlyProvider.
 *
 * OPEN DEPENDENCY: nothing here obtains evidence. The host must supply it from
 * an authoritative source, which does not exist yet. Until it does, leave
 * unconfirmed fields zero; requests are then denied. Never fill in the start or
 * top league from a year, date or name.
 */
enum {
    STUDIO_MLB_MAX_TEAMS = 16384,
    /* Teams from the managed team up to its MLB club, both included. */
    STUDIO_MLB_MAX_CHAIN = 8,
    /* Leaves room for END within the provider scan limit. */
    STUDIO_MLB_MAX_PLAYERS = STUDIO_READONLY_MAX_SCAN - 1
};

typedef struct {
    int32_t team_id;
    int32_t parent_id; /* Zero: no parent. */
    int32_t league_id;
} StudioMlbTeam;

/*
 * Owned by the host. The snapshot and both arrays must stay valid and unchanged
 * while any engine started with its provider can handle a request. Generation
 * and date follow StudioReadonlyIdentity.
 */
typedef struct {
    StudioBuildEvidence build;
    StudioSessionEvidence session;
    StudioSaveEvidence save;
    StudioStartEvidence start;
    /* What the league with mlb_league_id was confirmed to be. */
    StudioLeagueEvidence top_league;
    int32_t mlb_league_id; /* Confirmed MLB top league, zero if unknown. */

    uint64_t generation;
    int32_t managed_team_id; /* The team actually managed, not its parent. */
    uint32_t date;

    const StudioMlbTeam *teams;
    size_t team_count;
    /* NULL means unavailable and is an error, even with a zero count. */
    const StudioReadonlyPlayer *players;
    size_t player_count;
} StudioMlbSnapshot;

/*
 * Returns a provider that borrows the snapshot; nothing is copied, cached or
 * allocated. A NULL snapshot gives a provider whose callbacks report errors.
 *
 * The context is allowed only if the managed team's parents lead to a team
 * without a parent in the confirmed MLB league. Each team on the way must have
 * exactly one row and positive team and league IDs. Unrelated rows are not
 * validated.
 *
 * next_player returns raw rows of every team. Use the provider only through
 * studio_readonly_handle or studio_readonly_serve, which check eligibility
 * first and select the managed team's players.
 */
StudioReadonlyProvider
studio_mlb_context_provider(const StudioMlbSnapshot *snapshot);

#endif
