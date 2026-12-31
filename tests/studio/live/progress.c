/*
 * Test only, for the isolated clone (#17): writes down, every few milliseconds, two
 * values that might tell whether the game is changing its data, next to what the
 * game was really doing. It reads through the kernel, calls no game function,
 * installs no hook, stops no thread and writes nothing in the game. Not for a product.
 *
 * Candidates: main_loop_tick, one more on each turn of the game's main loop, and the
 * number of unfinished tasks of its thread pool.
 * Truth: the game's date, its load state and whether sampled players changed. A change
 * is seen when a player is next looked at, so up to ten samples after it was made.
 *
 * OOTP_TEST_LOAD.ask takes one command at a time and is removed when read:
 * "mark TEXT" notes the time of a step, "every MILLISECONDS" changes the interval.
 * Results: OOTP_TEST_LOAD.samples (struct Sample) and OOTP_TEST_LOAD.marks (text).
 */
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* Places in 27.6.90 (macOS x86_64), without the slide. */
#define MAIN_LOOP_TICK UINT64_C(0x102756174)
#define LOAD_RESULT UINT64_C(0x1027fa06c)
#define THREAD_POOL UINT64_C(0x102a9f140)
#define DATABASE UINT64_C(0x102b3cb20)

enum {
    WATCHED = 240, /* players of the major league rosters */
    PER_SAMPLE = 24, /* each of them is looked at on every tenth sample */
    RECORD = 0x1500,
    LINE = 0x80
};

typedef struct {
    double time;
    int32_t tick;
    int32_t tasks;     /* -1: could not be read */
    int32_t workers;
    uint32_t date;     /* year | month << 24 | day << 16, as the game keeps it */
    int32_t load;
    int32_t changed;   /* watched players that changed since they were last looked at */
    int32_t place;     /* where the first of them changed; 0x10000 up: a season line */
    float cost;        /* milliseconds this sample took */
    uint64_t database;
} Sample;

typedef struct {
    uint64_t player;
    uint8_t record[RECORD];
    uint8_t lines[2][LINE];
} Watched;

/* Stored values only: values made for the screen change whenever a page is drawn. */
static const struct { int from, to; } stored[] = {
    {0x38, 0xa30}, {0xa84, 0xad2}, {0xb1a, 0xb56}, {0xb86, 0xc05},
    {0xc16, 0xc2a}, {0xc2e, 0xc34}, {0xde0, 0xe10},
};

static uint64_t slide;
static Watched watched[WATCHED];
static int watched_count;
static FILE *marks;

static bool copy(uint64_t address, void *out, size_t size)
{
    mach_vm_size_t copied = 0;
    return address != 0 &&
           mach_vm_read_overwrite(mach_task_self(), address, size,
                                  (mach_vm_address_t)(uintptr_t)out,
                                  &copied) == KERN_SUCCESS &&
           copied == size;
}

