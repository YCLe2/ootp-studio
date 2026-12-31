#include "studio/assistant/players/compare.h"

#include "evaluation/grades.h"

#include <math.h>
#include <string.h>

const int32_t studio_compare_batting_presets[STUDIO_COMPARE_PRESETS] = {300, 500, 550,
                                                                        600, 0};
const int32_t studio_compare_pitching_presets[STUDIO_COMPARE_PRESETS] = {
    60 * 3, 100 * 3, 150 * 3, 180 * 3, 200 * 3};

static bool is_damaged(StudioReadonlyKind kind, const int32_t *c)
{
    for (int i = 0; i < STUDIO_READONLY_MAX_COUNTS; i++)
        if (c[i] < 0 || c[i] > 100000) /* and no sum of lines can overflow */
            return true;
    if (kind == STUDIO_READONLY_BATTING)
        /* No at-bat is both. This covers either alone above the at-bats too. */
        return c[STUDIO_BATTING_H] + c[STUDIO_BATTING_SO] > c[STUDIO_BATTING_AB] ||
               c[STUDIO_BATTING_2B] + c[STUDIO_BATTING_3B] + c[STUDIO_BATTING_HR] >
                   c[STUDIO_BATTING_H] ||
               c[STUDIO_BATTING_AB] + c[STUDIO_BATTING_BB] + c[STUDIO_BATTING_HBP] +
                       c[STUDIO_BATTING_SF] >
                   c[STUDIO_BATTING_PA];
    return c[STUDIO_PITCHING_HR] > c[STUDIO_PITCHING_H] ||
           c[STUDIO_PITCHING_GS] > c[STUDIO_PITCHING_G];
}

static double divide(double a, double b)
{
    return b > 0 ? a / b : NAN;
}

static void find_rates(StudioReadonlyKind kind, const int32_t *c, double *rates)
{
    if (kind == STUDIO_READONLY_BATTING) {
        const BatLine line = {
            .ab = c[STUDIO_BATTING_AB], .h = c[STUDIO_BATTING_H],
            .d = c[STUDIO_BATTING_2B], .t = c[STUDIO_BATTING_3B],
            .hr = c[STUDIO_BATTING_HR], .bb = c[STUDIO_BATTING_BB],
            .hp = c[STUDIO_BATTING_HBP], .sf = c[STUDIO_BATTING_SF],
            .k = c[STUDIO_BATTING_SO]
        };
        const BatRate rate = bat_rate(&line);
        rates[STUDIO_BATTING_AVG] = rate.avg;
        rates[STUDIO_BATTING_OBP] = rate.obp;
        rates[STUDIO_BATTING_SLG] = rate.slg;
        rates[STUDIO_BATTING_OPS] = rate.obp + rate.slg;
        rates[STUDIO_BATTING_BABIP] = rate.babip;
        rates[STUDIO_BATTING_BB_RATE] = divide(line.bb, c[STUDIO_BATTING_PA]);
        rates[STUDIO_BATTING_SO_RATE] = divide(line.k, c[STUDIO_BATTING_PA]);
    } else {
        const PitLine line = {
            .outs = c[STUDIO_PITCHING_OUTS], .er = c[STUDIO_PITCHING_ER],
            .h = c[STUDIO_PITCHING_H], .bb = c[STUDIO_PITCHING_BB],
            .k = c[STUDIO_PITCHING_SO]
        };
        const PitRate rate = pit_rate(&line);
        rates[STUDIO_PITCHING_ERA] = rate.era;
        rates[STUDIO_PITCHING_WHIP] = rate.whip;
        rates[STUDIO_PITCHING_SO9] = rate.k9;
        rates[STUDIO_PITCHING_BB9] = rate.bb9;
        rates[STUDIO_PITCHING_HR9] =
            divide(27.0 * c[STUDIO_PITCHING_HR], c[STUDIO_PITCHING_OUTS]);
    }
}

static int sample_of(StudioReadonlyKind kind)
{
    return kind == STUDIO_READONLY_BATTING ? STUDIO_BATTING_PA : STUDIO_PITCHING_OUTS;
}

