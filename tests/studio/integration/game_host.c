/* Offline only: builds the parts of the game's objects the host reads, at the
 * same positions, in this process. No game or save. */
#include "studio/shared/connection/game_host.h"

#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <stdatomic.h>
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

enum { TEAMS = 5, LEAGUES = 3, PLAYERS = 8, FIRST_GENERATION = 41 };
enum { CLUB = 1, FARM = 2, OTHER = 3, KBO_CLUB = 4, GONE = 5 };
enum { MLB = 203, AAA = 204, KBO = 120 };

/* Only the globals need to be at their distance from each other. */
static uint8_t globals[STUDIO_GAME_DATABASE_ADDRESS -
                       STUDIO_GAME_LOAD_RESULT_ADDRESS + 8];
static uint8_t *const pt_active =
    globals + (STUDIO_GAME_PT_ACTIVE_ADDRESS - STUDIO_GAME_LOAD_RESULT_ADDRESS);
static uint8_t database[0x3200], world[0x500], manager[0x100];
static uint8_t team[TEAMS][0x4500], league[LEAGUES][0x4f00];
static uint8_t player[PLAYERS][0x1500];
static void *team_table[TEAMS + 1], *league_table[LEAGUES], *player_table[PLAYERS + 1];
static uint8_t first_name[PLAYERS][0x40], last_name[PLAYERS][0x40];
static StudioGameHost host;

/* The host's clock. A test can have something happen the nth time it is read, which
 * is in the middle of a request. */
static uint64_t now;
static void (*interrupt)(void);
static int interrupt_after;

static uint64_t test_clock(void)
{
    if (interrupt != NULL && --interrupt_after == 0) {
        void (*const run)(void) = interrupt;
        interrupt = NULL;
        run();
    }
    return now;
}

static void pass(uint64_t milliseconds) { now += milliseconds * 1000000; }

static void watch(void)
{
    pass(STUDIO_GAME_WATCH_INTERVAL_MS);
    studio_game_host_watch(&host);
}

static void put(void *base, size_t at, const void *value, size_t size)
{
    memcpy((uint8_t *)base + at, value, size);
}
static void put32(void *base, size_t at, int32_t v) { put(base, at, &v, 4); }
static void put_pointer(void *base, size_t at, const void *v) { put(base, at, &v, 8); }

static void set_date(uint8_t *p, int16_t year, uint8_t month, uint8_t day)
{
    memcpy(p, &year, 2);
    p[2] = day;
    p[3] = month;
}

static void set_team(int i, int32_t id, int32_t parent, int32_t league_id)
{
    put32(team[i], 0x44b8, id);
    put32(team[i], 0x130, parent);
    put32(team[i], 0x120, league_id);
    team_table[i] = team[i];
}

static void set_league(int i, int32_t id, const char *name, const char *abbreviation)
{
    put32(league[i], 0x4e80, id);
    put_pointer(league[i], 0x48, name);
    put_pointer(league[i], 0x60, abbreviation);
    league_table[i] = league[i];
}

static void set_load_result(int32_t v) { put32(globals, 0, v); }

/* Every object stays where it was. */
static void reload(void)
{
    set_load_result(1);
    watch();
    set_load_result(2);
    watch();
}

static bool flicker;
static int fields_change_at; /* before the nth copy from now */

/* Takes the place of the system's function, so a test can change a birth date for
 * exactly as long as it is being copied. */
kern_return_t mach_vm_read_overwrite(vm_map_read_t task, mach_vm_address_t address,
                                     mach_vm_size_t size, mach_vm_address_t data,
                                     mach_vm_size_t *copied)
{
    uint8_t *birth = NULL;
    if (fields_change_at > 0 && --fields_change_at == 0)
        player[0][0xc2e] = player[0][0xaf] = 77; /* the first and the last of a group */
    for (int i = 0; flicker && i < PLAYERS; i++) {
        const mach_vm_address_t field = (mach_vm_address_t)(uintptr_t)(player[i] + 0x38);
        if (address <= field && field + 4 <= address + size)
            birth = player[i] + 0x38;
    }
    uint8_t kept[4];
    if (birth != NULL) {
        memcpy(kept, birth, sizeof kept);
        set_date(birth, 2010, kept[3], kept[2]);
    }
    vm_size_t read = 0;
    const kern_return_t result = vm_read_overwrite(task, address, size, data, &read);
    *copied = read;
    if (birth != NULL)
        memcpy(birth, kept, sizeof kept);
    return result;
}

static void set_player(int i, int32_t id, int32_t team_id)
{
    put32(player[i], 0xb4, id);
    put32(player[i], 0x58, team_id);
    set_date(player[i] + 0x38, 2000, 2, (uint8_t)(20 + i));
    player_table[i] = player[i];
    put_pointer(player[i], 0x08, first_name[i]);
    put_pointer(player[i], 0x10, last_name[i]);
    put_pointer(first_name[i], 0x18, "Jos\xe9");
    put_pointer(last_name[i], 0x18, "Ram\xedrez");
}

static void open_save(void)
{
    const void *p = database;
    memcpy(globals + sizeof globals - 8, &p, 8);
}
static void close_save(void) { memset(globals + sizeof globals - 8, 0, 8); }

static void reset(void)
{
    memset(globals, 0, sizeof globals);
    memset(database, 0, sizeof database);
    memset(world, 0, sizeof world);
    memset(manager, 0, sizeof manager);
    memset(team, 0, sizeof team);
    memset(league, 0, sizeof league);
    memset(player, 0, sizeof player);
    memset(first_name, 0, sizeof first_name);
    memset(last_name, 0, sizeof last_name);

    set_team(0, CLUB, 0, MLB);
    set_team(1, FARM, CLUB, AAA);
    set_team(2, OTHER, 0, MLB);
    set_team(3, KBO_CLUB, 0, KBO);
    set_team(4, GONE, 0, MLB);
    put_pointer(team[0], 0x18, "\1,b274,c695\1");
    put_pointer(team[0], 0x48, "Yankees");
    put_pointer(team[0], 0xc0, "New York");
    put_pointer(team[0], 0xd8, "Yankees");
    team[4][0xc88] = 1;
    team_table[TEAMS] = NULL; /* the game keeps empty places */
    set_league(0, MLB, "Major League Baseball", "MLB");
    set_league(1, AAA, "International League", "IL");
    set_league(2, KBO, "Korean Baseball Organization", "KBO");

    set_player(0, 100, CLUB);
    set_player(1, 101, FARM);
    set_player(2, 102, CLUB);
    player[2][0x40] = 1; /* retired */
    set_player(3, 103, CLUB);
    player[3][0x41] = 1; /* free agent */
    set_player(4, 104, CLUB);
    player[4][0xb8] = 1; /* deleted */
    set_player(5, 105, OTHER);
    set_player(6, 106, CLUB);
    set_player(7, 107, KBO_CLUB);
    player_table[PLAYERS] = NULL;

    put_pointer(database, 0x28, player_table);
    put32(database, 0x34, PLAYERS + 1);
    put_pointer(database, 0x88, team_table);
    put32(database, 0x94, TEAMS + 1);
    put_pointer(database, 0x2e8, world);
    put_pointer(database, 0x2f0, manager);
    put_pointer(database, 0x3010, "New Game");
    put32(database, 0x3148, 1);
    set_date(world + 0x228, 2026, 3, 18);
    put_pointer(world, 0x260, league_table);
    put32(world, 0x26c, LEAGUES);
    put32(manager, 0x58, CLUB);
    set_load_result(2);
    open_save();
}

