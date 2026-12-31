#include "fit.h"
#include "../game.h"
#include <math.h>
enum { P_ROLE=0xcb1 };
// The game's overall rating (what the club model runs on) is computed from the scouted view of the
// ratings and cached, so it can't be re-asked after a test change. How much a rating point is
// worth to it is read off the league instead: least squares of every active player's overall on
// his ratings (hitters: the DH rating on the five batting ratings; pitchers: his own rating on
// stuff, control, movement).
static const int bat_offs[5] = { 0xa86, 0xa88, 0xa8a, 0xa8c, 0xa8e }, pit_offs[3] = { 0xb1a, 0xb1c, 0xb1e };
static bool solve(int n, double *A, double *b) {   // A n x n, row-major; b gets the solution
    for (int i = 0; i < n; i++) {
        int m = i; for (int r = i + 1; r < n; r++) if (fabs(A[r * n + i]) > fabs(A[m * n + i])) m = r;
        if (fabs(A[m * n + i]) < 1e-9) return false;
        if (m != i) { for (int c = 0; c < n; c++) { double t = A[i * n + c]; A[i * n + c] = A[m * n + c]; A[m * n + c] = t; } double t = b[i]; b[i] = b[m]; b[m] = t; }
        for (int r = 0; r < n; r++) if (r != i) {
            double f = A[r * n + i] / A[i * n + i];
            for (int c = i; c < n; c++) A[r * n + c] -= f * A[i * n + c];
            b[r] -= f * b[i];
        }
    }
    for (int i = 0; i < n; i++) b[i] /= A[i * n + i];
    return true;
}
int camp_fit(int league_id, bool pit, int role, double *coef) {   // coef[k]: overall per rating point; returns players used
    const int *offs = pit ? pit_offs : bat_offs; int nk = pit ? 3 : 5, n = nk + 1, used = 0;
    double A[36] = { 0 }, b[6] = { 0 };
    uint8_t *db = g_db(); int teams = rd32(db, DB_TEAM_COUNT);
    for (int t = 1; t <= teams; t++) {
        uint8_t *tm = g_team(t); if (!tm || rd32(tm, TEAM_LEAGUE) != league_id) continue;
        for (int a = 0; a < 200; a++) {
            int id = rd32(tm, 0x2aa0 + a * 4); uint8_t *p = id > 0 ? g_player(id) : NULL;
            if (!p || (p[P_POSITION] == 1) != pit) continue;
            if (role && pit && (p[P_ROLE] == 11) != (role == 11)) continue;
            int y = g_ovr(p, role ? role : pit ? 0 : 10); if (y<=0 || y>100) continue;
            double x[6]; x[0] = 1; bool ok = true;
            for (int k = 0; k < nk; k++) { int v = rd16(p, offs[k]); if (v <= 0 || v > 1000) ok = false; x[k + 1] = v; }
            if (!ok) continue;
            for (int i = 0; i < n; i++) { b[i] += x[i] * y; for (int j = 0; j < n; j++) A[i * n + j] += x[i] * x[j]; }
            used++;
        }
    }
    if (used < 3 * n || !solve(n, A, b)) return 0;
    for (int k = 0; k < nk; k++) coef[k] = b[k + 1];
    return used;
}
