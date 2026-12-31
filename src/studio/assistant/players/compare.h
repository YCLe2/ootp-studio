#ifndef STUDIO_ASSISTANT_PLAYERS_COMPARE_H
#define STUDIO_ASSISTANT_PLAYERS_COMPARE_H

#include "studio/shared/snapshot/stats_view.h"

/*
 * Two players side by side: what they did in one season and league, the rates of it,
 * and the same counts at equal playing time. Pure: it reads only its arguments.
 * Batting and pitching are compared separately, for any player with such lines.
 *
 * The playing time is plate appearances for batting and outs for pitching. Innings
 * are only a way to write outs. Scaling is arithmetic, not a forecast.
 */

/* Rates, in this order. NAN where the denominator is zero; never scaled. */
enum {
    STUDIO_BATTING_AVG, STUDIO_BATTING_OBP, STUDIO_BATTING_SLG, STUDIO_BATTING_OPS,
    STUDIO_BATTING_BABIP, STUDIO_BATTING_BB_RATE, STUDIO_BATTING_SO_RATE,
    STUDIO_BATTING_RATES
};
enum {
    STUDIO_PITCHING_ERA, STUDIO_PITCHING_WHIP, STUDIO_PITCHING_SO9,
    STUDIO_PITCHING_BB9, STUDIO_PITCHING_HR9, STUDIO_PITCHING_RATES
};
enum {
    STUDIO_COMPARE_MAX_RATES = STUDIO_BATTING_RATES,
    STUDIO_COMPARE_MAX_PA = 2000,
    STUDIO_COMPARE_MAX_OUTS = 6000,
    STUDIO_COMPARE_PRESETS = 5,
    /* Less was played than this: too little to tell who is better. */
    STUDIO_COMPARE_MIN_PA = 100,
    STUDIO_COMPARE_MIN_OUTS = 30 * 3
};

typedef enum {
    STUDIO_RECORD_NONE = 0,     /* No line: not known, and not zero. */
    STUDIO_RECORD_UNUSED,       /* A line, but no plate appearance or no out. The counts
                                 * are real, zeros included; there is nothing to scale. */
    STUDIO_RECORD_UNKNOWN_TEAM, /* A line without a club, perhaps a total of others. */
    STUDIO_RECORD_DAMAGED,      /* A line that cannot be true. */
    STUDIO_RECORD_OK
} StudioRecordState;

typedef struct {
    StudioRecordState state;
    int32_t player_id;
    uint32_t line_count;
    int32_t level;
    /* What happened, added up over the clubs; for UNUSED and OK, otherwise zero. */
    int32_t counts[STUDIO_READONLY_MAX_COUNTS];
    double rates[STUDIO_COMPARE_MAX_RATES]; /* For UNUSED and OK, otherwise NAN. */
    /* Set only if the result is scaled, otherwise NAN and 0. Games and starts are
     * never scaled and stay NAN. */
    double scaled[STUDIO_READONLY_MAX_COUNTS];
    double factor;     /* scaled = counts * factor */
    bool enlarged;     /* Factor above 1: less was played than is shown. Warn. */
    bool small_sample; /* What was really played is below the minimum, whatever the
                        * target. Only for OK; warn, and call nobody better. */
} StudioCompareSide;

typedef enum {
    STUDIO_COMPARE_BAD_INPUT = 0, /* Not two players, an unknown kind or target. */
    STUDIO_COMPARE_BAD_LEAGUE,    /* There are lines, but the league is not supported:
                                   * the KBO, or one the save does not name. */
    STUDIO_COMPARE_UNSCALED,      /* See the states of the two sides. */
    STUDIO_COMPARE_SCALED
} StudioCompareOutcome;

typedef struct {
    StudioCompareOutcome outcome;
    uint64_t revision; /* Of the stats view it is from. */
    StudioReadonlyKind kind;
    int32_t season, league_id;
    char league_name[STUDIO_READONLY_NAME_SIZE]; /* Empty if neither has a line. */
    int32_t target; /* Plate appearances or outs scaled to; 0 if not scaled. */
    StudioCompareSide sides[2]; /* In the order of the selection. */
} StudioComparison;

/*
 * League 0 is the managed club's. Lines of other leagues are never added to it.
 * Target 0 is the smaller playing time of the two; otherwise up to MAX_PA or
 * MAX_OUTS. Nobody is scaled unless both sides are OK. A line that is damaged or has
 * no club holds back its own player, kind, season and league only: what the other side
 * did is still there.
 */
void studio_compare(const StudioStatsView *view, StudioReadonlyKind kind,
                    int32_t league_id, int32_t target, StudioComparison *out);

/* False once the lines have changed or are gone: drop the comparison. */
bool studio_compare_is_current(const StudioComparison *comparison,
                               const StudioStatsView *view);

/* Targets to offer, in plate appearances or outs, ending with zeros. */
extern const int32_t studio_compare_batting_presets[STUDIO_COMPARE_PRESETS];
extern const int32_t studio_compare_pitching_presets[STUDIO_COMPARE_PRESETS];

/* Outs for innings as they are written: "33.1" is 100. Zero if it is not one. */
int32_t studio_compare_parse_innings(const char *text);

#endif
