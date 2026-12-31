#include "steerlog.h"
#include "clubbook.h"
#include "league.h"
#include "../core.h"
#include "../game.h"
#include "../planning/season.h"
#include <dirent.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
enum { KIN = 4, APART = 1000, NUMBERS = 2 * STEER_YEARS + 5, WINTER = 4, LG_PHASE = 0x4640, T_HISTORY = 0x3aa0, T_HISTORIES = 0x3aac,
       TH_YEAR = 0x8, TH_W = 0x46a, TH_L = 0x46c, TH_POST = 0x5d2, TH_CHAMP = 0x5d3, TH_LEAGUE = 0x5cc, TS_W = 0x882, TS_L = 0x884, LG_PLAYOFFS = 0x448, LG_CHAMPION = 0x4d8 };   // APART: between two saves' clubs, a multiple of steer.c's folds so that a club is never foretold from its own namesake
typedef struct { ClubYear *y; int n, ny; ClubEnd *e; int m, me; } Book;
static Book own; static char file[1200]; static SteerModel model; static bool turns; static int read_day, learned[3], saves, asked; static float last[STEER_YEARS];

static bool room(void **p, int n, int *cap, size_t size) { if (n < *cap) return true; int c = *cap ? *cap * 2 : 512; void *q = realloc(*p, size * (size_t)c); if (!q) return false; *p = q; *cap = c; return true; }
static void year_in(Book *b, ClubYear y) { for (int i = b->n - 1; i >= 0; i--) if (b->y[i].season == y.season && b->y[i].club == y.club) { b->y[i] = y; return; } if (room((void **)&b->y, b->n, &b->ny, sizeof y)) b->y[b->n++] = y; }
static bool end_in(Book *b, ClubEnd e) {   // true: news
    for (int i = b->m - 1; i >= 0; i--) if (b->e[i].season == e.season && b->e[i].club == e.club) { bool same = b->e[i].reached == e.reached && b->e[i].rate == e.rate; b->e[i] = e; return !same; }
    if (!room((void **)&b->e, b->m, &b->me, sizeof e)) return false; b->e[b->m++] = e; return true;
}
static void read_book(const char *path, int shift, Book *b) {
    _Static_assert(sizeof(ClubYear) == 2 * sizeof(int) + NUMBERS * sizeof(float), "the row's numbers lie side by side");
    FILE *f = fopen(path, "r"); char row[600]; if (!f) return;
    while (fgets(row, sizeof row, f)) {
        int s, c, at = 0, r; if (sscanf(row + 1, "%d %d%n", &s, &c, &at) != 2 || c <= 0 || c >= APART) continue; char *p = row + 1 + at, *end;
        if (*row == 'c') { ClubYear y = { s, c + shift }; float *v = y.strong; int k = 0; while (k < NUMBERS && (v[k] = strtof(p, &end), end != p)) p = end, k++; if (k == NUMBERS) year_in(b, y); }
        else if (*row == 'e') { ClubEnd e = { s, c + shift, 0, 0 }; if (sscanf(p, "%d %f", &r, &e.rate) == 2 && r >= 0 && r <= 2 && e.rate >= 0 && e.rate <= 1) { e.reached = r; end_in(b, e); } }
    }
    fclose(f);
}
static void write_book(void) {   // whole or not at all
    char tmp[1300]; snprintf(tmp, sizeof tmp, "%s.new", file); FILE *f = fopen(tmp, "w"); if (!f) return;
    for (int i = 0; i < own.n; i++) { fprintf(f, "c %d %d", own.y[i].season, own.y[i].club); for (int k = 0; k < NUMBERS; k++) fprintf(f, " %.5g", own.y[i].strong[k]); fputc('\n', f); }
    for (int i = 0; i < own.m; i++) fprintf(f, "e %d %d %d %.5f\n", own.e[i].season, own.e[i].club, own.e[i].reached, own.e[i].rate);
    bool ok = !ferror(f); if (fclose(f) || !ok || rename(tmp, file)) ed_log("steer", "구단 기록을 저장하지 못했어요");
}

