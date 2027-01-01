/*
 * Asks a running host for its status and the managed team's roster, and prints
 * IDs and dates only. Usage: client /absolute/path/to/socket [fields]
 * With "fields" also the raw values that the Editor reads, as the app gets them: lines of
 * "player born position group place value", for read_fields.py in the isolated clone.
 * Exit status: 0 allowed, 1 refused, 2 no connection.
 */
#include "studio/shared/connection/client.h"

#include <stdio.h>
#include <string.h>

/* Every group of every player; false if anything is refused or the save changed. */
static bool print_fields(char *path, const StudioReadonlyReply *roster)
{
    const StudioReadonlyIdentity *identity = &roster->identity;
    StudioReadonlyRequest plain = {.command = STUDIO_READONLY_FIELDS, .identity = *identity};
    StudioReadonlyReply reply;
    /* The way the Assistant asks has no fields to give. */
    if (studio_client_ask(path, &plain, &reply)) {
        puts("fields came through the Assistant's call");
        return false;
    }
    for (uint32_t i = 0; i < roster->count; i++)
        for (uint32_t group = STUDIO_READONLY_RUNNING; group <= STUDIO_READONLY_FIELDING; group++) {
            const StudioReadonlyFieldsQuery query = {
                roster->players[i].player_id, roster->players[i].birth_date, group};
            StudioReadonlyFields fields;
            StudioReadonlyCode code;
            if (!studio_client_fields(path, identity, &query, &code, &fields) ||
                code != STUDIO_READONLY_OK) {
                printf("fields code %d\n", (int)code);
                return false;
            }
            for (uint32_t k = 0; k < fields.count; k++)
                printf("field %d %u %d %u 0x%x %d\n", (int)fields.player_id,
                       (unsigned)fields.birth_date, (int)fields.position, (unsigned)group,
                       (unsigned)fields.values[k].place, (int)fields.values[k].value);
        }
    plain.command = STUDIO_READONLY_STATUS;
    return studio_client_ask(path, &plain, &reply) && reply.code == STUDIO_READONLY_OK &&
           memcmp(&reply.identity, identity, sizeof *identity) == 0;
}

int main(int argc, char **argv)
{
    StudioReadonlyRequest request = {.command = STUDIO_READONLY_STATUS};
    StudioReadonlyReply reply;
    const bool with_fields = argc == 3 && strcmp(argv[2], "fields") == 0;
    if (argc != 2 && !with_fields) {
        fprintf(stderr, "usage: %s /absolute/path/to/socket [fields]\n", argv[0]);
        return 2;
    }
    if (!studio_client_ask(argv[1], &request, &reply)) {
        puts("no connection");
        return 2;
    }
    printf("status code %d\n", (int)reply.code);
    if (reply.code != STUDIO_READONLY_OK)
        return 1;
    printf("organization %d team %d date %u generation %llx\n", (int)reply.identity.organization_id,
           (int)reply.identity.team_id, (unsigned)reply.identity.date,
           (unsigned long long)reply.identity.generation);
    request = (StudioReadonlyRequest){.command = STUDIO_READONLY_ROSTER,
        .identity = reply.identity, .limit = STUDIO_READONLY_MAX_ROWS};
    if (!studio_client_ask(argv[1], &request, &reply)) {
        puts("no connection");
        return 2;
    }
    printf("roster code %d count %u%s\n", (int)reply.code, (unsigned)reply.count,
           reply.truncated ? " (truncated)" : "");
    for (uint32_t i = 0; i < reply.count; i++)
        printf("player %d born %u\n", (int)reply.players[i].player_id,
               (unsigned)reply.players[i].birth_date);
    if (with_fields && reply.code == STUDIO_READONLY_OK) {
        const bool whole = print_fields(argv[1], &reply);
        puts(whole ? "fields complete" : "fields incomplete");
        return whole ? 0 : 1;
    }
    return reply.code == STUDIO_READONLY_OK ? 0 : 1;
}
