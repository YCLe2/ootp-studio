#include "studio/shared/connection/readonly.h"

#include <errno.h>
#include <poll.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <time.h>

#ifndef SO_NOSIGPIPE
#error "SO_NOSIGPIPE is required (macOS only)"
#endif

enum {
    MAGIC_SIZE = 4,
    REQUEST_HEADER = 12,
    RESPONSE_HEADER = 16,
    IDENTITY_SIZE = 20,
    STATUS_SIZE = IDENTITY_SIZE + 2 * STUDIO_READONLY_NAME_SIZE,
    ROSTER_PREFIX = IDENTITY_SIZE + 4, /* Identity plus limit or count. */
    ROW_SIZE = STUDIO_READONLY_ROW_SIZE,
    ROW_NAME = 8,
    ROW_ORIGINAL_NAME = ROW_NAME + STUDIO_READONLY_NAME_SIZE,
    STATS_REQUEST = IDENTITY_SIZE + 16,
    STATS_PREFIX = IDENTITY_SIZE + 20,
    STATS_PLAYER = 12,
    LINE_COUNTS = 24,
    LINE_NAME = LINE_COUNTS + 4 * STUDIO_READONLY_MAX_COUNTS,
    LINE_SIZE = LINE_NAME + STUDIO_READONLY_NAME_SIZE,
    FLAG_TRUNCATED = 1
};

_Static_assert(REQUEST_HEADER + STATS_REQUEST == STUDIO_READONLY_MAX_REQUEST,
               "the largest request");
_Static_assert(STATS_PREFIX + STUDIO_READONLY_MAX_STATS_PLAYERS * STATS_PLAYER +
                       STUDIO_READONLY_MAX_STATS_LINES * LINE_SIZE <=
                   STUDIO_READONLY_MAX_RESPONSE - RESPONSE_HEADER,
               "stats fit in a response");

static const uint8_t request_magic[MAGIC_SIZE] = {'O', 'S', 'R', 'Q'};
static const uint8_t response_magic[MAGIC_SIZE] = {'O', 'S', 'R', 'P'};

static void put16(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
}

static void put32(uint8_t *p, uint32_t v)
{
    put16(p, v >> 16);
    put16(p + 2, v);
}

static uint32_t get16(const uint8_t *p)
{
    return (uint32_t)p[0] << 8 | p[1];
}

static uint32_t get32(const uint8_t *p)
{
    return get16(p) << 16 | get16(p + 2);
}

/* Out-of-range IDs become zero, which every caller rejects. */
static int32_t get_id(const uint8_t *p)
{
    uint32_t v = get32(p);
    return v <= INT32_MAX ? (int32_t)v : 0;
}

static void put_identity(uint8_t *p, const StudioReadonlyIdentity *id)
{
    put32(p, (uint32_t)(id->generation >> 32));
    put32(p + 4, (uint32_t)id->generation);
    put32(p + 8, (uint32_t)id->organization_id);
    put32(p + 12, (uint32_t)id->team_id);
    put32(p + 16, id->date);
}

/* The field is already zeroed. */
static void put_name(uint8_t *p, const char *name)
{
    if (name != NULL)
        memcpy(p, name, strnlen(name, STUDIO_READONLY_NAME_SIZE - 1));
}

/* False if the text does not end within the field. */
static bool get_name(const uint8_t *p, char out[STUDIO_READONLY_NAME_SIZE])
{
    memcpy(out, p, STUDIO_READONLY_NAME_SIZE);
    return out[STUDIO_READONLY_NAME_SIZE - 1] == '\0';
}

static StudioReadonlyIdentity get_identity(const uint8_t *p)
{
    StudioReadonlyIdentity id = {
        .generation = (uint64_t)get32(p) << 32 | get32(p + 4),
        .organization_id = get_id(p + 8),
        .team_id = get_id(p + 12),
        .date = get32(p + 16)
    };
    return id;
}

