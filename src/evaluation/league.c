#include "league.h"
#include "winter.h"
#include "../core.h"
#include "../game.h"
#include "../store.h"
#include <sys/stat.h>
#include <stdio.h>
#include <string.h>

int cmp_obs_n(const void *a, const void *b) { double d = ((const Obs *)b)->n - ((const Obs *)a)->n; return d > 0 ? 1 : d < 0 ? -1 : 0; }
void moments(const Obs *o, int n, double *xm, double *xsd, double *rm, double *rsd, double *inv_n) {
    double sx = 0, sx2 = 0, sr = 0, sr2 = 0, si = 0;
    for (int i = 0; i < n; i++) { sx += o[i].x; sx2 += o[i].x * o[i].x; sr += o[i].r; sr2 += o[i].r * o[i].r; si += 1 / o[i].n; }
    *xm = sx / n; *xsd = sqrt(fmax(0, sx2 / n - *xm * *xm)); *rm = sr / n; *rsd = sqrt(fmax(0, sr2 / n - *rm * *rm)); *inv_n = si / n;
}

// ---- files this editor keeps per save (run environment, rating snapshots) ---------------------
void save_file(const char *ext, char *out, size_t cap) {
    const char *save = g_save_raw(), *dir = store_directory(); out[0] = 0;
    if (!save || !dir) return;
    uint64_t h = 1469598103934665603ULL;
    for (const unsigned char *p = (const unsigned char *)save; *p; p++) { h ^= *p; h *= 1099511628211ULL; }
    char d[1100]; snprintf(d, sizeof d, "%s/stove", dir); mkdir(d, 0755);
    snprintf(out, cap, "%s/%016llx.%s", d, (unsigned long long)h, ext);
}
void ratings_file(char *out, size_t cap) { save_file(g_rating_league() ? "kbo-ratings" : "ratings", out, cap); }

