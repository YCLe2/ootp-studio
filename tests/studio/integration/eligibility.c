/*
 * Offline regression for the eligibility policy. Build from the project root:
 * clang -std=c11 -Wall -Wextra -Werror -pedantic -Isrc \
 *     tests/studio/integration/eligibility.c -o eligibility_test
 */
#include "studio/shared/connection/eligibility.h"

#include <stdio.h>

enum { FIELD_COUNT = 7 };

typedef struct {
    const char *name;
    int fields[FIELD_COUNT]; /* build, session, save, team, parent, start, league */
    StudioEligibilityDecision expected;
} Case;

static StudioEligibilityInput make_input(const int fields[FIELD_COUNT])
{
    StudioEligibilityInput input;
    input.build = (StudioBuildEvidence)fields[0];
    input.session = (StudioSessionEvidence)fields[1];
    input.save = (StudioSaveEvidence)fields[2];
    input.team = (StudioTeamEvidence)fields[3];
    input.parent = (StudioParentEvidence)fields[4];
    input.start = (StudioStartEvidence)fields[5];
    input.league = (StudioLeagueEvidence)fields[6];
    return input;
}

/* Short names for accepted values. TEAM and AFFILIATE are both accepted teams. */
#define BUILD STUDIO_BUILD_CONFIRMED
#define SESSION STUDIO_SESSION_OFFLINE_SINGLE_PLAYER
#define SAVE STUDIO_SAVE_LOADED
#define TEAM STUDIO_TEAM_MLB_CLUB
#define AFFILIATE STUDIO_TEAM_MLB_AFFILIATE
#define PARENT STUDIO_PARENT_CONFIRMED_MLB
#define START STUDIO_START_MODERN_STANDARD
#define LEAGUE STUDIO_LEAGUE_MODERN_MLB
#define OLD_START STUDIO_START_HISTORICAL
#define OLD_LEAGUE STUDIO_LEAGUE_HISTORICAL_MLB
#define DENIED(field) STUDIO_ELIGIBILITY_DENIED_##field

