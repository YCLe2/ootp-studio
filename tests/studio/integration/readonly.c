/* Offline only: mock provider and local socketpairs, no game or listener. */
#include "studio/shared/connection/readonly.h"

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #condition); \
            exit(1); \
        } \
    } while (0)

enum { ORG = 10, AFFILIATE = 55, ROSTER_REQUEST = 36, STATS_REQUEST = 48, RESPONSE_HEADER = 16 };

/* A test sends and receives in turn, so a whole response has to fit. */
static void open_pair(int fd[2])
{
    const int size = 2 * STUDIO_READONLY_MAX_RESPONSE;
    CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, fd) == 0);
    for (int i = 0; i < 2; i++) {
        CHECK(setsockopt(fd[i], SOL_SOCKET, SO_SNDBUF, &size, sizeof size) == 0);
        CHECK(setsockopt(fd[i], SOL_SOCKET, SO_RCVBUF, &size, sizeof size) == 0);
    }
}

static const StudioReadonlyPlayer world[] = {
    {101, ORG, 19950704, false, false, "Zoë Lee", "Zoe Lee"},
    {201, AFFILIATE, 20030115, false, false, NULL, NULL},
    {102, ORG, 20000229, false, false, NULL, NULL},
    {104, ORG, 19900101, true, false, NULL, NULL},
    {105, ORG, 19900101, false, true, NULL, NULL},
    {0, ORG, 19900101, false, false, NULL, NULL},
    {-7, ORG, 19900101, false, false, NULL, NULL},
    {301, 20, 19900101, false, false, NULL, NULL},
    {106, 0, 19900101, true, false, NULL, NULL}, /* free agent without a team */
    {103, ORG, 19991231, false, false,
     "0123456789012345678901234567890123456789012345678901234567890123456789", NULL}
};

typedef struct {
    StudioReadonlyContext context, later; /* later: second read, if changes */
    bool changes, endless;
    unsigned fail_context_at, fail_player_at; /* 1-based call number */
    int close_fd;                             /* closed during first read */
    const StudioReadonlyPlayer *players;
    size_t player_count;
    StudioReadonlyStats stats;
    StudioReadonlyCode stats_code;
    unsigned context_calls, player_calls, stats_calls;
} Mock;

static bool mock_context(void *user, StudioReadonlyContext *out)
{
    Mock *mock = user;
    mock->context_calls++;
    if (mock->close_fd >= 0) {
        close(mock->close_fd);
        mock->close_fd = -1;
    }
    *out = mock->changes && mock->context_calls > 1 ? mock->later : mock->context;
    return mock->context_calls != mock->fail_context_at;
}

static StudioReadonlyNext mock_player(void *user, uint32_t index,
                                      StudioReadonlyPlayer *out)
{
    Mock *mock = user;
    mock->player_calls++;
    if (mock->player_calls == mock->fail_player_at)
        return STUDIO_READONLY_NEXT_ERROR;
    if (mock->endless) {
        *out = world[7]; /* Never on the managed team. */
        return STUDIO_READONLY_NEXT_PLAYER;
    }
    if (index >= mock->player_count)
        return STUDIO_READONLY_NEXT_END;
    *out = mock->players[index];
    return STUDIO_READONLY_NEXT_PLAYER;
}

static StudioReadonlyCode mock_stats(void *user, int32_t team_id,
                                     const StudioReadonlyStatsQuery *query,
                                     StudioReadonlyStats *out)
{
    static const StudioReadonlyStats empty;
    Mock *mock = user;
    mock->stats_calls++;
    CHECK(team_id == ORG && query->player_count >= 1);
    CHECK(memcmp(out, &empty, sizeof empty) == 0);
    *out = mock->stats;
    return mock->stats_code;
}

