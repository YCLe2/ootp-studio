#ifndef STUDIO_SHARED_CONNECTION_READONLY_H
#define STUDIO_SHARED_CONNECTION_READONLY_H

#include "studio/shared/connection/eligibility.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Read-only engine entry and dispatch: one request per connected stream fd.
 *
 * The trusted host creates, authenticates (peer check) and closes the blocking
 * fd and sets its timeouts. A timeout ends the request like a disconnect.
 * Nothing here listens, logs, touches files, changes game state or retains
 * requests.
 *
 * Threading: keep blocking transport off the game thread. Either do the IO on a
 * worker and dispatch studio_readonly_handle, which does no IO, to the thread
 * that owns the provider's data, or call studio_readonly_serve on a worker, but
 * only with a provider whose callbacks are safe to run there.
 *
 * Wire format, all integers big-endian:
 *   request   "OSRQ" version:u16 command:u16 length:u32, then payload
 *     STATUS  no payload
 *     ROSTER  identity, limit:u32
 *   response  "OSRP" version:u16 command:u16 code:u16 flags:u16 length:u32
 *     STATUS  identity
 *     ROSTER  identity, count:u32, count * row
 *   row       player_id:u32 birth_date:u32 name:64 original_name:64, both UTF-8
 *             padded with at least one zero
 *   identity  generation:u64 organization_id:u32 team_id:u32 date:u32
 * Flag bit 0 means the roster was truncated. Any code but OK has no payload.
 */
enum {
    STUDIO_READONLY_VERSION = 2, /* 1 had no names */
    STUDIO_READONLY_MAX_ROWS = 256,
    STUDIO_READONLY_NAME_SIZE = 64,
    STUDIO_READONLY_ROW_SIZE = 8 + 2 * STUDIO_READONLY_NAME_SIZE,
    /* The provider must report END within this many next_player calls. */
    STUDIO_READONLY_MAX_SCAN = 262144,
    STUDIO_READONLY_MAX_REQUEST = 12 + 24,
    STUDIO_READONLY_MAX_RESPONSE = 16 + 24 + STUDIO_READONLY_ROW_SIZE * STUDIO_READONLY_MAX_ROWS
};

typedef enum {
    STUDIO_READONLY_STATUS = 1,
    STUDIO_READONLY_ROSTER = 2
} StudioReadonlyCommand;

/* Zero is never sent, so a zeroed reply is not a success. */
typedef enum {
    STUDIO_READONLY_NO_REPLY = 0,
    STUDIO_READONLY_OK,
    STUDIO_READONLY_BAD_MAGIC,
    STUDIO_READONLY_BAD_VERSION,
    STUDIO_READONLY_BAD_COMMAND,
    STUDIO_READONLY_BAD_LENGTH,
    STUDIO_READONLY_BAD_IDENTITY,
    STUDIO_READONLY_BAD_LIMIT,
    STUDIO_READONLY_DENIED,
    STUDIO_READONLY_STALE,
    STUDIO_READONLY_PROVIDER_ERROR,
    STUDIO_READONLY_SCAN_LIMIT
} StudioReadonlyCode;

/* Dates are YYYYMMDD. Generation is opaque, nonzero and must change whenever the
 * game session is reloaded or reconnected, even for the same save. It must not
 * change per request stream: a roster request on a new fd reuses the identity
 * from an earlier status reply. */
typedef struct {
    uint64_t generation;
    int32_t organization_id;
    int32_t team_id;
    uint32_t date;
} StudioReadonlyIdentity;

typedef struct {
    StudioEligibilityInput eligibility;
    StudioReadonlyIdentity identity;
} StudioReadonlyContext;

typedef struct {
    int32_t player_id;
    int32_t team_id;
    uint32_t birth_date;
    bool free_agent;
    bool deleted;
    /* In the player's own script if the game has that, and as entered. NULL:
     * unavailable, sent empty. Valid until the next callback; cut to NAME_SIZE. */
    const char *name;
    const char *original_name;
} StudioReadonlyPlayer;

typedef enum {
    STUDIO_READONLY_NEXT_ERROR = 0,
    STUDIO_READONLY_NEXT_PLAYER,
    STUDIO_READONLY_NEXT_END
} StudioReadonlyNext;

/* Callbacks copy current values out, must not change game state, and are only
 * called while a request is handled. Indexes run from zero without gaps. */
typedef struct {
    void *user;
    bool (*read_context)(void *user, StudioReadonlyContext *out);
    StudioReadonlyNext (*next_player)(void *user, uint32_t index,
                                      StudioReadonlyPlayer *out);
} StudioReadonlyProvider;

/* Caller-owned storage; treat as private. There is nothing to release. */
typedef struct {
    StudioReadonlyProvider provider;
} StudioReadonlyEngine;

/* Copies the provider without calling it. False if a callback is missing. */
bool studio_readonly_start(StudioReadonlyEngine *engine,
                           const StudioReadonlyProvider *provider);

/* Handles one complete request without IO, running callbacks on the calling
 * thread. Returns the response size, or zero if the engine was not started or an
 * argument is NULL. A non-NULL response is always cleared first, all
 * MAX_RESPONSE bytes. */
size_t studio_readonly_handle(const StudioReadonlyEngine *engine,
                              const uint8_t *request, size_t request_size,
                              uint8_t response[STUDIO_READONLY_MAX_RESPONSE]);

/* Serves one request, blocking on the fd and running callbacks on the calling
 * thread; true if a whole response, including an error response, was sent.
 * Bytes after the request are not read. Never closes the fd. */
bool studio_readonly_serve(const StudioReadonlyEngine *engine, int fd);

typedef struct {
    StudioReadonlyCommand command;
    StudioReadonlyIdentity identity; /* Roster only, from a status reply. */
    uint32_t limit;                  /* Roster only, 1..MAX_ROWS. */
} StudioReadonlyRequest;

typedef struct {
    StudioReadonlyCode code;
    StudioReadonlyIdentity identity;
    bool truncated;
    uint32_t count;
    struct {
        int32_t player_id;
        uint32_t birth_date;
        char name[STUDIO_READONLY_NAME_SIZE]; /* Empty: unavailable. */
        char original_name[STUDIO_READONLY_NAME_SIZE];
    } players[STUDIO_READONLY_MAX_ROWS];
} StudioReadonlyReply;

/* Client half: send, then receive once with the same request. Receive returns
 * false and a zeroed reply on disconnect or a malformed response, or, without
 * reading, if the request command is not recognized. */
bool studio_readonly_client_send(int fd, const StudioReadonlyRequest *request);
bool studio_readonly_client_receive(int fd, const StudioReadonlyRequest *request,
                                    StudioReadonlyReply *reply);

#endif