static const Case cases[] = {
    {"modern MLB club", {BUILD, SESSION, SAVE, TEAM, PARENT, START, LEAGUE}, STUDIO_ELIGIBILITY_ALLOWED},
    {"all unknown", {0, 0, 0, 0, 0, 0, 0}, DENIED(BUILD)},

    {"unknown build", {0, SESSION, SAVE, TEAM, PARENT, START, LEAGUE}, DENIED(BUILD)},
    {"unsupported build", {STUDIO_BUILD_UNSUPPORTED, SESSION, SAVE, TEAM, PARENT, START, LEAGUE}, DENIED(BUILD)},
    {"invalid build", {99, SESSION, SAVE, TEAM, PARENT, START, LEAGUE}, DENIED(BUILD)},

    {"unknown session", {BUILD, 0, SAVE, TEAM, PARENT, START, LEAGUE}, DENIED(SESSION)},
    {"online session", {BUILD, STUDIO_SESSION_ONLINE, SAVE, TEAM, PARENT, START, LEAGUE}, DENIED(SESSION)},
    {"invalid session", {BUILD, 99, SAVE, TEAM, PARENT, START, LEAGUE}, DENIED(SESSION)},

    {"unknown save", {BUILD, SESSION, 0, TEAM, PARENT, START, LEAGUE}, DENIED(SAVE)},
    {"save not loaded", {BUILD, SESSION, STUDIO_SAVE_NOT_LOADED, TEAM, PARENT, START, LEAGUE}, DENIED(SAVE)},
    {"invalid save", {BUILD, SESSION, 99, TEAM, PARENT, START, LEAGUE}, DENIED(SAVE)},

    {"unknown team", {BUILD, SESSION, SAVE, 0, PARENT, START, LEAGUE}, DENIED(TEAM)},
    {"invalid team", {BUILD, SESSION, SAVE, STUDIO_TEAM_INVALID, PARENT, START, LEAGUE}, DENIED(TEAM)},
    {"standalone minor team", {BUILD, SESSION, SAVE, STUDIO_TEAM_STANDALONE_MINOR, PARENT, START, LEAGUE}, DENIED(TEAM)},
    {"invalid team value", {BUILD, SESSION, SAVE, 99, PARENT, START, LEAGUE}, DENIED(TEAM)},

    /* A managed affiliate passes or fails on the same terms as an MLB club. */
    {"affiliate with MLB parent", {BUILD, SESSION, SAVE, AFFILIATE, PARENT, START, LEAGUE}, STUDIO_ELIGIBILITY_ALLOWED},
    {"affiliate without MLB parent", {BUILD, SESSION, SAVE, AFFILIATE, STUDIO_PARENT_NOT_MLB, START, LEAGUE}, DENIED(PARENT)},
    {"affiliate with unknown parent", {BUILD, SESSION, SAVE, AFFILIATE, 0, START, LEAGUE}, DENIED(PARENT)},
    {"affiliate with historical start, modern league", {BUILD, SESSION, SAVE, AFFILIATE, PARENT, OLD_START, LEAGUE}, DENIED(LEAGUE)},
    {"affiliate with modern start, historical league", {BUILD, SESSION, SAVE, AFFILIATE, PARENT, START, OLD_LEAGUE}, DENIED(LEAGUE)},
    {"affiliate in standalone minor league", {BUILD, SESSION, SAVE, AFFILIATE, PARENT, START, STUDIO_LEAGUE_STANDALONE_MINOR}, DENIED(LEAGUE)},
    {"affiliate in non-MLB league", {BUILD, SESSION, SAVE, AFFILIATE, PARENT, START, STUDIO_LEAGUE_OTHER}, DENIED(LEAGUE)},

    {"unknown parent", {BUILD, SESSION, SAVE, TEAM, 0, START, LEAGUE}, DENIED(PARENT)},
    {"non-MLB parent", {BUILD, SESSION, SAVE, TEAM, STUDIO_PARENT_NOT_MLB, START, LEAGUE}, DENIED(PARENT)},
    {"invalid parent", {BUILD, SESSION, SAVE, TEAM, 99, START, LEAGUE}, DENIED(PARENT)},

    {"unknown start", {BUILD, SESSION, SAVE, TEAM, PARENT, 0, LEAGUE}, DENIED(START)},
    {"historical start, modern league", {BUILD, SESSION, SAVE, TEAM, PARENT, OLD_START, LEAGUE}, DENIED(LEAGUE)},
    {"fantasy start", {BUILD, SESSION, SAVE, TEAM, PARENT, STUDIO_START_FANTASY, LEAGUE}, DENIED(START)},
    {"custom start", {BUILD, SESSION, SAVE, TEAM, PARENT, STUDIO_START_CUSTOM, LEAGUE}, DENIED(START)},
    {"invalid start", {BUILD, SESSION, SAVE, TEAM, PARENT, 99, LEAGUE}, DENIED(START)},

    {"unknown league", {BUILD, SESSION, SAVE, TEAM, PARENT, START, 0}, DENIED(LEAGUE)},
    {"modern start, historical league", {BUILD, SESSION, SAVE, TEAM, PARENT, START, OLD_LEAGUE}, DENIED(LEAGUE)},
    {"fictional league", {BUILD, SESSION, SAVE, TEAM, PARENT, START, STUDIO_LEAGUE_FICTIONAL}, DENIED(LEAGUE)},
    {"standalone minor league", {BUILD, SESSION, SAVE, TEAM, PARENT, START, STUDIO_LEAGUE_STANDALONE_MINOR}, DENIED(LEAGUE)},
    {"other league", {BUILD, SESSION, SAVE, TEAM, PARENT, START, STUDIO_LEAGUE_OTHER}, DENIED(LEAGUE)},
    {"invalid league", {BUILD, SESSION, SAVE, TEAM, PARENT, START, 99}, DENIED(LEAGUE)},

    /* Historical MLB passes only as a complete historical pair. */
    {"historical MLB club", {BUILD, SESSION, SAVE, TEAM, PARENT, OLD_START, OLD_LEAGUE}, STUDIO_ELIGIBILITY_ALLOWED},
    {"historical MLB affiliate", {BUILD, SESSION, SAVE, AFFILIATE, PARENT, OLD_START, OLD_LEAGUE}, STUDIO_ELIGIBILITY_ALLOWED},
    {"historical standalone team", {BUILD, SESSION, SAVE, STUDIO_TEAM_STANDALONE_MINOR, PARENT, OLD_START, OLD_LEAGUE}, DENIED(TEAM)},
    {"historical non-MLB parent", {BUILD, SESSION, SAVE, AFFILIATE, STUDIO_PARENT_NOT_MLB, OLD_START, OLD_LEAGUE}, DENIED(PARENT)},
    {"unknown start, historical league", {BUILD, SESSION, SAVE, TEAM, PARENT, 0, OLD_LEAGUE}, DENIED(START)},
    {"fantasy start, historical league", {BUILD, SESSION, SAVE, TEAM, PARENT, STUDIO_START_FANTASY, OLD_LEAGUE}, DENIED(START)},
    {"custom start, historical league", {BUILD, SESSION, SAVE, TEAM, PARENT, STUDIO_START_CUSTOM, OLD_LEAGUE}, DENIED(START)},
    {"historical start, unknown league", {BUILD, SESSION, SAVE, TEAM, PARENT, OLD_START, 0}, DENIED(LEAGUE)},
    {"historical start, fictional league", {BUILD, SESSION, SAVE, TEAM, PARENT, OLD_START, STUDIO_LEAGUE_FICTIONAL}, DENIED(LEAGUE)},
    {"historical start, standalone league", {BUILD, SESSION, SAVE, TEAM, PARENT, OLD_START, STUDIO_LEAGUE_STANDALONE_MINOR}, DENIED(LEAGUE)},
    {"historical start, other league", {BUILD, SESSION, SAVE, TEAM, PARENT, OLD_START, STUDIO_LEAGUE_OTHER}, DENIED(LEAGUE)},
};

