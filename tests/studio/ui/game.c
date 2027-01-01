#include "game.h"

#include <pthread.h>
#include <string.h>

typedef struct {
    int32_t player_id, back, kind, league_id, team_id;
    int32_t counts[STUDIO_READONLY_MAX_COUNTS];
} Line;

enum { B = STUDIO_READONLY_BATTING, P = STUDIO_READONLY_PITCHING };

/* G PA AB H 2B 3B HR BB SO HBP SF, and G GS outs H HR BB SO HBP ER */
static const Line first_lines[] = {
    {REGULAR, 0, B, CLUB_LEAGUE, 18, {120, 500, 440, 132, 28, 2, 20, 50, 100, 6, 4}},
    {REGULAR, 1, B, CLUB_LEAGUE, 18, {150, 620, 550, 154, 30, 3, 25, 60, 130, 5, 5}},
    {BENCH, 0, B, CLUB_LEAGUE, 18, {40, 120, 108, 27, 6, 0, 5, 10, 30, 1, 1}},
    {LONG_NAME, 0, B, CLUB_LEAGUE, 18, {110, 420, 380, 95, 18, 1, 12, 35, 90, 3, 2}},
    {STARTER, 0, P, CLUB_LEAGUE, 18, {20, 20, 362, 100, 12, 30, 130, 4, 45}},
    {RELIEVER, 0, P, CLUB_LEAGUE, 18, {45, 0, 136, 38, 4, 15, 55, 1, 16}},
    {DAMAGED, 0, B, CLUB_LEAGUE, 18, {10, 30, 28, 20, 0, 0, 0, 2, 9, 0, 0}},
    {NO_CLUB, 0, B, CLUB_LEAGUE, 0, {10, 30, 28, 8, 0, 0, 0, 2, 9, 0, 0}},
    {TRAVELLER, 0, B, FARM_LEAGUE, 31, {60, 250, 220, 70, 12, 2, 9, 25, 40, 3, 2}},
    {TRAVELLER, 0, B, EXCLUDED_LEAGUE, 0, {0}},
    {REGULAR, 0, B, FARM_LEAGUE, 31, {5, 20, 18, 9, 2, 0, 1, 2, 3, 0, 0}},
    {TWO_WAY, 0, B, CLUB_LEAGUE, 18, {100, 400, 350, 100, 20, 3, 22, 45, 95, 3, 2}},
    {TWO_WAY, 0, P, CLUB_LEAGUE, 18, {18, 18, 300, 80, 9, 28, 120, 3, 33}},
    {UNUSED, 0, B, CLUB_LEAGUE, 18, {3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0}}
};
enum { LINES = sizeof first_lines / sizeof first_lines[0] };

static const struct { int32_t id, position; const char *name, *original; } people[] = {
    {REGULAR, 6, "김도윤", "Do-yoon Kim"},
    {BENCH, 4, "Marcus Vale", "Marcus Vale"},
    {LONG_NAME, 9, "Maximiliano Alejandro Fernández-Castellanos de la Vega",
     "Maximiliano Alejandro Fernandez-Castellanos de la Vega"},
    {STARTER, 1, "박하람", "Ha-ram Park"},
    {RELIEVER, 1, "Tobias 오카다 Lindqvist", "Tobias Okada Lindqvist"},
    {NEWCOMER, 8, "윤새벽", "Sae-byeok Yoon"},
    {DAMAGED, 3, "Owen Brackley", "Owen Brackley"},
    {NO_CLUB, 5, "Rafael Quintero", "Rafael Quintero"},
    {TRAVELLER, 7, "남궁가온", "Ga-on Namgung"},
    {TWO_WAY, 1, "Silas Ferrant", "Silas Ferrant"},
    {UNUSED, 2, "Émile Dufresne", "Emile Dufresne"},
    {112, 1, "Nico Haldane", ""}, {113, 1, "서다온", "Da-on Seo"},
    {114, 4, "Bram Okafor", ""}, {115, 2, "Luca Sandoval", ""},
    {116, 1, "Jonah Whitlock", ""}, {117, 6, "한여름", "Yeo-reum Han"},
    {118, 1, "Dario Pellegrin", ""}, {119, 9, "Curtis Amberley", ""},
    {120, 1, "Felix Norwood", ""}, {121, 1, "Ezra Castellan", ""}
};
enum { PEOPLE = sizeof people / sizeof people[0] };

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static struct {
    StudioReadonlyIdentity identity;
    int32_t codes[4];
    int32_t fields_code, raised;
    bool fields_held;
    unsigned field_requests;
    bool lost, held, stats_held, on_main, gone[PEOPLE];
    int32_t twice;
    uint32_t birth[PEOPLE];
    unsigned requests;
    Line lines[LINES];
} game;