static bool date_valid(uint32_t date)
{
    static const uint8_t days[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    uint32_t year = date / 10000, month = date / 100 % 100, day = date % 100;
    if (year < 1000 || year > 9999 || month < 1 || month > 12)
        return false;
    bool leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    return day >= 1 && day <= days[month - 1] + (month == 2 && leap ? 1u : 0u);
}

static bool identity_valid(const StudioReadonlyIdentity *id)
{
    return id->generation != 0 && id->organization_id > 0 && id->team_id > 0 &&
           date_valid(id->date);
}

static bool identity_equal(const StudioReadonlyIdentity *a,
                           const StudioReadonlyIdentity *b)
{
    return a->generation == b->generation &&
           a->organization_id == b->organization_id &&
           a->team_id == b->team_id && a->date == b->date;
}

/* Reads the context and yields its identity only for an accepted session. */
static StudioReadonlyCode read_allowed(const StudioReadonlyProvider *provider,
                                       StudioReadonlyContext *out)
{
    *out = (StudioReadonlyContext){0};
    if (!provider->read_context(provider->user, out))
        return STUDIO_READONLY_PROVIDER_ERROR;
    if (!studio_eligibility_is_allowed(
            studio_eligibility_evaluate(&out->eligibility)) ||
        !identity_valid(&out->identity) ||
        out->identity.team_id != out->identity.organization_id)
        return STUDIO_READONLY_DENIED;
    return STUDIO_READONLY_OK;
}

static StudioReadonlyCode collect(const StudioReadonlyProvider *provider,
                                  int32_t team_id, uint32_t limit, uint8_t *rows,
                                  uint32_t *count, bool *truncated)
{
    for (uint32_t index = 0; index < STUDIO_READONLY_MAX_SCAN; index++) {
        StudioReadonlyPlayer player = {0};
        StudioReadonlyNext next =
            provider->next_player(provider->user, index, &player);
        if (next == STUDIO_READONLY_NEXT_END)
            return STUDIO_READONLY_OK;
        if (next != STUDIO_READONLY_NEXT_PLAYER)
            return STUDIO_READONLY_PROVIDER_ERROR;
        if (player.player_id <= 0 || player.team_id != team_id ||
            player.free_agent || player.deleted)
            continue;
        if (*count == limit) {
            *truncated = true;
            return STUDIO_READONLY_OK;
        }
        if (!date_valid(player.birth_date))
            return STUDIO_READONLY_PROVIDER_ERROR;
        uint8_t *row = rows + *count * ROW_SIZE;
        put32(row, (uint32_t)player.player_id);
        put32(row + 4, player.birth_date);
        put_name(row + ROW_NAME, player.name);
        put_name(row + ROW_ORIGINAL_NAME, player.original_name);
        ++*count;
    }
    return STUDIO_READONLY_SCAN_LIMIT;
}

static bool query_valid(const StudioReadonlyStatsQuery *query)
{
    if (query->seasons_back > 1 || query->player_count < 1 ||
        query->player_count > STUDIO_READONLY_MAX_STATS_PLAYERS)
        return false;
    for (uint32_t i = 0; i < STUDIO_READONLY_MAX_STATS_PLAYERS; i++)
        if (i < query->player_count ? query->player_ids[i] <= 0
                                    : query->player_ids[i] != 0)
            return false;
    return true;
}

/* An excluded line must not carry anything of the record. */
static bool line_valid(const StudioReadonlyStats *stats, uint32_t i)
{
    if (stats->lines[i].player >= stats->player_count ||
        (stats->lines[i].kind != STUDIO_READONLY_BATTING &&
         stats->lines[i].kind != STUDIO_READONLY_PITCHING))
        return false;
    if (stats->lines[i].status == STUDIO_READONLY_LINE_OK)
        return stats->lines[i].league_id > 0 && stats->lines[i].level >= 0 &&
               stats->lines[i].league_name[0] != '\0';
    if (stats->lines[i].status != STUDIO_READONLY_LINE_EXCLUDED ||
        stats->lines[i].team_id != 0 || stats->lines[i].level != 0 ||
        stats->lines[i].league_name[0] != '\0')
        return false;
    for (int k = 0; k < STUDIO_READONLY_MAX_COUNTS; k++)
        if (stats->lines[i].counts[k] != 0)
            return false;
    return true;
}

static bool stats_valid(const StudioReadonlyStats *stats,
                        const StudioReadonlyStatsQuery *query)
{
    if (stats->league_id <= 0 || stats->current_season < 1000 ||
        stats->current_season > 9999 ||
        stats->season != stats->current_season - (int32_t)query->seasons_back ||
        stats->player_count != query->player_count ||
        stats->line_count > STUDIO_READONLY_MAX_STATS_LINES)
        return false;
    for (uint32_t i = 0; i < stats->player_count; i++)
        if (stats->players[i].player_id != query->player_ids[i] ||
            !date_valid(stats->players[i].birth_date) || stats->players[i].position < 0)
            return false;
    for (uint32_t i = 0; i < stats->line_count; i++)
        if (!line_valid(stats, i))
            return false;
    return true;
}

/* Returns the size. */
static uint32_t put_stats(uint8_t *p, const StudioReadonlyStats *stats)
{
    const uint8_t *start = p;
    put32(p, (uint32_t)stats->league_id);
    put32(p + 4, (uint32_t)stats->current_season);
    put32(p + 8, (uint32_t)stats->season);
    put32(p + 12, stats->player_count);
    put32(p + 16, stats->line_count);
    p += STATS_PREFIX - IDENTITY_SIZE;
    for (uint32_t i = 0; i < stats->player_count; i++, p += STATS_PLAYER) {
        put32(p, (uint32_t)stats->players[i].player_id);
        put32(p + 4, stats->players[i].birth_date);
        put32(p + 8, (uint32_t)stats->players[i].position);
    }
    for (uint32_t i = 0; i < stats->line_count; i++, p += LINE_SIZE) {
        put32(p, stats->lines[i].player);
        put32(p + 4, (uint32_t)stats->lines[i].kind);
        put32(p + 8, (uint32_t)stats->lines[i].league_id);
        put32(p + 12, (uint32_t)stats->lines[i].team_id);
        put32(p + 16, (uint32_t)stats->lines[i].level);
        put32(p + 20, (uint32_t)stats->lines[i].status);
        for (int k = 0; k < STUDIO_READONLY_MAX_COUNTS; k++)
            put32(p + LINE_COUNTS + 4 * k, (uint32_t)stats->lines[i].counts[k]);
        put_name(p + LINE_NAME, stats->lines[i].league_name);
    }
    return (uint32_t)(p - start);
}

/* Negative counts are kept: they show that a line is damaged. */
static int32_t get_signed(const uint8_t *p)
{
    const uint32_t v = get32(p);
    return v <= INT32_MAX ? (int32_t)v : -(int32_t)(UINT32_MAX - v) - 1;
}

/* False if the size does not fit the counts in it or a name has no end. */
static bool get_stats(const uint8_t *p, uint32_t size, StudioReadonlyStats *out)
{
    if (size < STATS_PREFIX - IDENTITY_SIZE)
        return false;
    out->league_id = get_signed(p);
    out->current_season = get_signed(p + 4);
    out->season = get_signed(p + 8);
    out->player_count = get32(p + 12);
    out->line_count = get32(p + 16);
    if (out->player_count > STUDIO_READONLY_MAX_STATS_PLAYERS ||
        out->line_count > STUDIO_READONLY_MAX_STATS_LINES ||
        size != STATS_PREFIX - IDENTITY_SIZE + out->player_count * STATS_PLAYER +
                    out->line_count * LINE_SIZE)
        return false;
    p += STATS_PREFIX - IDENTITY_SIZE;
    for (uint32_t i = 0; i < out->player_count; i++, p += STATS_PLAYER) {
        out->players[i].player_id = get_signed(p);
        out->players[i].birth_date = get32(p + 4);
        out->players[i].position = get_signed(p + 8);
    }
    for (uint32_t i = 0; i < out->line_count; i++, p += LINE_SIZE) {
        out->lines[i].player = get32(p);
        out->lines[i].kind = get_signed(p + 4);
        out->lines[i].league_id = get_signed(p + 8);
        out->lines[i].team_id = get_signed(p + 12);
        out->lines[i].level = get_signed(p + 16);
        out->lines[i].status = get_signed(p + 20);
        for (int k = 0; k < STUDIO_READONLY_MAX_COUNTS; k++)
            out->lines[i].counts[k] = get_signed(p + LINE_COUNTS + 4 * k);
        if (!get_name(p + LINE_NAME, out->lines[i].league_name))
            return false;
    }
    return true;
}

static StudioReadonlyCode collect_stats(const StudioReadonlyProvider *provider,
                                        int32_t team_id,
                                        const StudioReadonlyStatsQuery *query,
                                        uint8_t *payload, uint32_t *size)
{
    StudioReadonlyStats stats;
    memset(&stats, 0, sizeof stats);
    if (provider->read_stats == NULL)
        return STUDIO_READONLY_PROVIDER_ERROR;
    const StudioReadonlyCode code =
        provider->read_stats(provider->user, team_id, query, &stats);
    if (code == STUDIO_READONLY_NOT_ON_TEAM || code == STUDIO_READONLY_TOO_MANY_LINES)
        return code;
    if (code != STUDIO_READONLY_OK || !stats_valid(&stats, query))
        return STUDIO_READONLY_PROVIDER_ERROR;
    *size = put_stats(payload, &stats);
    return STUDIO_READONLY_OK;
}

static bool command_valid(uint32_t command)
{
    return command == STUDIO_READONLY_STATUS || command == STUDIO_READONLY_ROSTER ||
           command == STUDIO_READONLY_STATS;
}

static uint32_t request_length(uint32_t command)
{
    return command == STUDIO_READONLY_ROSTER  ? ROSTER_PREFIX
           : command == STUDIO_READONLY_STATS ? STATS_REQUEST
                                              : 0;
}

/* Needs a full header. On OK, *length is the exact payload size. */
static StudioReadonlyCode check_header(const uint8_t *request, uint32_t *length)
{
    if (get16(request + 4) != STUDIO_READONLY_VERSION)
        return STUDIO_READONLY_BAD_VERSION;
    uint32_t command = get16(request + 6);
    if (!command_valid(command))
        return STUDIO_READONLY_BAD_COMMAND;
    *length = request_length(command);
    return get32(request + 8) == *length ? STUDIO_READONLY_OK
                                         : STUDIO_READONLY_BAD_LENGTH;
}

static StudioReadonlyCode dispatch(const StudioReadonlyProvider *provider,
                                   const uint8_t *request, size_t size,
                                   uint8_t *payload, uint32_t *payload_size,
                                   bool *truncated)
{
    if (size < MAGIC_SIZE || memcmp(request, request_magic, MAGIC_SIZE) != 0)
        return STUDIO_READONLY_BAD_MAGIC;
    if (size < REQUEST_HEADER)
        return STUDIO_READONLY_BAD_LENGTH;
    uint32_t length = 0;
    StudioReadonlyCode code = check_header(request, &length);
    if (code != STUDIO_READONLY_OK)
        return code;
    if (size != REQUEST_HEADER + (size_t)length)
        return STUDIO_READONLY_BAD_LENGTH;

    const uint32_t command = get16(request + 6);
    const uint8_t *fields = request + REQUEST_HEADER + IDENTITY_SIZE;
    StudioReadonlyIdentity wanted = {0}, before = {0};
    StudioReadonlyContext context;
    StudioReadonlyStatsQuery query = {0};
    uint32_t limit = 0, count = 0;
    if (command != STUDIO_READONLY_STATUS) {
        wanted = get_identity(request + REQUEST_HEADER);
        if (!identity_valid(&wanted))
            return STUDIO_READONLY_BAD_IDENTITY;
    }
    if (command == STUDIO_READONLY_ROSTER) {
        limit = get32(fields);
        if (limit == 0 || limit > STUDIO_READONLY_MAX_ROWS)
            return STUDIO_READONLY_BAD_LIMIT;
    } else if (command == STUDIO_READONLY_STATS) {
        query.seasons_back = get32(fields);
        query.player_count = get32(fields + 4);
        for (int i = 0; i < STUDIO_READONLY_MAX_STATS_PLAYERS; i++)
            query.player_ids[i] = get_signed(fields + 8 + 4 * i);
        if (!query_valid(&query))
            return STUDIO_READONLY_BAD_PLAYERS;
    }

    /* Everything above runs before the provider is first called. */
    code = read_allowed(provider, &context);
    if (code != STUDIO_READONLY_OK)
        return code;
    before = context.identity;
    put_identity(payload, &before);
    *payload_size = IDENTITY_SIZE;
    if (command == STUDIO_READONLY_STATUS) {
        put_name(payload + IDENTITY_SIZE, context.team_name);
        put_name(payload + IDENTITY_SIZE + STUDIO_READONLY_NAME_SIZE,
                 context.league_name);
        *payload_size = STATUS_SIZE;
        return STUDIO_READONLY_OK;
    }
    if (!identity_equal(&wanted, &before))
        return STUDIO_READONLY_STALE;
    uint32_t stats_size = 0;
    if (command == STUDIO_READONLY_STATS)
        code = collect_stats(provider, before.team_id, &query, payload + IDENTITY_SIZE,
                             &stats_size);
    else
        code = collect(provider, before.team_id, limit, payload + ROSTER_PREFIX,
                       &count, truncated);
    if (code != STUDIO_READONLY_OK)
        return code;

    /* Two accepted contexts with equal identities also have equal evidence:
     * the policy fixes every field. */
    code = read_allowed(provider, &context);
    if (code != STUDIO_READONLY_OK)
        return code;
    if (!identity_equal(&before, &context.identity))
        return STUDIO_READONLY_STALE;
    if (command == STUDIO_READONLY_STATS) {
        *payload_size = IDENTITY_SIZE + stats_size;
        return STUDIO_READONLY_OK;
    }
    put32(payload + IDENTITY_SIZE, count);
    *payload_size = ROSTER_PREFIX + count * ROW_SIZE;
    return STUDIO_READONLY_OK;
}

bool studio_readonly_start(StudioReadonlyEngine *engine,
                           const StudioReadonlyProvider *provider)
{
    if (engine == NULL)
        return false;
    *engine = (StudioReadonlyEngine){0};
    if (provider == NULL || provider->read_context == NULL ||
        provider->next_player == NULL)
        return false;
    engine->provider = *provider;
    return true;
}

size_t studio_readonly_handle(const StudioReadonlyEngine *engine,
                              const uint8_t *request, size_t request_size,
                              uint8_t response[STUDIO_READONLY_MAX_RESPONSE])
{
    if (response == NULL)
        return 0;
    memset(response, 0, STUDIO_READONLY_MAX_RESPONSE);
    if (engine == NULL || engine->provider.read_context == NULL ||
        engine->provider.next_player == NULL || request == NULL)
        return 0;
    uint32_t payload_size = 0;
    bool truncated = false;
    StudioReadonlyCode code =
        dispatch(&engine->provider, request, request_size,
                 response + RESPONSE_HEADER, &payload_size, &truncated);
    if (code != STUDIO_READONLY_OK) {
        memset(response, 0, STUDIO_READONLY_MAX_RESPONSE);
        payload_size = 0;
        truncated = false;
    }
    memcpy(response, response_magic, MAGIC_SIZE);
    put16(response + 4, STUDIO_READONLY_VERSION);
    put16(response + 6, request_size >= 8 ? get16(request + 6) : 0);
    put16(response + 8, (uint32_t)code);
    put16(response + 10, truncated ? FLAG_TRUNCATED : 0);
    put32(response + 12, payload_size);
    return RESPONSE_HEADER + (size_t)payload_size;
}

/* False once the time has come; a deadline of zero never does. */
static bool wait_for_data(int fd, uint64_t deadline)
{
    while (deadline != 0) {
        const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (now >= deadline)
            return false;
        const uint64_t left = (deadline - now) / 1000000 + 1;
        struct pollfd wanted = {.fd = fd, .events = POLLIN};
        const int n = poll(&wanted, 1, left < 60000 ? (int)left : 60000);
        if (n > 0)
            return true;
        if (n < 0 && errno != EINTR)
            return false;
    }
    return true;
}

static bool read_all(int fd, uint8_t *data, size_t size, uint64_t deadline)
{
    while (size > 0) {
        if (!wait_for_data(fd, deadline))
            return false;
        ssize_t n = recv(fd, data, size, 0);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return false;
        data += n;
        size -= (size_t)n;
    }
    return true;
}

static bool write_all(int fd, const uint8_t *data, size_t size)
{
    while (size > 0) {
        ssize_t n = send(fd, data, size, 0);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return false;
        data += n;
        size -= (size_t)n;
    }
    return true;
}

/* macOS also fails this when the peer is already gone, which is fine here. */
static bool disable_sigpipe(int fd)
{
    int on = 1;
    return setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on) == 0;
}

