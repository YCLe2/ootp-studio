#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
// The id lists a club keeps (200 places, empty ones 0), and who belongs to its organisation as TEAM::is_in_organization tells it.
// Every page walks every player through these, so a list is read whole, without a way out in the middle: the compiler then compares many ids at a time.
enum { ROSTER_LIST = 200, ORG_LIST = 0x2780, ORG_AFFILIATES = 0x134, ORG_AFFILIATES_MAX = 40 };
typedef int32_t __attribute__((aligned(1), may_alias)) GameInt;   // read where it lies in the game's memory
static inline bool list_has(const void *list, int id) {
    const GameInt *v = list; int32_t hit = 0;
    for (int i = 0; i < ROSTER_LIST; i++) hit |= v[i] == id;
    return hit;
}
static inline int list_members(const void *list, int *out) {   // its ids, without the empty places
    const GameInt *v = list; int n = 0;
    for (int i = 0; i < ROSTER_LIST; i++) if (v[i] > 0) out[n++] = v[i];
    return n;
}
static inline bool affiliates_have(const uint8_t *team, uint8_t *const *teams, int count, int id) {
    const GameInt *own = (const GameInt *)(team + ORG_AFFILIATES);
    for (int i = 0; i < ORG_AFFILIATES_MAX; i++) {
        const uint8_t *t = own[i] > 0 && own[i] <= count ? teams[own[i] - 1] : NULL;
        if (t && list_has(t + ORG_LIST, id)) return true;
    }
    return false;
}
