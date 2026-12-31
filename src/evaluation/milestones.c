#include "milestones.h"
#include <math.h>

bool milestone_next(MilestoneKind kind, int mark, int career, Milestone *out) {
    static const int round[] = { 10000, 5000, 2000, 1000, 500, 250, 100, 50, 25 };
    if (mark <= 0 || career <= 0) return false;
    bool few = kind == MS_HOMERS || kind == MS_STEALS, half = few || kind == MS_HITS;   // told from half the mark on; the others from their first step
    int want = mark / (kind == MS_HITS ? 4 : few ? 6 : 2), step = 25;
    for (int i = 0; i < 9; i++) if (want >= round[i]) { step = round[i]; break; }
    int within = mark / (kind == MS_STEALS ? 20 : 10) / 10 * 10; if (within < 10) within = 10;
    Milestone m = { .step = step, .next = career - career % step + step }; m.left = m.next - career; m.near = m.left < within; m.big = m.next >= mark;
    if (half && m.next < mark / 2) return false;
    *out = m; return true;
}
bool milestone_when(int left, double per_game, int games_left, int season_games, int *on, int *game) {
    if (left <= 0 || !(per_game > 0) || season_games <= 0) return false;
    double need = ceil(left / per_game - 1e-9); if (need > 100 * season_games) return false;
    int n = (int)need; if (n <= games_left) { *on = 0; *game = n; return true; }
    n -= games_left > 0 ? games_left : 0; *on = 1 + (n - 1) / season_games; *game = (n - 1) % season_games + 1; return true;
}
