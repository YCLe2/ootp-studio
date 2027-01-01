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
 *     STATS   identity, seasons_back:u32 count:u32 player_id:u32[2]; the second
 *             ID is zero if the count is 1
 *     FIELDS  identity, player_id:u32 birth_date:u32 group:u32
 *   response  "OSRP" version:u16 command:u16 code:u16 flags:u16 length:u32
 *     STATUS  identity, team_name:64 league_name:64
 *     ROSTER  identity, count:u32, count * row
 *     STATS   identity, league_id:u32 current_season:u32 season:u32 players:u32
 *             lines:u32, players * player, lines * line
 *     FIELDS  identity, player_id:u32 birth_date:u32 position:u32 group:u32 count:u32,
 *             count * (place:u32 value:i32)
 *   row       player_id:u32 birth_date:u32 name:64 original_name:64, both UTF-8
 *             padded with at least one zero
 *   player    player_id:u32 birth_date:u32 position:u32, in the order asked
 *   line      player:u32 (0 or 1, the order asked) kind:u32 league_id:u32 team_id:u32
 *             level:u32 status:u32 counts:i32[12] league_name:64, as the names above
 *   identity  generation:u64 organization_id:u32 team_id:u32 date:u32
 * Flag bit 0 means the roster was truncated. Any code but OK has no payload.
 *
 * STATS sends the season lines as the game keeps them, one per club and league and
 * sometimes more, without adding them up: see players/compare.h. Lines of a league
 * that is not supported are not sent. One line per player, kind and league says that
 * they exist, so that they are not taken for an empty record.
 *
 * FIELDS is for the Editor alone. It sends raw values, some of which the game never
 * shows, of one player and one group. What may be sent is the fixed list in readonly.c;
 * a client cannot name a place in memory. The Assistant must not use these values, so
 * they have a client call and a type of their own and never come in a StudioReadonlyReply.
 */
enum {
    STUDIO_READONLY_VERSION = 6, /* 1 had no names, 2 no stats, 3 no team name, 4 no fields, 5 fewer */
    STUDIO_READONLY_MAX_ROWS = 256,
    STUDIO_READONLY_NAME_SIZE = 64,
    STUDIO_READONLY_ROW_SIZE = 8 + 2 * STUDIO_READONLY_NAME_SIZE,
    /* The provider must report END within this many next_player calls. */
    STUDIO_READONLY_MAX_SCAN = 262144,
    STUDIO_READONLY_MAX_REQUEST = 12 + 36,
    STUDIO_READONLY_MAX_STATS_PLAYERS = 2,
    STUDIO_READONLY_MAX_STATS_LINES = 32, /* Of one request; more is refused. */
    STUDIO_READONLY_MAX_COUNTS = 12,
    STUDIO_READONLY_MAX_FIELDS = 24, /* Of one group. */
    STUDIO_READONLY_MAX_RESPONSE = 16 + 24 + STUDIO_READONLY_ROW_SIZE * STUDIO_READONLY_MAX_ROWS
};