static int failures;

static void check(bool condition, const char *name)
{
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", name);
        ++failures;
    }
}

int main(void)
{
    const StudioEligibilityInput zero = {0};
    unsigned long allowed_count = 0;

    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; ++i) {
        const StudioEligibilityInput input = make_input(cases[i].fields);
        const StudioEligibilityDecision actual = studio_eligibility_evaluate(&input);
        check(actual == cases[i].expected, cases[i].name);
        check(studio_eligibility_is_allowed(actual) ==
                  (cases[i].expected == STUDIO_ELIGIBILITY_ALLOWED),
              cases[i].name);
    }

    check(studio_eligibility_evaluate(NULL) == STUDIO_ELIGIBILITY_DENIED_INPUT, "null input");
    check(!studio_eligibility_is_allowed(studio_eligibility_evaluate(&zero)), "zero input");
    check(!studio_eligibility_is_allowed((StudioEligibilityDecision)0), "zero decision");
    check(!studio_eligibility_is_allowed((StudioEligibilityDecision)99), "invalid decision");

    /* Every combination of -1..6 per field. The table names the four that pass:
     * club or affiliate, each with a modern or a historical pair. */
    for (unsigned long n = 0; n < (1UL << (3 * FIELD_COUNT)); ++n) {
        int fields[FIELD_COUNT];
        for (int i = 0; i < FIELD_COUNT; ++i)
            fields[i] = (int)((n >> (3 * i)) & 7UL) - 1;
        const StudioEligibilityInput input = make_input(fields);
        if (studio_eligibility_is_allowed(studio_eligibility_evaluate(&input)))
            ++allowed_count;
    }
    check(allowed_count == 4, "exactly four allowed combinations");

    if (failures != 0) {
        fprintf(stderr, "%d eligibility check(s) failed\n", failures);
        return 1;
    }
    puts("eligibility: all checks passed");
    return 0;
}