static void start(StudioBuildEvidence build)
{
    studio_game_host_stop(&host);
    studio_game_host_start(&host, build,
                           (uint64_t)(uintptr_t)globals - STUDIO_GAME_LOAD_RESULT_ADDRESS,
                           FIRST_GENERATION);
    now = 1;
    interrupt = NULL;
    host.watch.clock = test_clock;
    watch();
}

/* One request through the real engine and client. */
static StudioReadonlyReply ask_unwatched(StudioReadonlyRequest request)
{
    const StudioReadonlyProvider provider = studio_game_host_provider(&host);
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
    return reply;
}

static StudioReadonlyReply ask(StudioReadonlyRequest request)
{
    watch();
    return ask_unwatched(request);
}

static StudioReadonlyReply status(void)
{
    return ask((StudioReadonlyRequest){.command = STUDIO_READONLY_STATUS});
}

static StudioReadonlyReply roster(StudioReadonlyIdentity identity)
{
    return ask((StudioReadonlyRequest){.command = STUDIO_READONLY_ROSTER,
        .identity = identity, .limit = 256});
}

static void fresh(void)
{
    reset();
    start(STUDIO_BUILD_CONFIRMED);
}

/* Denied, and no player table was read on the way. */
static void expect_status(StudioReadonlyCode code)
{
    CHECK(status().code == code);
    CHECK(host.players == NULL);
}

static void test_reads(void)
{
    fresh();
    StudioReadonlyReply reply = status();
    CHECK(reply.code == STUDIO_READONLY_OK);
    CHECK(reply.identity.team_id == CLUB && reply.identity.organization_id == CLUB);
    CHECK(reply.identity.date == 20260318);
    CHECK(host.players == NULL);
    reply = roster(reply.identity);
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 2);
    CHECK(reply.players[0].player_id == 100 && reply.players[0].birth_date == 20000220);
    CHECK(reply.players[1].player_id == 106 && reply.players[1].birth_date == 20000226);

    const StudioReadonlyIdentity club = reply.identity;
    put32(manager, 0x58, FARM); /* the affiliate is managed directly */
    CHECK(roster(club).code == STUDIO_READONLY_DENIED);
    expect_status(STUDIO_READONLY_DENIED);
    put32(manager, 0x58, OTHER); /* another club */
    CHECK(roster(club).code == STUDIO_READONLY_STALE);
    reply = roster(status().identity);
    CHECK(reply.count == 1 && reply.players[0].player_id == 105);

    static const int modes[] = {1, 2, 5};
    for (size_t i = 0; i < sizeof modes / sizeof modes[0]; i++) {
        fresh();
        put32(database, 0x3148, modes[i]);
        expect_status(STUDIO_READONLY_OK);
    }
}

static void test_denied(void)
{
    fresh();
    put32(manager, 0x58, KBO_CLUB);
    expect_status(STUDIO_READONLY_DENIED);
    fresh();
    put_pointer(league[2], 0x48, "Seoul League"); /* renamed KBO */
    put_pointer(league[2], 0x60, "SL");
    put32(manager, 0x58, KBO_CLUB);
    expect_status(STUDIO_READONLY_OK);
    put_pointer(league[2], 0xf0, "Korean Baseball Organization");
    expect_status(STUDIO_READONLY_DENIED);

    /* Hex runs, as the game stores Korean text: 한국프로야구, then 한국리그. */
    fresh();
    put_pointer(league[0], 0x48, "\1,d55c,ad6d,d504,b85c,c57c,ad6c\1");
    expect_status(STUDIO_READONLY_DENIED);
    put_pointer(league[0], 0x48, "\1,d55c,ad6d,b9ac,adf8\1");
    expect_status(STUDIO_READONLY_OK);
    CHECK(strcmp(host.leagues[0].name, "한국리그") == 0);

    fresh();
    put32(manager, 0x58, 0); /* no team */
    expect_status(STUDIO_READONLY_DENIED);
    put32(manager, 0x58, GONE);
    expect_status(STUDIO_READONLY_DENIED);
    fresh();
    league[0][0x39] = 1; /* deleted league */
    expect_status(STUDIO_READONLY_DENIED);
    fresh();
    put_pointer(league[0], 0x48, NULL); /* no name */
    expect_status(STUDIO_READONLY_DENIED);

    fresh();
    *pt_active = 1; /* Perfect Team */
    expect_status(STUDIO_READONLY_DENIED);
    fresh();
    world[0x414] = 1;
    expect_status(STUDIO_READONLY_DENIED);
    static const int modes[] = {0, 3, 4, 6, -1};
    for (size_t i = 0; i < sizeof modes / sizeof modes[0]; i++) {
        fresh();
        put32(database, 0x3148, modes[i]);
        expect_status(STUDIO_READONLY_DENIED);
    }

    fresh();
    close_save();
    expect_status(STUDIO_READONLY_DENIED);
    fresh();
    put_pointer(database, 0x2e8, NULL); /* still loading */
    expect_status(STUDIO_READONLY_DENIED);
    fresh();
    put_pointer(database, 0x2f0, NULL);
    expect_status(STUDIO_READONLY_DENIED);
    fresh();
    put_pointer(database, 0x3010, "");
    expect_status(STUDIO_READONLY_DENIED);

    /* Never loaded (a new game), loading, and failed loads. */
    static const int results[] = {0, 1, 4, 5, 6, 0xe, 0x10, 0x11, -1};
    for (size_t i = 0; i < sizeof results / sizeof results[0]; i++) {
        fresh();
        set_load_result(results[i]);
        expect_status(STUDIO_READONLY_DENIED);
    }
    fresh();
    set_load_result(3);
    expect_status(STUDIO_READONLY_OK);
}

/* An unknown build is refused before any address is followed. */
static void test_build(void)
{
    /* Puts both globals in page zero, which is never mapped. */
    const uint64_t unreadable = 8 - STUDIO_GAME_PT_ACTIVE_ADDRESS;
    static const StudioBuildEvidence builds[] = {STUDIO_BUILD_UNKNOWN,
                                                 STUDIO_BUILD_UNSUPPORTED};
    for (size_t i = 0; i < 2; i++) {
        reset();
        start(builds[i]);
        host.watch.slide = unreadable; /* would be an error if it were read */
        expect_status(STUDIO_READONLY_DENIED);
    }
    reset();
    start(STUDIO_BUILD_CONFIRMED);
    host.watch.slide = unreadable;
    expect_status(STUDIO_READONLY_PROVIDER_ERROR);
}