static Mock new_mock(void)
{
    Mock mock = {
        .context = {
            .eligibility = {
                STUDIO_BUILD_CONFIRMED, STUDIO_SESSION_OFFLINE_SINGLE_PLAYER,
                STUDIO_SAVE_LOADED, STUDIO_TEAM_CLUB,
                STUDIO_LEAGUE_SUPPORTED
            },
            .identity = {UINT64_C(0x8000000100000002), ORG, ORG, 20280229},
            .team_name = "뉴욕 양키스", .league_name = "MLB"
        },
        .close_fd = -1,
        .players = world,
        .player_count = sizeof world / sizeof world[0]
    };
    mock.later = mock.context;
    mock.stats_code = STUDIO_READONLY_OK;
    mock.stats.league_id = 203;
    mock.stats.current_season = 2028;
    mock.stats.season = 2027;
    mock.stats.player_count = 2;
    mock.stats.players[0].player_id = 101;
    mock.stats.players[0].birth_date = 19950704;
    mock.stats.players[0].position = 1;
    mock.stats.players[1].player_id = 102;
    mock.stats.players[1].birth_date = 20000229;
    mock.stats.players[1].position = 10;
    mock.stats.line_count = 2;
    for (int i = 0; i < 2; i++) {
        mock.stats.lines[i].player = (uint32_t)i;
        mock.stats.lines[i].kind = i == 0 ? STUDIO_READONLY_PITCHING
                                          : STUDIO_READONLY_BATTING;
        mock.stats.lines[i].league_id = 203;
        mock.stats.lines[i].team_id = i * ORG;
        mock.stats.lines[i].status = STUDIO_READONLY_LINE_OK;
        strlcpy(mock.stats.lines[i].league_name, "MLB", STUDIO_READONLY_NAME_SIZE);
        mock.stats.lines[i].level = 1;
        for (int k = 0; k < STUDIO_READONLY_MAX_COUNTS; k++)
            mock.stats.lines[i].counts[k] = 100 * i + k - 2; /* some negative */
    }
    memset(mock.stats.lines[1].league_name, 0, STUDIO_READONLY_NAME_SIZE);
    strlcpy(mock.stats.lines[1].league_name, "리그 É", STUDIO_READONLY_NAME_SIZE);
    return mock;
}

static void set_affiliate(StudioReadonlyContext *context)
{
    context->eligibility.team = STUDIO_TEAM_AFFILIATE;
    context->identity.team_id = AFFILIATE;
}

static StudioReadonlyEngine start(Mock *mock)
{
    StudioReadonlyEngine engine;
    StudioReadonlyProvider provider = {mock, mock_context, mock_player, mock_stats};
    CHECK(studio_readonly_start(&engine, &provider));
    CHECK(mock->context_calls == 0 && mock->player_calls == 0);
    return engine;
}

static StudioReadonlyRequest roster_for(const Mock *mock, uint32_t limit)
{
    StudioReadonlyRequest request = {
        .command = STUDIO_READONLY_ROSTER,
        .identity = mock->context.identity,
        .limit = limit
    };
    return request;
}

static StudioReadonlyRequest stats_for(const Mock *mock)
{
    return (StudioReadonlyRequest){
        .command = STUDIO_READONLY_STATS,
        .identity = mock->context.identity,
        .stats = {.seasons_back = 1, .player_count = 2, .player_ids = {101, 102}}
    };
}

/* Runs one request on a fresh connection with fresh counters. */
static StudioReadonlyReply ask(Mock *mock, StudioReadonlyRequest request)
{
    static const StudioReadonlyReply empty;
    StudioReadonlyReply reply;
    int fd[2];
    mock->context_calls = mock->player_calls = mock->stats_calls = 0;
    StudioReadonlyEngine engine = start(mock);
    open_pair(fd);
    CHECK(studio_readonly_client_send(fd[0], &request));
    CHECK(studio_readonly_serve(&engine, fd[1]));
    CHECK(studio_readonly_client_receive(fd[0], &request, &reply));
    close(fd[0]);
    close(fd[1]);
    if (reply.code != STUDIO_READONLY_OK)
        CHECK(reply.identity.generation == 0 && reply.identity.team_id == 0 &&
              reply.count == 0 && !reply.truncated &&
              memcmp(reply.players, empty.players, sizeof reply.players) == 0 &&
              memcmp(&reply.stats, &empty.stats, sizeof reply.stats) == 0);
    return reply;
}

