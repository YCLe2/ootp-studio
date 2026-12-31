/* Offline only: the app's side of the socket against hosts that do not behave. */
#include "studio/shared/connection/client.h"
#include "studio/shared/connection/listener.h"

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #condition); \
            exit(1); \
        } \
    } while (0)

enum { LIMIT_MS = 300, MOST_MS = 2000 };
static int listener;

static uint64_t now_ms(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000; }

/* Takes one connection and sends the start of a good reply a byte at a time, each well
 * within the limit, until the other side has had enough. */
static void *trickle(void *user)
{
    static const uint8_t reply[] = {'O', 'S', 'R', 'P', 0, STUDIO_READONLY_VERSION, 0,
                                    STUDIO_READONLY_STATUS, 0, STUDIO_READONLY_OK, 0, 0,
                                    0, 0, 0, 20 + 2 * STUDIO_READONLY_NAME_SIZE};
    const int on = 1;
    (void)user;
    const int fd = accept(listener, NULL, NULL);
    CHECK(fd >= 0 && setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on) == 0);
    for (size_t i = 0; i < 60; i++) {
        const uint8_t byte = i < sizeof reply ? reply[i] : 0;
        if (send(fd, &byte, 1, 0) != 1)
            break;
        usleep(50000);
    }
    close(fd);
    return NULL;
}

int main(int argc, char **argv)
{
    const StudioReadonlyRequest request = {.command = STUDIO_READONLY_STATUS};
    StudioReadonlyReply reply;
    char path[1024];
    CHECK(argc == 2);
    snprintf(path, sizeof path, "%s/client.sock", argv[1]);
    CHECK(!studio_client_ask_within(path, &request, &reply, LIMIT_MS)); /* nobody */
    listener = studio_listener_open(path);
    CHECK(listener >= 0);

    pthread_t thread;
    CHECK(pthread_create(&thread, NULL, trickle, NULL) == 0);
    uint64_t start = now_ms();
    CHECK(!studio_client_ask_within(path, &request, &reply, LIMIT_MS));
    uint64_t took = now_ms() - start;
    CHECK(took >= LIMIT_MS && took < MOST_MS);
    CHECK(reply.code == STUDIO_READONLY_NO_REPLY);
    CHECK(pthread_join(thread, NULL) == 0);

    /* A host that has stopped: first silent, and once its queue is full, no wait. */
    bool refused = false;
    for (int i = 0; i < 20 && !refused; i++) {
        start = now_ms();
        CHECK(!studio_client_ask_within(path, &request, &reply, LIMIT_MS));
        took = now_ms() - start;
        CHECK(took < MOST_MS && (i > 0 || took >= LIMIT_MS));
        refused = took < LIMIT_MS / 2;
    }
    CHECK(refused);
    close(listener);
    unlink(path);
    puts("studio client: ok");
    return 0;
}