#define LOCKED(...) \
    do { \
        pthread_mutex_lock(&lock); \
        __VA_ARGS__; \
        pthread_cond_broadcast(&changed); \
        pthread_mutex_unlock(&lock); \
    } while (0)

static int find(int32_t id)
{
    for (int i = 0; i < PEOPLE; i++)
        if (people[i].id == id && !game.gone[i])
            return i;
    return -1;
}

static void reset(void)
{
    memset(&game, 0, sizeof game);
    game.identity = (StudioReadonlyIdentity){7, 18, 18, 20310714};
    game.fields_code = STUDIO_READONLY_OK;
    for (int i = 0; i < 4; i++)
        game.codes[i] = STUDIO_READONLY_OK;
    for (int i = 0; i < PEOPLE; i++)
        game.birth[i] = 20000101 + (uint32_t)i;
    memcpy(game.lines, first_lines, sizeof first_lines);
}

void game_reset(void) { LOCKED(reset()); }
void game_set_identity(uint64_t generation, int32_t team_id, uint32_t date)
{
    LOCKED(game.identity =
               (StudioReadonlyIdentity){generation, team_id, team_id, date});
}
void game_set_codes(int32_t status, int32_t roster, int32_t stats)
{
    LOCKED(game.codes[1] = status; game.codes[2] = roster; game.codes[3] = stats);
}
void game_disconnect(bool lost) { LOCKED(game.lost = lost); }
void game_remove(int32_t id) { LOCKED(game.gone[find(id)] = true); }
void game_set_birth_date(int32_t id, uint32_t date)
{
    LOCKED(game.birth[find(id)] = date);
}
void game_add_home_run(int32_t id)
{
    LOCKED(for (int i = 0; i < LINES; i++) {
        Line *line = &game.lines[i];
        if (line->player_id != id || line->back != 0 || line->kind != B ||
            line->league_id != CLUB_LEAGUE)
            continue;
        line->counts[STUDIO_BATTING_PA]++;
        line->counts[STUDIO_BATTING_AB]++;
        line->counts[STUDIO_BATTING_H]++;
        line->counts[STUDIO_BATTING_HR]++;
    });
}
void game_duplicate(int32_t id, bool twice) { LOCKED(game.twice = twice ? id : 0); }
void game_hold(bool held) { LOCKED(game.held = held); }
void game_hold_stats(bool held) { LOCKED(game.stats_held = held); }
void game_set_fields_code(int32_t code) { LOCKED(game.fields_code = code); }
void game_hold_fields(bool held) { LOCKED(game.fields_held = held); }
void game_raise_fields(int32_t by) { LOCKED(game.raised = by); }
unsigned game_field_requests(void)
{
    unsigned n;
    LOCKED(n = game.field_requests);
    return n;
}
unsigned game_requests(void)
{
    unsigned n;
    LOCKED(n = game.requests);
    return n;
}
bool game_was_asked_on_main_thread(void)
{
    bool was;
    LOCKED(was = game.on_main);
    return was;
}

static void fill_stats(const StudioReadonlyStatsQuery *query, StudioReadonlyStats *out)
{
    out->league_id = CLUB_LEAGUE;
    out->current_season = 2031;
    out->season = 2031 - (int32_t)query->seasons_back;
    out->player_count = query->player_count;
    for (uint32_t p = 0; p < query->player_count; p++) {
        const int i = find(query->player_ids[p]);
        out->players[p].player_id = people[i].id;
        out->players[p].birth_date = game.birth[i];
        out->players[p].position = people[i].position;
        for (int k = 0; k < LINES; k++) {
            const Line *line = &game.lines[k];
            if (line->player_id != people[i].id ||
                line->back != (int32_t)query->seasons_back)
                continue;
            const uint32_t n = out->line_count++;
            const bool excluded = line->league_id == EXCLUDED_LEAGUE;
            out->lines[n].player = p;
            out->lines[n].kind = line->kind;
            out->lines[n].league_id = line->league_id;
            out->lines[n].status =
                excluded ? STUDIO_READONLY_LINE_EXCLUDED : STUDIO_READONLY_LINE_OK;
            if (excluded)
                continue;
            out->lines[n].team_id = line->team_id;
            out->lines[n].level = line->league_id == CLUB_LEAGUE ? 1 : 2;
            memcpy(out->lines[n].counts, line->counts, sizeof line->counts);
            strlcpy(out->lines[n].league_name,
                    line->league_id == CLUB_LEAGUE ? "대륙 리그" : "International Farm League",
                    STUDIO_READONLY_NAME_SIZE);
        }
    }
}