static void test_generation(void)
{
    fresh();
    const StudioReadonlyIdentity first = status().identity;
    CHECK(first.generation == FIRST_GENERATION + 1);
    CHECK(status().identity.generation == first.generation);
    CHECK(roster(first).code == STUDIO_READONLY_OK);

    /* The same save opened again, at the same addresses, after a close. */
    close_save();
    expect_status(STUDIO_READONLY_DENIED);
    open_save();
    CHECK(roster(first).code == STUDIO_READONLY_STALE);
    const StudioReadonlyIdentity second = status().identity;
    CHECK(second.generation > first.generation);

    /* An online save or a failed read in between ends it too. */
    world[0x414] = 1;
    expect_status(STUDIO_READONLY_DENIED);
    world[0x414] = 0;
    const StudioReadonlyIdentity third = status().identity;
    CHECK(third.generation > second.generation);
    put_pointer(database, 0x88, (void *)8);
    expect_status(STUDIO_READONLY_PROVIDER_ERROR);
    put_pointer(database, 0x88, team_table);
    const StudioReadonlyIdentity fourth = status().identity;
    CHECK(fourth.generation > third.generation);

    /* Objects that moved mean another load, even if no close was seen. */
    static uint8_t moved[sizeof league[1]];
    memcpy(moved, league[1], sizeof moved);
    league_table[1] = moved;
    CHECK(roster(fourth).code == STUDIO_READONLY_STALE);
    CHECK(status().identity.generation > fourth.generation);

    /* A new day keeps the generation but not the identity. */
    fresh();
    const StudioReadonlyIdentity today = status().identity;
    world[0x22a]++;
    CHECK(status().identity.generation == today.generation);
    CHECK(roster(today).code == STUDIO_READONLY_STALE);

    /* Zero is never a generation. */
    reset();
    start(STUDIO_BUILD_CONFIRMED);
    host.generation = UINT64_MAX;
    CHECK(status().identity.generation == 1);
}

/* A save loaded again with every object at its old address and the same date. */
static void test_reload(void)
{
    fresh();
    const StudioReadonlyIdentity first = status().identity;
    reload(); /* nobody asked meanwhile */
    CHECK(roster(first).code == STUDIO_READONLY_STALE);
    const StudioReadonlyIdentity second = status().identity;
    CHECK(second.generation > first.generation);
    CHECK(second.date == first.date && second.team_id == first.team_id);

    /* Back and forth never brings an old generation back. */
    uint64_t last = second.generation;
    for (int i = 0; i < 50; i++) {
        reload();
        CHECK(roster(first).code == STUDIO_READONLY_STALE);
        CHECK(roster(second).code == STUDIO_READONLY_STALE);
        const uint64_t generation = status().identity.generation;
        CHECK(generation > last);
        last = generation;
    }

    /* Closed and loaded, with only one look at each. */
    StudioReadonlyIdentity identity = status().identity;
    close_save();
    set_load_result(0);
    watch();
    open_save();
    set_load_result(3);
    CHECK(roster(identity).code == STUDIO_READONLY_STALE);

    /* In the middle of a request: before its players, and between their copies and
     * the last check. Nothing of either save is returned under the old identity. */
    for (int at = 1; at <= 3; at++) {
        fresh();
        identity = status().identity;
        watch();
        interrupt = reload;
        interrupt_after = at;
        const StudioReadonlyReply reply = ask_unwatched(
            (StudioReadonlyRequest){.command = STUDIO_READONLY_ROSTER,
        .identity = identity, .limit = 256});
        CHECK(interrupt == NULL);
        CHECK(reply.code == STUDIO_READONLY_STALE ||
              reply.code == STUDIO_READONLY_PROVIDER_ERROR);
        CHECK(reply.count == 0);
        CHECK(status().identity.generation > identity.generation);
    }
}

static void test_watch(void)
{
    /* Nobody watching: no answer, rather than one that may be of another save. */
    fresh();
    const StudioReadonlyIdentity identity = status().identity;
    const StudioReadonlyRequest request = {.command = STUDIO_READONLY_ROSTER,
        .identity = identity, .limit = 256};
    pass(STUDIO_GAME_WATCH_LIMIT_MS);
    CHECK(ask_unwatched(request).code == STUDIO_READONLY_OK);
    pass(1);
    CHECK(ask_unwatched(request).code == STUDIO_READONLY_PROVIDER_ERROR);
    CHECK(status().identity.generation > identity.generation);

    fresh();
    const StudioReadonlyIdentity before = status().identity;
    pass(STUDIO_GAME_WATCH_LIMIT_MS - STUDIO_GAME_WATCH_INTERVAL_MS);
    CHECK(roster(before).code == STUDIO_READONLY_OK);
    pass(STUDIO_GAME_WATCH_LIMIT_MS); /* a pause that could hide a load */
    CHECK(roster(before).code == STUDIO_READONLY_STALE);

    reset();
    start(STUDIO_BUILD_CONFIRMED);
    atomic_store(&host.watch.at, 0); /* never watched */
    CHECK(ask_unwatched((StudioReadonlyRequest){.command = STUDIO_READONLY_STATUS})
              .code == STUDIO_READONLY_PROVIDER_ERROR);

    /* The known limit: a close and load that both fit between two looks and put
     * everything back are not seen. Real ones took seconds. */
    fresh();
    const StudioReadonlyIdentity missed = status().identity;
    set_load_result(1);
    set_load_result(2);
    CHECK(roster(missed).code == STUDIO_READONLY_OK);
}

static void test_player_names(void)
{
    fresh();
    put_pointer(first_name[6], 0x30, "\1,c601,cc2c\1");
    put_pointer(last_name[6], 0x30, "\1,c774\1");
    StudioReadonlyReply reply = roster(status().identity);
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 2);
    CHECK(strcmp(reply.players[0].name, "José Ramírez") == 0);
    CHECK(strcmp(reply.players[0].original_name, "José Ramírez") == 0);
    CHECK(strcmp(reply.players[1].name, "영찬 이") == 0);
    CHECK(strcmp(reply.players[1].original_name, "José Ramírez") == 0);

    put_pointer(first_name[6], 0x18, NULL); /* one part only */
    put_pointer(player[0], 0x08, NULL);
    put_pointer(player[0], 0x10, NULL); /* no name is not an error */
    reply = roster(status().identity);
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 2);
    CHECK(reply.players[0].name[0] == '\0');
    CHECK(strcmp(reply.players[1].original_name, "Ramírez") == 0);

    /* Too long for a row: cut between characters, never within one. */
    static char wide[101];
    memset(wide, 0xe9, 100);
    put_pointer(player[0], 0x08, first_name[0]);
    put_pointer(first_name[0], 0x18, wide);
    reply = roster(status().identity);
    CHECK(reply.code == STUDIO_READONLY_OK);
    CHECK(strlen(reply.players[0].name) == 62);

    const StudioReadonlyIdentity identity = status().identity;
    put_pointer(first_name[0], 0x18, (void *)8);
    CHECK(roster(identity).code == STUDIO_READONLY_PROVIDER_ERROR);
    put_pointer(player[0], 0x08, (void *)8);
    CHECK(roster(identity).code == STUDIO_READONLY_PROVIDER_ERROR);
    set_player(5, 105, OTHER); /* names of other teams are not read */
    put_pointer(player[0], 0x08, first_name[0]);
    put_pointer(first_name[0], 0x18, "A");
    put_pointer(player[5], 0x08, (void *)8);
    CHECK(roster(identity).code == STUDIO_READONLY_OK);
}

