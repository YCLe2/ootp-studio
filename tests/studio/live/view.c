/*
 * Runs the app's team view against a running host. It prints the players that match
 * the query as "ID|name|original name", selects the first two, and then prints every
 * change. Usage: view /absolute/path/to/socket seconds [query]
 * Exit status: 0, or 2 if there was no team to show at first.
 */
#include "studio/shared/snapshot/team_view.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

static bool ask(void *user, const StudioReadonlyRequest *request,
                StudioReadonlyReply *reply)
{
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    const struct timeval timeout = {30, 0};
    strlcpy(address.sun_path, user, sizeof address.sun_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    bool ok = fd >= 0 &&
              connect(fd, (const struct sockaddr *)&address, sizeof address) == 0 &&
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout) == 0 &&
              studio_readonly_client_send(fd, request) &&
              studio_readonly_client_receive(fd, request, reply);
    if (fd >= 0)
        close(fd);
    return ok;
}

int main(int argc, char **argv)
{
    static const char *const names[] = {
        "same", "loaded", "save changed", "team changed", "date changed",
        "players changed", "refused", "disconnected"};
    static StudioTeamView view;
    uint32_t found[STUDIO_READONLY_MAX_ROWS];
    if (argc < 3 ||
        studio_team_view_refresh(&view, ask, argv[1]) != STUDIO_TEAM_VIEW_LOADED)
        return 2;
    const size_t count = studio_team_view_search(&view, argc > 3 ? argv[3] : "", found,
                                                 STUDIO_READONLY_MAX_ROWS);
    printf("team %d date %u, %zu of %u players\n", (int)view.roster.identity.team_id,
           (unsigned)view.roster.identity.date, count, (unsigned)view.roster.count);
    for (size_t i = 0; i < count; i++) {
        printf("%d|%s|%s\n", (int)view.roster.players[found[i]].player_id,
               view.roster.players[found[i]].name,
               view.roster.players[found[i]].original_name);
        if (i < STUDIO_TEAM_VIEW_MAX_SELECTED)
            studio_team_view_select(&view, view.roster.players[found[i]].player_id);
    }
    printf("%zu selected\n", view.selected_count);
    fflush(stdout);
    const time_t start = time(NULL), end = start + atoi(argv[2]);
    StudioTeamViewChange last = STUDIO_TEAM_VIEW_SAME;
    while (time(NULL) < end) {
        const StudioTeamViewChange change = studio_team_view_refresh(&view, ask, argv[1]);
        if (change != last)
            printf("%3lds %s, code %d, snapshot %llu, date %u, %zu selected\n",
                   (long)(time(NULL) - start), names[change], (int)view.code,
                   (unsigned long long)view.snapshot,
                   (unsigned)view.roster.identity.date, view.selected_count);
        fflush(stdout);
        last = change;
        usleep(100000);
    }
    return 0;
}
