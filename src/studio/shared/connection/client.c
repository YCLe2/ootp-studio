#include "studio/shared/connection/client.h"

#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

bool studio_client_ask(void *path, const StudioReadonlyRequest *request,
                       StudioReadonlyReply *reply)
{
    const struct timeval timeout = {STUDIO_CLIENT_TIMEOUT_SECONDS, 0};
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
    const bool ok =
        connect(fd, (const struct sockaddr *)&address, sizeof address) == 0 &&
        getpeereid(fd, &uid, &gid) == 0 && uid == getuid() &&
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout) == 0 &&
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout) == 0 &&
        studio_readonly_client_send(fd, request) &&
        studio_readonly_client_receive(fd, request, reply);
    close(fd);
    return ok;
}
