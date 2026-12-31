#ifndef STUDIO_SHARED_CONNECTION_ELIGIBILITY_H
#define STUDIO_SHARED_CONNECTION_ELIGIBILITY_H

#include <stdbool.h>
#include <stddef.h>

/*
 * Single-player eligibility policy, shared by Assistant and Editor. Every
 * league is supported except the KBO. How the save was started does not matter.
 *
 * Callers supply evidence, never guesses: leave a field UNKNOWN (zero) unless
 * it was positively confirmed. Eligibility is only a precondition; it never
 * grants edit permission.
 */

typedef enum {
    STUDIO_BUILD_UNKNOWN = 0,
    STUDIO_BUILD_CONFIRMED,
    STUDIO_BUILD_UNSUPPORTED
} StudioBuildEvidence;

typedef enum {
    STUDIO_SESSION_UNKNOWN = 0,
    STUDIO_SESSION_OFFLINE_SINGLE_PLAYER,
    STUDIO_SESSION_ONLINE
} StudioSessionEvidence;

typedef enum {
    STUDIO_SAVE_UNKNOWN = 0,
    STUDIO_SAVE_LOADED,
    STUDIO_SAVE_NOT_LOADED
} StudioSaveEvidence;

/* The team managed in this session: a club without a parent, or its affiliate. */
typedef enum {
    STUDIO_TEAM_UNKNOWN = 0,
    STUDIO_TEAM_CLUB,
    STUDIO_TEAM_AFFILIATE,
    STUDIO_TEAM_INVALID
} StudioTeamEvidence;

/*
 * The league of the managed club, or of the club above a managed affiliate.
 * UNKNOWN means it could not be read, so the KBO was not ruled out.
 */
typedef enum {
    STUDIO_LEAGUE_UNKNOWN = 0,
    STUDIO_LEAGUE_SUPPORTED,
    STUDIO_LEAGUE_KBO
} StudioLeagueEvidence;

typedef struct {
    StudioBuildEvidence build;
    StudioSessionEvidence session;
    StudioSaveEvidence save;
    StudioTeamEvidence team;
    StudioLeagueEvidence league;
} StudioEligibilityInput;

/* Zero is a denial, so a zeroed decision also fails closed. */
typedef enum {
    STUDIO_ELIGIBILITY_DENIED_INPUT = 0,
    STUDIO_ELIGIBILITY_ALLOWED,
    STUDIO_ELIGIBILITY_DENIED_BUILD,
    STUDIO_ELIGIBILITY_DENIED_SESSION,
    STUDIO_ELIGIBILITY_DENIED_SAVE,
    STUDIO_ELIGIBILITY_DENIED_TEAM,
    STUDIO_ELIGIBILITY_DENIED_LEAGUE
} StudioEligibilityDecision;

/* Returns the first failed requirement. Only exact accepted values pass. */
static inline StudioEligibilityDecision
studio_eligibility_evaluate(const StudioEligibilityInput *input)
{
    if (input == NULL)
        return STUDIO_ELIGIBILITY_DENIED_INPUT;
    if (input->build != STUDIO_BUILD_CONFIRMED)
        return STUDIO_ELIGIBILITY_DENIED_BUILD;
    if (input->session != STUDIO_SESSION_OFFLINE_SINGLE_PLAYER)
        return STUDIO_ELIGIBILITY_DENIED_SESSION;
    if (input->save != STUDIO_SAVE_LOADED)
        return STUDIO_ELIGIBILITY_DENIED_SAVE;
    if (input->team != STUDIO_TEAM_CLUB &&
        input->team != STUDIO_TEAM_AFFILIATE)
        return STUDIO_ELIGIBILITY_DENIED_TEAM;
    if (input->league != STUDIO_LEAGUE_SUPPORTED)
        return STUDIO_ELIGIBILITY_DENIED_LEAGUE;
    return STUDIO_ELIGIBILITY_ALLOWED;
}

/* Single gate for Assistant and Editor. Editing needs separate permission. */
static inline bool
studio_eligibility_is_allowed(StudioEligibilityDecision decision)
{
    return decision == STUDIO_ELIGIBILITY_ALLOWED;
}

#endif
