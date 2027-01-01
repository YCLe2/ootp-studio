#ifndef STUDIO_SHARED_CONNECTION_GAME_HOST_H
#define STUDIO_SHARED_CONNECTION_GAME_HOST_H

#include "studio/shared/connection/team_context.h"

#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Reads the managed team, teams, leagues, players, season lines and for the Editor the
 * listed fields of one player (readonly.h) of OOTP 27.6.90 (macOS
 * x86_64) from the memory of the current process. It never calls a game function
 * and never writes. Copies go through the kernel, so a stale pointer fails the
 * request instead of crashing the game.
 *
 * Positions were found statically in the build below and compared with what an
 * isolated copy of the game showed and exported (reviews/worklog.md).
 * Any other build is unsupported and none of its memory is read.
 */
#define STUDIO_GAME_BUILD_UUID "1D19E507-8085-3C1A-8DFD-CAD4CED4F88E"

/* Unslid addresses of the globals `_db`, `APP_FRAMEWORK::pt_active` and
 * `DATABASE::load_database_result`. */
#define STUDIO_GAME_DATABASE_ADDRESS UINT64_C(0x102b3cb20)
#define STUDIO_GAME_PT_ACTIVE_ADDRESS UINT64_C(0x102b325e8)
#define STUDIO_GAME_LOAD_RESULT_ADDRESS UINT64_C(0x1027fa06c)

enum {
    STUDIO_GAME_NAME_SIZE = 160,
    STUDIO_GAME_WATCH_INTERVAL_MS = 10, /* how often to call watch */
    STUDIO_GAME_WATCH_LIMIT_MS = 100    /* a longer pause ends the session */
};

/* Original name, name and abbreviation of one league, decoded to UTF-8. */
typedef struct {
    char text[3][STUDIO_GAME_NAME_SIZE];
} StudioGameLeagueNames;

/* Name in the player's own script if the game has that, and as entered. */
typedef struct {
    char text[2][STUDIO_READONLY_NAME_SIZE];
} StudioGamePlayerNames;

/*
 * All that the watching thread and the thread that serves requests share. The first
 * three never change after start, the next is for the watching thread alone, and the
 * rest are atomic. Requests only read it, and never assign it as a whole.
 */
typedef struct {
    uint64_t slide;
    StudioBuildEvidence build;
    uint64_t (*clock)(void); /* Nanoseconds; replaced only by tests. */
    uint64_t database;   /* Seen by the last watch. */
    _Atomic uint64_t at; /* Time of the last watch, or zero. */
    _Atomic uint64_t breaks; /* Grows whenever the save may have changed. */
} StudioGameWatch;

/* Caller-owned storage; treat as private. The rest is for the serving thread. */
typedef struct {
    StudioGameWatch watch;
    uint64_t generation;
    uint64_t fingerprint;
    uint64_t database;
    uint64_t header; /* Hash of what the last context was read from. */
    uint64_t session; /* Value of watch.breaks at that time. */
    StudioTeamSnapshot snapshot;
    StudioTeamRow *teams;
    StudioLeagueRow *leagues;
    StudioGameLeagueNames *names;
    char team_name[STUDIO_READONLY_NAME_SIZE];
    StudioReadonlyPlayer *players;
    StudioGamePlayerNames *player_names;
} StudioGameHost;

/* First_generation should be random, so another process does not repeat it. */
void studio_game_host_start(StudioGameHost *host, StudioBuildEvidence build,
                            uint64_t slide, uint64_t first_generation);

/* Frees the tables. The host may be started again. */
void studio_game_host_stop(StudioGameHost *host);

/*
 * Looks once whether the save is still open. Call it from one thread, not the one
 * that serves requests, every WATCH_INTERVAL; requests fail while nobody does.
 *
 * The game keeps `load_database_result` at 1 while it loads a save and at 0 from
 * closing one until the next load. Both last far longer than the interval (0.7 s
 * and 5.6 s measured), so a reload is seen even if every object comes back at its
 * old address and no request was made meanwhile. A pause above WATCH_LIMIT counts as
 * a reload. Only a close and load that together take less than twice the limit could
 * be missed.
 */
void studio_game_host_watch(StudioGameHost *host);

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
 * The generation changes when the watch above saw or may have missed a close or
 * load, when the save cannot be read, or when the database, manager, team or league
 * objects move. A new team or league also changes it, which only makes the client
 * ask again. It never returns to an earlier value. Season lines do not change it:
 * they change during a game date. A game that was created but not
 * yet loaded from its save is refused.
 */
StudioReadonlyProvider studio_game_host_provider(StudioGameHost *host);

#endif
