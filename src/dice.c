#include "dice.h"
#include <string.h>

static void *(*generator_fn)(void);
void dice_init(void *(*generator)(void)) { generator_fn = generator; }
void dice_hold(Dice *d, uint32_t seed) {
    d->at = generator_fn ? generator_fn() : NULL; if (!d->at) return;
    memcpy(&d->kept, d->at, sizeof d->kept); if (d->kept.i > DICE_WORDS) { d->at = NULL; return; }   // not the generator known here
    __typeof__(d->kept) s; s.i = 0; s.x[0] = seed;
    for (uint32_t k = 1; k < DICE_WORDS; k++) s.x[k] = 1812433253u * (s.x[k - 1] ^ (s.x[k - 1] >> 30)) + k;
    memcpy(d->at, &s, sizeof s);
}
void dice_give(Dice *d) { if (d->at) memcpy(d->at, &d->kept, sizeof d->kept); d->at = NULL; }