static StudioReadonlyReply ask_status(Mock *mock)
{
    StudioReadonlyRequest request = {.command = STUDIO_READONLY_STATUS};
    return ask(mock, request);
}

/* Captures the bytes the client helper writes for a request. */
static size_t encode(StudioReadonlyRequest request, uint8_t *out, size_t size)
{
    int fd[2];
    open_pair(fd);
    CHECK(studio_readonly_client_send(fd[0], &request));
    ssize_t n = recv(fd[1], out, size, 0);
    CHECK(n > 0);
    close(fd[0]);
    close(fd[1]);
    return (size_t)n;
}

static void test_normal(void)
{
    Mock mock = new_mock();
    StudioReadonlyReply reply = ask_status(&mock);
    CHECK(reply.code == STUDIO_READONLY_OK);
    CHECK(reply.identity.generation == mock.context.identity.generation);
    CHECK(reply.identity.organization_id == ORG && reply.identity.team_id == ORG);
    CHECK(reply.identity.date == 20280229);
    CHECK(strcmp(reply.team_name, "뉴욕 양키스") == 0);
    CHECK(strcmp(reply.league_name, "MLB") == 0);
    CHECK(mock.context_calls == 1 && mock.player_calls == 0);

    StudioReadonlyRequest request = roster_for(&mock, 3);
    request.identity = reply.identity;
    reply = ask(&mock, request);
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 3 && !reply.truncated);
    CHECK(strcmp(reply.players[0].name, "Zoë Lee") == 0);
    CHECK(strcmp(reply.players[0].original_name, "Zoe Lee") == 0);
    CHECK(reply.players[1].name[0] == '\0');
    CHECK(strlen(reply.players[2].name) == STUDIO_READONLY_NAME_SIZE - 1);
    CHECK(reply.players[2].original_name[0] == '\0');
    CHECK(reply.players[0].player_id == 101 && reply.players[1].player_id == 102 &&
          reply.players[2].player_id == 103);
    CHECK(reply.players[1].birth_date == 20000229);
    CHECK(mock.context_calls == 2 && mock.player_calls == mock.player_count + 1);

    set_affiliate(&mock.context);
    CHECK(ask_status(&mock).code == STUDIO_READONLY_DENIED);
    CHECK(ask(&mock, roster_for(&mock, 10)).code == STUDIO_READONLY_DENIED);
    CHECK(mock.player_calls == 0);
}

static void test_limits(void)
{
    static StudioReadonlyPlayer many[STUDIO_READONLY_MAX_ROWS + 5];
    Mock mock = new_mock();
    StudioReadonlyReply reply = ask(&mock, roster_for(&mock, 2));
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 2 && reply.truncated);

    for (size_t i = 0; i < sizeof many / sizeof many[0]; i++) {
        many[i] = world[0];
        many[i].player_id = (int32_t)i + 1;
    }
    mock.players = many;
    mock.player_count = sizeof many / sizeof many[0];
    reply = ask(&mock, roster_for(&mock, STUDIO_READONLY_MAX_ROWS));
    CHECK(reply.code == STUDIO_READONLY_OK && reply.truncated);
    CHECK(reply.count == STUDIO_READONLY_MAX_ROWS);
    CHECK(reply.players[reply.count - 1].player_id == STUDIO_READONLY_MAX_ROWS);

    mock.endless = true;
    CHECK(ask(&mock, roster_for(&mock, 2)).code == STUDIO_READONLY_SCAN_LIMIT);
    CHECK(mock.player_calls == STUDIO_READONLY_MAX_SCAN);
}

static void expect_rejected(const uint8_t *data, size_t size,
                            StudioReadonlyCode code)
{
    Mock mock = new_mock();
    StudioReadonlyEngine engine = start(&mock);
    uint8_t response[STUDIO_READONLY_MAX_RESPONSE];
    int fd[2];
    open_pair(fd);
    CHECK(send(fd[0], data, size, 0) == (ssize_t)size);
    CHECK(studio_readonly_serve(&engine, fd[1]));
    CHECK(recv(fd[0], response, sizeof response, 0) == RESPONSE_HEADER);
    CHECK(response[8] == 0 && response[9] == code);
    CHECK(mock.context_calls == 0 && mock.player_calls == 0);
    close(fd[0]);
    close(fd[1]);
}

