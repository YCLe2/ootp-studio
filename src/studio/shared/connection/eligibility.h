#ifndef STUDIO_SHARED_CONNECTION_ELIGIBILITY_H
#define STUDIO_SHARED_CONNECTION_ELIGIBILITY_H

#include <stdbool.h>
#include <stddef.h>

/*
 * MLB single-player eligibility policy, shared by Assistant and Editor. A modern
 * standard start needs modern MLB; a historical start needs historical MLB.
 *
 * Callers supply evidence, never guesses: leave a field UNKNOWN (zero) unless
 * it was positively confirmed. Do not derive evidence from dates or names.
 * Eligibility is only a precondition; it never grants edit permission.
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

/*
 * The team managed in this session. An MLB club and a directly managed MLB
 * affiliate are accepted equally; both must also meet the same parent, start
 * and league requirements. Standalone minor-league teams are always denied.
 */
typedef enum {
    STUDIO_TEAM_UNKNOWN = 0,
    STUDIO_TEAM_MLB_CLUB,
    STUDIO_TEAM_MLB_AFFILIATE,
    STUDIO_TEAM_STANDALONE_MINOR,
    STUDIO_TEAM_INVALID
} StudioTeamEvidence;

/* Top-level parent organization of the managed club or affiliate. */
typedef enum {
    STUDIO_PARENT_UNKNOWN = 0,
    STUDIO_PARENT_CONFIRMED_MLB,
    STUDIO_PARENT_NOT_MLB
} StudioParentEvidence;

/* How the save was created. This never changes as the save is played on. */
typedef enum {
    STUDIO_START_UNKNOWN = 0,
    STUDIO_START_MODERN_STANDARD,
    STUDIO_START_HISTORICAL,
    STUDIO_START_FANTASY,
    STUDIO_START_CUSTOM
} StudioStartEvidence;

/*
 * What the save's top-level league actually is, regardless of its name. For a
 * managed affiliate this is still MLB, not the minor league it plays in.
 */
typedef enum {
    STUDIO_LEAGUE_UNKNOWN = 0,
    STUDIO_LEAGUE_MODERN_MLB,
    STUDIO_LEAGUE_HISTORICAL_MLB,
    STUDIO_LEAGUE_FICTIONAL,
    STUDIO_LEAGUE_STANDALONE_MINOR,
    STUDIO_LEAGUE_OTHER
} StudioLeagueEvidence;

typedef struct {
    StudioBuildEvidence build;
    StudioSessionEvidence session;
    StudioSaveEvidence save;
    StudioTeamEvidence team;
    StudioParentEvidence parent;
    StudioStartEvidence start;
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
    STUDIO_ELIGIBILITY_DENIED_PARENT,
    STUDIO_ELIGIBILITY_DENIED_START,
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
    if (input->team != STUDIO_TEAM_MLB_CLUB &&
        input->team != STUDIO_TEAM_MLB_AFFILIATE)
        return STUDIO_ELIGIBILITY_DENIED_TEAM;
    if (input->parent != STUDIO_PARENT_CONFIRMED_MLB)
        return STUDIO_ELIGIBILITY_DENIED_PARENT;
    if (input->start != STUDIO_START_MODERN_STANDARD &&
        input->start != STUDIO_START_HISTORICAL)
        return STUDIO_ELIGIBILITY_DENIED_START;
    /* The league must be the one that belongs to the start. */
    if (input->league != (input->start == STUDIO_START_HISTORICAL
                              ? STUDIO_LEAGUE_HISTORICAL_MLB
                              : STUDIO_LEAGUE_MODERN_MLB))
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
