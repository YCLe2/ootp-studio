/* Offline only: a scripted connection, no game. */
#include "studio/shared/snapshot/team_view.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #condition); \
            exit(1); \
        } \
    } while (0)

typedef struct {
    StudioReadonlyIdentity identity;
    StudioReadonlyReply roster; /* players only */
    StudioReadonlyCode code[2]; /* status, roster */
    const char *team_name;
    bool lost[2];
    bool day_passes; /* between the two requests */
    unsigned asked[2];
} Game;

static Game game;
static StudioTeamView view;

static bool ask(void *user, const StudioReadonlyRequest *request,
                StudioReadonlyReply *reply)
{
    Game *g = user;
    const int i = request->command == STUDIO_READONLY_ROSTER;
    g->asked[i]++;
    memset(reply, 0, sizeof *reply);
    if (g->lost[i])
        return false;
    if (i == 1 && g->day_passes)
        g->identity.date++;
    reply->code = g->code[i];
    if (i == 1 && reply->code == STUDIO_READONLY_OK &&
        memcmp(&request->identity, &g->identity, 20) != 0)
        reply->code = STUDIO_READONLY_STALE;
    if (reply->code != STUDIO_READONLY_OK)
        return true;
    if (i == 1) {
        *reply = g->roster;
        reply->code = STUDIO_READONLY_OK;
    }
    reply->identity = g->identity;
    if (i == 0) {
        strlcpy(reply->team_name, g->team_name, sizeof reply->team_name);
        strlcpy(reply->league_name, "MLB", sizeof reply->league_name);
    }
    return true;
}

static void add(int32_t id, const char *name, const char *original)
{
    const uint32_t i = game.roster.count++;
    game.roster.players[i].player_id = id;
    game.roster.players[i].birth_date = 20000101;
    strlcpy(game.roster.players[i].name, name, STUDIO_READONLY_NAME_SIZE);
    strlcpy(game.roster.players[i].original_name, original, STUDIO_READONLY_NAME_SIZE);
}

static StudioTeamViewChange refresh(void)
{
    return studio_team_view_refresh(&view, ask, &game);
}

static void open_game(void)
{
    memset(&game, 0, sizeof game);
    memset(&view, 0, sizeof view);
    game.identity = (StudioReadonlyIdentity){7, 1, 1, 20260318};
    game.code[0] = game.code[1] = STUDIO_READONLY_OK;
    game.team_name = "양키스";
    add(101, "José Ramírez", "José Ramírez");
    add(102, "영찬 이", "Yeong-chan Lee");
    add(1010, "Joe Lee", "Joe Lee");
    CHECK(refresh() == STUDIO_TEAM_VIEW_LOADED);
    CHECK(view.snapshot != 0 && view.roster.count == 3);
    CHECK(strcmp(view.team_name, "양키스") == 0 && strcmp(view.league_name, "MLB") == 0);
    CHECK(studio_team_view_select(&view, 101) && studio_team_view_select(&view, 102));
}

static void expect_empty(void)
{
    uint32_t position;
    CHECK(view.team_name[0] == '\0' && view.league_name[0] == '\0');
    CHECK(view.snapshot == 0 && view.roster.count == 0 && view.selected_count == 0);
    CHECK(view.selected[0] == 0 && view.selected[1] == 0);
    CHECK(view.roster.players[0].player_id == 0);
    CHECK(studio_team_view_search(&view, "", &position, 1) == 0);
    CHECK(!studio_team_view_select(&view, 101));
}

static void test_search(void)
{
    static const struct { const char *query; size_t count; uint32_t first; } cases[] = {
        {"", 3, 0}, {"  \t", 3, 0}, {"jose", 1, 0}, {"RAMÍREZ", 1, 0},
        {"ramirez jo", 1, 0}, {"jo", 2, 0}, {"lee", 2, 1}, {"lee joe", 1, 2},
        {"이영찬", 1, 1}, {"영찬", 1, 1}, {"이\xe3\x80\x80영찬", 1, 1},
        {"yeong-chan", 1, 1}, {"101", 1, 0}, {"10", 0, 0}, {"1010", 1, 2},
        {"0101", 0, 0}, {"nobody", 0, 0}, {"\xff", 0, 0}, {"%d", 0, 0}
    };
    uint32_t positions[4];
    open_game();
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        const size_t n = studio_team_view_search(&view, cases[i].query, positions, 4);
        if (n != cases[i].count || (n > 0 && positions[0] != cases[i].first)) {
            fprintf(stderr, "query %zu found %zu\n", i, n);
            exit(1);
        }
    }
    positions[1] = 99;
    CHECK(studio_team_view_search(&view, "", positions, 1) == 3 && positions[1] == 99);
    CHECK(studio_team_view_search(&view, "", NULL, 0) == 3);
    CHECK(studio_team_view_search(&view, NULL, positions, 4) == 0);
}

