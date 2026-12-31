/*
 * Entry point of the read-only host library, loaded into the game with
 * DYLD_INSERT_LIBRARIES. It does nothing unless OOTP_STUDIO_SOCKET names an
 * absolute socket path. It installs no hooks, calls no game function and writes
 * no file other than that socket.
 */
#include "studio/shared/connection/game_host.h"
#include "studio/shared/connection/listener.h"

#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <uuid/uuid.h>

static StudioGameHost host;
static StudioReadonlyEngine engine;

static StudioBuildEvidence find_build(void)
{
    const struct mach_header_64 *header =
        (const struct mach_header_64 *)(const void *)_dyld_get_image_header(0);
    uuid_t known;
    if (header == NULL || header->magic != MH_MAGIC_64 ||
        uuid_parse(STUDIO_GAME_BUILD_UUID, known) != 0)
        return STUDIO_BUILD_UNKNOWN;
    const uint8_t *next = (const uint8_t *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command command;
        memcpy(&command, next, sizeof command);
        if (command.cmd == LC_UUID) {
            struct uuid_command found;
            memcpy(&found, next, sizeof found);
            return uuid_compare(found.uuid, known) == 0
                       ? STUDIO_BUILD_CONFIRMED
                       : STUDIO_BUILD_UNSUPPORTED;
        }
        next += command.cmdsize;
    }
    return STUDIO_BUILD_UNKNOWN;
}

/* Sees every load of a save, whatever else is going on (game_host.h). */
static void *watch(void *user)
{
    (void)user;
    pthread_setname_np("ootp-studio-watch");
    for (;;) {
        studio_game_host_watch(&host);
        usleep(STUDIO_GAME_WATCH_INTERVAL_MS * 1000);
    }
    return NULL;
}

/* Reading needs no thread of the game (game_host.h), so none is ever kept waiting,
 * and a busy game does not delay an answer. */
static void *serve(void *user)
{
    const int listener = (int)(intptr_t)user;
    while (studio_listener_serve_next(listener, &engine))
        continue;
    close(listener);
    return NULL;
}

__attribute__((constructor)) static void attach(void)
{
    const char *path = getenv("OOTP_STUDIO_SOCKET");
    uint64_t first_generation;
    pthread_t thread, watcher;

    /* Programs the game starts must not load the library too. */
    unsetenv("DYLD_INSERT_LIBRARIES");
    if (path == NULL)
        return;
    const int listener = studio_listener_open(path);
    unsetenv("OOTP_STUDIO_SOCKET");
    if (listener < 0)
        return;
    arc4random_buf(&first_generation, sizeof first_generation);
    studio_game_host_start(&host, find_build(),
                           (uint64_t)_dyld_get_image_vmaddr_slide(0),
                           first_generation);
    const StudioReadonlyProvider provider = studio_game_host_provider(&host);
    if (!studio_readonly_start(&engine, &provider) ||
        pthread_create(&watcher, NULL, watch, NULL) != 0) {
        close(listener);
        return;
    }
    pthread_detach(watcher);
    if (pthread_create(&thread, NULL, serve, (void *)(intptr_t)listener) != 0) {
        close(listener);
        return;
    }
    pthread_detach(thread);
}
