/* Stands in for the game: a program of another build that runs a main queue. It
 * ends by itself, so a failed test leaves nothing running. */
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

/* Keeps the main thread, as the game does while it simulates. */
static void be_busy(void *user)
{
    (void)user;
    puts("busy");
    fflush(stdout);
    sleep(5);
    puts("free");
    fflush(stdout);
}

int main(int argc, char **argv)
{
    (void)argv;
    if (getenv("DYLD_INSERT_LIBRARIES") != NULL ||
        getenv("OOTP_STUDIO_SOCKET") != NULL) {
        fputs("the library left its variables behind\n", stderr);
        return 1;
    }
    alarm(20);
    if (argc > 1)
        dispatch_async_f(dispatch_get_main_queue(), NULL, be_busy);
    dispatch_main();
}
