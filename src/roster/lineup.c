#include "lineup.h"
#include <stdlib.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
// The starting nine (eight without the DH): every position filled by a different player, the
// assignment with the most WAR among all of them (exact: dynamic programming over which positions
// are taken). val[i * 9 + s] < -1e8: player i can't play slot s. Fills as many slots as it can first.
// Returns the slot of each player, -1 on the bench.
void pick_lineup(const double *val, int nh, int ns, int *slot_of) {
    int full = 1 << ns;
    double *dp = malloc(sizeof(double) * (size_t)full * 2);
    int8_t *pick = malloc((size_t)(nh > 0 ? nh : 1) * (size_t)full);
    for (int i = 0; i < nh; i++) slot_of[i] = -1;
    if (!dp || !pick) { free(dp); free(pick); return; }
    double *nx = dp + full;
    // a filled slot outweighs any WAR difference; lexicographic (count, WAR)
    const double FILL = 1e6;
    for (int m = 0; m < full; m++) dp[m] = m ? -INFINITY : 0;
    for (int i = 0; i < nh; i++) {
        for (int m = 0; m < full; m++) { nx[m] = dp[m]; pick[(size_t)i * full + m] = -1; }
        for (int m = 0; m < full; m++) {
            if (dp[m] == -INFINITY) continue;
            for (int s = 0; s < ns; s++) {
                if (m & (1 << s)) continue;
                double v = val[i * 9 + s]; if (v < -1e8) continue;
                int nm = m | (1 << s); double t = dp[m] + FILL + v;
                if (t > nx[nm]) { nx[nm] = t; pick[(size_t)i * full + nm] = (int8_t)s; }
            }
        }
        memcpy(dp, nx, sizeof(double) * full);
    }
    int best = 0; for (int m = 1; m < full; m++) if (dp[m] > dp[best]) best = m;
    for (int i = nh - 1, m = best; i >= 0 && m; i--) {
        int s = pick[(size_t)i * full + m];
        if (s >= 0) { slot_of[i] = s; m &= ~(1 << s); }
    }
    free(dp); free(pick);
}
