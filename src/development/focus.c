#include "focus.h"
#include "slots.h"
#include <math.h>

// Spread budget over n sliders: weight > 0 in proportion to weight, each at most SL_MAX; what is left
// evenly over the weight-0 sliders, lowest tier first. The parts always add up to budget.
static void focus_fill(const int *w, const int *tier, int n, int budget, int *out) {
    double share[32]; bool fixed[32] = { 0 }; int rem = budget; long tw = 0;
    for (int i = 0; i < n; i++) { out[i] = 0; share[i] = 0; if (w[i] > 0) tw += w[i]; }
    if (tw > 0) {
        double left = budget;
        for (;;) {                                   // water filling: cap, take out, share the rest again
            double s = 0; for (int i = 0; i < n; i++) if (w[i] > 0 && !fixed[i]) s += w[i];
            if (s <= 0) break;
            bool capped = false;
            for (int i = 0; i < n; i++) if (w[i] > 0 && !fixed[i] && left * w[i] / s > SL_MAX) {
                share[i] = SL_MAX; fixed[i] = true; left -= SL_MAX; capped = true;
            }
            if (capped) continue;
            for (int i = 0; i < n; i++) if (w[i] > 0 && !fixed[i]) share[i] = left * w[i] / s;
            break;
        }
        int used = 0; double total = 0;
        for (int i = 0; i < n; i++) { out[i] = (int)floor(share[i] + 1e-9); used += out[i]; total += share[i]; }
        int extra = (int)lround(total) - used;       // units lost to rounding down
        while (extra-- > 0) {                        // largest remainders first
            int bi = -1; double bf = -1;
            for (int i = 0; i < n; i++) if (w[i] > 0 && out[i] < SL_MAX && share[i] - out[i] > bf) { bf = share[i] - out[i]; bi = i; }
            if (bi < 0) break;
            out[bi]++; share[bi] = out[bi];
        }
        rem = budget; for (int i = 0; i < n; i++) rem -= out[i];
    }
    for (int t = 0; rem > 0 && t < 4; t++) {         // leftover to the weight-0 sliders, tier by tier
        int m = 0; for (int i = 0; i < n; i++) if (w[i] <= 0 && tier[i] == t) m++;
        while (rem > 0 && m > 0) {
            int room = 0;
            for (int i = 0; i < n; i++) if (w[i] <= 0 && tier[i] == t && out[i] < SL_MAX) room++;
            if (!room) break;
            int each = rem / room; if (each < 1) each = 1;
            for (int i = 0; i < n && rem > 0; i++) if (w[i] <= 0 && tier[i] == t && out[i] < SL_MAX) {
                int g = each; if (g > SL_MAX - out[i]) g = SL_MAX - out[i]; if (g > rem) g = rem;
                out[i] += g; rem -= g;
            }
        }
    }
}

void focus_allocate(const int *room, const int *tier, const double *gain, int n, int budget, int *out) {
    if (n <= 0 || n > 32 || budget < 0 || budget > 100*n) return;
    int weighted[32] = {0};
    bool measured = false;
    if (gain) for (int i = 0; i < n; i++) {
        if (room[i] <= 0 || !(gain[i] > 0) || !isfinite(gain[i])) continue;
        weighted[i] = (int)lround(fmin(1e7, 10000.0 * gain[i] * room[i]));
        measured |= weighted[i] > 0;
    }
    focus_fill(measured ? weighted : room, tier, n, budget, out);
}

bool focus_due(int last, int today, bool same_load) {
    return last / 100 != today / 100 || today < last || (today == last && !same_load);
}