static void test_malformed(void)
{
    static const struct {
        size_t offset;
        uint8_t value;
        StudioReadonlyCode code;
    } edits[] = {
        {0, 'X', STUDIO_READONLY_BAD_MAGIC},
        {5, 0, STUDIO_READONLY_BAD_VERSION},
        {5, 1, STUDIO_READONLY_BAD_VERSION}, /* rows without names */
        {5, 2, STUDIO_READONLY_BAD_VERSION}, /* no stats */
        {5, 3, STUDIO_READONLY_BAD_VERSION}, /* no team name */
        {5, 5, STUDIO_READONLY_BAD_VERSION},
        {7, 0, STUDIO_READONLY_BAD_COMMAND},
        {7, 4, STUDIO_READONLY_BAD_COMMAND},
        {7, STUDIO_READONLY_STATS, STUDIO_READONLY_BAD_LENGTH},
        {7, STUDIO_READONLY_STATUS, STUDIO_READONLY_BAD_LENGTH},
        {8, 0xff, STUDIO_READONLY_BAD_LENGTH},
        {11, 23, STUDIO_READONLY_BAD_LENGTH},
        {20, 0x80, STUDIO_READONLY_BAD_IDENTITY}, /* negative organization */
        {27, 0, STUDIO_READONLY_BAD_IDENTITY},    /* team zero */
        {28, 0xff, STUDIO_READONLY_BAD_IDENTITY}, /* impossible date */
        {32, 1, STUDIO_READONLY_BAD_LIMIT},
        {35, 0, STUDIO_READONLY_BAD_LIMIT}
    };
    Mock mock = new_mock();
    uint8_t valid[64], data[64], response[STUDIO_READONLY_MAX_RESPONSE];
    CHECK(encode(roster_for(&mock, 5), valid, sizeof valid) == ROSTER_REQUEST);
    for (size_t i = 0; i < sizeof edits / sizeof edits[0]; i++) {
        memcpy(data, valid, sizeof data);
        data[edits[i].offset] = edits[i].value;
        expect_rejected(data, ROSTER_REQUEST, edits[i].code);
    }
    expect_rejected((const uint8_t *)"ping\n", 5, STUDIO_READONLY_BAD_MAGIC);
    expect_rejected((const uint8_t *)"{\"method\":\"status\"}", 19,
                    STUDIO_READONLY_BAD_MAGIC);
    CHECK(ask(&mock, roster_for(&mock, STUDIO_READONLY_MAX_ROWS + 1)).code ==
          STUDIO_READONLY_BAD_LIMIT);
    CHECK(mock.context_calls == 0);

    /* The pure handler takes exactly one request, and needs a started engine. */
    StudioReadonlyEngine engine = start(&mock), stopped = {0};
    CHECK(studio_readonly_handle(&engine, valid, ROSTER_REQUEST + 1, response) ==
          RESPONSE_HEADER);
    CHECK(response[9] == STUDIO_READONLY_BAD_LENGTH && mock.context_calls == 0);
    static const uint8_t cleared[STUDIO_READONLY_MAX_RESPONSE];
    memset(response, 0xff, sizeof response);
    CHECK(studio_readonly_handle(&stopped, valid, ROSTER_REQUEST, response) == 0);
    CHECK(memcmp(response, cleared, sizeof response) == 0);
    memset(response, 0xff, sizeof response);
    CHECK(studio_readonly_handle(NULL, valid, ROSTER_REQUEST, response) == 0);
    CHECK(memcmp(response, cleared, sizeof response) == 0);
    memset(response, 0xff, sizeof response);
    CHECK(studio_readonly_handle(&engine, NULL, 0, response) == 0);
    CHECK(memcmp(response, cleared, sizeof response) == 0);
    StudioReadonlyProvider partial = {&mock, mock_context, NULL, mock_stats};
    CHECK(!studio_readonly_start(&engine, &partial));
}