static double seconds(void)
{
    return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

static void read_lines(const uint8_t *record, uint8_t lines[2][LINE])
{
    static const int arrays[2] = {0x1348, 0x1448};
    memset(lines, 0, 2 * LINE);
    for (int kind = 0; kind < 2; kind++) {
        uint64_t array, line = 0;
        int32_t count;
        memcpy(&array, record + arrays[kind], 8);
        memcpy(&count, record + arrays[kind] + 0xc, 4);
        if (count > 0 && count < 5000 && copy(array + 8 * (uint64_t)(count - 1), &line, 8))
            (void)copy(line, lines[kind], LINE);
    }
}

static void choose(uint64_t database)
{
    uint64_t table = 0;
    int32_t count = 0;
    watched_count = 0;
    if (!copy(database + 0x28, &table, 8) || !copy(database + 0x34, &count, 4))
        return;
    for (int32_t i = 0; i < count && watched_count < WATCHED; i += 3) {
        Watched *one = &watched[watched_count];
        int32_t team;
        if (!copy(table + 8 * (uint64_t)i, &one->player, 8) ||
            !copy(one->player, one->record, RECORD))
            continue;
        memcpy(&team, one->record + 0x58, 4);
        if (one->record[0x40] != 0 || team <= 0 || team > 30 || one->record[0x8d0] == 0)
            continue;
        read_lines(one->record, one->lines);
        watched_count++;
    }
    fprintf(marks, "%.4f watching %d players\n", seconds(), watched_count);
}

static void look(Sample *sample, int turn)
{
    static Watched now;
    for (int i = turn * PER_SAMPLE; i < (turn + 1) * PER_SAMPLE && i < watched_count; i++) {
        Watched *was = &watched[i];
        int place = 0;
        now.player = was->player;
        if (!copy(was->player, now.record, RECORD))
            continue;
        read_lines(now.record, now.lines);
        for (size_t r = 0; r < sizeof stored / sizeof *stored && place == 0; r++)
            for (int at = stored[r].from; at < stored[r].to && place == 0; at++)
                if (now.record[at] != was->record[at])
                    place = at;
        for (int kind = 0; kind < 2 && place == 0; kind++)
            for (int at = 0x20; at < LINE && place == 0; at++)
                if (now.lines[kind][at] != was->lines[kind][at])
                    place = 0x10000 * (kind + 1) + at;
        if (place != 0) {
            if (sample->changed++ == 0)
                sample->place = place;
            *was = now;
        }
    }
}

static int ask(const char *path, int every)
{
    char text[200] = "";
    FILE *file = fopen(path, "r");
    if (file == NULL)
        return every;
    if (fgets(text, sizeof text, file) != NULL)
        text[strcspn(text, "\n")] = '\0';
    fclose(file);
    unlink(path);
    fprintf(marks, "%.4f %s\n", seconds(), text);
    const int asked = strncmp(text, "every ", 6) == 0 ? atoi(text + 6) : 0;
    return asked > 0 ? asked : every;
}

static void *watch(void *user)
{
    char path[700], asked[700];
    int every = 10;
    uint64_t database = 0;
    snprintf(asked, sizeof asked, "%s.ask", (const char *)user);
    snprintf(path, sizeof path, "%s.marks", (const char *)user);
    marks = fopen(path, "w");
    snprintf(path, sizeof path, "%s.samples", (const char *)user);
    const int out = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (marks == NULL || out < 0)
        return NULL;
    setvbuf(marks, NULL, _IOLBF, 0);
    pthread_setname_np("test-progress-watch");
    for (int turn = 0;; turn = (turn + 1) % (WATCHED / PER_SAMPLE)) {
        uint64_t pool = 0, world = 0;
        Sample sample = {.time = seconds(), .tasks = -1, .workers = -1};
        (void)copy(slide + MAIN_LOOP_TICK, &sample.tick, 4);
        (void)copy(slide + LOAD_RESULT, &sample.load, 4);
        if (copy(slide + THREAD_POOL, &pool, 8) && pool != 0) {
            (void)copy(pool + 4, &sample.workers, 4);
            (void)copy(pool + 8, &sample.tasks, 4);
        }
        (void)copy(slide + DATABASE, &sample.database, 8);
        if (sample.load >= 2 && copy(sample.database + 0x2e8, &world, 8))
            (void)copy(world + 0x228, &sample.date, 4);
        if (sample.load < 2 || world == 0) {
            database = 0;
            watched_count = 0;
        } else if (sample.database != database) {
            database = sample.database;
            choose(database);
        } else {
            look(&sample, turn);
        }
        sample.cost = (float)((seconds() - sample.time) * 1e3);
        if (write(out, &sample, sizeof sample) != (ssize_t)sizeof sample)
            return NULL;
        every = ask(asked, every);
        const double rest = sample.time + every / 1e3 - seconds();
        if (rest > 0)
            usleep((useconds_t)(rest * 1e6));
    }
}

__attribute__((constructor)) static void start(void)
{
    const char *path = getenv("OOTP_TEST_LOAD");
    pthread_t thread;
    slide = (uint64_t)_dyld_get_image_vmaddr_slide(0);
    if (path != NULL && pthread_create(&thread, NULL, watch, strdup(path)) == 0)
        pthread_detach(thread);
}