static void test_bad_memory(void)
{
    static const size_t fields[] = {0x28, 0x88, 0x2e8, 0x2f0, 0x3010};
    for (size_t i = 0; i < sizeof fields / sizeof fields[0]; i++) {
        fresh();
        const StudioReadonlyIdentity identity = status().identity;
        put_pointer(database, fields[i], (void *)8);
        CHECK(roster(identity).code == STUDIO_READONLY_PROVIDER_ERROR);
        CHECK(roster(identity).count == 0);
    }
    fresh();
    team_table[2] = (void *)8;
    expect_status(STUDIO_READONLY_PROVIDER_ERROR);
    fresh();
    league_table[1] = (void *)8;
    expect_status(STUDIO_READONLY_PROVIDER_ERROR);
    fresh();
    put_pointer(league[1], 0x48, (void *)8);
    expect_status(STUDIO_READONLY_PROVIDER_ERROR);
    fresh();
    const StudioReadonlyIdentity identity = status().identity;
    player_table[6] = (void *)8;
    CHECK(roster(identity).code == STUDIO_READONLY_PROVIDER_ERROR);

    static const int32_t counts[] = {0, -1, INT32_MAX};
    for (size_t i = 0; i < sizeof counts / sizeof counts[0]; i++) {
        fresh();
        put32(database, 0x94, counts[i]);
        expect_status(STUDIO_READONLY_PROVIDER_ERROR);
        fresh();
        put32(world, 0x26c, counts[i]);
        expect_status(STUDIO_READONLY_PROVIDER_ERROR);
        fresh();
        const StudioReadonlyIdentity valid = status().identity;
        put32(database, 0x34, counts[i]);
        CHECK(roster(valid).code == STUDIO_READONLY_PROVIDER_ERROR);
    }

    fresh();
    set_date(world + 0x228, -1, 1, 1);
    expect_status(STUDIO_READONLY_DENIED);
}

static void expect_team_name(const char *name)
{
    expect_status(STUDIO_READONLY_OK);
    CHECK(strcmp(host.snapshot.managed_team_name, name) == 0);
}

static void test_team_name(void)
{
    char longest[STUDIO_READONLY_NAME_SIZE];
    fresh();
    expect_team_name("뉴욕 Yankees");
    put_pointer(team[0], 0x48, "");
    expect_team_name("뉴욕");
    put_pointer(team[0], 0x18, NULL);
    expect_team_name("New York Yankees");
    put_pointer(team[0], 0xc0, "");
    expect_team_name("Yankees");
    put_pointer(team[0], 0x18, "");
    put_pointer(team[0], 0xd8, "");
    expect_team_name(""); /* the app then shows the number */
    put_pointer(team[0], 0xd8, "Yankees");
    memset(longest, 'A', sizeof longest - 1);
    longest[sizeof longest - 1] = '\0';
    put_pointer(team[0], 0xc0, longest);
    expect_team_name(longest);
    longest[sizeof longest - 8] = '\0'; /* one too long with the nickname */
    expect_team_name(longest);
    longest[sizeof longest - 9] = '\0'; /* just fits */
    expect_status(STUDIO_READONLY_OK);
    CHECK(strlen(host.snapshot.managed_team_name) == sizeof longest - 1);
    CHECK(strcmp(host.snapshot.managed_team_name + sizeof longest - 9, " Yankees") == 0);
    put_pointer(team[0], 0xc0, (void *)(uintptr_t)16);
    expect_status(STUDIO_READONLY_PROVIDER_ERROR);
}

static void test_names(void)
{
    static char endless[2048];
    mach_vm_address_t pages = 0;
    const mach_vm_size_t page = vm_page_size;

    fresh();
    memset(endless, 'A', sizeof endless - 1);
    put_pointer(league[1], 0x48, endless);
    expect_status(STUDIO_READONLY_PROVIDER_ERROR);
    endless[600] = '\0'; /* cut to the buffer */
    expect_status(STUDIO_READONLY_OK);
    CHECK(strlen(host.leagues[1].name) == STUDIO_GAME_NAME_SIZE - 1);

    /* A name that ends on the last byte before an unmapped page. */
    CHECK(mach_vm_allocate(mach_task_self(), &pages, 2 * page,
                           VM_FLAGS_ANYWHERE) == KERN_SUCCESS);
    CHECK(mach_vm_deallocate(mach_task_self(), pages + page, page) == KERN_SUCCESS);
    char *name = (char *)(uintptr_t)(pages + page - 4);
    memcpy(name, "MLB", 4);
    put_pointer(league[0], 0x48, name);
    expect_status(STUDIO_READONLY_OK);
    CHECK(strcmp(host.leagues[0].name, "MLB") == 0);
    name[3] = '!'; /* runs into it */
    expect_status(STUDIO_READONLY_PROVIDER_ERROR);
    CHECK(mach_vm_deallocate(mach_task_self(), pages, page) == KERN_SUCCESS);

    static const struct { const char *raw, *text; } cases[] = {
        {"Liga \xc9lite", "Liga Élite"},
        {"\1,1f600\1!", "😀!"},
        {"A\1,d800,0,ffffffffff\1B", "A\xef\xbf\xbd\xef\xbf\xbd\xef\xbf\xbd" "B"},
        {"A\1,c0", "AÀ"}
    };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        fresh();
        put_pointer(league[1], 0x48, cases[i].raw);
        expect_status(STUDIO_READONLY_OK);
        CHECK(strcmp(host.leagues[1].name, cases[i].text) == 0);
    }
}