bool game_ask(void *user, const StudioReadonlyRequest *request,
              StudioReadonlyReply *reply)
{
    (void)user;
    memset(reply, 0, sizeof *reply);
    pthread_mutex_lock(&lock);
    game.requests++;
    game.on_main |= pthread_main_np() != 0;
    while (game.held || (game.stats_held && request->command == STUDIO_READONLY_STATS))
        pthread_cond_wait(&changed, &lock);
    const bool lost = game.lost;
    reply->code = (StudioReadonlyCode)game.codes[request->command];
    if (request->command != STUDIO_READONLY_STATUS && reply->code == STUDIO_READONLY_OK &&
        memcmp(&request->identity, &game.identity, 20) != 0)
        reply->code = STUDIO_READONLY_STALE;
    if (!lost && reply->code == STUDIO_READONLY_OK) {
        reply->identity = game.identity;
        if (request->command == STUDIO_READONLY_STATUS) {
            strlcpy(reply->team_name, "한빛 Harbor Lights", sizeof reply->team_name);
            strlcpy(reply->league_name, "대륙 리그", sizeof reply->league_name);
        } else if (request->command == STUDIO_READONLY_ROSTER) {
            for (int i = 0; i < PEOPLE; i++) {
                if (game.gone[i])
                    continue;
                const uint32_t n = reply->count++;
                reply->players[n].player_id = people[i].id;
                reply->players[n].birth_date = game.birth[i];
                strlcpy(reply->players[n].name, people[i].name, STUDIO_READONLY_NAME_SIZE);
                strlcpy(reply->players[n].original_name, people[i].original,
                        STUDIO_READONLY_NAME_SIZE);
                if (people[i].id == game.twice) {
                    reply->players[reply->count] = reply->players[n];
                    reply->players[reply->count++].birth_date++;
                }
            }
        } else {
            fill_stats(&request->stats, &reply->stats);
        }
    }
    pthread_mutex_unlock(&lock);
    return !lost;
}

int32_t game_field(int32_t player_id, uint32_t group, uint32_t i)
{
    return (player_id * 37 + (int32_t)(group * 53 + i * 29)) % 200 + 1;
}

bool game_ask_fields(void *user, const StudioReadonlyIdentity *identity,
                     const StudioReadonlyFieldsQuery *query, StudioReadonlyCode *code,
                     StudioReadonlyFields *out)
{
    (void)user;
    memset(out, 0, sizeof *out);
    pthread_mutex_lock(&lock);
    game.requests++;
    game.field_requests++;
    game.on_main |= pthread_main_np() != 0;
    while (game.held || game.fields_held)
        pthread_cond_wait(&changed, &lock);
    const bool lost = game.lost;
    const int i = find(query->player_id);
    *code = lost ? STUDIO_READONLY_NO_REPLY : (StudioReadonlyCode)game.fields_code;
    if (*code == STUDIO_READONLY_OK && memcmp(identity, &game.identity, 20) != 0)
        *code = STUDIO_READONLY_STALE;
    if (*code == STUDIO_READONLY_OK && (i < 0 || game.birth[i] != query->birth_date))
        *code = STUDIO_READONLY_NOT_ON_TEAM;
    if (*code == STUDIO_READONLY_OK) {
        const StudioReadonlyField *list = studio_readonly_fields(query->group, &out->count);
        out->player_id = query->player_id;
        out->birth_date = query->birth_date;
        out->position = people[i].position;
        out->group = query->group;
        for (uint32_t k = 0; k < out->count; k++) {
            out->values[k].place = list[k].place;
            out->values[k].value = game_field(query->player_id, query->group, k) + game.raised;
        }
    }
    pthread_mutex_unlock(&lock);
    return !lost;
}
