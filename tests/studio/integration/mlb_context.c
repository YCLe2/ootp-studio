/* Offline only: synthetic snapshots through the real read-only engine over local
 * socketpairs. No game, save or listener. */
#include "studio/shared/connection/mlb_context.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #condition); \
            exit(1); \
        } \
    } while (0)

enum { MLB = 100, AAA_LEAGUE = 200, AA_LEAGUE = 201, ROOKIE_LEAGUE = 202,
       INDEPENDENT_LEAGUE = 300 };
enum { CLUB = 10, AAA = 11, AA = 12, ROOKIE = 13, OTHER_CLUB = 20,
       OTHER_AAA = 21, INDEPENDENT = 30, INDEPENDENT_FARM = 31 };
/* Positions in the team table, for tests that corrupt a row. */
enum { CLUB_ROW, AAA_ROW, AA_ROW, ROOKIE_ROW, OTHER_CLUB_ROW, OTHER_AAA_ROW,
       INDEPENDENT_ROW, INDEPENDENT_FARM_ROW, TEAM_COUNT };

static const StudioMlbTeam world_teams[TEAM_COUNT] = {
    [CLUB_ROW] = {CLUB, 0, MLB},
    [AAA_ROW] = {AAA, CLUB, AAA_LEAGUE},
    [AA_ROW] = {AA, CLUB, AA_LEAGUE},
    [ROOKIE_ROW] = {ROOKIE, AA, ROOKIE_LEAGUE}, /* two steps below the club */
    [OTHER_CLUB_ROW] = {OTHER_CLUB, 0, MLB},
    [OTHER_AAA_ROW] = {OTHER_AAA, OTHER_CLUB, AAA_LEAGUE},
    [INDEPENDENT_ROW] = {INDEPENDENT, 0, INDEPENDENT_LEAGUE},
    [INDEPENDENT_FARM_ROW] = {INDEPENDENT_FARM, INDEPENDENT, AAA_LEAGUE}
};

/* One active player per team, with ID team * 10 + 1, plus rows to exclude. */
static const StudioReadonlyPlayer world_players[] = {
    {OTHER_CLUB * 10 + 1, OTHER_CLUB, 19700101, false, false},
    {CLUB * 10 + 1, CLUB, 19700102, false, false},
    {CLUB * 10 + 2, CLUB, 19700103, true, false},
    {CLUB * 10 + 3, CLUB, 19700104, false, true},
    {AAA * 10 + 1, AAA, 19700105, false, false},
    {AA * 10 + 1, AA, 19700106, false, false},
    {ROOKIE * 10 + 1, ROOKIE, 19700107, false, false},
    {OTHER_AAA * 10 + 1, OTHER_AAA, 19700108, false, false},
    {INDEPENDENT * 10 + 1, INDEPENDENT, 19700109, false, false},
    {INDEPENDENT_FARM * 10 + 1, INDEPENDENT_FARM, 19700110, false, false}
};
enum { PLAYER_COUNT = sizeof world_players / sizeof world_players[0] };

/* A snapshot with its own team table. Do not copy: the snapshot points into it. */
typedef struct {
    StudioMlbSnapshot snapshot;
    StudioMlbTeam teams[TEAM_COUNT];
} Fixture;

static void reset(Fixture *fixture)
{
    memcpy(fixture->teams, world_teams, sizeof world_teams);
    fixture->snapshot = (StudioMlbSnapshot){
        .build = STUDIO_BUILD_CONFIRMED,
        .session = STUDIO_SESSION_OFFLINE_SINGLE_PLAYER,
        .save = STUDIO_SAVE_LOADED,
        .start = STUDIO_START_MODERN_STANDARD,
        .top_league = STUDIO_LEAGUE_MODERN_MLB,
        .mlb_league_id = MLB,
        .generation = UINT64_C(0x8000000100000002),
        .managed_team_id = CLUB,
        .date = 20280229,
        .teams = fixture->teams,
        .team_count = TEAM_COUNT,
        .players = world_players,
        .player_count = PLAYER_COUNT
    };
}

static void reset_historical(Fixture *fixture)
{
    reset(fixture);
    fixture->snapshot.start = STUDIO_START_HISTORICAL;
    fixture->snapshot.top_league = STUDIO_LEAGUE_HISTORICAL_MLB;
    fixture->snapshot.date = 19940812;
}

/* Forwards to the adapter and counts player calls. */
typedef struct {
    StudioReadonlyProvider adapter;
    unsigned player_calls;
} Spy;

static bool spy_context(void *user, StudioReadonlyContext *out)
{
    Spy *spy = user;
    return spy->adapter.read_context(spy->adapter.user, out);
}

