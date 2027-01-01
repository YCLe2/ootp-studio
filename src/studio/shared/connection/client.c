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

/* A connection to the host of this user, or -1. */
static int open_host(const char *path, uint32_t limit_ms)
{
    const struct timeval timeout = {limit_ms / 1000, (limit_ms % 1000) * 1000};
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    uid_t uid;
    gid_t gid;
    if (path == NULL || strlcpy(address.sun_path, path, sizeof address.sun_path) >=
                            sizeof address.sun_path)
        return -1;
    const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    /* A local connect does not wait: it is queued, or refused if the queue is full. */
    if (fd >= 0 &&
        (connect(fd, (const struct sockaddr *)&address, sizeof address) != 0 ||
         getpeereid(fd, &uid, &gid) != 0 || uid != getuid() ||
         setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout) != 0)) {
        close(fd);
        return -1;
    }
    return fd;
}

static uint64_t deadline_in(uint32_t limit_ms)
{
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)limit_ms * 1000000;
}

bool studio_client_ask_within(const char *path, const StudioReadonlyRequest *request,
                              StudioReadonlyReply *reply, uint32_t limit_ms)
{
    const uint64_t deadline = deadline_in(limit_ms);
    memset(reply, 0, sizeof *reply);
    const int fd = open_host(path, limit_ms);
    if (fd < 0)
        return false;
    const bool ok = studio_readonly_client_send(fd, request) &&
                    studio_readonly_client_receive_by(fd, request, reply, deadline);
    close(fd);
    return ok;
}

bool studio_client_fields(void *path, const StudioReadonlyIdentity *identity,
                          const StudioReadonlyFieldsQuery *query,
                          StudioReadonlyCode *code, StudioReadonlyFields *out)
{
    const uint64_t deadline = deadline_in(STUDIO_CLIENT_LIMIT_MS);
    memset(out, 0, sizeof *out);
    *code = STUDIO_READONLY_NO_REPLY;
    const int fd = open_host(path, STUDIO_CLIENT_LIMIT_MS);
    if (fd < 0)
        return false;
    const bool ok =
        studio_readonly_client_fields(fd, identity, query, code, out, deadline);
    close(fd);
    return ok;
}
