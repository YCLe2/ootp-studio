/*
 * Test only, for the isolated clone: opens a save as the game's own load dialog
 * would, so a reload or a switch can be repeated exactly. Never part of the host.
 * Write the save's folder name, spelled as the game spells it, to the file named by
 * OOTP_TEST_LOAD; it is removed once the request is made. Writing "pause 500" instead
 * stops the host's watching thread, and only that, for 500 milliseconds.
 */
#include <dispatch/dispatch.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* APP_FRAMEWORK::set_request_load_game(char *) in 27.6.90 */
static const uintptr_t request_address = LOAD_ADDRESS;

static char name[300];

static void request(void *user)
{
    (void)user;
    void (*load)(char *);
    const uintptr_t address =
        request_address + (uintptr_t)_dyld_get_image_vmaddr_slide(0);
    memcpy(&load, &address, sizeof load);
    load(name);
}

static void pause_watch(useconds_t milliseconds)
{
    thread_act_array_t threads;
    mach_msg_type_number_t count;
    if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS)
        return;
    for (mach_msg_type_number_t i = 0; i < count; i++) {
        char thread_name[64] = "";
        const pthread_t thread = pthread_from_mach_thread_np(threads[i]);
        if (thread == NULL ||
            pthread_getname_np(thread, thread_name, sizeof thread_name) != 0 ||
            strcmp(thread_name, "ootp-studio-watch") != 0)
            continue;
        const kern_return_t stopped = thread_suspend(threads[i]);
        usleep(milliseconds * 1000);
        if (stopped == KERN_SUCCESS)
            thread_resume(threads[i]);
        fprintf(stderr, "watch paused for %u ms: %d\n", (unsigned)milliseconds, stopped);
    }
}

static void *watch(void *user)
{
    const char *path = user;
    for (;; usleep(100000)) {
        FILE *file = fopen(path, "r");
        if (file == NULL)
            continue;
        const size_t size = fread(name, 1, sizeof name - 1, file);
        fclose(file);
        name[size] = '\0';
        unlink(path);
        if (strncmp(name, "pause ", 6) == 0)
            pause_watch((useconds_t)atoi(name + 6));
        else if (size > 0)
            dispatch_sync_f(dispatch_get_main_queue(), NULL, request);
    }
    return NULL;
}

__attribute__((constructor)) static void start(void)
{
    const char *path = getenv("OOTP_TEST_LOAD");
    pthread_t thread;
    if (path != NULL && pthread_create(&thread, NULL, watch, strdup(path)) == 0)
        pthread_detach(thread);
}