static void add_up(const StudioReadonlyStats *stats, uint32_t player,
                   StudioReadonlyKind kind, int32_t league_id, StudioCompareSide *side)
{
    int32_t sum[STUDIO_READONLY_MAX_COUNTS] = {0};
    side->player_id = stats->players[player].player_id;
    for (uint32_t i = 0; i < stats->line_count; i++) {
        if (stats->lines[i].player != player || stats->lines[i].kind != (int32_t)kind ||
            stats->lines[i].league_id != league_id)
            continue;
        side->line_count++;
        side->level = stats->lines[i].level;
        if (is_damaged(kind, stats->lines[i].counts))
            side->state = STUDIO_RECORD_DAMAGED;
        else if (stats->lines[i].team_id <= 0 && side->state != STUDIO_RECORD_DAMAGED)
            side->state = STUDIO_RECORD_UNKNOWN_TEAM;
        else
            for (int k = 0; k < STUDIO_READONLY_MAX_COUNTS; k++)
                sum[k] += stats->lines[i].counts[k];
    }
    if (side->line_count == 0 || side->state != STUDIO_RECORD_NONE)
        return;
    side->state = sum[sample_of(kind)] > 0 ? STUDIO_RECORD_OK : STUDIO_RECORD_UNUSED;
    memcpy(side->counts, sum, sizeof sum);
    side->small_sample = side->state == STUDIO_RECORD_OK &&
                         sum[sample_of(kind)] < (kind == STUDIO_READONLY_BATTING
                                                     ? STUDIO_COMPARE_MIN_PA
                                                     : STUDIO_COMPARE_MIN_OUTS);
    find_rates(kind, sum, side->rates);
}

static void scale(StudioReadonlyKind kind, int32_t target, StudioCompareSide *side)
{
    const bool batting = kind == STUDIO_READONLY_BATTING;
    const int32_t sample = side->counts[sample_of(kind)];
    const int used = batting ? STUDIO_BATTING_COUNTS : STUDIO_PITCHING_COUNTS;
    side->factor = (double)target / sample;
    side->enlarged = target > sample;
    for (int i = 0; i < used; i++)
        if (batting ? i != STUDIO_BATTING_G
                    : i != STUDIO_PITCHING_G && i != STUDIO_PITCHING_GS)
            side->scaled[i] = (double)side->counts[i] * target / sample;
}

void studio_compare(const StudioStatsView *view, StudioReadonlyKind kind,
                    int32_t league_id, int32_t target, StudioComparison *out)
{
    const StudioReadonlyStats *stats = &view->stats;
    memset(out, 0, sizeof *out);
    for (int i = 0; i < 2; i++) {
        for (int k = 0; k < STUDIO_COMPARE_MAX_RATES; k++)
            out->sides[i].rates[k] = NAN;
        for (int k = 0; k < STUDIO_READONLY_MAX_COUNTS; k++)
            out->sides[i].scaled[k] = NAN;
    }
    const int32_t max = kind == STUDIO_READONLY_BATTING ? STUDIO_COMPARE_MAX_PA
                                                        : STUDIO_COMPARE_MAX_OUTS;
    if (view->revision == 0 || stats->player_count != 2 ||
        (kind != STUDIO_READONLY_BATTING && kind != STUDIO_READONLY_PITCHING) ||
        league_id < 0 || target < 0 || target > max)
        return;
    out->revision = view->revision;
    out->kind = kind;
    out->season = stats->season;
    out->league_id = league_id == 0 ? stats->league_id : league_id;
    out->outcome = STUDIO_COMPARE_UNSCALED;
    for (uint32_t i = 0; i < stats->line_count; i++) {
        if (stats->lines[i].league_id != out->league_id)
            continue;
        if (stats->lines[i].status != STUDIO_READONLY_LINE_OK) {
            out->outcome = STUDIO_COMPARE_BAD_LEAGUE;
            return;
        }
        memcpy(out->league_name, stats->lines[i].league_name, sizeof out->league_name);
    }
    for (uint32_t i = 0; i < 2; i++)
        add_up(stats, i, kind, out->league_id, &out->sides[i]);
    if (out->sides[0].state != STUDIO_RECORD_OK ||
        out->sides[1].state != STUDIO_RECORD_OK)
        return;
    if (target == 0) {
        const int32_t a = out->sides[0].counts[sample_of(kind)];
        const int32_t b = out->sides[1].counts[sample_of(kind)];
        target = a < b ? a : b;
    }
    out->target = target;
    out->outcome = STUDIO_COMPARE_SCALED;
    for (int i = 0; i < 2; i++)
        scale(kind, target, &out->sides[i]);
}

bool studio_compare_is_current(const StudioComparison *comparison,
                               const StudioStatsView *view)
{
    return comparison->revision != 0 && comparison->revision == view->revision;
}

int32_t studio_compare_parse_innings(const char *text)
{
    int32_t innings = 0, digits = 0, outs = 0;
    for (; *text >= '0' && *text <= '9' && digits < 5; text++, digits++)
        innings = innings * 10 + (*text - '0');
    if (digits > 0 && *text == '.') {
        if (text[1] < '0' || text[1] > '2')
            return 0;
        outs = text[1] - '0';
        text += 2;
    }
    if (digits == 0 || *text != '\0' || innings * 3 + outs > STUDIO_COMPARE_MAX_OUTS)
        return 0;
    return innings * 3 + outs;
}