static uint64_t real_clock(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static atomic_bool stop_watching;

static void *keep_watching(void *user)
{
    (void)user;
    while (!atomic_load(&stop_watching)) {
        studio_game_host_watch(&host);
        usleep(1000);
    }
    return NULL;
}

static void start_watching(pthread_t *thread)
{
    atomic_store(&stop_watching, false);
    CHECK(pthread_create(thread, NULL, keep_watching, NULL) == 0);
}

static void stop_watching_now(pthread_t thread)
{
    atomic_store(&stop_watching, true);
    CHECK(pthread_join(thread, NULL) == 0);
}

/* An accepted status. A busy Mac may pause the watch, which only costs a retry. */
static StudioReadonlyIdentity wait_for_status(void)
{
    for (int i = 0; i < 2000; i++) {
        const StudioReadonlyReply reply =
            ask_unwatched((StudioReadonlyRequest){.command = STUDIO_READONLY_STATUS});
        if (reply.code == STUDIO_READONLY_OK)
            return reply.identity;
        usleep(1000);
    }
    CHECK(!"no status");
    return (StudioReadonlyIdentity){0};
}

static StudioReadonlyCode ask_roster(StudioReadonlyIdentity identity)
{
    return ask_unwatched((StudioReadonlyRequest){.command = STUDIO_READONLY_ROSTER,
        .identity = identity, .limit = 256})
        .code;
}

/* The product's two threads at once, with the real clock. Run it with TSan too: every
 * request rewrites the host's tables while the watch looks at the host. */
static void test_watch_thread(void)
{
    pthread_t thread;
    int accepted = 0;
    fresh();
    host.watch.clock = real_clock;
    atomic_store(&host.watch.at, 0);
    start_watching(&thread);
    for (int round = 0; round < 60; round++) {
        const StudioReadonlyIdentity identity = wait_for_status();
        for (int i = 0; i < 5; i++)
            accepted += ask_roster(identity) == STUDIO_READONLY_OK;
        const uint64_t breaks = atomic_load(&host.watch.breaks);
        set_load_result(1); /* the same save again, at the same addresses */
        while (atomic_load(&host.watch.breaks) == breaks)
            usleep(100);
        CHECK(ask_roster(identity) != STUDIO_READONLY_OK);
        set_load_result(2);
        CHECK(ask_roster(identity) != STUDIO_READONLY_OK);
        CHECK(wait_for_status().generation > identity.generation);
        CHECK(ask_roster(identity) == STUDIO_READONLY_STALE ||
              ask_roster(identity) == STUDIO_READONLY_PROVIDER_ERROR);
    }
    CHECK(accepted > 0);

    /* The watch stops, and later comes back. */
    const StudioReadonlyIdentity identity = wait_for_status();
    stop_watching_now(thread);
    usleep((STUDIO_GAME_WATCH_LIMIT_MS + 50) * 1000);
    CHECK(ask_roster(identity) == STUDIO_READONLY_PROVIDER_ERROR);
    start_watching(&thread);
    CHECK(wait_for_status().generation > identity.generation);
    CHECK(ask_roster(identity) != STUDIO_READONLY_OK);
    stop_watching_now(thread);
}

static atomic_bool stop_changes;

/* Moves the birth date of the first and then of the last player on by one day, so
 * the first is never behind and at most one day ahead. Rests now and then. */
static void *change_players(void *user)
{
    (void)user;
    for (uint32_t step = 0; !atomic_load(&stop_changes); step++) {
        const uint32_t day = step % 25000;
        const uint32_t date = (1920 + day / 336) |
                              (day % 28 + 1) << 16 | (day / 28 % 12 + 1) << 24;
        atomic_store((_Atomic uint32_t *)(void *)(player[0] + 0x38), date);
        for (volatile int i = 0; i < 300; i++)
            continue;
        atomic_store((_Atomic uint32_t *)(void *)(player[6] + 0x38), date);
        if (step % 64 == 0)
            usleep(200);
    }
    return NULL;
}

static int day_of(uint32_t date)
{
    return (int)((date / 10000 - 1920) * 336 + (date / 100 % 100 - 1) * 28 +
                 date % 100 - 1);
}

static void test_other_thread(void)
{
    pthread_t thread;
    int accepted = 0;
    fresh();
    const StudioReadonlyIdentity identity = status().identity;
    atomic_store(&stop_changes, false);
    CHECK(pthread_create(&thread, NULL, change_players, NULL) == 0);
    for (int i = 0; i < 4000; i++) {
        const StudioReadonlyReply reply = roster(identity);
        if (reply.code == STUDIO_READONLY_PROVIDER_ERROR)
            continue; /* never held still: refused, not guessed */
        CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 2);
        const int ahead = day_of(reply.players[0].birth_date) -
                          day_of(reply.players[1].birth_date);
        if (reply.players[1].birth_date == 20000226)
            continue; /* before the first change */
        CHECK(ahead == 0 || ahead == 1 || ahead == -24999);
        accepted++;
    }
    atomic_store(&stop_changes, true);
    CHECK(pthread_join(thread, NULL) == 0);
    CHECK(accepted > 0);
}

/* The host must leave everything it reads as it was. */
/* The known limit of reading twice, within one save (ABA). A birth date moves on only
 * while its player is copied and is put back at once, so the two new dates were never
 * there together. Both reads agree, and the mixture is returned as if it were real. */
static void test_known_aba(void)
{
    fresh();
    const StudioReadonlyIdentity identity = status().identity;
    flicker = true;
    const StudioReadonlyReply reply = roster(identity);
    flicker = false;
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 2);
    CHECK(reply.players[0].birth_date == 20100220);
    CHECK(reply.players[1].birth_date == 20100226);
    CHECK(roster(identity).players[0].birth_date == 20000220);
}

/* The other known limit: a day that is only half done, but holds still. */
static void test_known_half_day(void)
{
    fresh();
    set_date(player[0] + 0x38, 2010, 2, 20); /* the last player is still to come */
    const StudioReadonlyReply reply = roster(status().identity);
    CHECK(reply.code == STUDIO_READONLY_OK && reply.count == 2);
    CHECK(reply.players[0].birth_date == 20100220);
    CHECK(reply.players[1].birth_date == 20000226);
}

/* The game keeps player 1 in the first place and so on, so stats need a wide table. */
enum { WIDE = 110, LINES = 40 };
static void *wide_table[WIDE];
static uint8_t batting[LINES][96], pitching[LINES][128];
static void *batting_table[LINES], *pitching_table[LINES];

static void put16(void *base, size_t at, int16_t v) { put(base, at, &v, 2); }

static void set_line(uint8_t *line, int16_t year, int32_t team_id, int32_t league_id,
                     uint8_t split)
{
    put16(line, 0x20, year);
    put32(line, 0x24, team_id);
    put32(line, 0x2c, league_id);
    line[0x30] = 1;
    line[0x31] = split;
}

static void set_line_counts(int batters, int pitchers)
{
    put32(player[0], 0x1354, batters);
    put32(player[0], 0x1454, pitchers);
}