bool studio_readonly_serve(const StudioReadonlyEngine *engine, int fd)
{
    uint8_t request[STUDIO_READONLY_MAX_REQUEST];
    uint8_t response[STUDIO_READONLY_MAX_RESPONSE];
    size_t size = MAGIC_SIZE;
    uint32_t length = 0;
    /* Check the magic first so a short legacy message cannot stall us. */
    if (!disable_sigpipe(fd) || !read_all(fd, request, MAGIC_SIZE, 0))
        return false;
    if (memcmp(request, request_magic, MAGIC_SIZE) == 0) {
        if (!read_all(fd, request + size, REQUEST_HEADER - MAGIC_SIZE, 0))
            return false;
        size = REQUEST_HEADER;
        if (check_header(request, &length) == STUDIO_READONLY_OK) {
            if (!read_all(fd, request + size, length, 0))
                return false;
            size += length;
        }
    }
    size = studio_readonly_handle(engine, request, size, response);
    return size > 0 && write_all(fd, response, size);
}

bool studio_readonly_client_send(int fd, const StudioReadonlyRequest *request)
{
    uint8_t data[STUDIO_READONLY_MAX_REQUEST] = {0};
    if (request == NULL || !command_valid((uint32_t)request->command))
        return false;
    const uint32_t length = request_length((uint32_t)request->command);
    uint8_t *fields = data + REQUEST_HEADER + IDENTITY_SIZE;
    memcpy(data, request_magic, MAGIC_SIZE);
    put16(data + 4, STUDIO_READONLY_VERSION);
    put16(data + 6, (uint32_t)request->command);
    put32(data + 8, length);
    /* A status request may leave its other fields uninitialized. */
    if (request->command != STUDIO_READONLY_STATUS)
        put_identity(data + REQUEST_HEADER, &request->identity);
    if (request->command == STUDIO_READONLY_ROSTER) {
        put32(fields, request->limit);
    } else if (request->command == STUDIO_READONLY_STATS) {
        put32(fields, request->stats.seasons_back);
        put32(fields + 4, request->stats.player_count);
        for (int i = 0; i < STUDIO_READONLY_MAX_STATS_PLAYERS; i++)
            put32(fields + 8 + 4 * i, (uint32_t)request->stats.player_ids[i]);
    }
    return disable_sigpipe(fd) &&
           write_all(fd, data, REQUEST_HEADER + (size_t)length);
}