static StudioReadonlyNext spy_player(void *user, uint32_t index,
                                     StudioReadonlyPlayer *out)
{
    Spy *spy = user;
    spy->player_calls++;
    return spy->adapter.next_player(spy->adapter.user, index, out);
}

static StudioReadonlyReply ask(const StudioMlbSnapshot *snapshot,
                               StudioReadonlyRequest request,
                               unsigned *player_calls)
{
    Spy spy = {studio_mlb_context_provider(snapshot), 0};
    StudioReadonlyProvider provider = {&spy, spy_context, spy_player};
    StudioReadonlyEngine engine;
    StudioReadonlyReply reply;
    int fd[2];
    CHECK(studio_readonly_start(&engine, &provider));
    CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, fd) == 0);
    CHECK(studio_readonly_client_send(fd[0], &request));
    CHECK(studio_readonly_serve(&engine, fd[1]));
    CHECK(studio_readonly_client_receive(fd[0], &request, &reply));
    close(fd[0]);
    close(fd[1]);
    *player_calls = spy.player_calls;
    return reply;
}

static StudioReadonlyReply ask_status(const StudioMlbSnapshot *snapshot)
{
    StudioReadonlyRequest request = {.command = STUDIO_READONLY_STATUS};
    unsigned calls;
    StudioReadonlyReply reply = ask(snapshot, request, &calls);
    CHECK(calls == 0);
    return reply;
}

/* A roster request with a well-formed identity, whatever the snapshot says. */
static StudioReadonlyReply ask_roster(const StudioMlbSnapshot *snapshot,
                                      int32_t organization_id, int32_t team_id,
                                      unsigned *player_calls)
{
    StudioReadonlyRequest request = {
        STUDIO_READONLY_ROSTER,
        {UINT64_C(0x8000000100000002), organization_id, team_id, 20280229},
        STUDIO_READONLY_MAX_ROWS
    };
    if (snapshot != NULL && snapshot->date == 19940812)
        request.identity.date = snapshot->date;
    return ask(snapshot, request, player_calls);
}

/* Status names the managed team and club; the roster has only its one player. */
static void expect_allowed(Fixture *fixture, int32_t team_id,
                           int32_t organization_id)
{
    unsigned calls;
    fixture->snapshot.managed_team_id = team_id;
    StudioReadonlyReply reply = ask_status(&fixture->snapshot);
    CHECK(reply.code == STUDIO_READONLY_OK);
    CHECK(reply.identity.team_id == team_id);
    CHECK(reply.identity.organization_id == organization_id);
    CHECK(reply.identity.generation == fixture->snapshot.generation);
    CHECK(reply.identity.date == fixture->snapshot.date);

    reply = ask_roster(&fixture->snapshot, organization_id, team_id, &calls);
    CHECK(reply.code == STUDIO_READONLY_OK && !reply.truncated);
    CHECK(reply.count == 1 && reply.players[0].player_id == team_id * 10 + 1);
    CHECK(calls == PLAYER_COUNT + 1); /* stops at END */
}

static void expect_denied(const StudioMlbSnapshot *snapshot)
{
    unsigned calls;
    CHECK(ask_status(snapshot).code == STUDIO_READONLY_DENIED);
    StudioReadonlyReply reply = ask_roster(snapshot, CLUB, CLUB, &calls);
    CHECK(reply.code == STUDIO_READONLY_DENIED);
    CHECK(reply.count == 0 && reply.players[0].player_id == 0 && calls == 0);
}

static void expect_team_denied(Fixture *fixture, int32_t team_id)
{
    fixture->snapshot.managed_team_id = team_id;
    expect_denied(&fixture->snapshot);
}

static void test_allowed(void)
{
    Fixture fixture;
    void (*const resets[])(Fixture *) = {reset, reset_historical};
    for (size_t i = 0; i < sizeof resets / sizeof resets[0]; i++) {
        resets[i](&fixture);
        expect_allowed(&fixture, CLUB, CLUB);
        expect_allowed(&fixture, AAA, CLUB);
        expect_allowed(&fixture, AA, CLUB);
        expect_allowed(&fixture, ROOKIE, CLUB);
        expect_allowed(&fixture, OTHER_AAA, OTHER_CLUB);
    }

    /* The date never decides: only the evidence does. */
    reset_historical(&fixture);
    fixture.snapshot.date = 20280229;
    expect_allowed(&fixture, CLUB, CLUB);
    reset(&fixture);
    fixture.snapshot.date = 19940812;
    expect_allowed(&fixture, CLUB, CLUB);
}

