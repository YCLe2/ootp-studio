/* Prints the season lines of the whole managed team as tab-separated text, to compare
 * with the game's export. Usage: stats SOCKET SEASONS_BACK. Isolated game only. */
#include "studio/shared/connection/readonly.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

static bool ask(const char *path, const StudioReadonlyRequest *request,
                StudioReadonlyReply *reply)
{
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0 ||
        strlcpy(address.sun_path, path, sizeof address.sun_path) >= sizeof address.sun_path)
        return false;
    const bool ok = connect(fd, (struct sockaddr *)&address, sizeof address) == 0 &&
                    studio_readonly_client_send(fd, request) &&
                    studio_readonly_client_receive(fd, request, reply);
    close(fd);
    return ok;
}

int main(int argc, char **argv)
{
    static StudioReadonlyReply roster, reply;
    StudioReadonlyRequest request = {.command = STUDIO_READONLY_STATUS};
    if (argc != 3)
        return 64;
    if (!ask(argv[1], &request, &reply) || reply.code != STUDIO_READONLY_OK) {
        fprintf(stderr, "status %d\n", reply.code);
        return 1;
    }
    const StudioReadonlyIdentity identity = reply.identity;
    request = (StudioReadonlyRequest){.command = STUDIO_READONLY_ROSTER,
        .identity = identity, .limit = STUDIO_READONLY_MAX_ROWS};
    if (!ask(argv[1], &request, &roster) || roster.code != STUDIO_READONLY_OK) {
        fprintf(stderr, "roster %d\n", roster.code);
        return 1;
    }
    for (uint32_t i = 0; i < roster.count; i += 2) {
        request = (StudioReadonlyRequest){.command = STUDIO_READONLY_STATS,
            .identity = identity,
            .stats = {.seasons_back = (uint32_t)strtoul(argv[2], NULL, 10),
                      .player_count = i + 1 < roster.count ? 2 : 1}};
        for (uint32_t k = 0; k < request.stats.player_count; k++)
            request.stats.player_ids[k] = roster.players[i + k].player_id;
        if (!ask(argv[1], &request, &reply) || reply.code != STUDIO_READONLY_OK) {
            fprintf(stderr, "stats %d\n", reply.code);
            return 1;
        }
        const StudioReadonlyStats *s = &reply.stats;
        if (i == 0)
            printf("S\t%u\t%d\t%d\t%d\n", identity.date, s->league_id, s->current_season,
                   s->season);
        for (uint32_t k = 0; k < s->player_count; k++)
            printf("P\t%d\t%u\t%d\n", s->players[k].player_id, s->players[k].birth_date,
                   s->players[k].position);
        for (uint32_t k = 0; k < s->line_count; k++) {
            if (s->lines[k].status != STUDIO_READONLY_LINE_OK) {
                printf("X\t%d\t%d\t%d\n", s->players[s->lines[k].player].player_id,
                       s->lines[k].kind, s->lines[k].league_id);
                continue;
            }
            printf("L\t%d\t%d\t%d\t%d\t%d", s->players[s->lines[k].player].player_id,
                   s->lines[k].kind, s->lines[k].league_id, s->lines[k].team_id,
                   s->lines[k].level);
            for (int c = 0; c < STUDIO_READONLY_MAX_COUNTS; c++)
                printf("\t%d", s->lines[k].counts[c]);
            printf("\t%s\n", s->lines[k].league_name);
        }
    }
    return 0;
}
