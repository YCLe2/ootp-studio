#ifndef STUDIO_SHARED_CONNECTION_LEAGUE_H
#define STUDIO_SHARED_CONNECTION_LEAGUE_H

#include "studio/shared/connection/readonly.h"

/*
 * Draft of what protocol 7 adds: the league whose averages a player's abilities are shown
 * relative to. Only the mock editor and the tests use it. The host does not read or send it,
 * and STUDIO_READONLY_VERSION stays 6, until the conversion is checked in more than one save
 * (plan/02-pipeline/league-scale.txt).
 *
 * In version 7 this block follows the values of an OK answer to FIELDS and is part of its
 * length. One answer then holds the values and the averages of one moment; asked for apart,
 * nobody could tell whether they belong together. Nothing else changes. A host and an app of
 * different versions refuse each other, as all versions before.
 *
 *   league    status:u32 league_id:u32 name:64
 *             STUDIO_SCALE_ABILITIES * (average:u32 spread:f64), big-endian
 * Unless the status is ON, everything after it is zero.
 */
enum {
    STUDIO_SCALE_VERSION = 7,
    STUDIO_SCALE_ABILITIES = 8,
    STUDIO_SCALE_HIGHEST = 600,
    STUDIO_SCALE_SIZE = 4 + 4 + STUDIO_READONLY_NAME_SIZE + STUDIO_SCALE_ABILITIES * 12
};

/* Positions in abilities. */
enum {
    STUDIO_SCALE_GAP, STUDIO_SCALE_POWER, STUDIO_SCALE_EYE, STUDIO_SCALE_AVOID_K,
    STUDIO_SCALE_BABIP, STUDIO_SCALE_CONTROL, STUDIO_SCALE_HOMERS, STUDIO_SCALE_PITCHER_BABIP
};

/* Zero is never sent. */
typedef enum {
    STUDIO_SCALE_ON = 1,
    /* Also while the game makes new averages: it turns the setting off for that time. So
     * this is no reason to show a stored value as if it were converted. */
    STUDIO_SCALE_OFF,
    STUDIO_SCALE_CHANGING, /* It was not the same before and after the player was read. */
    STUDIO_SCALE_MISSING   /* No such league, or averages that cannot be. */
} StudioLeagueStatus;

typedef struct {
    int32_t status; /* StudioLeagueStatus */
    int32_t league_id;
    char name[STUDIO_READONLY_NAME_SIZE]; /* Empty: unavailable. */
    struct {
        int32_t average; /* 1..HIGHEST */
        double spread;   /* above 0, up to HIGHEST */
    } abilities[STUDIO_SCALE_ABILITIES];
} StudioLeagueScale;

/* What one look at the game finds. The same values as above, not yet checked. */
typedef struct {
    bool relative; /* The save's setting. */
    StudioLeagueScale league;
} StudioLeagueLook;

/* What may be sent after a look right before and one right after the player was read. */
void studio_league_take(const StudioLeagueLook *before, const StudioLeagueLook *after,
                        StudioLeagueScale *out);

/* False, with nothing written or a zeroed out, unless all of it is as described above. */
bool studio_league_write(const StudioLeagueScale *league, uint8_t block[STUDIO_SCALE_SIZE]);
bool studio_league_read(const uint8_t *block, size_t size, StudioLeagueScale *out);

#endif
