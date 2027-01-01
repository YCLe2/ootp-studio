/*
 * Test only, for the isolated clone: copies the records of the active players to a
 * file, so fields.py can compare them with the tables the game exports. It reads
 * through the kernel, calls no game function and writes nothing in the game.
 * Create the file OOTP_TEST_LOAD.dump to ask for a copy; OOTP_TEST_LOAD.fields is
 * the result: for each player the ID and then RECORD bytes. OOTP_TEST_LOAD.averages holds,
 * from the same moment, whether ratings are shown relative to a league, the number of that
 * league, whether shown ratings stop at the top of their scale, and LEAGUE_AVERAGE_RATINGS of every league in hexadecimal (scale.py reads it).
 */
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum {
    DATABASE = 0x2b3cb20, /* _db, as in game_host.h, without the image's base */
    PLAYERS = 0x28,
    PLAYER_COUNT = 0x34,
    PLAYER_RETIRED = 0x40,
    PLAYER_ID = 0xb4,
    RECORD = 0x1500,
    WORLD = 0x2e8,
    WORLD_LEAGUES = 0x260,
    WORLD_LEAGUE_COUNT = 0x26c,
    WORLD_RELATIVE = 0x421,        /* asked by PLAYER::calculate_view_ratings */
    WORLD_RELATIVE_LEAGUE = 0x424,
    WORLD_CAPPED = 0x470,          /* asked by UTILITY_FUNCTIONS::get_rating_value */
    LEAGUE_DELETED = 0x39,
    LEAGUE_ID = 0x4e80,
    LEAGUE_AVERAGES = 0x2328,      /* filled by LEAGUE::calc_averages */
    AVERAGES = 0x1d8
};

static int copy(uint64_t address, void *out, size_t size)
{
    mach_vm_size_t copied = 0;
    return address != 0 &&
           mach_vm_read_overwrite(mach_task_self(), address, size,
                                  (mach_vm_address_t)(uintptr_t)out,
                                  &copied) == KERN_SUCCESS &&
           copied == size;
}

static void dump_averages(const char *path, uint64_t database)
{
    uint64_t world = 0, leagues = 0;
    int32_t count = 0, base = 0;
    uint8_t relative = 0, capped = 0;
    if (!copy(database + WORLD, &world, 8) || !copy(world + WORLD_LEAGUES, &leagues, 8) ||
        !copy(world + WORLD_LEAGUE_COUNT, &count, 4) ||
        !copy(world + WORLD_RELATIVE, &relative, 1) ||
        !copy(world + WORLD_CAPPED, &capped, 1) ||
        !copy(world + WORLD_RELATIVE_LEAGUE, &base, 4))
        return;
    FILE *file = fopen(path, "w");
    if (file == NULL)
        return;
    fprintf(file, "relative %d league %d capped %d\n", relative, base, capped);
    for (int32_t i = 0; i < count; i++) {
        uint64_t league = 0;
        uint8_t deleted, averages[AVERAGES];
        int32_t id;
        if (!copy(leagues + 8 * (uint64_t)i, &league, 8) ||
            !copy(league + LEAGUE_DELETED, &deleted, 1) || deleted != 0 ||
            !copy(league + LEAGUE_ID, &id, 4) ||
            !copy(league + LEAGUE_AVERAGES, averages, sizeof averages))
            continue;
        fprintf(file, "%d ", id);
        for (size_t at = 0; at < sizeof averages; at++)
            fprintf(file, "%02x", averages[at]);
        fputc('\n', file);
    }
    fclose(file);
}

static void dump(const char *path, const char *averages)
{
    static uint8_t first[RECORD], second[RECORD];
    const uint64_t base =
        0x100000000 + (uint64_t)_dyld_get_image_vmaddr_slide(0) + DATABASE;
    uint64_t database = 0, table = 0;
    int32_t count = 0, written = 0, changed = 0;
    char part[700];
    snprintf(part, sizeof part, "%s.part", path);
    FILE *file = fopen(part, "wb");
    if (file == NULL)
        return;
    if (copy(base, &database, 8) && copy(database + PLAYERS, &table, 8))
        copy(database + PLAYER_COUNT, &count, 4);
    dump_averages(averages, database);
    for (int32_t i = 0; i < count; i++) {
        uint64_t player = 0;
        int32_t id;
        if (!copy(table + 8 * (uint64_t)i, &player, 8) ||
            !copy(player, first, RECORD) || first[PLAYER_RETIRED] != 0)
            continue;
        memcpy(&id, first + PLAYER_ID, 4);
        if (!copy(player, second, RECORD) || memcmp(first, second, RECORD) != 0) {
            changed++;
            continue;
        }
        fwrite(&id, 4, 1, file);
        fwrite(first, 1, RECORD, file);
        written++;
    }
    fclose(file);
    rename(part, path);
    fprintf(stderr, "fields: %d of %d players, %d changed while read\n", written, count,
            changed);
}

static void *watch(void *user)
{
    char ask[700], out[700], averages[700];
    snprintf(ask, sizeof ask, "%s.dump", (const char *)user);
    snprintf(out, sizeof out, "%s.fields", (const char *)user);
    snprintf(averages, sizeof averages, "%s.averages", (const char *)user);
    for (;; usleep(100000))
        if (access(ask, F_OK) == 0) {
            unlink(ask);
            dump(out, averages);
        }
    return NULL;
}

__attribute__((constructor)) static void start(void)
{
    const char *path = getenv("OOTP_TEST_LOAD");
    pthread_t thread;
    if (path != NULL && pthread_create(&thread, NULL, watch, strdup(path)) == 0)
        pthread_detach(thread);
}
