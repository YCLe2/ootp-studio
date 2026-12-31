/* Offline only: invented lines, no game. The A numbers are those of cases.csv. */
#include "studio/assistant/players/compare.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #condition); \
            exit(1); \
        } \
    } while (0)

enum { MLB = 203, AAA = 204, KBO = 300, CLUB = 1, OTHER = 3 };
#define BAT STUDIO_READONLY_BATTING
#define PITCH STUDIO_READONLY_PITCHING

static StudioStatsView view;
static StudioComparison result;

static void reset(void)
{
    memset(&view, 0, sizeof view);
    view.revision = view.last_revision = 9;
    view.stats.league_id = MLB;
    view.stats.current_season = view.stats.season = 2026;
    view.stats.player_count = 2;
    view.stats.players[0].player_id = 101;
    view.stats.players[1].player_id = 102;
}

static int32_t *add(uint32_t player, int32_t kind, int32_t league_id, int32_t team_id,
                    const int32_t *counts)
{
    const uint32_t i = view.stats.line_count++;
    view.stats.lines[i].player = player;
    view.stats.lines[i].kind = kind;
    view.stats.lines[i].league_id = league_id;
    view.stats.lines[i].team_id = team_id;
    view.stats.lines[i].status = league_id == KBO ? STUDIO_READONLY_LINE_EXCLUDED
                                                   : STUDIO_READONLY_LINE_OK;
    if (league_id != KBO)
        strlcpy(view.stats.lines[i].league_name, league_id == MLB ? "MLB" : "IL", 64);
    if (league_id != KBO)
        memcpy(view.stats.lines[i].counts, counts, sizeof view.stats.lines[i].counts);
    return view.stats.lines[i].counts;
}

static void compare(StudioReadonlyKind kind, int32_t league, int32_t target)
{
    studio_compare(&view, kind, league, target, &result);
}

static bool near(double a, double b) { return fabs(a - b) < 1e-9; }

/* G PA AB H 2B 3B HR BB SO HBP SF */
static const int32_t regular[12] = {150, 600, 520, 156, 30, 2, 25, 65, 120, 8, 7};
static const int32_t bench[12] = {40, 100, 90, 27, 5, 0, 3, 8, 20, 1, 1};
static const int32_t zeros[12] = {0};
/* G GS OUTS H HR BB SO HBP ER */
static const int32_t starter[12] = {30, 30, 540, 160, 20, 45, 190, 6, 70};
static const int32_t reliever[12] = {50, 0, 100, 28, 3, 12, 41, 2, 11};

static void test_batting(void)
{
    reset();
    add(0, BAT, MLB, CLUB, regular);
    add(1, BAT, MLB, CLUB, bench);
    compare(BAT, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_SCALED && result.target == 100); /* A12 */
    CHECK(result.revision == 9 && result.season == 2026 && result.league_id == MLB);
    CHECK(strcmp(result.league_name, "MLB") == 0);
    const StudioCompareSide *a = &result.sides[0], *b = &result.sides[1];
    CHECK(a->state == STUDIO_RECORD_OK && a->player_id == 101 && b->player_id == 102);
    CHECK(near(a->rates[STUDIO_BATTING_AVG], 0.3));
    CHECK(near(a->rates[STUDIO_BATTING_OBP], 229.0 / 600));
    CHECK(near(a->rates[STUDIO_BATTING_SLG], (156 + 30 + 4 + 75) / 520.0));
    CHECK(near(a->rates[STUDIO_BATTING_OPS], 229.0 / 600 + 265 / 520.0));
    CHECK(near(a->rates[STUDIO_BATTING_BABIP], 131.0 / 382));
    CHECK(near(a->rates[STUDIO_BATTING_BB_RATE], 65 / 600.0));
    CHECK(near(a->rates[STUDIO_BATTING_SO_RATE], 0.2));
    CHECK(near(a->factor, 1 / 6.0) && !a->enlarged && !b->enlarged);
    CHECK(near(a->scaled[STUDIO_BATTING_H], 26) && near(b->scaled[STUDIO_BATTING_H], 27));
    CHECK(isnan(a->scaled[STUDIO_BATTING_G]) && a->counts[STUDIO_BATTING_G] == 150);

    compare(BAT, 0, 600); /* A11 */
    CHECK(result.target == 600 && near(b->factor, 6) && b->enlarged);
    CHECK(!a->enlarged && near(b->scaled[STUDIO_BATTING_HR], 18));
    CHECK(b->counts[STUDIO_BATTING_HR] == 3 && near(b->rates[STUDIO_BATTING_AVG], 0.3));

    /* The order does not matter, and the same player twice is equal: A01. */
    memset(&view.stats.lines[1].counts, 0, sizeof view.stats.lines[1].counts);
    memcpy(view.stats.lines[1].counts, regular, sizeof regular);
    view.stats.players[1].player_id = 101;
    compare(BAT, 0, 0);
    CHECK(memcmp(a, b, sizeof *a) == 0 && near(a->factor, 1));
}

