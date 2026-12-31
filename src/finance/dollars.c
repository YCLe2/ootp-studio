#include "dollars.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
bool money_small;
static char *room(void) { static _Thread_local char b[64][40]; static _Thread_local unsigned at; return b[at++ % 64]; }
static const char *whole(double v, const char *plus) {
    char d[32], *o = room(); int n = snprintf(d, sizeof d, "%.0f", fabs(v)), k = snprintf(o, 40, "%s$", v < 0 && strcmp(d, "0") ? "-" : plus);
    for (int i = 0; i < n && k < 38; i++) { if (i && (n - i) % 3 == 0) o[k++] = ','; o[k++] = d[i]; }
    o[k] = 0; return o;
}
double money_ceil(double v) { double step = money_small ? 100 : 1e5; return ceil(v / step) * step; }
const char *money_exact(double v) { return whole(v, ""); }
const char *money_text(double v, int places) { if (money_small) return whole(v, ""); char *o = room(); snprintf(o, 40, "%s$%.*fM", v < 0 ? "-" : "", places, fabs(v) / 1e6); return o; }
const char *money_move(double v, int places) { if (money_small) return whole(v, "+"); char *o = room(); snprintf(o, 40, "%+.*fM", places, v / 1e6); return o; }
const char *money_plain(double v, int places) { if (money_small) return whole(v, ""); char *o = room(); snprintf(o, 40, "%.*fM", places, v / 1e6); return o; }
