#pragma once
#include <stdbool.h>
#include <stdint.h>
// The game rolls dice in many of the figures the editor asks it for. While held, this thread's generator starts from a seed of the
// editor's, so the same question gets the same answer; given back, the game goes on as if nothing had been rolled. Holds may nest.
enum { DICE_WORDS = 624 };
typedef struct { uint8_t *at; struct { uint32_t x[DICE_WORDS]; uint64_t i; } kept; } Dice;   // libc++ std::mt19937: the words, then the index
void dice_init(void *(*generator)(void));   // the calling thread's
void dice_hold(Dice *d, uint32_t seed);
void dice_give(Dice *d);
