#include "studio/shared/connection/league.h"

#include <string.h>

enum { NAME_AT = 8, ABILITIES_AT = NAME_AT + STUDIO_READONLY_NAME_SIZE };

_Static_assert(sizeof(double) == 8, "a double is sent as its eight bytes");

static void put(uint8_t *p, uint64_t v, unsigned size)
{
    while (size-- > 0) {
        p[size] = (uint8_t)v;
        v >>= 8;
    }
}

static uint64_t get(const uint8_t *p, unsigned size)
{
    uint64_t v = 0;
    for (unsigned i = 0; i < size; i++)
        v = v << 8 | p[i];
    return v;
}

static bool ends(const char *name)
{
    return memchr(name, 0, STUDIO_READONLY_NAME_SIZE) != NULL;
}

static bool usable(const StudioLeagueScale *league)
{
    if (league->league_id <= 0 || !ends(league->name))
        return false;
    for (unsigned i = 0; i < STUDIO_SCALE_ABILITIES; i++) {
        const int32_t average = league->abilities[i].average;
        const double spread = league->abilities[i].spread;
        /* Written so that no number at all fails too. */
        if (average < 1 || average > STUDIO_SCALE_HIGHEST ||
            !(spread > 0 && spread <= STUDIO_SCALE_HIGHEST))
            return false;
    }
    return true;
}

/* By the bits: whatever differs in them was written in between. */
static bool same(const StudioLeagueScale *a, const StudioLeagueScale *b)
{
    if (a->league_id != b->league_id ||
        strncmp(a->name, b->name, STUDIO_READONLY_NAME_SIZE) != 0)
        return false;
    for (unsigned i = 0; i < STUDIO_SCALE_ABILITIES; i++)
        if (a->abilities[i].average != b->abilities[i].average ||
            memcmp(&a->abilities[i].spread, &b->abilities[i].spread, sizeof(double)) != 0)
            return false;
    return true;
}

void studio_league_take(const StudioLeagueLook *before, const StudioLeagueLook *after,
                        StudioLeagueScale *out)
{
    memset(out, 0, sizeof *out);
    if (before->relative != after->relative || !same(&before->league, &after->league)) {
        out->status = STUDIO_SCALE_CHANGING;
    } else if (!after->relative) {
        out->status = STUDIO_SCALE_OFF;
    } else if (!usable(&after->league)) {
        out->status = STUDIO_SCALE_MISSING;
    } else {
        out->status = STUDIO_SCALE_ON;
        out->league_id = after->league.league_id;
        strlcpy(out->name, after->league.name, sizeof out->name);
        memcpy(out->abilities, after->league.abilities, sizeof out->abilities);
    }
}

bool studio_league_write(const StudioLeagueScale *league, uint8_t block[STUDIO_SCALE_SIZE])
{
    if (league->status < STUDIO_SCALE_ON || league->status > STUDIO_SCALE_MISSING ||
        (league->status == STUDIO_SCALE_ON && !usable(league)))
        return false;
    memset(block, 0, STUDIO_SCALE_SIZE);
    put(block, (uint32_t)league->status, 4);
    if (league->status != STUDIO_SCALE_ON)
        return true;
    put(block + 4, (uint32_t)league->league_id, 4);
    strlcpy((char *)block + NAME_AT, league->name, STUDIO_READONLY_NAME_SIZE);
    for (unsigned i = 0; i < STUDIO_SCALE_ABILITIES; i++) {
        uint64_t bits;
        memcpy(&bits, &league->abilities[i].spread, sizeof bits);
        put(block + ABILITIES_AT + 12 * i, (uint32_t)league->abilities[i].average, 4);
        put(block + ABILITIES_AT + 12 * i + 4, bits, 8);
    }
    return true;
}

bool studio_league_read(const uint8_t *block, size_t size, StudioLeagueScale *out)
{
    uint8_t again[STUDIO_SCALE_SIZE];
    memset(out, 0, sizeof *out);
    if (size != STUDIO_SCALE_SIZE)
        return false;
    out->status = (int32_t)get(block, 4);
    out->league_id = (int32_t)get(block + 4, 4);
    memcpy(out->name, block + NAME_AT, sizeof out->name);
    for (unsigned i = 0; i < STUDIO_SCALE_ABILITIES; i++) {
        const uint64_t bits = get(block + ABILITIES_AT + 12 * i + 4, 8);
        out->abilities[i].average = (int32_t)get(block + ABILITIES_AT + 12 * i, 4);
        memcpy(&out->abilities[i].spread, &bits, sizeof bits);
    }
    /* There is one way to write it. That also finds what should be zero and is not. */
    if (studio_league_write(out, again) && memcmp(again, block, sizeof again) == 0)
        return true;
    memset(out, 0, sizeof *out);
    return false;
}