static bool receive_reply(int fd, const StudioReadonlyRequest *request,
                          StudioReadonlyReply *reply, uint64_t deadline)
{
    uint8_t header[RESPONSE_HEADER];
    uint8_t payload[STUDIO_READONLY_MAX_RESPONSE - RESPONSE_HEADER];
    if (!read_all(fd, header, sizeof header, deadline) ||
        memcmp(header, response_magic, MAGIC_SIZE) != 0 ||
        get16(header + 4) != STUDIO_READONLY_VERSION ||
        get16(header + 6) != (uint32_t)request->command)
        return false;
    uint32_t code = get16(header + 8), flags = get16(header + 10);
    uint32_t length = get32(header + 12);
    bool roster = request->command == STUDIO_READONLY_ROSTER;
    const bool stats = request->command == STUDIO_READONLY_STATS;
    if (code < STUDIO_READONLY_OK || code > STUDIO_READONLY_TOO_MANY_LINES)
        return false;
    reply->code = (StudioReadonlyCode)code;
    if (code != STUDIO_READONLY_OK)
        return length == 0 && flags == 0;
    if (length > sizeof payload || flags > (roster ? FLAG_TRUNCATED : 0u) ||
        (roster  ? length < ROSTER_PREFIX
         : stats ? length < STATS_PREFIX
                 : length != STATUS_SIZE) ||
        !read_all(fd, payload, length, deadline))
        return false;
    reply->identity = get_identity(payload);
    if (!identity_valid(&reply->identity))
        return false;
    if (stats)
        return get_stats(payload + IDENTITY_SIZE, length - IDENTITY_SIZE,
                         &reply->stats) &&
               stats_valid(&reply->stats, &request->stats) &&
               identity_equal(&reply->identity, &request->identity);
    if (!roster)
        return get_name(payload + IDENTITY_SIZE, reply->team_name) &&
               get_name(payload + IDENTITY_SIZE + STUDIO_READONLY_NAME_SIZE,
                        reply->league_name);
    reply->count = get32(payload + IDENTITY_SIZE);
    reply->truncated = flags == FLAG_TRUNCATED;
    if (reply->count > STUDIO_READONLY_MAX_ROWS ||
        reply->count > request->limit ||
        length != ROSTER_PREFIX + reply->count * ROW_SIZE ||
        (reply->truncated && reply->count != request->limit) ||
        !identity_equal(&reply->identity, &request->identity))
        return false;
    for (uint32_t i = 0; i < reply->count; i++) {
        const uint8_t *row = payload + ROSTER_PREFIX + i * ROW_SIZE;
        reply->players[i].player_id = get_id(row);
        reply->players[i].birth_date = get32(row + 4);
        if (reply->players[i].player_id <= 0 ||
            !date_valid(reply->players[i].birth_date) ||
            !get_name(row + ROW_NAME, reply->players[i].name) ||
            !get_name(row + ROW_ORIGINAL_NAME, reply->players[i].original_name))
            return false;
    }
    return true;
}

bool studio_readonly_client_receive(int fd, const StudioReadonlyRequest *request,
                                    StudioReadonlyReply *reply)
{
    return studio_readonly_client_receive_by(fd, request, reply, 0);
}

bool studio_readonly_client_receive_by(int fd, const StudioReadonlyRequest *request,
                                       StudioReadonlyReply *reply, uint64_t deadline)
{
    if (reply == NULL)
        return false;
    memset(reply, 0, sizeof *reply);
    if (request != NULL && command_valid((uint32_t)request->command) &&
        receive_reply(fd, request, reply, deadline))
        return true;
    memset(reply, 0, sizeof *reply);
    return false;
}