static void test_leagues(void)
{
    reset();
    add(0, BAT, MLB, CLUB, bench);
    add(0, BAT, MLB, OTHER, bench); /* traded */
    add(0, BAT, MLB, CLUB, bench);  /* and back */
    add(0, BAT, AAA, 55, regular);
    add(1, BAT, MLB, CLUB, regular);
    compare(BAT, 0, 0);
    CHECK(result.sides[0].counts[STUDIO_BATTING_PA] == 300);
    CHECK(result.sides[0].line_count == 3 && result.target == 300);
    compare(BAT, AAA, 0);
    CHECK(result.outcome == STUDIO_COMPARE_UNSCALED && result.league_id == AAA);
    CHECK(result.sides[0].state == STUDIO_RECORD_OK);
    CHECK(result.sides[1].state == STUDIO_RECORD_NONE);
    add(0, BAT, KBO, 70, regular);
    compare(BAT, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_SCALED);
    compare(BAT, KBO, 0);
    CHECK(result.outcome == STUDIO_COMPARE_BAD_LEAGUE);
    CHECK(result.sides[0].counts[STUDIO_BATTING_PA] == 0);
}

static void test_states(void)
{
    reset(); /* A10 */
    add(1, BAT, MLB, CLUB, zeros)[STUDIO_BATTING_G] = 4;
    compare(BAT, 0, 300);
    CHECK(result.outcome == STUDIO_COMPARE_UNSCALED && result.target == 0);
    CHECK(result.sides[0].state == STUDIO_RECORD_NONE);
    CHECK(result.sides[1].state == STUDIO_RECORD_UNUSED);
    CHECK(result.sides[1].counts[STUDIO_BATTING_G] == 4);
    for (int i = 0; i < 2; i++) {
        CHECK(isnan(result.sides[i].rates[STUDIO_BATTING_AVG]));
        CHECK(isnan(result.sides[i].rates[STUDIO_BATTING_BB_RATE]));
        CHECK(isnan(result.sides[i].scaled[STUDIO_BATTING_H]));
    }

    reset(); /* A08: never in part, whatever the order */
    add(0, BAT, MLB, 0, bench);
    add(0, BAT, MLB, CLUB, bench);
    add(1, BAT, MLB, CLUB, regular);
    compare(BAT, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_UNSCALED);
    CHECK(result.sides[0].state == STUDIO_RECORD_UNKNOWN_TEAM);
    CHECK(result.sides[0].counts[STUDIO_BATTING_PA] == 0);
    CHECK(result.sides[1].state == STUDIO_RECORD_OK && result.sides[1].factor == 0);

    static const struct { StudioReadonlyKind kind; int at; int32_t value; } bad[] = {
        {BAT, STUDIO_BATTING_H, 521}, /* A15 */
        {BAT, STUDIO_BATTING_SO, 521},
        {BAT, STUDIO_BATTING_SO, 365}, /* 156 hits, and 364 other at-bats */
        {BAT, STUDIO_BATTING_2B, 130},
        {BAT, STUDIO_BATTING_PA, 599}, {BAT, STUDIO_BATTING_BB, -1},
        {BAT, STUDIO_BATTING_G, 100001}, {PITCH, STUDIO_PITCHING_HR, 161},
        {PITCH, STUDIO_PITCHING_GS, 31}, {PITCH, STUDIO_PITCHING_OUTS, -1}};
    for (size_t i = 0; i < sizeof bad / sizeof bad[0]; i++) {
        const int32_t *good = bad[i].kind == BAT ? regular : starter;
        reset();
        add(0, bad[i].kind, MLB, CLUB, good);
        add(0, bad[i].kind, MLB, CLUB, good)[bad[i].at] = bad[i].value;
        add(0, bad[i].kind, MLB, 0, good);
        add(1, bad[i].kind, MLB, CLUB, good);
        compare(bad[i].kind, 0, 0);
        CHECK(result.sides[0].state == STUDIO_RECORD_DAMAGED);
        CHECK(result.outcome == STUDIO_COMPARE_UNSCALED);
        CHECK(result.sides[0].counts[0] == 0 && isnan(result.sides[0].rates[0]));
        CHECK(result.sides[1].state == STUDIO_RECORD_OK);
    }
}