// ---- runs per win -------------------------------------------------------------------------
// The league's games this season, as PLAYOFFS_STRUCT::run_diff reads them: WORLD +0x280 games,
// +0x28c count; a game: teams +0x14/+0x18, status +0x26 (3 or 6: played), +0x2d set when it does
// not count, runs +0x80/+0x81. A Pythagorean exponent fitted on the clubs' runs and records gives
// runs per win (4 r / x at .500, r = runs per team-game). Kept per save; before any game this season
// the last one measured; never measured: the exponent usual at the runs scored (run_exponent).
enum { W_GAMES = 0x280, W_NGAMES = 0x28c, GM_T1 = 0x14, GM_T2 = 0x18, GM_STATUS = 0x26, GM_SKIP = 0x2d, GM_RUNS = 0x80 };
static bool results_fit(int league, RunEnv *E) {
    uint8_t *db = g_db(), *w = db ? rdptr(db, DB_WORLD) : NULL;
    if (!w) return false;
    int n = rd32(w, W_NGAMES); uint8_t **gm = rdptr(w, W_GAMES);
    if (!gm || n <= 0 || n > 200000) return false;
    static double rs[TEAM_IDS], ra[TEAM_IDS], wn[TEAM_IDS], ls[TEAM_IDS];
    memset(rs, 0, sizeof rs); memset(ra, 0, sizeof ra); memset(wn, 0, sizeof wn); memset(ls, 0, sizeof ls);
    static int8_t in_lg[TEAM_IDS]; memset(in_lg, -1, sizeof in_lg);
    for (int i = 0; i < n; i++) {
        const uint8_t *g = gm[i]; if (!g || g[GM_SKIP]) continue;
        int st = (uint16_t)rd16(g, GM_STATUS); if (st != 3 && st != 6) continue;
        int t[2] = { rd32(g, GM_T1), rd32(g, GM_T2) }, r[2] = { g[GM_RUNS], g[GM_RUNS + 1] };
        bool ok = true;
        for (int s = 0; s < 2; s++) {
            if (t[s] <= 0 || t[s] >= TEAM_IDS) { ok = false; break; }
            if (in_lg[t[s]] < 0) { uint8_t *tm = g_team(t[s]); in_lg[t[s]] = tm && rd32(tm, TEAM_LEAGUE) == league; }
            if (!in_lg[t[s]]) ok = false;
        }
        if (!ok || r[0] == r[1]) continue;
        for (int s = 0; s < 2; s++) { rs[t[s]] += r[s]; ra[t[s]] += r[1 - s]; if (r[s] > r[1 - s]) wn[t[s]]++; else ls[t[s]]++; }
    }
    double sxy = 0, sxx = 0, runs = 0, games = 0; int nt = 0;
    for (int t = 1; t < TEAM_IDS; t++) {
        if (wn[t] + ls[t] <= 0) continue;
        runs += rs[t]; games += wn[t] + ls[t]; nt++;
        if (wn[t] > 0 && ls[t] > 0 && rs[t] > 0 && ra[t] > 0) { double lr = log(rs[t] / ra[t]); sxy += lr * log(wn[t] / ls[t]); sxx += lr * lr; }
    }
    if (nt < 2 || sxx <= 0 || games <= 0 || sxy <= 0) return false;
    E->x = sxy / sxx; E->r = runs / games; E->gp = games / nt; E->runs = runs;
    E->rpw = 4 * E->r / E->x; E->now = true;
    return isfinite(E->rpw) && E->rpw > 0;
}
// The runs environment kept per season in the save's env file, one line each: season, exponent,
// runs per game, the games it rests on, games per club, runs per earned run (env_line). A season's line is replaced only by a fit on
// at least as many games; the last few seasons are kept.
enum { ENV_KEEP = 4 };
static int env_load(EnvRec *R) {
    char path[1200]; save_file("env", path, sizeof path);
    FILE *f = path[0] ? fopen(path, "r") : NULL; if (!f) return 0;
    int n = 0; char line[256];
    while (n < ENV_KEEP + 1 && fgets(line, sizeof line, f)) {
        if (env_line(line, &R[n])) n++;
    }
    fclose(f); return n;
}
bool env_get(int season, EnvRec *out) {
    EnvRec R[ENV_KEEP + 1]; int n = env_load(R);
    for (int i = 0; i < n; i++) if (R[i].season == season) { *out = R[i]; return true; }
    return false;
}
void env_put(EnvRec e) {
    EnvRec R[ENV_KEEP + 2]; int n = env_load(R), j = -1;
    for (int i = 0; i < n; i++) if (R[i].season == e.season) j = i;
    if (j >= 0) { if (R[j].games > e.games) return; if (e.rer <= 0) e.rer = R[j].rer; R[j] = e; }
    else R[n++] = e;
    // newest first, the last ENV_KEEP seasons
    for (int a = 0; a < n; a++) for (int b = a + 1; b < n; b++) if (R[b].season > R[a].season) { EnvRec t = R[a]; R[a] = R[b]; R[b] = t; }
    if (n > ENV_KEEP) n = ENV_KEEP;
    char path[1200]; save_file("env", path, sizeof path);
    FILE *f = path[0] ? fopen(path, "w") : NULL; if (!f) return;
    for (int i = 0; i < n; i++) fprintf(f, "%d %.6f %.6f %.0f %.2f %.4f\n", R[i].season, R[i].x, R[i].r, R[i].games, R[i].gp, R[i].rer);
    fclose(f);
}
void run_env(bool results_layout,int league, double er9, RunEnv *E) {
    memset(E, 0, sizeof *E);
    int now = g_league_season(league);
    if (results_layout && results_fit(league, E)) {
        if (E->r > 0) env_put((EnvRec){ now, E->x, E->r, E->runs / E->r, E->gp, 0 });
        return;
    }
    EnvRec e;
    if (env_get(now, &e) || env_get(now - 1, &e)) { E->x = e.x; E->r = e.r; E->runs = e.r * e.games; E->saved = true; }
    if (!E->saved) { E->r = er9; E->x = run_exponent(0, er9, 0, 0); ed_log("stove", "경기 결과가 없어 득점 환경을 자책점으로 잡아요 (피타고리안 지수 %.2f)", E->x); }
    E->rpw = 4 * E->r / E->x;
}