/* Player 100 bats and pitches, 106 has no lines at all. */
static void fresh_stats(void)
{
    fresh();
    memset(wide_table, 0, sizeof wide_table);
    memset(batting, 0, sizeof batting);
    memset(pitching, 0, sizeof pitching);
    for (int i = 0; i < PLAYERS; i++)
        wide_table[99 + i] = player[i];
    put_pointer(database, 0x28, wide_table);
    put32(database, 0x34, WIDE);
    for (int i = 0; i < LEAGUES; i++)
        put32(league[i], 0x4644, 2026);
    player[0][0xcb0] = 1;
    player[6][0xcb0] = 8;
    for (int i = 0; i < LINES; i++) {
        batting_table[i] = batting[i];
        pitching_table[i] = pitching[i];
        set_line(batting[i], 2025, CLUB, MLB, 1);
        set_line(pitching[i], 2025, CLUB, MLB, 1);
    }
    put_pointer(player[0], 0x1348, batting_table);
    put_pointer(player[0], 0x1448, pitching_table);
    set_line_counts(6, 2);

    uint8_t *line = batting[0];
    static const struct { size_t at; int16_t value; } words[] = {
        {0x34, 400}, {0x36, 301}, {0x38, 90}, {0x3a, 500}, {0x42, 60}, {0x46, 140}};
    for (size_t i = 0; i < sizeof words / sizeof words[0]; i++)
        put16(line, words[i].at, words[i].value);
    line[0x4a] = 30; line[0x4b] = 4; line[0x4c] = 200; line[0x51] = 5; line[0x52] = 7;
    set_line(batting[1], 2025, CLUB, MLB, 2);  /* against left */
    set_line(batting[2], 2025, CLUB, MLB, 21); /* not the season */
    set_line(batting[3], 2026, OTHER, AAA, 1);
    set_line(batting[4], 2024, CLUB, MLB, 1);
    set_line(batting[5], 2025, KBO_CLUB, KBO, 1);
    put16(batting[5], 0x34, 77);

    line = pitching[0];
    put16(line, 0x34, 33); line[0x4e] = 1;
    put16(line, 0x3a, 28); put16(line, 0x3c, 41); put16(line, 0x42, 12);
    put16(line, 0x46, 11);
    line[0x4f] = 20; line[0x50] = 3; line[0x59] = 200; line[0x5e] = 2;
    pitching_table[1] = NULL; /* an empty place */
}

static StudioReadonlyReply stats(int32_t first, int32_t second, uint32_t back)
{
    return ask((StudioReadonlyRequest){.command = STUDIO_READONLY_STATS,
        .identity = status().identity,
        .stats = {.seasons_back = back, .player_count = second ? 2 : 1,
                  .player_ids = {first, second}}});
}

static void test_stats(void)
{
    static const int32_t bat[] = {140, 500, 400, 301, 30, 4, 200, 60, 90, 7, 5, 0};
    static const int32_t pitch[] = {20, 3, 100, 28, 200, 12, 41, 2, 11, 0, 0, 0};
    fresh_stats();
    StudioReadonlyReply reply = stats(100, 106, 1);
    CHECK(reply.code == STUDIO_READONLY_OK);
    CHECK(reply.stats.league_id == MLB && reply.stats.current_season == 2026);
    CHECK(reply.stats.season == 2025 && reply.stats.player_count == 2);
    CHECK(reply.stats.players[0].position == 1 && reply.stats.players[1].position == 8);
    CHECK(reply.stats.players[1].birth_date == 20000226);
    CHECK(reply.stats.line_count == 3);
    CHECK(reply.stats.lines[0].kind == STUDIO_READONLY_BATTING);
    CHECK(memcmp(reply.stats.lines[0].counts, bat, sizeof bat) == 0);
    CHECK(reply.stats.lines[0].team_id == CLUB && reply.stats.lines[0].level == 1);
    CHECK(strcmp(reply.stats.lines[0].league_name, "Major League Baseball") == 0);
    CHECK(reply.stats.lines[0].status == STUDIO_READONLY_LINE_OK);
    /* Of the KBO, only that there is something. */
    static const int32_t nothing[STUDIO_READONLY_MAX_COUNTS];
    CHECK(reply.stats.lines[1].status == STUDIO_READONLY_LINE_EXCLUDED);
    CHECK(reply.stats.lines[1].league_id == KBO && reply.stats.lines[1].team_id == 0);
    CHECK(reply.stats.lines[1].level == 0 && reply.stats.lines[1].league_name[0] == 0);
    CHECK(memcmp(reply.stats.lines[1].counts, nothing, sizeof nothing) == 0);
    CHECK(reply.stats.lines[2].kind == STUDIO_READONLY_PITCHING);
    CHECK(memcmp(reply.stats.lines[2].counts, pitch, sizeof pitch) == 0);

    reply = stats(106, 100, 0); /* the current season, the other way round */
    CHECK(reply.code == STUDIO_READONLY_OK && reply.stats.season == 2026);
    CHECK(reply.stats.line_count == 1 && reply.stats.lines[0].player == 1);
    CHECK(strcmp(reply.stats.lines[0].league_name, "International League") == 0);
    CHECK(stats(100, 100, 1).stats.line_count == 6);

    /* Not on the team: affiliate, retired, free agent, deleted, other club, nobody. */
    static const int32_t others[] = {101, 102, 103, 104, 105, 107, 99, WIDE,
                                     WIDE + 1, INT32_MAX};
    for (size_t i = 0; i < sizeof others / sizeof others[0]; i++)
        CHECK(stats(100, others[i], 1).code == STUDIO_READONLY_NOT_ON_TEAM);

    /* Two KBO clubs and a league without a name: one line for each league. */
    set_line(batting[1], 2025, GONE, KBO, 1);
    set_line(batting[2], 2025, CLUB, 999, 1);
    set_line(batting[3], 2025, CLUB, 0, 1);
    reply = stats(100, 0, 1);
    CHECK(reply.stats.line_count == 5);
    CHECK(reply.stats.lines[1].league_id == KBO && reply.stats.lines[2].league_id == 999);
    CHECK(reply.stats.lines[3].league_id == 0);
    for (int i = 1; i < 4; i++)
        CHECK(reply.stats.lines[i].status == STUDIO_READONLY_LINE_EXCLUDED &&
              memcmp(reply.stats.lines[i].counts, nothing, sizeof nothing) == 0);

    /* Damaged values arrive as such and refuse nothing else. */
    static const struct { int16_t innings; uint8_t outs; int32_t sum; } innings[] = {
        {33, 0, 99}, {33, 2, 101}, {33, 3, STUDIO_READONLY_BAD_COUNT},
        {33, 255, STUDIO_READONLY_BAD_COUNT}, {-1, 2, STUDIO_READONLY_BAD_COUNT},
        {-1, 0, STUDIO_READONLY_BAD_COUNT}, {0, 0, 0}};
    for (size_t i = 0; i < sizeof innings / sizeof innings[0]; i++) {
        put16(pitching[0], 0x34, innings[i].innings);
        pitching[0][0x4e] = innings[i].outs;
        reply = stats(100, 0, 1);
        CHECK(reply.stats.lines[4].kind == STUDIO_READONLY_PITCHING);
        CHECK(reply.stats.lines[4].counts[STUDIO_PITCHING_OUTS] == innings[i].sum);
        CHECK(reply.stats.lines[4].counts[STUDIO_PITCHING_SO] == 41);
    }
    put16(batting[0], 0x34, -3);
    put32(batting[0], 0x24, -7);
    reply = stats(100, 0, 1);
    CHECK(reply.stats.lines[0].counts[STUDIO_BATTING_AB] == -3);
    CHECK(reply.stats.lines[0].team_id == -7);

    /* Excluded lines do not use up the limit. */
    for (int i = 0; i < LINES; i++)
        set_line(batting[i], 2025, KBO_CLUB, KBO, 1);
    set_line_counts(LINES, 0);
    CHECK(stats(100, 0, 1).stats.line_count == 1);

    set_line_counts(0, 32);
    CHECK(stats(100, 0, 1).stats.line_count == 31); /* one place is empty */
    pitching_table[1] = pitching[1];
    CHECK(stats(100, 0, 1).stats.line_count == STUDIO_READONLY_MAX_STATS_LINES);
    set_line_counts(0, 33);
    CHECK(stats(100, 0, 1).code == STUDIO_READONLY_TOO_MANY_LINES);

    for (int i = 0; i < 8; i++) {
        fresh_stats();
        switch (i) {
        case 0: set_line_counts(-1, 0); break;
        case 1: set_line_counts(5001, 0); break;
        case 2: put_pointer(player[0], 0x1348, NULL); break;
        case 3: batting_table[2] = (void *)8; break;
        case 4: wide_table[99] = (void *)8; break;
        case 5: wide_table[99] = player[6]; break; /* another player's place */
        case 6: put32(league[0], 0x4644, 0); break;
        case 7: put_pointer(database, 0x28, NULL); break;
        }
        CHECK(stats(100, 0, 1).code == STUDIO_READONLY_PROVIDER_ERROR);
    }
}