// ---- how seasons ended, from the game -----------------------------------------------------------
static bool ends_now(int league, int season, bool winter) {
    static const uint8_t *(*stats)(const void *, int); static bool (*in_october)(const void *, int); static bool looked;
    if (!looked) { looked = true; stats = (void *)sym("__ZNK4TEAM9get_statsEi"); in_october = (void *)sym("__ZNK15PLAYOFFS_STRUCT19is_team_in_playoffsEi"); }
    uint8_t *lg = g_league(league); int teams = rd32(g_db(), DB_TEAM_COUNT); Book b = { 0 }; bool news = false; if (!lg) return false;
    for (int t = 1; t <= teams; t++) {
        uint8_t *tm = g_club_in(league, t); if (!tm || t >= APART) continue; int n = rd32(tm, T_HISTORIES); uint8_t **h = rdptr(tm, T_HISTORY);
        for (int i = 0; h && i < n && n < 2000; i++) { const uint8_t *q = h[i]; if (!q || rd32(q, TH_LEAGUE) != league) continue; int w = rd16(q, TH_W), l = rd16(q, TH_L); if (w + l > 0) end_in(&b, (ClubEnd){ rd16(q, TH_YEAR), t, q[TH_CHAMP] ? 2 : q[TH_POST] ? 1 : 0, (float)w / (w + l) }); }
        if (winter && stats && in_october && rd32(lg, LG_CHAMPION) > 0) { const uint8_t *q = stats(tm, 0); int w = q ? rd16(q, TS_W) : 0, l = q ? rd16(q, TS_L) : 0; if (w + l > 0) end_in(&b, (ClubEnd){ season, t, rd32(lg, LG_CHAMPION) == t ? 2 : in_october(lg + LG_PLAYOFFS, t), (float)w / (w + l) }); }   // the history gets it with the new year
    }
    int newest = 0, want = 0; for (int i = 0; i < b.m; i++) if (b.e[i].season > newest) newest = b.e[i].season;
    #define REACHED(year) ({ int c_ = 0; for (int j_ = 0; j_ < b.m; j_++) c_ += b.e[j_].season == (year) && b.e[j_].reached; c_; })
    want = REACHED(newest);
    for (int y = newest; want && y > 0; y--) {   // back to when October was open to as many clubs as now
        if (REACHED(y) != want) break;
        for (int i = 0; i < b.m; i++) if (b.e[i].season == y) news |= end_in(&own, b.e[i]);
    }
    #undef REACHED
    free(b.y); free(b.e); return news;
}
static void learn(void) {
    Book all = { 0 }; saves = 0; for (int i = 0; i < own.n; i++) year_in(&all, own.y[i]); for (int i = 0; i < own.m; i++) end_in(&all, own.e[i]);
    char dir[1200]; snprintf(dir, sizeof dir, "%s", file); char *name = strrchr(dir, '/'); if (name) *name++ = 0; const char *kind = name ? strrchr(name, '.') : NULL; DIR *d = kind ? opendir(dir) : NULL;
    for (struct dirent *e; d && saves < KIN && (e = readdir(d));) {   // the other saves of the same kind of league
        const char *x = strrchr(e->d_name, '.'); if (!x || strcmp(x, kind) || !strcmp(e->d_name, name)) continue;
        char path[2300]; snprintf(path, sizeof path, "%s/%s", dir, e->d_name); int n = all.n; read_book(path, APART * (saves + 1), &all); saves += all.n > n;
    }
    if (d) closedir(d);
    int newest = 0; for (int i = 0; i < own.m; i++) if (own.e[i].season > newest) newest = own.e[i].season;
    steer_learn(all.y, all.n, all.e, all.m, &model); free(all.y); free(all.e);
    char to[1300], tmp[1400], note[200]; snprintf(to, sizeof to, "%s.learned", file); snprintf(tmp, sizeof tmp, "%s.new", to); FILE *f = model.ready ? fopen(tmp, "w") : NULL;   // it is learned anew from the book whenever it is wanted; this copy is only for looking back
    if (f) { bool ok = fwrite(&model, sizeof model, 1, f) == 1; if (!fclose(f) && ok && !rename(tmp, to)) { snprintf(note, sizeof note, "error %.5f -> %.5f, %s, %d club seasons", model.plain, model.taught, model.proven ? "proven" : "not proven", model.clubs); model_keep(to, newest, CLUB_ENGINE, note); } }
    if (model.ready && !model.proven) ed_log("steer", "구단 운영 신경망: 구단 시즌 %d건 (%d시즌) · 처음 보는 구단의 승률 오차 %.4f → %.4f, 아직 확실히 낫다고 할 수 없어요%s", model.clubs, model.seasons, model.plain, model.taught, turns ? " · 연습용 세이브라 써 봐요" : " · 지금 기준을 써요");
    else if (!model.ready) ed_log("steer", "구단 운영 신경망: 구단 시즌 %d건 (%d시즌, 5년 뒤까지 본 시즌 %d) · 아직 배우지 않아 지금 기준을 써요", model.clubs, model.seasons, model.far);
    else ed_log("steer", "구단 운영 신경망: 구단 시즌 %d건 (%d시즌, 다른 세이브 %d개) · 처음 보는 구단의 승률 오차 %.4f → %.4f → %.4f (반영 %.0f%%) · 가치 진출 %.2f 우승 %.2f", model.clubs, model.seasons, saves, model.plain, model.lined, model.taught, 100 * model.share, model.worth[0], model.worth[1]);
}
static bool ready(int league) {   // the book of this save, up to date
    char path[1200]; save_file(g_rating_league() ? "kbo-clubs" : "clubs", path, sizeof path); uint8_t *lg = g_league(league); int season = g_league_season(league); if (!path[0] || !lg || season <= 0) return false;
    bool other = strcmp(path, file); if (other) { free(own.y); free(own.e); own = (Book){ 0 }; snprintf(file, sizeof file, "%s", path); read_book(file, 0, &own); read_day = asked = 0; memset(learned, 0, sizeof learned); model = (SteerModel){ 0 }; }
    int y, m, d; g_date(&y, &m, &d); int day = (y * 16 + m) * 32 + d; if (day == read_day) return true; bool back = day < read_day || other; read_day = day; bool winter = lg[LG_PHASE] == WINTER;
    if (back) { int n = 0, k = 0, done = winter ? season : season - 1; for (int i = 0; i < own.n; i++) if (own.y[i].season <= done + 1) own.y[n++] = own.y[i]; own.n = n; for (int i = 0; i < own.m; i++) if (own.e[i].season <= done) own.e[k++] = own.e[i]; own.m = k; }   // an earlier day of the save was opened: what came after has not happened
    if (ends_now(league, season, winter)) write_book();
    return true;
}
bool steerlog_lacks(int league, int season) { if (!ready(league)) return false; for (int i = own.n - 1; i >= 0; i--) if (own.y[i].season == season) return false; return true; }
float steerlog_rate(int season, int club) { for (int i = own.m - 1; i >= 0; i--) if (own.e[i].season == season && own.e[i].club == club) return own.e[i].rate - .5f; return NAN; }
void steerlog_add(const ClubYear *y, int n) { for (int i = 0; i < n; i++) year_in(&own, y[i]); if (n) write_book(); }
bool steerlog_weights(int league, int season, int club, int won, int played, int games, double w[STEER_YEARS]) {
    const char *probe = getenv("OOTP_PROBE_STEER"); turns = probe && *probe;   // practice clones only: five seasons by the model, proven or not, five by the present standard, so that the two can be compared
    if (!ready(league)) return false;
    if (learned[0] != own.n || learned[1] != own.m || !learned[2]) { learned[0] = own.n; learned[1] = own.m; learned[2] = 1; learn(); }
    const ClubYear *y = NULL; int late = 0; for (; late < 2 && !y; late++) for (int i = own.n - 1; i >= 0 && !y; i--) if (own.y[i].club == club && own.y[i].season == season - late) y = &own.y[i];
    late--; if (!y || !(turns || model.proven) || !steer_weights(&model, y, late ? 0 : won, late ? 0 : played, late ? 0 : games, w)) return false;
    if (late) { double sum = 0; for (int k = 0; k < STEER_YEARS; k++) { w[k] = w[k + 1 < STEER_YEARS ? k + 1 : k]; sum += w[k]; } if (!(sum > 0)) return false; for (int k = 0; k < STEER_YEARS; k++) w[k] *= STEER_YEARS / sum; }
    asked = season; for (int k = 0; k < STEER_YEARS; k++) last[k] = (float)w[k];
    bool use = !turns || season / 5 % 2; static int told; if (told != season) { told = season; ed_log("steer", "%d시즌 기준: %s · 신경망의 시즌 비중 %.2f/%.2f/%.2f/%.2f/%.2f", season, use ? "신경망" : "기존", w[0], w[1], w[2], w[3], w[4]); }
    return use;
}
void steerlog_report(SteerReport *o) { *o = (SteerReport){ .clubs = model.clubs, .seasons = model.seasons, .saves = saves, .ready = model.proven, .plain = model.plain, .taught = model.taught, .share = model.share, .asked = asked }; memcpy(o->weight, last, sizeof last); }
