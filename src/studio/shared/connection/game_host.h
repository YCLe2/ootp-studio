#ifndef STUDIO_SHARED_CONNECTION_GAME_HOST_H
#define STUDIO_SHARED_CONNECTION_GAME_HOST_H

#include "studio/shared/connection/team_context.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Reads the managed team, teams, leagues and players of OOTP 27.6.90 (macOS
 * x86_64) from the memory of the current process. It never calls a game function
 * and never writes. Copies go through the kernel, so a stale pointer fails the
 * request instead of crashing the game.
 *
 * Positions were found statically in the build below and compared with what an
 * isolated copy of the game showed and exported (reviews/worklog.md).
 * Any other build is unsupported and none of its memory is read.
 */
#define STUDIO_GAME_BUILD_UUID "1D19E507-8085-3C1A-8DFD-CAD4CED4F88E"

/* Unslid addresses of the globals `_db` and `APP_FRAMEWORK::pt_active`. */
#define STUDIO_GAME_DATABASE_ADDRESS UINT64_C(0x102b3cb20)
#define STUDIO_GAME_PT_ACTIVE_ADDRESS UINT64_C(0x102b325e8)

enum { STUDIO_GAME_NAME_SIZE = 160 };

/* Original name, name and abbreviation of one league, decoded to UTF-8. */
typedef struct {
    char text[3][STUDIO_GAME_NAME_SIZE];
} StudioGameLeagueNames;

/* Caller-owned storage; treat as private. */
typedef struct {
    uint64_t slide;
    uint64_t generation;
    uint64_t fingerprint;
    uint64_t database;
    uint64_t header; /* Hash of what the last context was read from. */
    StudioTeamSnapshot snapshot;
    StudioTeamRow *teams;
    StudioLeagueRow *leagues;
    StudioGameLeagueNames *names;
    StudioReadonlyPlayer *players;
} StudioGameHost;

/* First_generation should be random, so another process does not repeat it. */
void studio_game_host_start(StudioGameHost *host, StudioBuildEvidence build,
                            uint64_t slide, uint64_t first_generation);

/* Frees the tables. The host may be started again. */
void studio_game_host_stop(StudioGameHost *host);

/*
 * Returns a provider that borrows the host. Every context call reads the game
 * again; players are read only when the first row is asked for. Any thread may
 * call it, but only one request at a time.
 *
 * The game changes its data on a thread of its own and on workers, not on the main
 * thread, and offers no lock to a reader. So every table is copied twice and used
 * only if both copies are equal. After a few unequal attempts the request fails.
 * This rejects most changes during a copy but does not prove one point in time: a
 * value that changed and changed back between its two reads is not seen (ABA). Nor
 * does it tell whether the game was halfway through a task, such as a day being
 * simulated. Good enough to show data, not to base a write on.
 *
 * The generation changes when the save is closed or cannot be read, or when the
 * database, manager, team or league objects move. A new team or league also changes
 * it, which only makes the client ask again. It never returns to an earlier value.
 * A reload between two requests that puts every object back at the same address is
 * not seen.
 */
StudioReadonlyProvider studio_game_host_provider(StudioGameHost *host);

#endif