/* A game ends: the lines change, the date and with it the session do not. */
static void test_stats_change(void)
{
    fresh_stats();
    const StudioReadonlyIdentity before = status().identity;
    CHECK(stats(100, 0, 1).stats.lines[0].counts[STUDIO_BATTING_H] == 301);
    put16(batting[0], 0x36, 302);
    CHECK(stats(100, 0, 1).stats.lines[0].counts[STUDIO_BATTING_H] == 302);
    const StudioReadonlyIdentity after = status().identity;
    CHECK(memcmp(&before, &after, sizeof before) == 0);

    /* The old identity is of no use once the save is loaded again. */
    reload();
    CHECK(ask((StudioReadonlyRequest){.command = STUDIO_READONLY_STATS,
              .identity = before,
              .stats = {.player_count = 1, .player_ids = {100}}}).code !=
          STUDIO_READONLY_OK);
}

typedef struct { size_t at, size; } Range;

/* Turns over every byte outside the ranges; returns how many. */
static size_t disturb(uint8_t *object, size_t size, const Range *used, size_t count)
{
    size_t changed = 0;
    for (size_t at = 0; at < size; at++) {
        bool is_used = false;
        for (size_t i = 0; i < count; i++)
            is_used |= at >= used[i].at && at < used[i].at + used[i].size;
        if (!is_used) {
            object[at] ^= 0xff;
            changed++;
        }
    }
    return changed;
}

/* A04: ratings and all else in a player or a season line that is not used make no
 * difference to the replies. It does not show what is touched: the host copies some
 * unused bytes along with those between which they lie. */
static void test_hidden_values(void)
{
    static const Range of_player[] = {
        {0x08, 16}, {0x38, 4}, {0x40, 2}, {0x58, 4}, {0xb4, 4}, {0xb8, 1}, {0xcb0, 1},
        {0x1348, 8}, {0x1354, 4}, {0x1448, 8}, {0x1454, 4}};
    static const Range of_batting[] = {
        {0x20, 2}, {0x24, 4}, {0x2c, 4}, {0x30, 2}, {0x34, 8}, {0x42, 2}, {0x46, 2},
        {0x4a, 3}, {0x51, 2}};
    static const Range of_pitching[] = {
        {0x20, 2}, {0x24, 4}, {0x2c, 4}, {0x30, 2}, {0x34, 2}, {0x3a, 2}, {0x3c, 2},
        {0x42, 2}, {0x46, 2}, {0x4e, 3}, {0x59, 1}, {0x5e, 1}};
#define DISTURB(object, used) \
    disturb(object, sizeof object, used, sizeof used / sizeof used[0])
    fresh_stats();
    const StudioReadonlyIdentity id = status().identity;
    const StudioReadonlyReply lines = stats(100, 106, 1), names = roster(id);
    CHECK(lines.code == STUDIO_READONLY_OK && names.code == STUDIO_READONLY_OK);
    CHECK(DISTURB(player[0], of_player) > sizeof player[0] - 100);
    CHECK(DISTURB(player[6], of_player) > sizeof player[6] - 100);
    CHECK(DISTURB(batting[0], of_batting) > 0 && DISTURB(pitching[0], of_pitching) > 0);
#undef DISTURB
    StudioReadonlyReply again = stats(100, 106, 1);
    CHECK(memcmp(&lines, &again, sizeof lines) == 0);
    again = roster(id);
    CHECK(memcmp(&names, &again, sizeof names) == 0);
    player[0][0xcb0] = 2; /* what is used does show */
    again = stats(100, 106, 1);
    CHECK(memcmp(&lines, &again, sizeof lines) != 0);
}

/* One request of the Editor through the real engine. */
static StudioReadonlyCode fields_of(StudioReadonlyIdentity identity, int32_t id,
                                    uint32_t birth_date, uint32_t group,
                                    StudioReadonlyFields *out)
{
    const StudioReadonlyProvider provider = studio_game_host_provider(&host);
    const StudioReadonlyFieldsQuery query = {id, birth_date, group};
    StudioReadonlyEngine engine;
    StudioReadonlyCode code;
    uint8_t response[STUDIO_READONLY_MAX_RESPONSE], request[44] = "OSRQ";
    const uint32_t words[] = {STUDIO_READONLY_VERSION << 16 | STUDIO_READONLY_FIELDS, 32,
        (uint32_t)(identity.generation >> 32), (uint32_t)identity.generation,
        (uint32_t)identity.organization_id, (uint32_t)identity.team_id, identity.date,
        (uint32_t)id, birth_date, group};
    for (size_t i = 0; i < 40; i++)
        request[4 + i] = (uint8_t)(words[i / 4] >> (24 - 8 * (i % 4)));
    int fd[2];
    watch();
    CHECK(studio_readonly_start(&engine, &provider));
    const size_t size = studio_readonly_handle(&engine, request, sizeof request, response);
    CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, fd) == 0);
    CHECK(send(fd[1], response, size, 0) == (ssize_t)size);
    CHECK(studio_readonly_client_fields(fd[0], &identity, &query, &code, out, 0));
    close(fd[0]);
    close(fd[1]);
    return code;
}