static void expect_context(Mock mock, StudioReadonlyCode code)
{
    CHECK(ask_status(&mock).code == code && mock.player_calls == 0);
    Mock valid = new_mock();
    CHECK(ask(&mock, roster_for(&valid, 5)).code == code);
    CHECK(mock.context_calls == 1 && mock.player_calls == 0);
}

static void test_denied(void)
{
    Mock base = new_mock(), mock = base;
    mock.context.eligibility.session = STUDIO_SESSION_ONLINE;
    expect_context(mock, STUDIO_READONLY_DENIED);
    mock = base;
    mock.context.eligibility = (StudioEligibilityInput){0};
    expect_context(mock, STUDIO_READONLY_DENIED);
    mock = base;
    mock.context.identity.team_id = 0;
    expect_context(mock, STUDIO_READONLY_DENIED);
    mock.context.identity.organization_id = 0;
    expect_context(mock, STUDIO_READONLY_DENIED);
    mock = base;
    mock.context.identity.team_id = AFFILIATE; /* club that is not the org */
    expect_context(mock, STUDIO_READONLY_DENIED);
    mock = base;
    mock.context.eligibility.team = STUDIO_TEAM_AFFILIATE; /* is the org */
    expect_context(mock, STUDIO_READONLY_DENIED);
    mock = base;
    mock.context.identity.generation = 0;
    expect_context(mock, STUDIO_READONLY_DENIED);
    mock = base;
    mock.context.identity.date = 20270229;
    expect_context(mock, STUDIO_READONLY_DENIED);
    mock = base;
    mock.fail_context_at = 1;
    expect_context(mock, STUDIO_READONLY_PROVIDER_ERROR);
}

static void expect_roster(Mock mock, StudioReadonlyCode code)
{
    CHECK(ask(&mock, roster_for(&mock, 5)).code == code);
    CHECK(mock.player_calls > 0);
}

static void test_changes(void)
{
    Mock base = new_mock(), mock;
    base.changes = true;
    expect_roster(base, STUDIO_READONLY_OK);
    mock = base;
    mock.later.identity.date = 20280301;
    expect_roster(mock, STUDIO_READONLY_STALE);
    mock = base;
    set_affiliate(&mock.later);
    expect_roster(mock, STUDIO_READONLY_DENIED);
    mock = base;
    mock.later.identity.organization_id = mock.later.identity.team_id = 20;
    expect_roster(mock, STUDIO_READONLY_STALE);
    mock = base;
    mock.later.identity.generation++;
    expect_roster(mock, STUDIO_READONLY_STALE);
    mock = base;
    mock.later.eligibility.save = STUDIO_SAVE_NOT_LOADED;
    expect_roster(mock, STUDIO_READONLY_DENIED);
    mock = base;
    mock.fail_context_at = 2;
    expect_roster(mock, STUDIO_READONLY_PROVIDER_ERROR);
    mock = base;
    mock.fail_player_at = 4; /* after rows were collected */
    expect_roster(mock, STUDIO_READONLY_PROVIDER_ERROR);

    StudioReadonlyPlayer bad_birth = {101, ORG, 20010229, false, false, NULL, NULL};
    mock = base;
    mock.players = &bad_birth;
    mock.player_count = 1;
    expect_roster(mock, STUDIO_READONLY_PROVIDER_ERROR);

    /* The same save loaded again between requests invalidates the snapshot. */
    mock = new_mock();
    StudioReadonlyRequest old = roster_for(&mock, 5);
    mock.context.identity.generation++;
    CHECK(ask(&mock, old).code == STUDIO_READONLY_STALE && mock.player_calls == 0);
    CHECK(ask(&mock, roster_for(&mock, 5)).code == STUDIO_READONLY_OK);
}

typedef struct {
    int fd;
    const uint8_t *data;
    size_t size;
} Dribble;

