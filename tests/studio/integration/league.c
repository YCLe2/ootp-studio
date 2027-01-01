/* Offline only: the draft of protocol 7 with made-up averages, and that version 6 refuses it. */
#include "studio/shared/connection/league.h"

#include <math.h>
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

static StudioLeagueLook made_up(void)
{
    StudioLeagueLook look = {.relative = true, .league = {.league_id = 901, .name = "가상 리그"}};
    for (int i = 0; i < STUDIO_SCALE_ABILITIES; i++) {
        look.league.abilities[i].average = 380 + 7 * i;
        look.league.abilities[i].spread = 35.25 + i / 3.0;
    }
    return look;
}

static int taken(const StudioLeagueLook *before, const StudioLeagueLook *after)
{
    static const StudioLeagueScale none;
    StudioLeagueScale out, rest;
    uint8_t block[STUDIO_SCALE_SIZE];
    memset(&out, 0xa5, sizeof out);
    studio_league_take(before, after, &out);
    CHECK(studio_league_write(&out, block)); /* whatever it says can be sent */
    if (out.status != STUDIO_SCALE_ON) {    /* and then has no averages to use */
        rest = out;
        rest.status = 0;
        CHECK(memcmp(&rest, &none, sizeof rest) == 0);
    }
    return out.status;
}

static void test_take(void)
{
    const StudioLeagueLook now = made_up();
    StudioLeagueLook other = now, off = now;
    CHECK(taken(&now, &now) == STUDIO_SCALE_ON);

    /* The game turns the setting off while it makes new averages. */
    off.relative = false;
    CHECK(taken(&off, &now) == STUDIO_SCALE_CHANGING);
    CHECK(taken(&now, &off) == STUDIO_SCALE_CHANGING);
    CHECK(taken(&off, &off) == STUDIO_SCALE_OFF);

    other.league.league_id++;
    CHECK(taken(&now, &other) == STUDIO_SCALE_CHANGING);
    other = now;
    other.league.name[0] = 'x';
    CHECK(taken(&now, &other) == STUDIO_SCALE_CHANGING);
    for (int i = 0; i < STUDIO_SCALE_ABILITIES; i++) {
        other = now;
        other.league.abilities[i].average++;
        CHECK(taken(&now, &other) == STUDIO_SCALE_CHANGING);
        other = now;
        other.league.abilities[i].spread = nextafter(other.league.abilities[i].spread, 600);
        CHECK(taken(&now, &other) == STUDIO_SCALE_CHANGING);

        static const int averages[] = {0, -1, 601, INT32_MIN, INT32_MAX};
        for (size_t j = 0; j < sizeof averages / sizeof *averages; j++) {
            other = now;
            other.league.abilities[i].average = averages[j];
            CHECK(taken(&other, &other) == STUDIO_SCALE_MISSING);
        }
        const double spreads[] = {0, -1, 600.5, NAN, INFINITY, -INFINITY};
        for (size_t j = 0; j < sizeof spreads / sizeof *spreads; j++) {
            other = now;
            other.league.abilities[i].spread = spreads[j];
            CHECK(taken(&other, &other) == STUDIO_SCALE_MISSING);
        }
    }
    other = now;
    other.league.league_id = 0;
    CHECK(taken(&other, &other) == STUDIO_SCALE_MISSING);
    other = now;
    memset(other.league.name, 'x', sizeof other.league.name);
    CHECK(taken(&other, &other) == STUDIO_SCALE_MISSING);
}