static void test_select(void)
{
    open_game();
    CHECK(studio_team_view_select(&view, 101) && view.selected_count == 2);
    CHECK(!studio_team_view_select(&view, 1010)); /* two already */
    CHECK(!studio_team_view_select(&view, 555));
    studio_team_view_deselect(&view, 101);
    CHECK(view.selected_count == 1 && view.selected[0] == 102 && view.selected[1] == 0);
    CHECK(studio_team_view_select(&view, 1010) && view.selected[1] == 1010);

    const uint64_t snapshot = view.snapshot;
    CHECK(refresh() == STUDIO_TEAM_VIEW_SAME);
    CHECK(view.snapshot == snapshot && view.selected_count == 2);
    game.team_name = "메츠"; /* only shown, so no new snapshot */
    CHECK(refresh() == STUDIO_TEAM_VIEW_SAME && view.snapshot == snapshot);
    CHECK(strcmp(view.team_name, "메츠") == 0);
    strlcpy(game.roster.players[0].name, "Renamed", STUDIO_READONLY_NAME_SIZE);
    CHECK(refresh() == STUDIO_TEAM_VIEW_SAME);
    CHECK(view.snapshot > snapshot && view.selected_count == 2);

    game.roster.count = 2; /* 1010 was traded */
    CHECK(refresh() == STUDIO_TEAM_VIEW_PLAYERS_CHANGED);
    CHECK(view.selected_count == 1 && view.selected[0] == 102);
    game.roster.players[1].birth_date = 19990101; /* the ID is someone else now */
    CHECK(refresh() == STUDIO_TEAM_VIEW_PLAYERS_CHANGED && view.selected_count == 0);
}

/* The players are the same each time; only the identity says they are not. */
static void test_changes(void)
{
    static const struct { StudioReadonlyIdentity identity; StudioTeamViewChange change; }
    cases[] = {
        {{8, 1, 1, 20260318}, STUDIO_TEAM_VIEW_SAVE_CHANGED},
        {{8, 1, 1, 20260319}, STUDIO_TEAM_VIEW_SAVE_CHANGED},
        {{7, 1, 2, 20260318}, STUDIO_TEAM_VIEW_TEAM_CHANGED},
        {{7, 3, 1, 20260318}, STUDIO_TEAM_VIEW_TEAM_CHANGED},
        {{7, 1, 1, 20260319}, STUDIO_TEAM_VIEW_DATE_CHANGED},
        {{7, 1, 1, 20260317}, STUDIO_TEAM_VIEW_DATE_CHANGED}
    };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        open_game();
        const uint64_t snapshot = view.snapshot;
        game.identity = cases[i].identity;
        CHECK(refresh() == cases[i].change);
        CHECK(view.snapshot > snapshot && view.roster.count == 3);
        CHECK(view.roster.identity.date == cases[i].identity.date);
        if (cases[i].change == STUDIO_TEAM_VIEW_DATE_CHANGED)
            CHECK(view.selected_count == 2 && view.selected[0] == 101 &&
                  view.selected[1] == 102);
        else
            CHECK(view.selected_count == 0 && view.selected[0] == 0);
        CHECK(refresh() == STUDIO_TEAM_VIEW_SAME);
    }

    open_game(); /* The next day one is gone, and then the other is someone else. */
    game.identity.date++;
    game.roster.players[0].player_id = 999;
    CHECK(refresh() == STUDIO_TEAM_VIEW_PLAYERS_CHANGED);
    CHECK(view.selected_count == 1 && view.selected[0] == 102);
    game.identity.date++;
    game.roster.players[1].birth_date++;
    CHECK(refresh() == STUDIO_TEAM_VIEW_PLAYERS_CHANGED && view.selected_count == 0);

    for (int step = 0; step < 2; step++) { /* The next day, but no roster. */
        open_game();
        game.identity.date++;
        if (step == 0)
            game.lost[1] = true;
        else
            game.code[1] = STUDIO_READONLY_PROVIDER_ERROR;
        CHECK(refresh() ==
              (step == 0 ? STUDIO_TEAM_VIEW_DISCONNECTED : STUDIO_TEAM_VIEW_REFUSED));
        expect_empty();
    }
}

static void test_duplicates(void)
{
    for (int same_person = 0; same_person < 2; same_person++) {
        open_game();
        add(102, same_person ? "영찬 이" : "Somebody Else", "Yeong-chan Lee");
        game.roster.players[3].birth_date += same_person ? 0 : 1;
        CHECK(refresh() == STUDIO_TEAM_VIEW_UNRELIABLE);
        expect_empty();
        CHECK(refresh() == STUDIO_TEAM_VIEW_UNRELIABLE);
        game.roster.count--;
        CHECK(refresh() == STUDIO_TEAM_VIEW_LOADED && view.selected_count == 0);
    }
}

static void test_failures(void)
{
    static const StudioReadonlyCode codes[] = {
        STUDIO_READONLY_DENIED, STUDIO_READONLY_STALE, STUDIO_READONLY_PROVIDER_ERROR,
        STUDIO_READONLY_BAD_VERSION, STUDIO_READONLY_TOO_MANY_LINES};
    for (int step = 0; step < 2; step++) {
        open_game();
        const uint64_t snapshot = view.snapshot;
        game.lost[step] = true;
        CHECK(refresh() == STUDIO_TEAM_VIEW_DISCONNECTED);
        CHECK(view.code == STUDIO_READONLY_NO_REPLY);
        expect_empty();
        CHECK(game.asked[1] == 1u + (unsigned)step); /* nothing after a loss */
        game.lost[step] = false;
        CHECK(refresh() == STUDIO_TEAM_VIEW_LOADED);
        CHECK(view.snapshot > snapshot && view.selected_count == 0);
        for (size_t i = 0; i < sizeof codes / sizeof codes[0]; i++) {
            open_game();
            game.code[step] = codes[i];
            CHECK(refresh() == STUDIO_TEAM_VIEW_REFUSED && view.code == codes[i]);
            expect_empty();
        }
    }
    open_game();
    game.day_passes = true;
    CHECK(refresh() == STUDIO_TEAM_VIEW_REFUSED && view.code == STUDIO_READONLY_STALE);
    expect_empty();
    open_game();
    studio_team_view_clear(&view);
    expect_empty();
}

int main(void)
{
    test_search();
    test_select();
    test_changes();
    test_duplicates();
    test_failures();
    puts("studio team view: ok");
    return 0;
}
