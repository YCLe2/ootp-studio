/* Stands in for the game: a program of another build that runs a main queue. It
 * ends by itself, so a failed test leaves nothing running. */
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int main(void)
{
    if (getenv("DYLD_INSERT_LIBRARIES") != NULL ||
        getenv("OOTP_STUDIO_SOCKET") != NULL) {
        fputs("the library left its variables behind\n", stderr);
        return 1;
    }
    alarm(20);
    dispatch_main();
}