static void test_block(void)
{
    static const StudioLeagueScale none;
    const StudioLeagueLook now = made_up();
    StudioLeagueScale league, back;
    uint8_t block[STUDIO_SCALE_SIZE + 1] = {0}, bad[STUDIO_SCALE_SIZE];
    studio_league_take(&now, &now, &league);
    CHECK(studio_league_write(&league, block));
    CHECK(block[3] == STUDIO_SCALE_ON && block[6] == 901 >> 8 && block[7] == (901 & 255));
    CHECK(studio_league_read(block, STUDIO_SCALE_SIZE, &back));
    CHECK(back.status == STUDIO_SCALE_ON && back.league_id == 901 && strcmp(back.name, "가상 리그") == 0);
    for (int i = 0; i < STUDIO_SCALE_ABILITIES; i++)
        CHECK(back.abilities[i].average == 380 + 7 * i && back.abilities[i].spread == 35.25 + i / 3.0);

    /* An answer of version 6 ends before the block. */
    for (size_t size = 0; size <= sizeof block; size++) {
        CHECK(studio_league_read(block, size, &back) == (size == STUDIO_SCALE_SIZE));
        CHECK(size == STUDIO_SCALE_SIZE || memcmp(&back, &none, sizeof back) == 0);
    }
    for (uint8_t status = 0; status < 8; status++) {
        memcpy(bad, block, sizeof bad); /* averages with a status that has none */
        bad[3] = status;
        CHECK(studio_league_read(bad, sizeof bad, &back) == (status == STUDIO_SCALE_ON));
        memset(bad, 0, sizeof bad); /* and none with one that needs them */
        bad[3] = status;
        CHECK(studio_league_read(bad, sizeof bad, &back) ==
              (status > STUDIO_SCALE_ON && status <= STUDIO_SCALE_MISSING));
    }
    memcpy(bad, block, sizeof bad);
    bad[8 + STUDIO_READONLY_NAME_SIZE - 1] = 'x'; /* after the end of the name */
    CHECK(!studio_league_read(bad, sizeof bad, &back) && memcmp(&back, &none, sizeof back) == 0);
    /* Whatever a byte becomes: refused, or something that is as it should be. */
    for (size_t i = 0; i < STUDIO_SCALE_SIZE; i++)
        for (int bit = 0; bit < 8; bit++) {
            memcpy(bad, block, sizeof bad);
            bad[i] ^= (uint8_t)(1 << bit);
            if (!studio_league_read(bad, sizeof bad, &back))
                continue;
            CHECK(back.status == STUDIO_SCALE_ON && back.league_id > 0);
            for (int j = 0; j < STUDIO_SCALE_ABILITIES; j++)
                CHECK(back.abilities[j].average >= 1 && back.abilities[j].average <= 600 &&
                      back.abilities[j].spread > 0 && back.abilities[j].spread <= 600);
        }
    league.abilities[3].average = 0;
    CHECK(!studio_league_write(&league, block));
    CHECK(!studio_league_write(&none, block));
}

static bool context(void *user, StudioReadonlyContext *out)
{
    (void)out;
    ++*(unsigned *)user;
    return false;
}

static StudioReadonlyNext player(void *user, uint32_t index, StudioReadonlyPlayer *out)
{
    (void)index, (void)out;
    ++*(unsigned *)user;
    return STUDIO_READONLY_NEXT_ERROR;
}

/* The app and the host that exist are of version 6 and take nothing of 7. */
static void test_versions(void)
{
    unsigned calls = 0;
    const StudioReadonlyProvider provider = {.user = &calls, .read_context = context, .next_player = player};
    StudioReadonlyEngine engine;
    static uint8_t response[STUDIO_READONLY_MAX_RESPONSE];
    CHECK(STUDIO_READONLY_VERSION == 6 && STUDIO_SCALE_VERSION == STUDIO_READONLY_VERSION + 1);
    CHECK(studio_readonly_start(&engine, &provider));
    for (uint8_t command = STUDIO_READONLY_STATUS; command <= STUDIO_READONLY_FIELDS; command++) {
        static const uint8_t lengths[] = {0, 24, 36, 32};
        uint8_t request[12 + 36] = {'O', 'S', 'R', 'Q', 0, STUDIO_SCALE_VERSION, 0, command,
                                    0, 0, 0, lengths[command - 1]};
        CHECK(studio_readonly_handle(&engine, request, 12u + lengths[command - 1], response) == 16);
        CHECK(response[9] == STUDIO_READONLY_BAD_VERSION && response[5] == STUDIO_READONLY_VERSION);
    }
    CHECK(calls == 0); /* refused before anything is read */

    for (uint8_t version = STUDIO_READONLY_VERSION; version <= STUDIO_SCALE_VERSION; version++) {
        const StudioReadonlyIdentity identity = {1, 2, 3, 20310714};
        const StudioReadonlyFieldsQuery query = {5, 20000101, STUDIO_READONLY_HITTING};
        const uint8_t denied[16] = {'O', 'S', 'R', 'P', 0, version, 0, STUDIO_READONLY_FIELDS,
                                    0, STUDIO_READONLY_DENIED};
        StudioReadonlyCode code;
        StudioReadonlyFields fields;
        int fd[2];
        CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, fd) == 0);
        CHECK(write(fd[1], denied, sizeof denied) == (ssize_t)sizeof denied);
        CHECK(shutdown(fd[1], SHUT_WR) == 0);
        CHECK(studio_readonly_client_fields(fd[0], &identity, &query, &code, &fields, 0) ==
              (version == STUDIO_READONLY_VERSION));
        close(fd[0]);
        close(fd[1]);
    }
}

int main(void)
{
    test_take();
    test_block();
    test_versions();
    puts("league scale, draft of protocol 7: ok");
    return 0;
}
