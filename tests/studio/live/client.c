/*
 * Asks a running host for its status and the managed team's roster, and prints
 * IDs and dates only. Usage: client /absolute/path/to/socket
 * Exit status: 0 allowed, 1 refused, 2 no connection.
 */
#include "studio/shared/connection/readonly.h"

#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

static bool ask(const char *path, const StudioReadonlyRequest *request,
                StudioReadonlyReply *reply)
{
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    const struct timeval timeout = {30, 0}; /* the game may be busy */
    if (strlcpy(address.sun_path, path, sizeof address.sun_path) >=
        sizeof address.sun_path)
        return false;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0)
        return false;
    bool ok = connect(fd, (const struct sockaddr *)&address, sizeof address) == 0 &&
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout) == 0 &&
              studio_readonly_client_send(fd, request) &&
              studio_readonly_client_receive(fd, request, reply);
    close(fd);
    return ok;
}

int main(int argc, char **argv)
{
    StudioReadonlyRequest request = {.command = STUDIO_READONLY_STATUS};
    StudioReadonlyReply reply;
    if (argc != 2) {
        fprintf(stderr, "usage: %s /absolute/path/to/socket\n", argv[0]);
        return 2;
    }
    if (!ask(argv[1], &request, &reply)) {
        puts("no connection");
        return 2;
    }
    printf("status code %d\n", (int)reply.code);
    if (reply.code != STUDIO_READONLY_OK)
        return 1;
    printf("organization %d team %d date %u\n", (int)reply.identity.organization_id,
           (int)reply.identity.team_id, (unsigned)reply.identity.date);
    request = (StudioReadonlyRequest){.command = STUDIO_READONLY_ROSTER,
        .identity = reply.identity, .limit = STUDIO_READONLY_MAX_ROWS};
    if (!ask(argv[1], &request, &reply)) {
        puts("no connection");
        return 2;
    }
    printf("roster code %d count %u%s\n", (int)reply.code, (unsigned)reply.count,
           reply.truncated ? " (truncated)" : "");
    for (uint32_t i = 0; i < reply.count; i++)
        printf("player %d born %u\n", (int)reply.players[i].player_id,
               (unsigned)reply.players[i].birth_date);
    return reply.code == STUDIO_READONLY_OK ? 0 : 1;
}
