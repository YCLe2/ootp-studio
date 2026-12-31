/* Offline only: a scripted connection, no game. */
#include "studio/shared/snapshot/stats_view.h"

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

static StudioReadonlyIdentity identity;
static StudioReadonlyReply roster, stats;
static bool lost;
static StudioTeamView team;
static StudioStatsView view;

static bool ask(void *user, const StudioReadonlyRequest *request,
                StudioReadonlyReply *reply)
{
    (void)user;
    memset(reply, 0, sizeof *reply);
    if (lost)
        return false;
    if (request->command == STUDIO_READONLY_ROSTER)
        *reply = roster;
    if (request->command == STUDIO_READONLY_STATS) {
        CHECK(memcmp(&request->identity, &team.roster.identity, 20) == 0);
        CHECK(request->stats.player_count == team.selected_count);
        *reply = stats;
        if (stats.code != STUDIO_READONLY_OK)
            return true;
        reply->stats.season = 2026 - (int32_t)request->stats.seasons_back;
    }
    reply->code = STUDIO_READONLY_OK;
    reply->identity = identity;
    return true;
}

static StudioStatsViewChange refresh(uint32_t back)
{
    return studio_stats_view_refresh(&view, &team, back, ask, NULL);
}

static void open_game(void)
{
    memset(&roster, 0, sizeof roster);
    memset(&stats, 0, sizeof stats);
    memset(&team, 0, sizeof team);
    memset(&view, 0, sizeof view);
    lost = false;
    identity = (StudioReadonlyIdentity){7, 1, 1, 20260318};
    roster.count = 2;
    stats.code = STUDIO_READONLY_OK;
    stats.stats.player_count = 2;
    stats.stats.line_count = 1;
    stats.stats.lines[0].counts[STUDIO_BATTING_H] = 10;
    for (int i = 0; i < 2; i++) {
        roster.players[i].player_id = stats.stats.players[i].player_id = 101 + i;
        roster.players[i].birth_date = stats.stats.players[i].birth_date = 20000101;
        strlcpy(roster.players[i].name, "Joe Lee", STUDIO_READONLY_NAME_SIZE);
    }
    CHECK(studio_team_view_refresh(&team, ask, NULL) == STUDIO_TEAM_VIEW_LOADED);
    CHECK(refresh(0) == STUDIO_STATS_VIEW_EMPTY && view.revision == 0);
    CHECK(studio_team_view_select(&team, 101) && studio_team_view_select(&team, 102));
    CHECK(refresh(0) == STUDIO_STATS_VIEW_CHANGED && view.revision == 1);
}

static void expect_empty(StudioStatsViewChange change, StudioReadonlyCode code)
{
    static const StudioReadonlyStats empty;
    const uint64_t last = view.last_revision;
    CHECK(refresh(0) == change);
    CHECK(view.revision == 0 && view.code == code);
    CHECK(memcmp(&view.stats, &empty, sizeof empty) == 0);
    CHECK(view.last_revision == last);
}

int main(void)
{
    open_game();
    CHECK(refresh(0) == STUDIO_STATS_VIEW_SAME && view.revision == 1);
    /* Same date and roster, one more hit. */
    const uint64_t snapshot = team.snapshot;
    stats.stats.lines[0].counts[STUDIO_BATTING_H]++;
    CHECK(refresh(0) == STUDIO_STATS_VIEW_CHANGED && view.revision == 2);
    CHECK(studio_team_view_refresh(&team, ask, NULL) == STUDIO_TEAM_VIEW_SAME);
    CHECK(team.snapshot == snapshot);
    CHECK(refresh(1) == STUDIO_STATS_VIEW_CHANGED && view.revision == 3);
    CHECK(refresh(0) == STUDIO_STATS_VIEW_CHANGED && view.revision == 4);
    stats.stats.players[1].position = 5;
    CHECK(refresh(0) == STUDIO_STATS_VIEW_CHANGED && view.revision == 5);

    /* Another session with the same numbers in it. */
    identity.generation++;
    CHECK(refresh(0) == STUDIO_STATS_VIEW_REFUSED && view.code == STUDIO_READONLY_STALE);
    CHECK(view.revision == 0);

    open_game();
    stats.code = STUDIO_READONLY_STALE;
    expect_empty(STUDIO_STATS_VIEW_REFUSED, STUDIO_READONLY_STALE);
    stats.code = STUDIO_READONLY_TOO_MANY_LINES;
    expect_empty(STUDIO_STATS_VIEW_REFUSED, STUDIO_READONLY_TOO_MANY_LINES);
    stats.code = STUDIO_READONLY_OK;
    CHECK(refresh(0) == STUDIO_STATS_VIEW_CHANGED && view.revision == 2);
    lost = true;
    expect_empty(STUDIO_STATS_VIEW_DISCONNECTED, STUDIO_READONLY_NO_REPLY);
    lost = false;
    stats.stats.players[1].birth_date++; /* the ID is another player's now */
    expect_empty(STUDIO_STATS_VIEW_REFUSED, STUDIO_READONLY_STALE);
    puts("studio stats view: ok");
    return 0;
}
