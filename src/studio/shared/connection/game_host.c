#include "studio/shared/connection/game_host.h"

#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* Field positions in 27.6.90. The names in quotes are the columns the game's own
 * database export writes from the same positions. */
enum {
    DB_PLAYERS = 0x28,      /* DATABASE::get_player */
    DB_PLAYER_COUNT = 0x34,
    DB_TEAMS = 0x88,        /* DATABASE::clear_teams */
    DB_TEAM_COUNT = 0x94,
    DB_WORLD = 0x2e8,
    DB_MANAGER = 0x2f0,     /* DATABASE::set_current_manager */
    DB_SAVE_NAME = 0x3010,  /* DATABASE::save_database */
    DB_MODE = 0x3148,       /* DATABASE::check_teams sets 4 when online */

    WORLD_DATE = 0x228,     /* CALENDAR_DATE: year:s16 day:u8 month:u8 */
    WORLD_LEAGUES = 0x260,  /* WORLD::get_league */
    WORLD_LEAGUE_COUNT = 0x26c,
    WORLD_ONLINE = 0x414,   /* DATABASE::check_teams */

    LEAGUE_DELETED = 0x39,
    LEAGUE_NAME = 0x48,           /* "name" */
    LEAGUE_ABBREVIATION = 0x60,   /* "abbr" */
    LEAGUE_ORIGINAL_NAME = 0xf0,  /* LEAGUE::is_default_league */
    LEAGUE_SEASON = 0x4644,       /* DATABASE::get_league_season; "season_year" */
    LEAGUE_ID = 0x4e80,           /* "league_id" */

    TEAM_SHOWN_NAME = 0x18, /* TEAM::get_team_name: in the language of the game */
    TEAM_SHOWN_NICKNAME = 0x48,
    TEAM_NAME = 0xc0,       /* "name" */
    TEAM_NICKNAME = 0xd8,   /* "nickname" */
    TEAM_LEAGUE = 0x120,    /* "league_id" */
    TEAM_PARENT = 0x130,    /* "parent_team_id" */
    TEAM_DELETED = 0xc88,   /* DATABASE::purge_deleted_data */
    TEAM_ID = 0x44b8,       /* "team_id" */

    MANAGER_TEAM = 0x58,    /* "team_id" */

    PLAYER_NAMES = 0x08,    /* PERSON::get_name: first, then last PERSON_NAME */
    NAME_ORIGINAL = 0x18,   /* PERSON::get_lastname */
    NAME_LOCAL = 0x30,
    PLAYER_BIRTH = 0x38,    /* "date_of_birth" */
    PLAYER_RETIRED = 0x40,  /* "retired" */
    PLAYER_FREE_AGENT = 0x41, /* "free_agent" */
    PLAYER_TEAM = 0x58,     /* "team_id" */
    PLAYER_ID = 0xb4,       /* "player_id" */
    PLAYER_DELETED = 0xb8,  /* DB_DUMP_ENGINE::dump */
    PLAYER_POSITION = 0xcb0, /* "position" */
    PLAYER_BATTING = 0x1348, /* pointers to season lines, their count at +0xc */
    PLAYER_PITCHING = 0x1448,
    LINES_COUNT = 0xc,

    LINE_YEAR = 0x20,       /* The same in both kinds of line. */
    LINE_TEAM = 0x24,
    LINE_LEAGUE = 0x2c,
    LINE_LEVEL = 0x30,
    LINE_SPLIT = 0x31,
    LINE_BATTING_END = 0x53,
    LINE_PITCHING_END = 0x5f,
    SPLIT_ALL = 1,          /* 2 and 3 are against left and right */
    MAX_PLAYER_LINES = 5000, /* of all seasons; 88 is the most seen */

    ATTEMPTS = 3, /* to find the game not changing a table */

    LOAD_DONE = 2,         /* DATABASE::load_database; 0 closed, 1 loading, */
    LOAD_DONE_CHANGED = 3, /* others failed */

    MODE_NORMAL = 1,
    MODE_CHALLENGE = 2,
    MODE_ONLINE = 4,
    MODE_DRIVE = 5
};

/* What must stay the same while the tables are copied. */
typedef struct {
    uint64_t database, world, manager, save_name;
    uint64_t teams, leagues;
    int32_t team_count, league_count, managed_team_id, mode;
    int32_t load_result;
    uint32_t date;
    uint8_t online, pt_active, has_save_name;
} Header;

static bool copy(uint64_t address, void *out, size_t size)
{
    mach_vm_size_t copied = 0;
    if (address == 0)
        return false;
    return mach_vm_read_overwrite(mach_task_self(), address, size,
                                  (mach_vm_address_t)(uintptr_t)out,
                                  &copied) == KERN_SUCCESS &&
           copied == size;
}

static uint32_t read_date(const uint8_t *p)
{
    int16_t year;
    memcpy(&year, p, sizeof year);
    return year <= 0 ? 0
                     : (uint32_t)year * 10000u + p[3] * 100u + p[2];
}

