/* Offline only: the listener over real local sockets in a temporary folder. */
#include "studio/shared/connection/listener.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #condition); \
            exit(1); \
        } \
    } while (0)

static int handled;

/* An engine that was never given a provider answers with nothing; this one
 * refuses, which is a complete reply. */
static bool no_context(void *user, StudioReadonlyContext *out)
{
    (void)user;
    *out = (StudioReadonlyContext){0};
    return true;
}
static StudioReadonlyNext no_player(void *user, uint32_t index,
                                    StudioReadonlyPlayer *out)
{
    (void)user, (void)index, (void)out;
    return STUDIO_READONLY_NEXT_ERROR;
}

static size_t handle(void *user, const uint8_t *request, size_t size,
                     uint8_t response[STUDIO_READONLY_MAX_RESPONSE])
{
    handled++;
    return studio_readonly_handle(user, request, size, response);
}

static int connect_to(const char *path)
{
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    strlcpy(address.sun_path, path, sizeof address.sun_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    CHECK(fd >= 0);
    CHECK(connect(fd, (const struct sockaddr *)&address, sizeof address) == 0);
    return fd;
}

int main(int argc, char **argv)
{
    const StudioReadonlyProvider provider = {NULL, no_context, no_player};
    const StudioReadonlyRequest request = {.command = STUDIO_READONLY_STATUS};
    StudioReadonlyEngine engine;
    StudioReadonlyReply reply;
    char path[1024], too_long[256];
    CHECK(argc == 2);
    snprintf(path, sizeof path, "%s/listener.sock", argv[1]);
    CHECK(studio_readonly_start(&engine, &provider));

    memset(too_long, 'a', sizeof too_long - 1);
    too_long[0] = '/';
    too_long[sizeof too_long - 1] = '\0';
    CHECK(studio_listener_open(NULL) == -1);
    CHECK(studio_listener_open("") == -1);
    CHECK(studio_listener_open("relative") == -1);
    CHECK(studio_listener_open(too_long) == -1);

    int listener = studio_listener_open(path);
    CHECK(listener >= 0);
    CHECK(studio_listener_open(path) == -1); /* in use: left alone */
    CHECK(studio_listener_serve_next(listener, handle, &engine)); /* that probe */
    CHECK(handled == 0);

    int fd = connect_to(path);
    CHECK(studio_readonly_client_send(fd, &request));
    CHECK(studio_listener_serve_next(listener, handle, &engine));
    CHECK(studio_readonly_client_receive(fd, &request, &reply));
    CHECK(reply.code == STUDIO_READONLY_DENIED && handled == 1);
    close(fd);

    fd = connect_to(path); /* leaves without asking */
    close(fd);
    CHECK(studio_listener_serve_next(listener, handle, &engine));
    CHECK(handled == 1);

    close(listener);
    CHECK(!studio_listener_serve_next(listener, handle, &engine));
    listener = studio_listener_open(path); /* the abandoned socket is replaced */
    CHECK(listener >= 0);
    close(listener);
    unlink(path);
    puts("studio listener: ok");
    return 0;
}