// ---- WAR scales from the league's stats -----------------------------------------------------
// Weighted least squares y = a + b r + c r^2 (weights n), returned as b, c of b r + c r^2; a line
// when the curve would turn down inside the ratings seen; false when nothing rises with the rating.
bool fit_rating(const Obs *o, const double *y, int n, double *b, double *c) {
    double sw = 0, m = 0, lo = INFINITY, hi = -INFINITY;
    for (int i = 0; i < n; i++) { sw += o[i].n; m += o[i].n * o[i].r; if (o[i].r < lo) lo = o[i].r; if (o[i].r > hi) hi = o[i].r; }
    if (n < 3 || sw <= 0 || hi <= lo) return false;
    m /= sw;
    double S[5] = { 0 }, T[3] = { 0 };   // sums of w u^k and w u^k y, u = r - m
    for (int i = 0; i < n; i++) {
        double u = o[i].r - m, w = o[i].n, p = w;
        for (int k = 0; k < 5; k++) { S[k] += p; if (k < 3) T[k] += p * y[i]; p *= u; }
    }
    // quadratic: solve [S0 S1 S2; S1 S2 S3; S2 S3 S4] (a, b1, c1) = T
    double A[3][4] = { { S[0], S[1], S[2], T[0] }, { S[1], S[2], S[3], T[1] }, { S[2], S[3], S[4], T[2] } };
    bool quad = true;
    for (int col = 0; col < 3 && quad; col++) {
        int piv = col; for (int r = col + 1; r < 3; r++) if (fabs(A[r][col]) > fabs(A[piv][col])) piv = r;
        if (fabs(A[piv][col]) < 1e-12) { quad = false; break; }
        for (int k = 0; k < 4; k++) { double t = A[col][k]; A[col][k] = A[piv][k]; A[piv][k] = t; }
        for (int r = 0; r < 3; r++) if (r != col) { double f = A[r][col] / A[col][col]; for (int k = col; k < 4; k++) A[r][k] -= f * A[col][k]; }
    }
    if (quad) {
        double b1 = A[1][3] / A[1][1], c1 = A[2][3] / A[2][2];
        double bb = b1 - 2 * c1 * m;   // back to b r + c r^2
        if (bb + 2 * c1 * lo > 0 && bb + 2 * c1 * hi > 0) { *b = bb; *c = c1; return true; }
    }
    double vu = S[2] - S[1] * S[1] / S[0];
    if (vu <= 0) return false;
    double b1 = (T[1] - S[1] * T[0] / S[0]) / vu;
    if (!(b1 > 0)) return false;
    *b = b1; *c = 0;
    return true;
}
double mean_n(const Obs *o, int n) { double s = 0; for (int i = 0; i < n; i++) s += o[i].n; return n > 0 ? s / n : 0; }
double mean_r(const Obs *o, int n) { double s = 0; for (int i = 0; i < n; i++) s += o[i].r; return n > 0 ? s / n : 0; }
// Playing-time-weighted mean slot rating of the players past the regulars: who actually filled in.
// When they hold less than one regular's playing time (few or none past the regulars), the
// least-used regulars join until they do.
double fill_in(const Obs *o, int n, int from) {
    double need = mean_n(o, from < n ? from : n), w = 0;
    int start = from < n ? from : n;
    for (int i = start; i < n; i++) if (o[i].r2 > 0) w += o[i].n;
    while (start > 0 && w < need) { start--; if (o[start].r2 > 0) w += o[start].n; }
    double s = 0; w = 0;
    for (int i = start; i < n; i++) if (o[i].r2 > 0) { s += o[i].n * o[i].r2; w += o[i].n; }
    return w > 0 ? s / w : NAN;
}
void pt_fit(const Obs *o, int n, WarScale *w) {
    if (n < 3) return;
    double mr = 0, mn = 0; for (int i = 0; i < n; i++) { mr += o[i].r; mn += o[i].n; } mr /= n; mn /= n;
    double sxy = 0, sxx = 0; for (int i = 0; i < n; i++) { sxy += (o[i].r - mr) * (o[i].n - mn); sxx += (o[i].r - mr) * (o[i].r - mr); }
    if (sxx <= 0 || mn <= 0) return;
    w->pt = sxy / sxx / mn; w->pm = mr;
}
