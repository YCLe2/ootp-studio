/*
 * Offline regression for the eligibility policy. Build from the project root:
 * clang -std=c11 -Wall -Wextra -Werror -pedantic -Isrc \
 *     tests/studio/integration/eligibility.c -o eligibility_test
 */
#include "studio/shared/connection/eligibility.h"

#include <stdio.h>

enum { FIELD_COUNT = 5 };

typedef struct {
    const char *name;
    int fields[FIELD_COUNT]; /* build, session, save, team, league */
    StudioEligibilityDecision expected;
} Case;

static StudioEligibilityInput make_input(const int fields[FIELD_COUNT])
{
    StudioEligibilityInput input;
    input.build = (StudioBuildEvidence)fields[0];
    input.session = (StudioSessionEvidence)fields[1];
    input.save = (StudioSaveEvidence)fields[2];
    input.team = (StudioTeamEvidence)fields[3];
    input.league = (StudioLeagueEvidence)fields[4];
    return input;
}

/* Short names for accepted values. TEAM and AFFILIATE are both accepted teams. */
#define BUILD STUDIO_BUILD_CONFIRMED
#define SESSION STUDIO_SESSION_OFFLINE_SINGLE_PLAYER
#define SAVE STUDIO_SAVE_LOADED
#define TEAM STUDIO_TEAM_CLUB
#define AFFILIATE STUDIO_TEAM_AFFILIATE
#define LEAGUE STUDIO_LEAGUE_SUPPORTED
#define DENIED(field) STUDIO_ELIGIBILITY_DENIED_##field

static const Case cases[] = {
    {"club", {BUILD, SESSION, SAVE, TEAM, LEAGUE}, STUDIO_ELIGIBILITY_ALLOWED},
    {"affiliate", {BUILD, SESSION, SAVE, AFFILIATE, LEAGUE}, STUDIO_ELIGIBILITY_ALLOWED},
    {"all unknown", {0, 0, 0, 0, 0}, DENIED(BUILD)},

    {"unknown build", {0, SESSION, SAVE, TEAM, LEAGUE}, DENIED(BUILD)},
    {"unsupported build", {STUDIO_BUILD_UNSUPPORTED, SESSION, SAVE, TEAM, LEAGUE}, DENIED(BUILD)},
    {"invalid build", {99, SESSION, SAVE, TEAM, LEAGUE}, DENIED(BUILD)},

    {"unknown session", {BUILD, 0, SAVE, TEAM, LEAGUE}, DENIED(SESSION)},
    {"online session", {BUILD, STUDIO_SESSION_ONLINE, SAVE, TEAM, LEAGUE}, DENIED(SESSION)},
    {"invalid session", {BUILD, 99, SAVE, TEAM, LEAGUE}, DENIED(SESSION)},

    {"unknown save", {BUILD, SESSION, 0, TEAM, LEAGUE}, DENIED(SAVE)},
    {"save not loaded", {BUILD, SESSION, STUDIO_SAVE_NOT_LOADED, TEAM, LEAGUE}, DENIED(SAVE)},
    {"invalid save", {BUILD, SESSION, 99, TEAM, LEAGUE}, DENIED(SAVE)},

    {"unknown team", {BUILD, SESSION, SAVE, 0, LEAGUE}, DENIED(TEAM)},
    {"invalid team", {BUILD, SESSION, SAVE, STUDIO_TEAM_INVALID, LEAGUE}, DENIED(TEAM)},
    {"invalid team value", {BUILD, SESSION, SAVE, 99, LEAGUE}, DENIED(TEAM)},

    {"unknown league", {BUILD, SESSION, SAVE, TEAM, 0}, DENIED(LEAGUE)},
    {"invalid league", {BUILD, SESSION, SAVE, TEAM, 99}, DENIED(LEAGUE)},
    {"KBO club", {BUILD, SESSION, SAVE, TEAM, STUDIO_LEAGUE_KBO}, DENIED(LEAGUE)},
    {"KBO affiliate", {BUILD, SESSION, SAVE, AFFILIATE, STUDIO_LEAGUE_KBO}, DENIED(LEAGUE)},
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

    /* Every combination of -1..6 per field. Only a club or an
     * affiliate in a supported league passes. */
    for (unsigned long n = 0; n < (1UL << (3 * FIELD_COUNT)); ++n) {
        int fields[FIELD_COUNT];
        for (int i = 0; i < FIELD_COUNT; ++i)
            fields[i] = (int)((n >> (3 * i)) & 7UL) - 1;
        const StudioEligibilityInput input = make_input(fields);
        if (studio_eligibility_is_allowed(studio_eligibility_evaluate(&input)))
            ++allowed_count;
    }
    check(allowed_count == 2, "exactly two allowed combinations");

    if (failures != 0) {
        fprintf(stderr, "%d eligibility check(s) failed\n", failures);
        return 1;
    }
    puts("eligibility: all checks passed");
    return 0;
}
