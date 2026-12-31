// Room at the end of one of the game's pointer lists (PTRARRAY: entries +0, room +8, count +0xc), every free place holding `idle`. Call it while nothing else reads the list.
// The game's add() raises the count before it writes the entry, and moves the entries when the room is used up. A thread that reads the list meanwhile then finds an entry, not nothing.
#pragma once
#include <stdbool.h>
#include <stdlib.h>
typedef struct { void **at; int room, count; } SpareList;
static inline bool spare_fill(void *list, int spare, void *idle) {
    SpareList *l = list; if (l->count < 0 || l->room < l->count || (!l->at && l->room)) return false;
    if (l->room - l->count < spare) { int room = l->count + 4 * spare; void **at = realloc(l->at, (size_t)room * sizeof *at); if (!at) return false; l->at = at; l->room = room; }   // the game's own way: realloc
    for (int i = l->count; i < l->room; i++) l->at[i] = idle;
    return true;
}
