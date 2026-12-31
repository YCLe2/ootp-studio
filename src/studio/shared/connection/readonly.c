#include "studio/shared/connection/readonly.h"

#include <errno.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>

#ifndef SO_NOSIGPIPE
#error "SO_NOSIGPIPE is required (macOS only)"
#endif

enum {
    MAGIC_SIZE = 4,
    REQUEST_HEADER = 12,
    RESPONSE_HEADER = 16,
    IDENTITY_SIZE = 20,
    ROSTER_PREFIX = IDENTITY_SIZE + 4, /* Identity plus limit or count. */
    ROW_SIZE = STUDIO_READONLY_ROW_SIZE,
    ROW_NAME = 8,
    ROW_ORIGINAL_NAME = ROW_NAME + STUDIO_READONLY_NAME_SIZE,
    FLAG_TRUNCATED = 1
};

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
static StudioReadonlyCode read_identity(const StudioReadonlyProvider *provider,
                                        StudioReadonlyIdentity *out)
{
    StudioReadonlyContext context = {0};
    if (!provider->read_context(provider->user, &context))
        return STUDIO_READONLY_PROVIDER_ERROR;
    bool is_club = context.eligibility.team == STUDIO_TEAM_CLUB;
    bool is_org = context.identity.team_id == context.identity.organization_id;
    if (!studio_eligibility_is_allowed(
            studio_eligibility_evaluate(&context.eligibility)) ||
        !identity_valid(&context.identity) || is_club != is_org)
        return STUDIO_READONLY_DENIED;
    *out = context.identity;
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

static bool command_valid(uint32_t command)
{
    return command == STUDIO_READONLY_STATUS || command == STUDIO_READONLY_ROSTER;
}

/* Needs a full header. On OK, *length is the exact payload size. */
static StudioReadonlyCode check_header(const uint8_t *request, uint32_t *length)
{
    if (get16(request + 4) != STUDIO_READONLY_VERSION)
        return STUDIO_READONLY_BAD_VERSION;
    uint32_t command = get16(request + 6);
    if (!command_valid(command))
        return STUDIO_READONLY_BAD_COMMAND;
    *length = command == STUDIO_READONLY_ROSTER ? ROSTER_PREFIX : 0;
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

    bool roster = get16(request + 6) == STUDIO_READONLY_ROSTER;
    StudioReadonlyIdentity wanted = {0}, before = {0}, after = {0};
    uint32_t limit = 0, count = 0;
    if (roster) {
        wanted = get_identity(request + REQUEST_HEADER);
        limit = get32(request + REQUEST_HEADER + IDENTITY_SIZE);
        if (!identity_valid(&wanted))
            return STUDIO_READONLY_BAD_IDENTITY;
        if (limit == 0 || limit > STUDIO_READONLY_MAX_ROWS)
            return STUDIO_READONLY_BAD_LIMIT;
    }

    /* Everything above runs before the provider is first called. */
    code = read_identity(provider, &before);
    if (code != STUDIO_READONLY_OK)
        return code;
    put_identity(payload, &before);
    *payload_size = IDENTITY_SIZE;
    if (!roster)
        return STUDIO_READONLY_OK;
    if (!identity_equal(&wanted, &before))
        return STUDIO_READONLY_STALE;
    code = collect(provider, before.team_id, limit, payload + ROSTER_PREFIX,
                   &count, truncated);
    if (code != STUDIO_READONLY_OK)
        return code;

    /* Two accepted contexts with equal identities also have equal evidence:
     * policy fixes every field except club/affiliate, which the IDs decide. */
    code = read_identity(provider, &after);
    if (code != STUDIO_READONLY_OK)
        return code;
    if (!identity_equal(&before, &after))
        return STUDIO_READONLY_STALE;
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

static bool read_all(int fd, uint8_t *data, size_t size)
{
    while (size > 0) {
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
    if (!disable_sigpipe(fd) || !read_all(fd, request, MAGIC_SIZE))
        return false;
    if (memcmp(request, request_magic, MAGIC_SIZE) == 0) {
        if (!read_all(fd, request + size, REQUEST_HEADER - MAGIC_SIZE))
            return false;
        size = REQUEST_HEADER;
        if (check_header(request, &length) == STUDIO_READONLY_OK) {
            if (!read_all(fd, request + size, length))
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
    bool roster = request->command == STUDIO_READONLY_ROSTER;
    uint32_t length = roster ? ROSTER_PREFIX : 0;
    memcpy(data, request_magic, MAGIC_SIZE);
    put16(data + 4, STUDIO_READONLY_VERSION);
    put16(data + 6, (uint32_t)request->command);
    put32(data + 8, length);
    /* A status request may leave its other fields uninitialized. */
    if (roster) {
        put_identity(data + REQUEST_HEADER, &request->identity);
        put32(data + REQUEST_HEADER + IDENTITY_SIZE, request->limit);
    }
    return disable_sigpipe(fd) &&
           write_all(fd, data, REQUEST_HEADER + (size_t)length);
}

static bool receive_reply(int fd, const StudioReadonlyRequest *request,
                          StudioReadonlyReply *reply)
{
    uint8_t header[RESPONSE_HEADER];
    uint8_t payload[STUDIO_READONLY_MAX_RESPONSE - RESPONSE_HEADER];
    if (!read_all(fd, header, sizeof header) ||
        memcmp(header, response_magic, MAGIC_SIZE) != 0 ||
        get16(header + 4) != STUDIO_READONLY_VERSION ||
        get16(header + 6) != (uint32_t)request->command)
        return false;
    uint32_t code = get16(header + 8), flags = get16(header + 10);
    uint32_t length = get32(header + 12);
    bool roster = request->command == STUDIO_READONLY_ROSTER;
    if (code < STUDIO_READONLY_OK || code > STUDIO_READONLY_SCAN_LIMIT)
        return false;
    reply->code = (StudioReadonlyCode)code;
    if (code != STUDIO_READONLY_OK)
        return length == 0 && flags == 0;
    if (length > sizeof payload || flags > (roster ? FLAG_TRUNCATED : 0u) ||
        (roster ? length < ROSTER_PREFIX : length != IDENTITY_SIZE) ||
        !read_all(fd, payload, length))
        return false;
    reply->identity = get_identity(payload);
    if (!identity_valid(&reply->identity))
        return false;
    if (!roster)
        return true;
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
    if (reply == NULL)
        return false;
    memset(reply, 0, sizeof *reply);
    if (request != NULL && command_valid((uint32_t)request->command) &&
        receive_reply(fd, request, reply))
        return true;
    memset(reply, 0, sizeof *reply);
    return false;
}
