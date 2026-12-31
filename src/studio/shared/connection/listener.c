#include "studio/shared/connection/listener.h"

#include <errno.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

/* True if nothing is at the path any more. */
static bool clear_path(const struct sockaddr_un *address)
{
    struct stat info;
    if (lstat(address->sun_path, &info) != 0)
        return errno == ENOENT;
    if (!S_ISSOCK(info.st_mode) || info.st_uid != getuid())
        return false;
    int probe = socket(AF_UNIX, SOCK_STREAM, 0);
    if (probe < 0)
        return false;
    const bool abandoned =
        connect(probe, (const struct sockaddr *)address, sizeof *address) != 0 &&
        errno == ECONNREFUSED;
    close(probe);
    return abandoned && unlink(address->sun_path) == 0;
}

int studio_listener_open(const char *path)
{
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    if (path == NULL || path[0] != '/' ||
        strlcpy(address.sun_path, path, sizeof address.sun_path) >=
            sizeof address.sun_path ||
        !clear_path(&address))
        return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0)
        return -1;
    if (bind(fd, (const struct sockaddr *)&address, sizeof address) != 0) {
        close(fd);
        return -1;
    }
    /* Until listen, nobody can connect, so the mode is set in time. */
    if (chmod(path, 0600) != 0 || listen(fd, 4) != 0) {
        close(fd);
        unlink(path);
        return -1;
    }
    return fd;
}

bool studio_listener_serve_next(int listener, StudioReadonlyHandler handler,
                                void *user)
{
    const struct timeval timeout = {STUDIO_LISTENER_TIMEOUT_SECONDS, 0};
    uid_t uid;
    gid_t gid;
    int fd = accept(listener, NULL, NULL);
    if (fd < 0)
        return errno == EINTR || errno == ECONNABORTED;
    if (getpeereid(fd, &uid, &gid) == 0 && uid == getuid() &&
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout) == 0 &&
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout) == 0)
        (void)studio_readonly_serve_with(handler, user, fd);
    close(fd);
    return true;
}