static void test_pitching(void)
{
    reset(); /* A17 */
    add(0, PITCH, MLB, CLUB, starter);
    add(1, PITCH, MLB, CLUB, reliever);
    compare(PITCH, 0, 0);
    const StudioCompareSide *a = &result.sides[0], *b = &result.sides[1];
    CHECK(result.outcome == STUDIO_COMPARE_SCALED && result.target == 100); /* A13 */
    CHECK(a->counts[STUDIO_PITCHING_GS] == 30 && b->counts[STUDIO_PITCHING_GS] == 0);
    CHECK(near(a->rates[STUDIO_PITCHING_ERA], 3.5));
    CHECK(near(b->rates[STUDIO_PITCHING_ERA], 27 * 11 / 100.0));
    CHECK(near(b->rates[STUDIO_PITCHING_WHIP], 1.2));
    CHECK(near(a->rates[STUDIO_PITCHING_SO9], 9.5));
    CHECK(near(a->rates[STUDIO_PITCHING_BB9], 2.25));
    CHECK(near(a->rates[STUDIO_PITCHING_HR9], 1));
    CHECK(near(a->scaled[STUDIO_PITCHING_OUTS], 100));
    CHECK(isnan(b->scaled[STUDIO_PITCHING_G]) && isnan(b->scaled[STUDIO_PITCHING_GS]));
    compare(PITCH, 0, 540);
    CHECK(near(b->factor, 5.4) && b->enlarged);

    reset(); /* Runs without an out: the ERA is not zero, it is nothing. */
    int32_t *c = add(0, PITCH, MLB, CLUB, zeros);
    c[STUDIO_PITCHING_G] = 1;
    c[STUDIO_PITCHING_ER] = c[STUDIO_PITCHING_H] = 3;
    compare(PITCH, 0, 0);
    CHECK(result.sides[0].state == STUDIO_RECORD_UNUSED);
    CHECK(result.sides[0].counts[STUDIO_PITCHING_ER] == 3);
    CHECK(isnan(result.sides[0].rates[STUDIO_PITCHING_ERA]));
    CHECK(isnan(result.sides[0].rates[STUDIO_PITCHING_HR9]));
}

/* A21 and A22: by what was really played, not by the target. */
static void test_small_samples(void)
{
    static const struct { StudioReadonlyKind kind; int32_t sample; bool small; } cases[] = {
        {BAT, 1, true}, {BAT, 99, true}, {BAT, 100, false}, {BAT, 101, false},
        {PITCH, 1, true}, {PITCH, 89, true}, {PITCH, 90, false}, {PITCH, 91, false}};
    CHECK(STUDIO_COMPARE_MIN_PA == 100 && STUDIO_COMPARE_MIN_OUTS == 90);
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        const bool batting = cases[i].kind == BAT;
        const int field = batting ? STUDIO_BATTING_PA : STUDIO_PITCHING_OUTS;
        reset();
        add(0, cases[i].kind, MLB, CLUB, zeros)[field] = cases[i].sample;
        add(1, cases[i].kind, MLB, CLUB, batting ? regular : starter);
        const int32_t targets[] = {0, 1, 600};
        for (int t = 0; t < 3; t++) {
            compare(cases[i].kind, 0, targets[t]);
            CHECK(result.outcome == STUDIO_COMPARE_SCALED);
            CHECK(result.sides[0].small_sample == cases[i].small);
            CHECK(!result.sides[1].small_sample);
            CHECK(result.sides[0].enlarged == (targets[t] > cases[i].sample));
            CHECK(result.sides[0].counts[field] == cases[i].sample);
        }
    }

    reset(); /* Two clubs together are enough; one of them would not be. */
    add(0, BAT, MLB, CLUB, zeros)[STUDIO_BATTING_PA] = 60;
    add(0, BAT, MLB, OTHER, zeros)[STUDIO_BATTING_PA] = 40;
    add(1, BAT, MLB, CLUB, zeros)[STUDIO_BATTING_G] = 1; /* nothing to judge */
    compare(BAT, 0, 0);
    CHECK(!result.sides[0].small_sample);
    CHECK(result.sides[1].state == STUDIO_RECORD_UNUSED && !result.sides[1].small_sample);
    CHECK(result.outcome == STUDIO_COMPARE_UNSCALED);
}

