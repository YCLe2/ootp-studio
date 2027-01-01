#ifndef STUDIO_SHARED_CONNECTION_CLIENT_H
#define STUDIO_SHARED_CONNECTION_CLIENT_H

#include "studio/shared/connection/readonly.h"

/* The host answers from a thread of its own, so only a stopped game takes longer. */
enum { STUDIO_CLIENT_LIMIT_MS = 5000 };

/*
 * Asks the host at a socket path, one connection per request, and blocks until the
 * reply or the limit, however slowly the reply comes in. The user is the path as a C
 * string, so that this is a StudioTeamViewAsk. False, with a zeroed reply, without a
 * valid reply or if the socket belongs to another user. Not for the main thread.
 */
bool studio_client_ask(void *path, const StudioReadonlyRequest *request,
                       StudioReadonlyReply *reply);
bool studio_client_ask_within(const char *path, const StudioReadonlyRequest *request,
                              StudioReadonlyReply *reply, uint32_t limit_ms);

/* The same for the fields of one player. For the Editor alone (readonly.h). */
bool studio_client_fields(void *path, const StudioReadonlyIdentity *identity,
                          const StudioReadonlyFieldsQuery *query,
                          StudioReadonlyCode *code, StudioReadonlyFields *out);

#endif