static void *dribble(void *argument)
{
    const Dribble *job = argument;
    const struct timespec pause = {0, 100000};
    for (size_t i = 0; i < job->size; i++) {
        CHECK(send(job->fd, job->data + i, 1, 0) == 1);
        nanosleep(&pause, NULL);
    }
    return NULL;
}

static void test_transport(void)
{
    Mock mock = new_mock();
    StudioReadonlyEngine engine = start(&mock);
    StudioReadonlyRequest request = roster_for(&mock, 5);
    StudioReadonlyReply reply;
    uint8_t data[64], response[STUDIO_READONLY_MAX_RESPONSE];
    pthread_t thread;
    int fd[2];
    size_t size = encode(request, data, sizeof data);

    /* EOF anywhere inside a request: no response and no provider call. */
    for (size_t cut = 0; cut < size; cut++) {
        open_pair(fd);
        CHECK(cut == 0 || send(fd[0], data, cut, 0) == (ssize_t)cut);
        CHECK(shutdown(fd[0], SHUT_WR) == 0);
        CHECK(!studio_readonly_serve(&engine, fd[1]));
        close(fd[1]);
        CHECK(!studio_readonly_client_receive(fd[0], &request, &reply));
        CHECK(reply.code == STUDIO_READONLY_NO_REPLY);
        close(fd[0]);
    }
    CHECK(mock.context_calls == 0 && mock.player_calls == 0);

    /* Peer closes while the request is handled; SIGPIPE would kill the test. */
    open_pair(fd);
    CHECK(studio_readonly_client_send(fd[0], &request));
    mock.close_fd = fd[0];
    CHECK(!studio_readonly_serve(&engine, fd[1]));
    CHECK(mock.context_calls == 2);
    CHECK(!studio_readonly_client_send(fd[1], &request));
    close(fd[1]);

    /* Request, then response, arriving one byte at a time. */
    open_pair(fd);
    Dribble job = {fd[0], data, size};
    CHECK(pthread_create(&thread, NULL, dribble, &job) == 0);
    CHECK(studio_readonly_serve(&engine, fd[1]));
    CHECK(pthread_join(thread, NULL) == 0);
    CHECK(studio_readonly_client_receive(fd[0], &request, &reply));
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 3);
    size = studio_readonly_handle(&engine, data, size, response);
    job = (Dribble){fd[1], response, size};
    CHECK(pthread_create(&thread, NULL, dribble, &job) == 0);
    CHECK(studio_readonly_client_receive(fd[0], &request, &reply));
    CHECK(pthread_join(thread, NULL) == 0);
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 3);

    /* The client rejects a count that disagrees with the length. */
    response[RESPONSE_HEADER + 23]++;
    CHECK(send(fd[1], response, size, 0) == (ssize_t)size);
    CHECK(!studio_readonly_client_receive(fd[0], &request, &reply));
    CHECK(reply.code == STUDIO_READONLY_NO_REPLY && reply.count == 0);

    /* Nor a name that fills its field without an end. */
    response[RESPONSE_HEADER + 23]--;
    memset(response + RESPONSE_HEADER + 24 + 8, 'A', STUDIO_READONLY_NAME_SIZE);
    CHECK(send(fd[1], response, size, 0) == (ssize_t)size);
    CHECK(!studio_readonly_client_receive(fd[0], &request, &reply));

    /* A bad request command fails before reading, even if the reply echoes it. */
    data[7] = 4;
    size = studio_readonly_handle(&engine, data, ROSTER_REQUEST, response);
    CHECK(size == RESPONSE_HEADER && response[7] == 4);
    CHECK(send(fd[1], response, size, 0) == (ssize_t)size);
    request.command = (StudioReadonlyCommand)4;
    memset(&reply, 0xff, sizeof reply);
    CHECK(!studio_readonly_client_receive(fd[0], &request, &reply));
    CHECK(reply.code == STUDIO_READONLY_NO_REPLY && reply.count == 0);
    CHECK(recv(fd[0], response, sizeof response, MSG_DONTWAIT) == (ssize_t)size);
    close(fd[0]);
    close(fd[1]);
}

