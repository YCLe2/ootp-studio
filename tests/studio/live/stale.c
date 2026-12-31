/*
 * Watches a running host across a reload or a switch of saves. It keeps the first
 * identity and keeps asking for its roster, and prints every change of the answer.
 * Usage: stale /absolute/path/to/socket seconds
 * Exit status: 0 if the first identity was refused at some point and never accepted
 * again after that, 1 otherwise, 2 if there was no first identity.
 */
#include "studio/shared/connection/readonly.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

static bool ask(const char *path, const StudioReadonlyRequest *request,
                StudioReadonlyReply *reply)
{
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    const struct timeval timeout = {30, 0};
    strlcpy(address.sun_path, path, sizeof address.sun_path);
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
    const StudioReadonlyRequest status = {.command = STUDIO_READONLY_STATUS};
    StudioReadonlyRequest old = {.command = STUDIO_READONLY_ROSTER, .limit = 1};
    StudioReadonlyReply reply;
    if (argc != 3 || !ask(argv[1], &status, &reply) ||
        reply.code != STUDIO_READONLY_OK)
        return 2;
    old.identity = reply.identity;
    const time_t start = time(NULL), end = start + atoi(argv[2]);
    int last_old = -1, last_now = -1;
    bool refused = false, again = false;
    uint64_t last_generation = 0;
    while (time(NULL) < end) {
        const int a = ask(argv[1], &old, &reply) ? (int)reply.code : -2;
        const int b = ask(argv[1], &status, &reply) ? (int)reply.code : -2;
        const uint64_t steps =
            b == STUDIO_READONLY_OK
                ? reply.identity.generation - old.identity.generation
                : last_generation;
        refused = refused || a != STUDIO_READONLY_OK;
        again = again || (refused && a == STUDIO_READONLY_OK);
        if (a != last_old || b != last_now || steps != last_generation)
            printf("%3lds old identity: %d, status: %d, generation +%llu, team %d\n",
                   (long)(time(NULL) - start), a, b, (unsigned long long)steps,
                   b == STUDIO_READONLY_OK ? (int)reply.identity.team_id : 0);
        last_old = a, last_now = b, last_generation = steps;
        usleep(20000);
    }
    printf("old identity %s\n", !refused ? "was never refused"
                                : again  ? "was accepted again"
                                         : "stayed refused");
    return refused && !again ? 0 : 1;
}
