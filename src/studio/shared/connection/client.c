#include "studio/shared/connection/client.h"

#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

bool studio_client_ask(void *path, const StudioReadonlyRequest *request,
                       StudioReadonlyReply *reply)
{
    return studio_client_ask_within(path, request, reply, STUDIO_CLIENT_LIMIT_MS);
}

bool studio_client_ask_within(const char *path, const StudioReadonlyRequest *request,
                              StudioReadonlyReply *reply, uint32_t limit_ms)
{
    const uint64_t deadline =
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)limit_ms * 1000000;
    const struct timeval timeout = {limit_ms / 1000, (limit_ms % 1000) * 1000};
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    uid_t uid;
    gid_t gid;
    memset(reply, 0, sizeof *reply);
    if (path == NULL || strlcpy(address.sun_path, path, sizeof address.sun_path) >=
                            sizeof address.sun_path)
        return false;
    const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0)
        return false;
    /* A local connect does not wait: it is queued, or refused if the queue is full. */
    const bool ok =
        connect(fd, (const struct sockaddr *)&address, sizeof address) == 0 &&
        getpeereid(fd, &uid, &gid) == 0 && uid == getuid() &&
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout) == 0 &&
        studio_readonly_client_send(fd, request) &&
        studio_readonly_client_receive_by(fd, request, reply, deadline);
    close(fd);
    return ok;
}
