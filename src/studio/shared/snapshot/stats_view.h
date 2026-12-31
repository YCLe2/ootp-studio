#ifndef STUDIO_SHARED_SNAPSHOT_STATS_VIEW_H
#define STUDIO_SHARED_SNAPSHOT_STATS_VIEW_H

#include "studio/shared/snapshot/team_view.h"

/*
 * The app's copy of the season lines of the players selected in a team view.
 *
 * Lines change when a game ends, while the date and the roster stay the same, so the
 * number of the team view does not tell. This one has a number of its own.
 *
 * It does no IO of its own and is not thread safe.
 */
typedef enum {
    STUDIO_STATS_VIEW_SAME = 0,
    STUDIO_STATS_VIEW_CHANGED,
    STUDIO_STATS_VIEW_EMPTY,       /* No players or no selection. */
    STUDIO_STATS_VIEW_REFUSED,     /* See code. */
    STUDIO_STATS_VIEW_DISCONNECTED
} StudioStatsViewChange;

/* Caller-owned; zero it before first use. Read, but change only through here. */
typedef struct {
    /* Changes whenever anything below does. Keep it with every result worked out from
     * the lines, and drop the result once it differs. Never reused. Zero: no lines. */
    uint64_t revision;
    uint64_t last_revision;
    StudioReadonlyCode code; /* Of the last refusal. */
    StudioReadonlyIdentity identity;
    StudioReadonlyStats stats;
} StudioStatsView;

/*
 * Asks for the lines of the selected players, seasons_back 0 or 1. Refresh the team
 * view first, and call both before a result is used and regularly while one is shown.
 * Anything but SAME and CHANGED leaves no lines.
 */
StudioStatsViewChange studio_stats_view_refresh(StudioStatsView *view,
                                                const StudioTeamView *team,
                                                uint32_t seasons_back,
                                                StudioTeamViewAsk ask, void *user);

void studio_stats_view_clear(StudioStatsView *view);

#endif