static void test_stats(void)
{
    static const struct {
        size_t offset;
        uint8_t value;
        StudioReadonlyCode code;
    } edits[] = {
        {5, 2, STUDIO_READONLY_BAD_VERSION},
        {7, STUDIO_READONLY_ROSTER, STUDIO_READONLY_BAD_LENGTH},
        {27, 0, STUDIO_READONLY_BAD_IDENTITY},
        {32, 1, STUDIO_READONLY_BAD_PLAYERS},
        {35, 2, STUDIO_READONLY_BAD_PLAYERS}, /* two seasons back */
        {39, 0, STUDIO_READONLY_BAD_PLAYERS},
        {39, 1, STUDIO_READONLY_BAD_PLAYERS}, /* and yet a second ID */
        {39, 3, STUDIO_READONLY_BAD_PLAYERS},
        {40, 0x80, STUDIO_READONLY_BAD_PLAYERS},
        {47, 0, STUDIO_READONLY_BAD_PLAYERS}
    };
    static const StudioReadonlyStats empty;
    Mock mock = new_mock();
    uint8_t valid[64], data[64];
    StudioReadonlyReply reply = ask(&mock, stats_for(&mock));
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 0);
    CHECK(reply.identity.generation == mock.context.identity.generation);
    CHECK(memcmp(&reply.stats, &mock.stats, sizeof reply.stats) == 0);
    CHECK(mock.stats_calls == 1 && mock.context_calls == 2 && mock.player_calls == 0);
    reply = ask(&mock, roster_for(&mock, 5));
    CHECK(memcmp(&reply.stats, &empty, sizeof empty) == 0);

    CHECK(encode(stats_for(&mock), valid, sizeof valid) == STATS_REQUEST);
    for (size_t i = 0; i < sizeof edits / sizeof edits[0]; i++) {
        memcpy(data, valid, sizeof data);
        data[edits[i].offset] = edits[i].value;
        expect_rejected(data, STATS_REQUEST, edits[i].code);
    }

    /* As many as fit, one player only, and the same player twice. */
    mock.stats.line_count = STUDIO_READONLY_MAX_STATS_LINES;
    for (int i = 2; i < STUDIO_READONLY_MAX_STATS_LINES; i++)
        mock.stats.lines[i] = mock.stats.lines[i % 2];
    reply = ask(&mock, stats_for(&mock));
    CHECK(memcmp(&reply.stats, &mock.stats, sizeof reply.stats) == 0);
    mock = new_mock();
    StudioReadonlyRequest request = stats_for(&mock);
    request.stats.player_ids[1] = 101;
    mock.stats.players[1] = mock.stats.players[0];
    CHECK(ask(&mock, request).code == STUDIO_READONLY_OK);
    request.stats.player_count = 1;
    request.stats.player_ids[1] = 0;
    mock.stats.player_count = 1;
    memset(&mock.stats.players[1], 0, sizeof mock.stats.players[1]);
    mock.stats.line_count = 0;
    CHECK(ask(&mock, request).code == STUDIO_READONLY_OK);

    /* What the provider says, and answers it must not give. */
    static const StudioReadonlyCode codes[] = {
        STUDIO_READONLY_NOT_ON_TEAM, STUDIO_READONLY_TOO_MANY_LINES,
        STUDIO_READONLY_PROVIDER_ERROR, STUDIO_READONLY_NO_REPLY};
    for (int i = 0; i < 4; i++) {
        mock = new_mock();
        mock.stats_code = codes[i];
        CHECK(ask(&mock, stats_for(&mock)).code ==
              (i < 2 ? codes[i] : STUDIO_READONLY_PROVIDER_ERROR));
    }
    for (int i = 0; i < 15; i++) {
        mock = new_mock();
        if (i >= 10) { /* an excluded line that says more than it may */
            memset(&mock.stats.lines[1], 0, sizeof mock.stats.lines[1]);
            mock.stats.lines[1].kind = STUDIO_READONLY_BATTING;
            mock.stats.lines[1].status = STUDIO_READONLY_LINE_EXCLUDED;
            if (i == 10)
                CHECK(ask(&mock, stats_for(&mock)).code == STUDIO_READONLY_OK);
        }
        switch (i) {
        case 0: mock.stats.season = 2028; break; /* not the one asked for */
        case 1: mock.stats.league_id = 0; break;
        case 2: mock.stats.player_count = 1; break;
        case 3: mock.stats.players[1].player_id = 103; break;
        case 4: mock.stats.players[1].birth_date = 0; break;
        case 5: mock.stats.line_count = STUDIO_READONLY_MAX_STATS_LINES + 1; break;
        case 6: mock.stats.lines[1].player = 2; break;
        case 7: mock.stats.lines[1].kind = 3; break;
        case 8: mock.stats.lines[1].league_name[0] = 0; break;
        case 9: mock.stats.lines[1].status = 0; break;
        case 10: mock.stats.lines[1].counts[11] = 1; break;
        case 11: mock.stats.lines[1].team_id = 1; break;
        case 12: mock.stats.lines[1].level = 1; break;
        case 13: mock.stats.lines[1].league_name[0] = 'K'; break;
        case 14: mock.stats.lines[1].status = 3; break;
        }
        CHECK(ask(&mock, stats_for(&mock)).code == STUDIO_READONLY_PROVIDER_ERROR);
    }

    /* Refused before the lines are read, or after, when the day has changed. */
    mock = new_mock();
    set_affiliate(&mock.context);
    Mock club = new_mock();
    CHECK(ask(&mock, stats_for(&club)).code == STUDIO_READONLY_DENIED);
    CHECK(mock.stats_calls == 0);
    mock = new_mock();
    request = stats_for(&mock);
    request.identity.generation++;
    CHECK(ask(&mock, request).code == STUDIO_READONLY_STALE && mock.stats_calls == 0);
    mock = new_mock();
    mock.changes = true;
    mock.later.identity.date = 20280301;
    CHECK(ask(&mock, stats_for(&mock)).code == STUDIO_READONLY_STALE);
    CHECK(mock.stats_calls == 1);

    /* A client that gets a cut or changed answer has nothing. */
    mock = new_mock();
    StudioReadonlyEngine engine = start(&mock);
    uint8_t response[STUDIO_READONLY_MAX_RESPONSE];
    const size_t size =
        studio_readonly_handle(&engine, valid, STATS_REQUEST, response);
    static const struct { size_t offset; uint8_t value; } changes[] = {
        {15, 0},                         /* length */
        {RESPONSE_HEADER + 35, 3},       /* players */
        {RESPONSE_HEADER + 39, 1},       /* lines */
        {RESPONSE_HEADER + 40, 0xff},    /* a player's ID */
        {RESPONSE_HEADER + 40 + 24 + 135, 'x'} /* a name without an end */
    };
    request = stats_for(&mock);
    for (size_t i = 0; i <= sizeof changes / sizeof changes[0]; i++) {
        int fd[2];
        uint8_t changed[STUDIO_READONLY_MAX_RESPONSE];
        memcpy(changed, response, sizeof changed);
        if (i > 0)
            changed[changes[i - 1].offset] = changes[i - 1].value;
        open_pair(fd);
        CHECK(send(fd[1], changed, size, 0) == (ssize_t)size);
        close(fd[1]);
        CHECK(studio_readonly_client_receive(fd[0], &request, &reply) == (i == 0));
        CHECK(i == 0 || memcmp(&reply.stats, &empty, sizeof empty) == 0);
        close(fd[0]);
    }

    /* A provider may have no stats. */
    const StudioReadonlyProvider without = {&mock, mock_context, mock_player, NULL};
    CHECK(studio_readonly_start(&engine, &without));
    CHECK(studio_readonly_handle(&engine, valid, STATS_REQUEST, response) ==
          RESPONSE_HEADER);
    CHECK(response[9] == STUDIO_READONLY_PROVIDER_ERROR);
}

int main(void)
{
    test_normal();
    test_stats();
    test_limits();
    test_malformed();
    test_denied();
    test_changes();
    test_transport();
    puts("studio readonly: ok");
    return 0;
}
