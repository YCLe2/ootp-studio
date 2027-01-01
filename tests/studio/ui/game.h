/* A pretend game for the app's tests. Everybody in it is made up. */
#ifndef STUDIO_TEST_UI_GAME_H
#define STUDIO_TEST_UI_GAME_H

#include "studio/ui/bridge.h"

enum { /* Players */
    REGULAR = 101, BENCH, LONG_NAME, STARTER, RELIEVER, NEWCOMER, DAMAGED, NO_CLUB,
    TRAVELLER, TWO_WAY, UNUSED
};
enum { CLUB_LEAGUE = 203, FARM_LEAGUE = 204, EXCLUDED_LEAGUE = 120 };

void game_reset(void);
void game_set_identity(uint64_t generation, int32_t team_id, uint32_t date);
/* The code of every status, roster and stats reply. */
void game_set_codes(int32_t status, int32_t roster, int32_t stats);
void game_disconnect(bool lost);
void game_remove(int32_t player_id);
void game_set_birth_date(int32_t player_id, uint32_t date);
void game_add_home_run(int32_t player_id); /* in the club's league, this season */
/* Sends the player twice, the second time with another birth date. */
void game_duplicate(int32_t player_id, bool twice);
/* While held, requests wait; or only those for stats. */
void game_hold(bool held);
void game_hold_stats(bool held);
/* Requests for fields: the code of every reply, or one that waits, and how many came. */
void game_set_fields_code(int32_t code);
void game_hold_fields(bool held);
unsigned game_field_requests(void);
/* Added to every value. */
void game_raise_fields(int32_t by);
unsigned game_requests(void);
bool game_was_asked_on_main_thread(void);

/* The made-up value of a field by its place in the group. */
int32_t game_field(int32_t player_id, uint32_t group, uint32_t i);
bool game_ask_fields(void *user, const StudioReadonlyIdentity *identity,
                     const StudioReadonlyFieldsQuery *query, StudioReadonlyCode *code,
                     StudioReadonlyFields *out);
bool game_ask(void *user, const StudioReadonlyRequest *request,
              StudioReadonlyReply *reply);

#endif