/* A18: nothing but the record a bad line belongs to is held back. */
static void test_scope(void)
{
    reset();
    for (uint32_t i = 0; i < 2; i++) {
        add(i, BAT, MLB, CLUB, regular);
        add(i, BAT, AAA, CLUB, bench);
        add(i, PITCH, MLB, CLUB, starter);
    }
    view.stats.lines[0].counts[STUDIO_BATTING_H] = 521;
    compare(BAT, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_UNSCALED);
    CHECK(result.sides[0].state == STUDIO_RECORD_DAMAGED);
    CHECK(result.sides[1].state == STUDIO_RECORD_OK);
    CHECK(result.sides[1].counts[STUDIO_BATTING_H] == 156);
    CHECK(near(result.sides[1].rates[STUDIO_BATTING_AVG], 0.3));
    compare(BAT, AAA, 0);
    CHECK(result.outcome == STUDIO_COMPARE_SCALED);
    compare(PITCH, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_SCALED);

    /* As many hits and strikeouts as at-bats is possible. */
    reset();
    add(0, BAT, MLB, CLUB, regular)[STUDIO_BATTING_SO] = 364;
    add(1, BAT, MLB, CLUB, regular);
    compare(BAT, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_SCALED);
}

/* A05 and A09: the lines decide, not the position. */
static void test_two_way(void)
{
    reset();
    view.stats.players[0].position = 10;
    view.stats.players[1].position = 1;
    for (uint32_t i = 0; i < 2; i++) {
        add(i, BAT, MLB, CLUB, i ? bench : regular);
        add(i, PITCH, MLB, CLUB, i ? reliever : starter);
    }
    compare(BAT, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_SCALED && result.target == 100);
    CHECK(result.sides[0].counts[STUDIO_BATTING_PA] == 600);
    compare(PITCH, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_SCALED);
    CHECK(result.sides[0].counts[STUDIO_PITCHING_OUTS] == 540);
    const StudioComparison before = result;
    view.stats.players[0].position = 1;
    compare(PITCH, 0, 0);
    CHECK(memcmp(&before, &result, sizeof result) == 0);
}

static void test_input(void)
{
    static const struct { const char *text; int32_t outs; } innings[] = {
        {"33.1", 100}, {"0.2", 2}, {"150", 450}, {"2000", 6000}, {"2000.1", 0},
        {"33.3", 0}, {"33.", 0}, {".1", 0}, {"", 0}, {"-5", 0}, {"5 ", 0},
        {"33.10", 0}, {"99999999999", 0}, {"0", 0}};
    for (size_t i = 0; i < sizeof innings / sizeof innings[0]; i++)
        CHECK(studio_compare_parse_innings(innings[i].text) == innings[i].outs);
    CHECK(studio_compare_batting_presets[3] == 600);
    CHECK(studio_compare_pitching_presets[0] == 180);
    CHECK(studio_compare_pitching_presets[4] == 600);

    reset();
    add(0, BAT, MLB, CLUB, regular);
    add(1, BAT, MLB, CLUB, bench);
    compare(BAT, 0, STUDIO_COMPARE_MAX_PA);
    CHECK(result.outcome == STUDIO_COMPARE_SCALED);
    CHECK(studio_compare_is_current(&result, &view));
    view.revision++; /* A14 */
    CHECK(!studio_compare_is_current(&result, &view));
    compare(BAT, 0, STUDIO_COMPARE_MAX_PA + 1);
    CHECK(result.outcome == STUDIO_COMPARE_BAD_INPUT);
    compare(BAT, 0, -1);
    CHECK(result.outcome == STUDIO_COMPARE_BAD_INPUT);
    compare((StudioReadonlyKind)3, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_BAD_INPUT);
    compare(BAT, -1, 0);
    CHECK(result.outcome == STUDIO_COMPARE_BAD_INPUT);
    view.stats.player_count = 1;
    compare(BAT, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_BAD_INPUT);
    studio_stats_view_clear(&view);
    compare(BAT, 0, 0);
    CHECK(result.outcome == STUDIO_COMPARE_BAD_INPUT);
    CHECK(!studio_compare_is_current(&result, &view));
}

int main(void)
{
    test_batting();
    test_leagues();
    test_states();
    test_pitching();
    test_small_samples();
    test_scope();
    test_two_way();
    test_input();
    puts("studio player compare: ok");
    return 0;
}