/* False if memory is unreadable. A closed save is a zeroed header. */
static bool read_header(const StudioGameHost *host, Header *out)
{
    uint8_t date[4];
    memset(out, 0, sizeof *out); /* Padding too: headers are compared. */
    if (!copy(host->watch.slide + STUDIO_GAME_PT_ACTIVE_ADDRESS, &out->pt_active, 1) ||
        !copy(host->watch.slide + STUDIO_GAME_LOAD_RESULT_ADDRESS, &out->load_result,
              4) ||
        !copy(host->watch.slide + STUDIO_GAME_DATABASE_ADDRESS, &out->database, 8))
        return false;
    if (out->database == 0)
        return true;
    if (!copy(out->database + DB_WORLD, &out->world, 8) ||
        !copy(out->database + DB_MANAGER, &out->manager, 8) ||
        !copy(out->database + DB_SAVE_NAME, &out->save_name, 8) ||
        !copy(out->database + DB_MODE, &out->mode, 4) ||
        !copy(out->database + DB_TEAMS, &out->teams, 8) ||
        !copy(out->database + DB_TEAM_COUNT, &out->team_count, 4))
        return false;
    if (out->save_name != 0 && !copy(out->save_name, &out->has_save_name, 1))
        return false;
    if (out->manager != 0 &&
        !copy(out->manager + MANAGER_TEAM, &out->managed_team_id, 4))
        return false;
    if (out->world != 0) {
        if (!copy(out->world + WORLD_ONLINE, &out->online, 1) ||
            !copy(out->world + WORLD_DATE, date, sizeof date) ||
            !copy(out->world + WORLD_LEAGUES, &out->leagues, 8) ||
            !copy(out->world + WORLD_LEAGUE_COUNT, &out->league_count, 4))
            return false;
        out->date = read_date(date);
    }
    return true;
}

static bool is_loaded(int32_t result)
{
    return result == LOAD_DONE || result == LOAD_DONE_CHANGED;
}