static void test_independent(void)
{
    Fixture fixture;
    reset(&fixture);
    expect_team_denied(&fixture, INDEPENDENT);
    expect_team_denied(&fixture, INDEPENDENT_FARM);
    reset_historical(&fixture);
    expect_team_denied(&fixture, INDEPENDENT);
    expect_team_denied(&fixture, INDEPENDENT_FARM);

    /* A standalone league as the top league is not MLB either. */
    fixture.snapshot.mlb_league_id = INDEPENDENT_LEAGUE;
    fixture.snapshot.top_league = STUDIO_LEAGUE_STANDALONE_MINOR;
    expect_team_denied(&fixture, INDEPENDENT);
}

/* Every start and league pair, including out-of-range values. */
static void test_provenance(void)
{
    Fixture fixture;
    int allowed = 0;
    for (int start = -1; start <= STUDIO_START_CUSTOM + 1; start++) {
        for (int league = -1; league <= STUDIO_LEAGUE_OTHER + 1; league++) {
            reset(&fixture);
            fixture.snapshot.start = (StudioStartEvidence)start;
            fixture.snapshot.top_league = (StudioLeagueEvidence)league;
            if ((start == STUDIO_START_MODERN_STANDARD &&
                 league == STUDIO_LEAGUE_MODERN_MLB) ||
                (start == STUDIO_START_HISTORICAL &&
                 league == STUDIO_LEAGUE_HISTORICAL_MLB)) {
                expect_allowed(&fixture, AAA, CLUB);
                allowed++;
            } else {
                expect_team_denied(&fixture, CLUB);
                expect_team_denied(&fixture, AAA);
            }
        }
    }
    CHECK(allowed == 2);

    /* Mismatches stay denied in a historical year too. */
    reset_historical(&fixture);
    fixture.snapshot.top_league = STUDIO_LEAGUE_MODERN_MLB;
    expect_denied(&fixture.snapshot);
    reset_historical(&fixture);
    fixture.snapshot.start = STUDIO_START_MODERN_STANDARD;
    expect_denied(&fixture.snapshot);
}

static void test_unavailable(void)
{
    static const StudioMlbSnapshot zero;
    Fixture fixture;
    StudioMlbSnapshot *snapshot = &fixture.snapshot;
    expect_denied(&zero);

    reset(&fixture);
    snapshot->build = STUDIO_BUILD_UNKNOWN;
    expect_denied(snapshot);
    reset(&fixture);
    snapshot->session = STUDIO_SESSION_UNKNOWN;
    expect_denied(snapshot);
    reset(&fixture);
    snapshot->session = STUDIO_SESSION_ONLINE;
    expect_denied(snapshot);
    reset(&fixture);
    snapshot->save = STUDIO_SAVE_UNKNOWN;
    expect_denied(snapshot);
    reset(&fixture);
    snapshot->mlb_league_id = 0;
    expect_denied(snapshot);
    snapshot->mlb_league_id = -MLB;
    expect_denied(snapshot);
    snapshot->mlb_league_id = AAA_LEAGUE; /* not the club's league */
    expect_denied(snapshot);
    reset(&fixture);
    snapshot->generation = 0;
    expect_denied(snapshot);
    reset(&fixture);
    snapshot->date = 0;
    expect_denied(snapshot);

    reset(&fixture);
    expect_team_denied(&fixture, 0);
    expect_team_denied(&fixture, -CLUB);
    expect_team_denied(&fixture, 999);

    reset(&fixture);
    snapshot->teams = NULL;
    expect_denied(snapshot);
    reset(&fixture);
    snapshot->team_count = 0;
    expect_denied(snapshot);
}

static void test_hierarchy(void)
{
    Fixture fixture;

    reset(&fixture);
    fixture.teams[AAA_ROW].parent_id = 999; /* missing parent */
    expect_team_denied(&fixture, AAA);
    fixture.teams[AAA_ROW].parent_id = -CLUB;
    expect_team_denied(&fixture, AAA);
    fixture.teams[AAA_ROW].parent_id = 0; /* top team outside MLB */
    expect_team_denied(&fixture, AAA);
    fixture.teams[AAA_ROW].parent_id = AAA; /* own parent */
    expect_team_denied(&fixture, AAA);
    expect_allowed(&fixture, AA, CLUB); /* unrelated rows do not matter */

    reset(&fixture);
    fixture.teams[AA_ROW].parent_id = ROOKIE; /* AA and rookie form a cycle */
    expect_team_denied(&fixture, AA);
    expect_team_denied(&fixture, ROOKIE);

    reset(&fixture);
    fixture.teams[AAA_ROW].league_id = 0;
    expect_team_denied(&fixture, AAA);
    fixture.teams[AAA_ROW].league_id = MLB; /* MLB team with a parent */
    expect_team_denied(&fixture, AAA);

    reset(&fixture);
    fixture.teams[INDEPENDENT_ROW] = fixture.teams[CLUB_ROW]; /* duplicate */
    expect_team_denied(&fixture, CLUB);
    expect_team_denied(&fixture, AAA);
    expect_allowed(&fixture, OTHER_CLUB, OTHER_CLUB);

    reset(&fixture);
    fixture.teams[INDEPENDENT_ROW] =
        (StudioMlbTeam){AAA, OTHER_CLUB, AAA_LEAGUE}; /* conflicting parent */
    expect_team_denied(&fixture, AAA);
}

