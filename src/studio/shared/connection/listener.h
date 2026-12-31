#ifndef STUDIO_SHARED_CONNECTION_LISTENER_H
#define STUDIO_SHARED_CONNECTION_LISTENER_H

#include "studio/shared/connection/readonly.h"

#include <stdbool.h>

/*
 * Local socket for the read-only engine. Only processes of the same user may
 * connect, one request is served per connection, and a silent client is dropped
 * after STUDIO_LISTENER_TIMEOUT_SECONDS.
 */
enum { STUDIO_LISTENER_TIMEOUT_SECONDS = 5 };

/* Returns a listening fd, or -1. A socket left at the path by an earlier run is
 * replaced; any other file there, or a listener still answering, is kept. */
int studio_listener_open(const char *path);

/* Waits for one connection and serves it. False only if the listener itself
 * failed; a refused or broken client still returns true. */
bool studio_listener_serve_next(int listener, StudioReadonlyHandler handler,
                                void *user);

#endif