/* Does not count while the Mac sleeps, when the game cannot load either. */
static uint64_t read_clock(void)
{
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

static bool in_time(uint64_t from, uint64_t to)
{
    return from != 0 &&
           (to <= from ||
            to - from <= STUDIO_GAME_WATCH_LIMIT_MS * UINT64_C(1000000));
}

/* Takes only the shared part, so it cannot touch what a request rewrites. */
static void look(StudioGameWatch *watch)
{
    uint64_t database = 0;
    int32_t result = 0;
    if (watch->build != STUDIO_BUILD_CONFIRMED)
        return;
    const uint64_t now = watch->clock();
    const bool open =
        copy(watch->slide + STUDIO_GAME_LOAD_RESULT_ADDRESS, &result, 4) &&
        copy(watch->slide + STUDIO_GAME_DATABASE_ADDRESS, &database, 8) &&
        database != 0 && is_loaded(result);
    if (!open || database != watch->database ||
        !in_time(atomic_load(&watch->at), now))
        atomic_fetch_add(&watch->breaks, 1);
    watch->database = open ? database : 0;
    atomic_store(&watch->at, now); /* after breaks: see same_session */
}

void studio_game_host_watch(StudioGameHost *host)
{
    look(&host->watch);
}

/* True if the save was watched without a break since breaks had this value. */
static bool same_session(const StudioGameHost *host, uint64_t session)
{
    return in_time(atomic_load(&host->watch.at), host->watch.clock()) &&
           atomic_load(&host->watch.breaks) == session;
}

static StudioSessionEvidence find_session(const Header *header)
{
    if (header->pt_active || header->online || header->mode == MODE_ONLINE)
        return STUDIO_SESSION_ONLINE;
    if (header->mode == MODE_NORMAL || header->mode == MODE_CHALLENGE ||
        header->mode == MODE_DRIVE)
        return STUDIO_SESSION_OFFLINE_SINGLE_PLAYER;
    return STUDIO_SESSION_UNKNOWN;
}

/* Copies a table of object pointers. The caller frees it; NULL on failure. */
static uint64_t *read_pointers(uint64_t address, int32_t count, int32_t max)
{
    if (count <= 0 || count > max)
        return NULL;
    const size_t size = (size_t)count * sizeof(uint64_t);
    uint64_t *pointers = malloc(size);
    if (pointers != NULL && !copy(address, pointers, size)) {
        free(pointers);
        return NULL;
    }
    return pointers;
}

#define HASH_START UINT64_C(0xcbf29ce484222325)

static uint64_t hash(uint64_t seed, const void *data, size_t size)
{
    const uint8_t *p = data;
    for (size_t i = 0; i < size; i++)
        seed = (seed ^ p[i]) * UINT64_C(0x100000001b3);
    return seed;
}

static void put_code_point(char *out, size_t size, size_t *length, uint32_t c)
{
    uint8_t bytes[4];
    size_t n = 0;
    if (c == 0 || c > 0x10ffff || (c >= 0xd800 && c <= 0xdfff))
        c = 0xfffd;
    if (c < 0x80) {
        bytes[n++] = (uint8_t)c;
    } else if (c < 0x800) {
        bytes[n++] = (uint8_t)(0xc0 | c >> 6);
    } else if (c < 0x10000) {
        bytes[n++] = (uint8_t)(0xe0 | c >> 12);
        bytes[n++] = (uint8_t)(0x80 | (c >> 6 & 0x3f));
    } else {
        bytes[n++] = (uint8_t)(0xf0 | c >> 18);
        bytes[n++] = (uint8_t)(0x80 | (c >> 12 & 0x3f));
        bytes[n++] = (uint8_t)(0x80 | (c >> 6 & 0x3f));
    }
    if (c >= 0x80)
        bytes[n++] = (uint8_t)(0x80 | (c & 0x3f));
    if (*length + n >= size)
        return;
    memcpy(out + *length, bytes, n);
    *length += n;
}

static int hex_digit(char c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}

/* Game text is Latin-1 with runs of hex code points: "\1,c0c8,ac8c\1". */
static void decode(const char *raw, char *out, size_t size)
{
    size_t length = 0;
    bool in_run = false;
    for (const char *p = raw; *p != '\0'; p++) {
        if (*p == '\1') {
            in_run = !in_run;
        } else if (!in_run) {
            put_code_point(out, size, &length, (uint8_t)*p);
        } else if (hex_digit(*p) >= 0) {
            uint32_t c = 0;
            for (; hex_digit(*p) >= 0; p++)
                if (c <= 0x10ffff)
                    c = c << 4 | (uint32_t)hex_digit(*p);
            put_code_point(out, size, &length, c);
            p--;
        }
    }
    out[length] = '\0';
}

/* Reads the string a pointer field refers to. A null pointer is an empty string;
 * false if it is unreadable or does not end within the limit. */
static bool read_name(uint64_t field, char *out, size_t out_size)
{
    enum { CHUNK = 16, RAW_SIZE = 1024 };
    char raw[RAW_SIZE];
    uint64_t address;
    size_t size = 0;

    out[0] = '\0';
    if (!copy(field, &address, sizeof address))
        return false;
    if (address == 0)
        return true;
    /* Aligned chunks never touch a page the string does not reach. */
    while (size + CHUNK <= RAW_SIZE) {
        const size_t n = CHUNK - (size_t)((address + size) % CHUNK);
        if (!copy(address + size, raw + size, n))
            return false;
        if (memchr(raw + size, '\0', n) != NULL) {
            decode(raw, out, out_size);
            return true;
        }
        size += n;
    }
    return false;
}

/* One copy of the teams and leagues. */
typedef struct {
    uint64_t *team_pointers, *league_pointers;
    StudioTeamRow *teams;
    StudioLeagueRow *leagues;
    StudioGameLeagueNames *names;
    char team_name[STUDIO_READONLY_NAME_SIZE]; /* Of the managed team. */
    size_t team_count, league_count;
} World;

static void drop_world(World *world)
{
    free(world->team_pointers);
    free(world->league_pointers);
    free(world->teams);
    free(world->leagues);
    free(world->names);
    *world = (World){0};
}

/* "Name Nickname" as the game shows it, or else as it was entered. */
static bool read_team_name(uint64_t team, char out[STUDIO_READONLY_NAME_SIZE])
{
    static const uint32_t fields[][2] = {{TEAM_SHOWN_NAME, TEAM_SHOWN_NICKNAME},
                                         {TEAM_NAME, TEAM_NICKNAME}};
    char part[2][STUDIO_READONLY_NAME_SIZE];
    out[0] = '\0';
    for (int i = 0; i < 2 && out[0] == '\0'; i++) {
        for (int k = 0; k < 2; k++)
            if (!read_name(team + fields[i][k], part[k], sizeof part[k]))
                return false;
        const size_t length = strlen(part[0]), more = strlen(part[1]);
        memcpy(out, part[0], length + 1);
        const size_t space = length != 0;
        /* A nickname that does not fit is left out rather than cut. */
        if (more == 0 || length + space + more >= STUDIO_READONLY_NAME_SIZE)
            continue;
        if (space)
            out[length] = ' ';
        memcpy(out + length + space, part[1], more + 1);
    }
    return true;
}

static bool read_teams(World *world, int32_t count, int32_t managed_team_id)
{
    const uint64_t *pointers = world->team_pointers;
    StudioTeamRow *rows = calloc((size_t)count, sizeof *rows);
    size_t used = 0;
    if (rows == NULL)
        return false;
    world->teams = rows;
    for (int32_t i = 0; i < count; i++) {
        const uint64_t team = pointers[i];
        uint8_t deleted;
        if (team == 0)
            continue;
        if (!copy(team + TEAM_DELETED, &deleted, 1) ||
            !copy(team + TEAM_ID, &rows[used].team_id, 4) ||
            !copy(team + TEAM_PARENT, &rows[used].parent_id, 4) ||
            !copy(team + TEAM_LEAGUE, &rows[used].league_id, 4))
            return false;
        if (deleted)
            continue;
        if (rows[used].team_id == managed_team_id &&
            !read_team_name(team, world->team_name))
            return false;
        used++;
    }
    world->team_count = used;
    return true;
}

static bool read_leagues(World *world, int32_t count)
{
    const uint64_t *pointers = world->league_pointers;
    size_t used = 0;
    world->leagues = calloc((size_t)count, sizeof *world->leagues);
    world->names = calloc((size_t)count, sizeof *world->names);
    if (world->leagues == NULL || world->names == NULL)
        return false;
    for (int32_t i = 0; i < count; i++) {
        static const uint32_t fields[] = {LEAGUE_ORIGINAL_NAME, LEAGUE_NAME,
                                          LEAGUE_ABBREVIATION};
        const uint64_t league = pointers[i];
        StudioLeagueRow *row = &world->leagues[used];
        char(*text)[STUDIO_GAME_NAME_SIZE] = world->names[used].text;
        uint8_t deleted;
        if (league == 0)
            continue;
        if (!copy(league + LEAGUE_DELETED, &deleted, 1) ||
            !copy(league + LEAGUE_ID, &row->league_id, 4))
            return false;
        if (deleted)
            continue;
        for (int k = 0; k < 3; k++)
            if (!read_name(league + fields[k], text[k], sizeof text[k]))
                return false;
        row->original_name = text[0];
        row->name = text[1];
        row->abbreviation = text[2];
        used++;
    }
    world->league_count = used;
    return true;
}

static void drop_tables(StudioGameHost *host)
{
    free(host->teams);
    free(host->leagues);
    free(host->names);
    free(host->players);
    free(host->player_names);
    host->teams = NULL;
    host->leagues = NULL;
    host->names = NULL;
    host->players = NULL;
    host->player_names = NULL;
    host->database = 0;
    host->header = 0;
    host->snapshot = (StudioTeamSnapshot){.build = host->watch.build};
}

/* A new fingerprint starts a new generation; zero stands for no save. */
static void set_fingerprint(StudioGameHost *host, uint64_t fingerprint)
{
    if (fingerprint != host->fingerprint && ++host->generation == 0)
        host->generation = 1;
    host->fingerprint = fingerprint;
}

static bool read_world(World *world, const Header *header)
{
    world->team_pointers =
        read_pointers(header->teams, header->team_count, STUDIO_TEAM_MAX_TEAMS);
    world->league_pointers = read_pointers(header->leagues, header->league_count,
                                           STUDIO_TEAM_MAX_LEAGUES);
    return world->team_pointers != NULL && world->league_pointers != NULL &&
           read_teams(world, header->team_count, header->managed_team_id) &&
           read_leagues(world, header->league_count);
}

/* Both were read from the same header, so their tables have the same size. The
 * rows of leagues point into each copy's own names and are compared by ID. */
static bool same_world(const World *a, const World *b, const Header *header)
{
    const size_t teams = (size_t)header->team_count;
    const size_t leagues = (size_t)header->league_count;
    if (a->team_count != b->team_count || a->league_count != b->league_count ||
        memcmp(a->team_pointers, b->team_pointers, teams * 8) != 0 ||
        memcmp(a->league_pointers, b->league_pointers, leagues * 8) != 0 ||
        memcmp(a->teams, b->teams, teams * sizeof *a->teams) != 0 ||
        strcmp(a->team_name, b->team_name) != 0)
        return false;
    for (size_t i = 0; i < a->league_count; i++) {
        if (a->leagues[i].league_id != b->leagues[i].league_id)
            return false;
        for (int k = 0; k < 3; k++)
            if (strcmp(a->names[i].text[k], b->names[i].text[k]) != 0)
                return false;
    }
    return true;
}

static uint64_t hash_header(const Header *header)
{
    return hash(HASH_START, header, sizeof *header);
}

static uint64_t find_fingerprint(const Header *header, const World *world,
                                 uint64_t session)
{
    uint64_t value = hash(HASH_START, &session, 8);
    value = hash(value, &header->database, 8);
    value = hash(value, &header->world, 8);
    value = hash(value, &header->manager, 8);
    value = hash(value, world->team_pointers, (size_t)header->team_count * 8);
    value = hash(value, world->league_pointers, (size_t)header->league_count * 8);
    return value == 0 ? 1 : value;
}

/* Reads one snapshot. False if anything was unreadable or moved. */
static bool read_snapshot(StudioGameHost *host)
{
    Header header;
    StudioTeamSnapshot *snapshot = &host->snapshot;

    drop_tables(host);
    if (snapshot->build != STUDIO_BUILD_CONFIRMED)
        return true;
    const uint64_t session = atomic_load(&host->watch.breaks);
    if (!read_header(host, &header))
        return false;
    snapshot->session = find_session(&header);
    if (header.database == 0 || header.world == 0 || header.manager == 0 ||
        !header.has_save_name || !is_loaded(header.load_result)) {
        snapshot->save = STUDIO_SAVE_NOT_LOADED;
        return true;
    }
    snapshot->save = STUDIO_SAVE_LOADED;
    /* Online and PT saves are denied without reading their tables. */
    if (snapshot->session != STUDIO_SESSION_OFFLINE_SINGLE_PLAYER)
        return true;
    World first = {0}, second = {0};
    Header after;
    const bool ok = read_world(&first, &header) && read_world(&second, &header) &&
                    same_world(&first, &second, &header) &&
                    read_header(host, &after) &&
                    memcmp(&header, &after, sizeof after) == 0 &&
                    same_session(host, session);
    drop_world(&second);
    if (!ok) {
        drop_world(&first);
        return false;
    }
    set_fingerprint(host, find_fingerprint(&header, &first, session));
    free(first.team_pointers);
    free(first.league_pointers);
    host->teams = first.teams;
    host->leagues = first.leagues;
    host->names = first.names;
    memcpy(host->team_name, first.team_name, sizeof host->team_name);
    snapshot->managed_team_name = host->team_name;
    snapshot->teams = first.teams;
    snapshot->team_count = first.team_count;
    snapshot->leagues = first.leagues;
    snapshot->league_count = first.league_count;
    host->header = hash_header(&header);
    host->database = header.database;
    host->session = session;
    snapshot->generation = host->generation;
    snapshot->managed_team_id = header.managed_team_id;
    snapshot->date = header.date;
    return true;
}

/* Anything but a readable offline save ends the generation. */
static bool refresh(StudioGameHost *host)
{
    bool ok = false;
    for (int i = 0; !ok && i < ATTEMPTS; i++)
        ok = read_snapshot(host);
    if (host->database == 0)
        set_fingerprint(host, 0);
    if (!ok)
        drop_tables(host);
    return ok;
}

/* One copy of the players still in the game. */
typedef struct {
    uint64_t *pointers;
    StudioReadonlyPlayer *rows;
    StudioGamePlayerNames *names; /* Of the team's players; rows point here. */
    int32_t size;
    size_t count, name_count;
} Players;

static void drop_players(Players *players)
{
    free(players->pointers);
    free(players->rows);
    free(players->names);
    *players = (Players){0};
}

/* "First Last"; text[0] takes each part in the player's own script if there is one. */
static bool read_player_names(uint64_t player, StudioGamePlayerNames *out)
{
    uint64_t parts[2];
    char part[STUDIO_READONLY_NAME_SIZE];
    if (!copy(player + PLAYER_NAMES, parts, sizeof parts))
        return false;
    for (int i = 0; i < 2; i++) {
        if (parts[i] == 0)
            continue;
        for (int k = 0; k < 2; k++) {
            char *text = out->text[k];
            part[0] = '\0';
            if (k == 0 && !read_name(parts[i] + NAME_LOCAL, part, sizeof part))
                return false;
            if (part[0] == '\0' &&
                !read_name(parts[i] + NAME_ORIGINAL, part, sizeof part))
                return false;
            const size_t used = strlen(text), space = used > 0 && part[0] != '\0';
            if (used + space + strlen(part) < STUDIO_READONLY_NAME_SIZE) {
                if (space)
                    text[used] = ' ';
                strlcpy(text + used + space, part,
                        STUDIO_READONLY_NAME_SIZE - used - space);
            }
        }
    }
    return true;
}

static bool copy_players(uint64_t database, int32_t team_id, Players *out)
{
    enum { SIZE = PLAYER_DELETED + 1 - PLAYER_BIRTH };
    uint64_t table;

    if (!copy(database + DB_PLAYERS, &table, 8) ||
        !copy(database + DB_PLAYER_COUNT, &out->size, 4))
        return false;
    out->pointers = read_pointers(table, out->size, STUDIO_TEAM_MAX_PLAYERS);
    if (out->pointers == NULL)
        return false;
    out->rows = calloc((size_t)out->size, sizeof *out->rows);
    out->names = calloc(STUDIO_READONLY_MAX_ROWS, sizeof *out->names);
    if (out->rows == NULL || out->names == NULL)
        return false;
    for (int32_t i = 0; i < out->size; i++) {
        uint8_t raw[SIZE];
        if (out->pointers[i] == 0)
            continue;
        if (!copy(out->pointers[i] + PLAYER_BIRTH, raw, sizeof raw))
            return false;
        if (raw[PLAYER_RETIRED - PLAYER_BIRTH])
            continue;
        StudioReadonlyPlayer *row = &out->rows[out->count++];
        memcpy(&row->player_id, raw + (PLAYER_ID - PLAYER_BIRTH), 4);
        memcpy(&row->team_id, raw + (PLAYER_TEAM - PLAYER_BIRTH), 4);
        row->birth_date = read_date(raw);
        row->free_agent = raw[PLAYER_FREE_AGENT - PLAYER_BIRTH] != 0;
        row->deleted = raw[PLAYER_DELETED - PLAYER_BIRTH] != 0;
        /* A reply has no room for more rows than this. */
        if (row->team_id == team_id && !row->free_agent && !row->deleted &&
            out->name_count < STUDIO_READONLY_MAX_ROWS) {
            StudioGamePlayerNames *names = &out->names[out->name_count++];
            if (!read_player_names(out->pointers[i], names))
                return false;
            row->name = names->text[0];
            row->original_name = names->text[1];
        }
    }
    return true;
}

static bool same_players(const Players *a, const Players *b)
{
    if (a->size != b->size || a->count != b->count ||
        a->name_count != b->name_count ||
        memcmp(a->pointers, b->pointers, (size_t)a->size * 8) != 0 ||
        memcmp(a->names, b->names, a->name_count * sizeof *a->names) != 0)
        return false;
    for (size_t i = 0; i < a->count; i++) {
        const StudioReadonlyPlayer *x = &a->rows[i], *y = &b->rows[i];
        if (x->player_id != y->player_id || x->team_id != y->team_id ||
            x->birth_date != y->birth_date || x->free_agent != y->free_agent ||
            x->deleted != y->deleted)
            return false;
    }
    return true;
}

/* Reads the players of the save the last context was read from. A copy that
 * differs from the one before it becomes the first of the next pair. */
static bool read_players(StudioGameHost *host)
{
    Players first = {0}, second = {0};
    Header after;
    bool same = false;

    if (host->database == 0)
        return false;
    const int32_t team_id = host->snapshot.managed_team_id;
    bool ok = copy_players(host->database, team_id, &first);
    for (int i = 0; ok && !same && i < ATTEMPTS; i++) {
        ok = copy_players(host->database, team_id, &second);
        same = ok && same_players(&first, &second);
        if (ok && !same) {
            drop_players(&first);
            first = second;
            second = (Players){0};
        }
    }
    drop_players(&second);
    if (!same || !read_header(host, &after) || hash_header(&after) != host->header ||
        !same_session(host, host->session)) {
        drop_players(&first);
        return false;
    }
    free(first.pointers);
    host->players = first.rows;
    host->player_names = first.names;
    host->snapshot.players = first.rows;
    host->snapshot.player_count = first.count;
    return true;
}

static int32_t read16(const uint8_t *p)
{
    int16_t value;
    memcpy(&value, p, sizeof value);
    return value;
}

static int32_t read32(const uint8_t *p)
{
    int32_t value;
    memcpy(&value, p, sizeof value);
    return value;
}

/* The names are the columns of the export "players_career_batting_stats". */
static void read_batting(const uint8_t *line, int32_t *counts)
{
    counts[STUDIO_BATTING_G] = read16(line + 0x46);  /* "g" */
    counts[STUDIO_BATTING_PA] = read16(line + 0x3a); /* "pa" */
    counts[STUDIO_BATTING_AB] = read16(line + 0x34); /* "ab" */
    counts[STUDIO_BATTING_H] = read16(line + 0x36);  /* "h" */
    counts[STUDIO_BATTING_2B] = line[0x4a];          /* "d" */
    counts[STUDIO_BATTING_3B] = line[0x4b];          /* "t" */
    counts[STUDIO_BATTING_HR] = line[0x4c];          /* "hr" */
    counts[STUDIO_BATTING_BB] = read16(line + 0x42); /* "bb", "ibb" included */
    counts[STUDIO_BATTING_SO] = read16(line + 0x38); /* "k" */
    counts[STUDIO_BATTING_HBP] = line[0x52];         /* "hp" */
    counts[STUDIO_BATTING_SF] = line[0x51];          /* "sf" */
}

/* "players_career_pitching_stats" */
static void read_pitching(const uint8_t *line, int32_t *counts)
{
    counts[STUDIO_PITCHING_G] = line[0x4f];            /* "g" */
    counts[STUDIO_PITCHING_GS] = line[0x50];           /* "gs" */
    /* "outs": whole innings "ip" and the outs beyond them, "ipf". The game would add
     * up 7 of those too; here it is no number of innings. */
    const int32_t innings = read16(line + 0x34);
    const uint8_t outs = line[0x4e];
    counts[STUDIO_PITCHING_OUTS] =
        innings < 0 || outs > 2 ? STUDIO_READONLY_BAD_COUNT : innings * 3 + outs;
    counts[STUDIO_PITCHING_H] = read16(line + 0x3a);   /* "ha" */
    counts[STUDIO_PITCHING_HR] = line[0x59];           /* "hra" */
    counts[STUDIO_PITCHING_BB] = read16(line + 0x42);  /* "bb" */
    counts[STUDIO_PITCHING_SO] = read16(line + 0x3c);  /* "k" */
    counts[STUDIO_PITCHING_HBP] = line[0x5e];          /* "hp" */
    counts[STUDIO_PITCHING_ER] = read16(line + 0x46);  /* "er" */
}

static bool has_excluded(const StudioReadonlyStats *stats, uint32_t position,
                         int32_t kind, int32_t league_id)
{
    for (uint32_t i = 0; i < stats->line_count; i++)
        if (stats->lines[i].status == STUDIO_READONLY_LINE_EXCLUDED &&
            stats->lines[i].player == position && stats->lines[i].kind == kind &&
            stats->lines[i].league_id == league_id)
            return true;
    return false;
}

/* Adds the player's lines of the season to out. */
static StudioReadonlyCode copy_lines(const StudioTeamSnapshot *snapshot,
                                     uint64_t player, uint32_t position, int32_t kind,
                                     StudioReadonlyStats *out)
{
    const bool batting = kind == STUDIO_READONLY_BATTING;
    const uint64_t field = player + (batting ? PLAYER_BATTING : PLAYER_PITCHING);
    StudioReadonlyCode code = STUDIO_READONLY_OK;
    uint64_t table;
    int32_t count;
    if (!copy(field, &table, 8) || !copy(field + LINES_COUNT, &count, 4))
        return STUDIO_READONLY_PROVIDER_ERROR;
    if (count == 0)
        return STUDIO_READONLY_OK;
    uint64_t *pointers = read_pointers(table, count, MAX_PLAYER_LINES);
    if (pointers == NULL)
        return STUDIO_READONLY_PROVIDER_ERROR;
    for (int32_t i = 0; i < count; i++) {
        uint8_t line[LINE_PITCHING_END] = {0};
        if (pointers[i] == 0)
            continue;
        if (!copy(pointers[i] + LINE_YEAR, line + LINE_YEAR,
                  (batting ? LINE_BATTING_END : LINE_PITCHING_END) - LINE_YEAR)) {
            code = STUDIO_READONLY_PROVIDER_ERROR;
            break;
        }
        if (read16(line + LINE_YEAR) != out->season || line[LINE_SPLIT] != SPLIT_ALL)
            continue;
        const int32_t league_id = read32(line + LINE_LEAGUE);
        const char *name = studio_team_league_name(snapshot, league_id);
        if (name == NULL && has_excluded(out, position, kind, league_id))
            continue;
        if (out->line_count == STUDIO_READONLY_MAX_STATS_LINES) {
            code = STUDIO_READONLY_TOO_MANY_LINES;
            break;
        }
        const uint32_t k = out->line_count++;
        out->lines[k].player = position;
        out->lines[k].kind = kind;
        out->lines[k].league_id = league_id;
        out->lines[k].status = STUDIO_READONLY_LINE_EXCLUDED;
        if (name == NULL)
            continue;
        out->lines[k].status = STUDIO_READONLY_LINE_OK;
        out->lines[k].team_id = read32(line + LINE_TEAM);
        out->lines[k].level = line[LINE_LEVEL];
        (batting ? read_batting : read_pitching)(line, out->lines[k].counts);
        strlcpy(out->lines[k].league_name, name, sizeof out->lines[k].league_name);
    }
    free(pointers);
    return code;
}

/* The club's league and its season. */
static bool copy_season(const StudioGameHost *host, const Header *header,
                        int32_t team_id, uint32_t seasons_back, StudioReadonlyStats *out)
{
    const StudioTeamSnapshot *snapshot = &host->snapshot;
    bool found = false;
    for (size_t i = 0; i < snapshot->team_count; i++)
        if (snapshot->teams[i].team_id == team_id)
            out->league_id = snapshot->teams[i].league_id;
    uint64_t *leagues =
        read_pointers(header->leagues, header->league_count, STUDIO_TEAM_MAX_LEAGUES);
    for (int32_t i = 0; leagues != NULL && !found && i < header->league_count; i++) {
        int32_t id;
        uint8_t deleted;
        if (leagues[i] == 0)
            continue;
        if (!copy(leagues[i] + LEAGUE_DELETED, &deleted, 1) ||
            !copy(leagues[i] + LEAGUE_ID, &id, 4))
            break;
        found = !deleted && id == out->league_id &&
                copy(leagues[i] + LEAGUE_SEASON, &out->current_season, 4);
    }
    free(leagues);
    if (!found || out->current_season < 1000 || out->current_season > 9999)
        return false;
    out->season = out->current_season - (int32_t)seasons_back;
    return true;
}

/* Where the game keeps a player of this team, if the save is still the one the last
 * context was read from. */
static StudioReadonlyCode find_player(const Header *header, int32_t team_id, int32_t id,
                                      uint64_t *player, uint32_t *birth_date,
                                      int32_t *position)
{
    uint8_t raw[PLAYER_DELETED + 1 - PLAYER_BIRTH], place;
    uint64_t table;
    int32_t size;
    if (!copy(header->database + DB_PLAYERS, &table, 8) || table == 0 ||
        !copy(header->database + DB_PLAYER_COUNT, &size, 4))
        return STUDIO_READONLY_PROVIDER_ERROR;
    /* Player 1 is in the first place, and so on; the ID there is checked. */
    if (id <= 0 || id > size)
        return STUDIO_READONLY_NOT_ON_TEAM;
    if (!copy(table + (uint64_t)(id - 1) * 8, player, 8))
        return STUDIO_READONLY_PROVIDER_ERROR;
    if (*player == 0)
        return STUDIO_READONLY_NOT_ON_TEAM;
    if (!copy(*player + PLAYER_BIRTH, raw, sizeof raw) ||
        !copy(*player + PLAYER_POSITION, &place, 1) ||
        read32(raw + (PLAYER_ID - PLAYER_BIRTH)) != id)
        return STUDIO_READONLY_PROVIDER_ERROR;
    if (read32(raw + (PLAYER_TEAM - PLAYER_BIRTH)) != team_id ||
        raw[PLAYER_RETIRED - PLAYER_BIRTH] || raw[PLAYER_FREE_AGENT - PLAYER_BIRTH] ||
        raw[PLAYER_DELETED - PLAYER_BIRTH])
        return STUDIO_READONLY_NOT_ON_TEAM;
    *birth_date = read_date(raw);
    *position = place;
    return STUDIO_READONLY_OK;
}

/* One copy of everything that is asked for. */
static StudioReadonlyCode copy_stats(const StudioGameHost *host, int32_t team_id,
                                     const void *asked, void *copied)
{
    const StudioReadonlyStatsQuery *query = asked;
    StudioReadonlyStats *out = copied;
    Header header;
    if (!read_header(host, &header) || hash_header(&header) != host->header ||
        !copy_season(host, &header, team_id, query->seasons_back, out))
        return STUDIO_READONLY_PROVIDER_ERROR;
    for (uint32_t i = 0; i < query->player_count; i++) {
        uint64_t player;
        StudioReadonlyCode code =
            find_player(&header, team_id, query->player_ids[i], &player,
                        &out->players[i].birth_date, &out->players[i].position);
        out->players[i].player_id = query->player_ids[i];
        out->player_count++;
        for (int32_t kind = STUDIO_READONLY_BATTING;
             code == STUDIO_READONLY_OK && kind <= STUDIO_READONLY_PITCHING; kind++)
            code = copy_lines(&host->snapshot, player, i, kind, out);
        if (code != STUDIO_READONLY_OK)
            return code;
    }
    return STUDIO_READONLY_OK;
}

/* Only the listed fields leave the record, one by one. */
static StudioReadonlyCode copy_fields(const StudioGameHost *host, int32_t team_id,
                                      const void *asked, void *copied)
{
    const StudioReadonlyFieldsQuery *query = asked;
    StudioReadonlyFields *out = copied;
    const StudioReadonlyField *list = studio_readonly_fields(query->group, &out->count);
    Header header;
    uint64_t player;
    if (list == NULL || !read_header(host, &header) ||
        hash_header(&header) != host->header)
        return STUDIO_READONLY_PROVIDER_ERROR;
    const StudioReadonlyCode code = find_player(&header, team_id, query->player_id,
                                                &player, &out->birth_date, &out->position);
    if (code != STUDIO_READONLY_OK)
        return code;
    if (out->birth_date != query->birth_date)
        return STUDIO_READONLY_NOT_ON_TEAM;
    out->player_id = query->player_id;
    out->group = query->group;
    for (uint32_t i = 0; i < out->count; i++) {
        uint8_t raw[2] = {0};
        if (!copy(player + list[i].place, raw, list[i].size))
            return STUDIO_READONLY_PROVIDER_ERROR;
        out->values[i].place = list[i].place;
        out->values[i].value = list[i].size == 1 ? raw[0] : read16(raw);
    }
    return STUDIO_READONLY_OK;
}

typedef StudioReadonlyCode (*CopyOnce)(const StudioGameHost *host, int32_t team_id,
                                       const void *asked, void *copied);

/* As with the players: only two equal copies in a row count, refusals included. Second
 * is as large as out. */
static StudioReadonlyCode read_twice(const StudioGameHost *host, int32_t team_id,
                                     CopyOnce copy_once, const void *query, void *out,
                                     void *second, size_t size)
{
    if (host == NULL || query == NULL || out == NULL || host->database == 0 ||
        team_id != host->snapshot.managed_team_id)
        return STUDIO_READONLY_PROVIDER_ERROR;
    memset(out, 0, size);
    StudioReadonlyCode code = copy_once(host, team_id, query, out);
    for (int i = 0; i < ATTEMPTS; i++) {
        memset(second, 0, size);
        const StudioReadonlyCode again = copy_once(host, team_id, query, second);
        if (again == code && memcmp(out, second, size) == 0)
            return same_session(host, host->session) ? code
                                                     : STUDIO_READONLY_PROVIDER_ERROR;
        code = again;
        memcpy(out, second, size);
    }
    return STUDIO_READONLY_PROVIDER_ERROR;
}

static StudioReadonlyCode read_stats(void *user, int32_t team_id,
                                     const StudioReadonlyStatsQuery *query,
                                     StudioReadonlyStats *out)
{
    StudioReadonlyStats second;
    return read_twice(user, team_id, copy_stats, query, out, &second, sizeof second);
}

static StudioReadonlyCode read_fields(void *user, int32_t team_id,
                                      const StudioReadonlyFieldsQuery *query,
                                      StudioReadonlyFields *out)
{
    StudioReadonlyFields second;
    return read_twice(user, team_id, copy_fields, query, out, &second, sizeof second);
}

static bool read_context(void *user, StudioReadonlyContext *out)
{
    StudioGameHost *host = user;
    if (out == NULL)
        return false;
    *out = (StudioReadonlyContext){0};
    if (host == NULL || !refresh(host))
        return false;
    const StudioReadonlyProvider rows =
        studio_team_context_provider(&host->snapshot);
    return rows.read_context(rows.user, out);
}

static StudioReadonlyNext next_player(void *user, uint32_t index,
                                      StudioReadonlyPlayer *out)
{
    StudioGameHost *host = user;
    if (out == NULL)
        return STUDIO_READONLY_NEXT_ERROR;
    *out = (StudioReadonlyPlayer){0};
    if (host == NULL ||
        (index == 0 && host->players == NULL && !read_players(host)))
        return STUDIO_READONLY_NEXT_ERROR;
    const StudioReadonlyProvider rows =
        studio_team_context_provider(&host->snapshot);
    return rows.next_player(rows.user, index, out);
}

void studio_game_host_start(StudioGameHost *host, StudioBuildEvidence build,
                            uint64_t slide, uint64_t first_generation)
{
    *host = (StudioGameHost){
        .watch = {.slide = slide, .build = build, .clock = read_clock},
        .generation = first_generation,
        .snapshot = {.build = build}
    };
}

void studio_game_host_stop(StudioGameHost *host)
{
    drop_tables(host);
    *host = (StudioGameHost){0};
}

StudioReadonlyProvider studio_game_host_provider(StudioGameHost *host)
{
    return (StudioReadonlyProvider){host, read_context, next_player, read_stats,
                                    read_fields};
}