static void test_limits(void)
{
    static StudioMlbTeam teams[STUDIO_MLB_MAX_TEAMS + 1];
    static StudioReadonlyPlayer players[STUDIO_MLB_MAX_PLAYERS];
    Fixture fixture;
    StudioReadonlyReply reply;
    unsigned calls;

    /* Team i + 1 has parent i; team 1 is the club. */
    reset(&fixture);
    for (int32_t i = 0; i <= STUDIO_MLB_MAX_CHAIN; i++)
        teams[i] = (StudioMlbTeam){i + 1, i, i == 0 ? MLB : AAA_LEAGUE};
    fixture.snapshot.teams = teams;
    fixture.snapshot.team_count = STUDIO_MLB_MAX_TEAMS;
    fixture.snapshot.managed_team_id = STUDIO_MLB_MAX_CHAIN;
    reply = ask_status(&fixture.snapshot);
    CHECK(reply.code == STUDIO_READONLY_OK && reply.identity.organization_id == 1);
    expect_team_denied(&fixture, STUDIO_MLB_MAX_CHAIN + 1);
    fixture.snapshot.team_count++;
    expect_team_denied(&fixture, 1);

    /* The largest player table fits the engine's scan limit. */
    reset(&fixture);
    for (size_t i = 0; i < STUDIO_MLB_MAX_PLAYERS; i++)
        players[i] = world_players[0]; /* another club */
    players[STUDIO_MLB_MAX_PLAYERS - 1] = world_players[1];
    fixture.snapshot.players = players;
    fixture.snapshot.player_count = STUDIO_MLB_MAX_PLAYERS;
    reply = ask_roster(&fixture.snapshot, CLUB, CLUB, &calls);
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 1);
    CHECK(calls == STUDIO_READONLY_MAX_SCAN);
    fixture.snapshot.player_count++;
    reply = ask_roster(&fixture.snapshot, CLUB, CLUB, &calls);
    CHECK(reply.code == STUDIO_READONLY_PROVIDER_ERROR && reply.count == 0);
    CHECK(calls == 1);

    /* An empty table is a valid empty roster; a missing one is an error. */
    fixture.snapshot.player_count = 0;
    reply = ask_roster(&fixture.snapshot, CLUB, CLUB, &calls);
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 0 && calls == 1);
    fixture.snapshot.players = NULL;
    reply = ask_roster(&fixture.snapshot, CLUB, CLUB, &calls);
    CHECK(reply.code == STUDIO_READONLY_PROVIDER_ERROR && calls == 1);
}

static void test_null(void)
{
    Fixture fixture;
    StudioReadonlyContext context;
    StudioReadonlyPlayer player;
    unsigned calls;

    CHECK(ask_status(NULL).code == STUDIO_READONLY_PROVIDER_ERROR);
    CHECK(ask_roster(NULL, CLUB, CLUB, &calls).code ==
          STUDIO_READONLY_PROVIDER_ERROR && calls == 0);

    StudioReadonlyProvider provider = studio_mlb_context_provider(NULL);
    CHECK(!provider.read_context(provider.user, &context));
    CHECK(provider.next_player(provider.user, 0, &player) ==
          STUDIO_READONLY_NEXT_ERROR);

    reset(&fixture);
    provider = studio_mlb_context_provider(&fixture.snapshot);
    CHECK(!provider.read_context(provider.user, NULL));
    CHECK(provider.next_player(provider.user, 0, NULL) ==
          STUDIO_READONLY_NEXT_ERROR);
    CHECK(provider.next_player(provider.user, UINT32_MAX, &player) ==
          STUDIO_READONLY_NEXT_END);
}

int main(void)
{
    test_allowed();
    test_independent();
    test_provenance();
    test_unavailable();
    test_hierarchy();
    test_limits();
    test_null();
    puts("studio mlb context: ok");
    return 0;
}