static void test_fields(void)
{
    StudioReadonlyFields fields, again;
    fresh_stats();
    const StudioReadonlyIdentity id = status().identity;
    player[0][0xc2e] = 187;
    player[0][0xab] = 232;
    put16(player[0], 0xa8c, -2);
    put16(player[0], 0xa9a, 573);
    CHECK(fields_of(id, 100, 20000220, STUDIO_READONLY_RUNNING, &fields) ==
          STUDIO_READONLY_OK);
    CHECK(fields.player_id == 100 && fields.birth_date == 20000220);
    CHECK(fields.position == 1 && fields.count == 10);
    CHECK(fields.values[0].place == 0xc2e && fields.values[0].value == 187);
    CHECK(fields.values[7].place == 0xab && fields.values[7].value == 232);
    CHECK(fields_of(id, 100, 20000220, STUDIO_READONLY_HITTING, &fields) ==
          STUDIO_READONLY_OK);
    CHECK(fields.values[3].place == 0xa8c && fields.values[3].value == -2);
    CHECK(fields.values[9].place == 0xa9a && fields.values[9].value == 573);

    /* Nobody who is not on the team, and nobody else under the same number. */
    static const int32_t others[] = {101, 102, 103, 104, 105, 107, 99, WIDE, INT32_MAX};
    for (size_t i = 0; i < sizeof others / sizeof others[0]; i++)
        CHECK(fields_of(id, others[i], 20000220, 1, &fields) == STUDIO_READONLY_NOT_ON_TEAM);
    CHECK(fields_of(id, 100, 20000221, 1, &fields) == STUDIO_READONLY_NOT_ON_TEAM);
    CHECK(fields_of(id, 100, 20000220, 1, &fields) == STUDIO_READONLY_OK);

    /* Nothing else in the record shows, for any group. */
    for (uint32_t group = 1; group <= 4; group++) {
        Range used[6 + STUDIO_READONLY_MAX_FIELDS] = {
            {0x38, 4}, {0x40, 2}, {0x58, 4}, {0xb4, 4}, {0xb8, 1}, {0xcb0, 1}};
        uint32_t count;
        const StudioReadonlyField *list = studio_readonly_fields(group, &count);
        for (uint32_t i = 0; i < count; i++)
            used[6 + i] = (Range){list[i].place, list[i].size};
        CHECK(fields_of(id, 100, 20000220, group, &fields) == STUDIO_READONLY_OK);
        CHECK(disturb(player[0], sizeof player[0], used, 6 + count) >
              sizeof player[0] - 60);
        CHECK(fields_of(id, 100, 20000220, group, &again) == STUDIO_READONLY_OK);
        CHECK(memcmp(&fields, &again, sizeof fields) == 0);
        for (uint32_t i = 0; i < count; i++) {
            player[0][list[i].place] ^= 1;
            CHECK(fields_of(id, 100, 20000220, group, &again) == STUDIO_READONLY_OK);
            CHECK(again.values[i].value == (fields.values[i].value ^ 1));
            player[0][list[i].place] ^= 1;
        }
    }

    for (int i = 0; i < 4; i++) {
        fresh_stats();
        const StudioReadonlyIdentity now_open = status().identity;
        switch (i) {
        case 0: wide_table[99] = (void *)8; break;
        case 1: wide_table[99] = player[6]; break; /* another player's place */
        case 2: put_pointer(database, 0x28, NULL); break;
        case 3: wide_table[99] = NULL; break;
        }
        CHECK(fields_of(now_open, 100, 20000220, 1, &fields) ==
              (i == 3 ? STUDIO_READONLY_NOT_ON_TEAM : STUDIO_READONLY_PROVIDER_ERROR));
    }

    /* Loaded again with everything in the same place, closed, or another club. */
    fresh_stats();
    StudioReadonlyIdentity before = status().identity;
    reload();
    CHECK(fields_of(before, 100, 20000220, 1, &fields) == STUDIO_READONLY_STALE);
    before = status().identity;
    CHECK(fields_of(before, 100, 20000220, 1, &fields) == STUDIO_READONLY_OK);
    put32(manager, 0x58, KBO_CLUB);
    CHECK(fields_of(before, 100, 20000220, 1, &fields) == STUDIO_READONLY_DENIED);
    put32(manager, 0x58, FARM);
    CHECK(fields_of(before, 100, 20000220, 1, &fields) == STUDIO_READONLY_DENIED);
    put32(manager, 0x58, CLUB);
    close_save();
    CHECK(fields_of(before, 100, 20000220, 1, &fields) == STUDIO_READONLY_DENIED);

    /* Loaded again between the last copy and the answer. */
    for (int after = 1; after < 12; after++) {
        fresh_stats();
        before = status().identity;
        interrupt = reload;
        interrupt_after = after;
        const StudioReadonlyCode code = fields_of(before, 100, 20000220, 1, &fields);
        CHECK(interrupt == NULL ? code != STUDIO_READONLY_OK : code == STUDIO_READONLY_OK);
        interrupt = NULL;
    }

    /* Reading writes nothing. */
    static uint8_t kept[sizeof player];
    fresh_stats();
    before = status().identity;
    memcpy(kept, player, sizeof kept);
    for (uint32_t group = 1; group <= 4; group++)
        CHECK(fields_of(before, 100, 20000220, group, &fields) == STUDIO_READONLY_OK);
    CHECK(memcmp(kept, player, sizeof kept) == 0);
}

/* Changed at any point of the reading: all of it is from before, or all from after. */
static void test_fields_change(void)
{
    StudioReadonlyFields fields;
    bool old = false, new = false;
    for (int after = 1; !old && after < 1000; after++) { /* until it comes too late */
        fresh_stats();
        player[0][0xc2e] = player[0][0xaf] = 33;
        const StudioReadonlyIdentity before = status().identity;
        fields_change_at = after;
        CHECK(fields_of(before, 100, 20000220, 1, &fields) == STUDIO_READONLY_OK);
        fields_change_at = 0;
        CHECK(fields.values[0].value == fields.values[9].value);
        old |= fields.values[0].value == 33;
        new |= fields.values[0].value == 77;
    }
    CHECK(old && new);
}

static void test_stats_unchanged(void)
{
    static uint8_t before[sizeof player + sizeof batting + sizeof pitching];
    static uint8_t after[sizeof before];
    fresh_stats();
    for (int i = 0; i < 2; i++) {
        uint8_t *p = i ? after : before;
        memcpy(p, player, sizeof player);
        memcpy(p + sizeof player, batting, sizeof batting);
        memcpy(p + sizeof player + sizeof batting, pitching, sizeof pitching);
        CHECK(stats(100, 106, 1).code == STUDIO_READONLY_OK);
    }
    CHECK(memcmp(before, after, sizeof before) == 0);
}

static void test_unchanged(void)
{
    static uint8_t before[sizeof database + sizeof world + sizeof manager +
                          sizeof team + sizeof league + sizeof player];
    static uint8_t after[sizeof before];
    uint8_t *const copies[] = {before, after};
    fresh();
    for (int i = 0; i < 2; i++) {
        uint8_t *p = copies[i];
#define KEEP(object) (memcpy(p, object, sizeof object), p += sizeof object)
        KEEP(database); KEEP(world); KEEP(manager); KEEP(team); KEEP(league);
        KEEP(player);
#undef KEEP
        CHECK(roster(status().identity).code == STUDIO_READONLY_OK);
    }
    CHECK(memcmp(before, after, sizeof before) == 0);
}

int main(void)
{
    test_reads();
    test_denied();
    test_build();
    test_generation();
    test_reload();
    test_watch();
    test_player_names();
    test_bad_memory();
    test_names();
    test_team_name();
    test_other_thread();
    test_known_aba();
    test_fields_change();
    test_known_half_day();
    test_watch_thread();
    test_unchanged();
    test_stats();
    test_stats_change();
    test_hidden_values();
    test_stats_unchanged();
    test_fields();
    studio_game_host_stop(&host);
    puts("studio game host: ok");
    return 0;
}
