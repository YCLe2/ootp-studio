#include "../src/core/membership.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
// A club's organisation as TEAM::is_in_organization reads it: the club's own list, then the list of each affiliate, holes included.
static void put(uint8_t *t, int slot, int id) { memcpy(t + ORG_LIST + 4 * slot, &id, 4); }
static void owns(uint8_t *t, int slot, int team) { memcpy(t + ORG_AFFILIATES + 4 * slot, &team, 4); }
int main(void) {
    enum { SIZE = 0x4000 }; uint8_t *teams[4]; for (int i = 0; i < 4; i++) teams[i] = calloc(1, SIZE);
    put(teams[0], 0, 11); put(teams[0], ROSTER_LIST - 1, 12); put(teams[1], 57, 21); put(teams[2], 3, 31); put(teams[3], 0, 41);
    owns(teams[0], 0, 2); owns(teams[0], ORG_AFFILIATES_MAX - 1, 3);   // empty places between them
    assert(list_has(teams[0] + ORG_LIST, 11) && list_has(teams[0] + ORG_LIST, 12) && !list_has(teams[0] + ORG_LIST, 13));
    assert(affiliates_have(teams[0], teams, 4, 21) && affiliates_have(teams[0], teams, 4, 31));
    assert(!affiliates_have(teams[0], teams, 4, 41) && !affiliates_have(teams[1], teams, 4, 11));
    put(teams[0], ROSTER_LIST, 99); assert(!list_has(teams[0] + ORG_LIST, 99));   // the next list begins there
    owns(teams[0], 1, 9); owns(teams[0], 2, -1); assert(affiliates_have(teams[0], teams, 4, 31));   // no such club: passed over
    int out[ROSTER_LIST]; assert(list_members(teams[0] + ORG_LIST, out) == 2 && out[0] == 11 && out[1] == 12);
    puts("membership ok");
}