typedef enum {
    STUDIO_READONLY_STATUS = 1,
    STUDIO_READONLY_ROSTER = 2,
    STUDIO_READONLY_STATS = 3,
    STUDIO_READONLY_FIELDS = 4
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
    STUDIO_READONLY_SCAN_LIMIT,
    STUDIO_READONLY_BAD_PLAYERS, /* Season, count or IDs that cannot be asked for. */
    STUDIO_READONLY_NOT_ON_TEAM, /* A player who is not on the managed team, or for
                                  * FIELDS not the one born on that day. */
    STUDIO_READONLY_TOO_MANY_LINES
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
    /* Of the managed team and its league, to be shown. Empty: unavailable. */
    char team_name[STUDIO_READONLY_NAME_SIZE];
    char league_name[STUDIO_READONLY_NAME_SIZE];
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

/* Zero is neither. */
typedef enum {
    STUDIO_READONLY_BATTING = 1,
    STUDIO_READONLY_PITCHING = 2
} StudioReadonlyKind;

typedef enum {
    STUDIO_READONLY_LINE_OK = 1,
    /* The KBO, or a league the save does not name. Only player, kind and league_id are
     * set; the rest, the counts and the name included, is zero. */
    STUDIO_READONLY_LINE_EXCLUDED = 2
} StudioReadonlyLineStatus;

/* Stands for a count that the game's data cannot give, such as outs from 33 innings
 * and 7 outs. Any negative count makes a line damaged. */
enum { STUDIO_READONLY_BAD_COUNT = -1 };

/* Positions in counts. The rest of the array is zero. */
enum {
    STUDIO_BATTING_G, STUDIO_BATTING_PA, STUDIO_BATTING_AB, STUDIO_BATTING_H,
    STUDIO_BATTING_2B, STUDIO_BATTING_3B, STUDIO_BATTING_HR, STUDIO_BATTING_BB,
    STUDIO_BATTING_SO, STUDIO_BATTING_HBP, STUDIO_BATTING_SF, STUDIO_BATTING_COUNTS
};
enum {
    STUDIO_PITCHING_G, STUDIO_PITCHING_GS, STUDIO_PITCHING_OUTS, STUDIO_PITCHING_H,
    STUDIO_PITCHING_HR, STUDIO_PITCHING_BB, STUDIO_PITCHING_SO, STUDIO_PITCHING_HBP,
    STUDIO_PITCHING_ER, STUDIO_PITCHING_COUNTS
};

/* Season lines of one or two players. Only 4-byte fields and text, so there is no
 * padding: zeroed first, two of them can be compared as memory. */
typedef struct {
    int32_t league_id; /* Of the managed club. */
    int32_t current_season;
    int32_t season; /* The one the lines are of. */
    uint32_t player_count;
    struct {
        int32_t player_id;
        uint32_t birth_date;
        int32_t position; /* 1 pitcher. Says nothing about which lines exist. */
    } players[STUDIO_READONLY_MAX_STATS_PLAYERS];
    uint32_t line_count;
    struct {
        uint32_t player; /* Position in players. */
        int32_t kind;    /* StudioReadonlyKind */
        int32_t league_id;
        int32_t team_id; /* Not above zero: the game does not say which club. */
        int32_t level;
        int32_t status; /* StudioReadonlyLineStatus */
        int32_t counts[STUDIO_READONLY_MAX_COUNTS];
        char league_name[STUDIO_READONLY_NAME_SIZE];
    } lines[STUDIO_READONLY_MAX_STATS_LINES];
} StudioReadonlyStats;

typedef struct {
    uint32_t seasons_back; /* 0 the league's current season, 1 the one before. */
    uint32_t player_count; /* 1 or 2; the same player twice is allowed. */
    int32_t player_ids[STUDIO_READONLY_MAX_STATS_PLAYERS];
} StudioReadonlyStatsQuery;

typedef enum {
    STUDIO_READONLY_RUNNING = 1, /* and personality */
    STUDIO_READONLY_HITTING = 2,
    STUDIO_READONLY_THROWING = 3,
    STUDIO_READONLY_FIELDING = 4
} StudioReadonlyGroup;

/* A field that may be sent: its place in the game's player record, as in
 * src/studio/editor/catalog/fields.csv, and its size. One byte is unsigned, two are
 * signed. */
typedef struct {
    uint16_t place;
    uint16_t size;
} StudioReadonlyField;

/* All fields of a group, which is what one answer has. NULL for no such group. */
const StudioReadonlyField *studio_readonly_fields(uint32_t group, uint32_t *count);

typedef struct {
    int32_t player_id;
    uint32_t birth_date; /* As the client knows it: an ID can become someone else's. */
    uint32_t group;
} StudioReadonlyFieldsQuery;

/* Only 4-byte fields, so two zeroed first can be compared as memory. */
typedef struct {
    int32_t player_id;
    uint32_t birth_date;
    int32_t position; /* 1 pitcher, as in the stats. */
    uint32_t group;
    uint32_t count;
    struct {
        uint32_t place;
        int32_t value; /* As stored. Never on the scale of the game's screens. */
    } values[STUDIO_READONLY_MAX_FIELDS]; /* In the order of the list. */
} StudioReadonlyFields;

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
    /* Fills a zeroed out for players of this team, all read together. Returns OK,
     * NOT_ON_TEAM, TOO_MANY_LINES or PROVIDER_ERROR. NULL if there are no stats. */
    StudioReadonlyCode (*read_stats)(void *user, int32_t team_id,
                                     const StudioReadonlyStatsQuery *query,
                                     StudioReadonlyStats *out);
    /* The same for the fields of one player. NULL: every such request is denied. */
    StudioReadonlyCode (*read_fields)(void *user, int32_t team_id,
                                      const StudioReadonlyFieldsQuery *query,
                                      StudioReadonlyFields *out);
} StudioReadonlyProvider;

/* Caller-owned storage; treat as private. There is nothing to release. */
typedef struct {
    StudioReadonlyProvider provider;
} StudioReadonlyEngine;

/* Copies the provider without calling it. False if a callback other than read_stats
 * and read_fields is missing. */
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
    StudioReadonlyIdentity identity; /* From a status reply; not for STATUS. */
    uint32_t limit;                  /* Roster only, 1..MAX_ROWS. */
    StudioReadonlyStatsQuery stats;  /* Stats only. */
} StudioReadonlyRequest;

typedef struct {
    StudioReadonlyCode code;
    StudioReadonlyIdentity identity;
    char team_name[STUDIO_READONLY_NAME_SIZE]; /* Status only, as the next. */
    char league_name[STUDIO_READONLY_NAME_SIZE];
    bool truncated;
    uint32_t count;
    struct {
        int32_t player_id;
        uint32_t birth_date;
        char name[STUDIO_READONLY_NAME_SIZE]; /* Empty: unavailable. */
        char original_name[STUDIO_READONLY_NAME_SIZE];
    } players[STUDIO_READONLY_MAX_ROWS];
    StudioReadonlyStats stats;
} StudioReadonlyReply;

/* Client half, for all but FIELDS: send, then receive once with the same request. Receive returns
 * false and a zeroed reply on disconnect or a malformed response, or, without
 * reading, if the request command is not recognized. */
bool studio_readonly_client_send(int fd, const StudioReadonlyRequest *request);
bool studio_readonly_client_receive(int fd, const StudioReadonlyRequest *request,
                                    StudioReadonlyReply *reply);
/* The same, but all of it by a time of CLOCK_UPTIME_RAW in nanoseconds. A socket's own
 * timeout starts again with every piece that arrives. Zero: no such limit. */
bool studio_readonly_client_receive_by(int fd, const StudioReadonlyRequest *request,
                                       StudioReadonlyReply *reply, uint64_t deadline);

/* Client half for FIELDS: sends and receives. False without a valid answer to exactly
 * this request. The code says whether there are values; without them out is zeroed. */
bool studio_readonly_client_fields(int fd, const StudioReadonlyIdentity *identity,
                                   const StudioReadonlyFieldsQuery *query,
                                   StudioReadonlyCode *code, StudioReadonlyFields *out,
                                   uint64_t deadline);

#endif
