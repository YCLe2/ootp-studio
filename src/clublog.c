#include "clublog.h"
#include "advstats.h"
#include "club.h"
#include "core.h"
#include "core/calendar.h"
#include "evaluation/clubbook.h"
#include "evaluation/league.h"
#include "features.h"
#include "game.h"
#include "planning/season.h"
#include "record.h"
#include "statline.h"
#include "stove.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
enum { HOLDS = 64, SEASON_DAYS = 186 };
typedef struct { IlHold h; int from, last, days[HOLD_CAUSES]; float gap; bool seen; } Hold;   // gap: WAR of a season between him and the one who played
static Hold holds[HOLDS]; static int nholds; static ManRate *rates; static int nrates, opened, closed; static const void *of; static BookLine line;

static int today(void) { int y, m, d; g_date(&y, &m, &d); return y * 10000 + m * 100 + d; }
static int serial(void) { int y, m, d; g_date(&y, &m, &d); return days_from_civil(y, m, d); }
static void file_of(const char *kind, char *out, size_t cap) { save_file(kind, out, cap); }
static void open_line(const char *what, int season) { line_open(&line, what); line_text(&line, "engine", CLUB_ENGINE); line_num(&line, "season", season); line_num(&line, "day", today()); }
static void done(void) { char path[1200]; file_of("seasons", path, sizeof path); if (!path[0] || !line_write(&line, path)) ed_log("clublog", "시즌 기록을 저장하지 못했어요"); }
static int by_id(const void *a, const void *b) { int x = ((const ManRate *)a)->id, y = ((const ManRate *)b)->id; return x < y ? -1 : x > y; }
static float rate_of(const ManRate *r, int n, int id) { ManRate k = { .id = id }; const ManRate *q = r ? bsearch(&k, r, (size_t)n, sizeof *r, by_id) : NULL; return q ? q->rate : NAN; }

// ---- which engine ran the club from when ----
static void engine_mark(void) {
    char path[1200], row[600], last[600] = ""; file_of("engine", path, sizeof path); FILE *f = path[0] ? fopen(path, "r") : NULL; if (f) { while (fgets(row, sizeof row, f)) strlcpy(last, row, sizeof last); fclose(f); }
    if (!path[0] || strstr(last, "\"engine\":\"" CLUB_ENGINE "\"")) return;
    line_open(&line, "engine"); line_text(&line, "engine", CLUB_ENGINE); line_num(&line, "day", today()); line_write(&line, path);
}
// ---- the men on opening day: kept in a file, for the save may be closed before the season is over ----
static bool rates_read(int season) {
    char path[1200]; file_of("openers", path, sizeof path); FILE *f = path[0] ? fopen(path, "r") : NULL; int s = 0, n = 0; if (!f) return false;
    bool ok = fscanf(f, "%d %d", &s, &n) == 2 && s == season && n > 0 && n < 200000; ManRate *r = ok ? malloc(sizeof *r * (size_t)n) : NULL; int got = 0;
    while (r && got < n && fscanf(f, "%d %d %f", &r[got].id, &r[got].kind, &r[got].rate) == 3) got++;
    fclose(f); if (!r || got != n) { free(r); return false; } free(rates); rates = r; nrates = n; return true;
}
static void rates_take(int season) {
    int cap = g_player_count(); ManRate *r = malloc(sizeof *r * (size_t)(cap + 1)); if (!r) return; int n = stove_rates(r, cap); if (!n) { free(r); return; }
    qsort(r, (size_t)n, sizeof *r, by_id); free(rates); rates = r; nrates = n; char path[1200], tmp[1300]; file_of("openers", path, sizeof path); snprintf(tmp, sizeof tmp, "%s.new", path); FILE *f = fopen(tmp, "w"); if (!f) return;
    fprintf(f, "%d %d\n", season, n); for (int i = 0; i < n; i++) fprintf(f, "%d %d %.6g\n", r[i].id, r[i].kind, r[i].rate);
    bool ok = !ferror(f); if (fclose(f) || !ok || rename(tmp, path)) ed_log("clublog", "개막 선수 기록을 저장하지 못했어요");
}
static void clubs_in(const ClubForecast *c, int n) { static char s[4000]; size_t at = 1; strlcpy(s, "[", sizeof s); for (int i = 0; i < n && at < sizeof s - 40; i++) at += (size_t)snprintf(s + at, sizeof s - at, "%s[%d,%.1f]", i ? "," : "", c[i].club, c[i].wins); strlcat(s, "]", sizeof s); line_raw(&line, "clubs", s); }
static void opening(uint8_t *team, int season) {
    static ClubForecast c[CLUB_MAX]; int n = stove_clubs(c, CLUB_MAX), me = rd32(team, TEAM_ID); rates_take(season); if (!n) return;
    open_line("opening", season); for (int i = 0; i < n; i++) if (c[i].club == me) { line_num(&line, "wins", c[i].wins); line_num(&line, "age", c[i].age); line_nums(&line, "owed", c[i].owed, PLAN_YEARS); }
    ClubFunds f = g_club_funds(team); line_num(&line, "budget", f.valid ? (double)f.budget : NAN); line_num(&line, "payroll", (double)g_payroll(team)); line_num(&line, "room", (double)g_room(team)); clubs_in(c, n); done();
}

// ---- the injured list ----
static float gap_of(const IlHold *h) {
    int ids[2] = { h->id, h->instead }; StoveSlot s[2]; StoveScale sc; float best[2] = { NAN, NAN }; if (!h->instead || !stove_slot_values(ids, 2, s, &sc)) return NAN;
    for (int i = 0; i < 2; i++) for (int k = 0; k < 13; k++) if (s[i].war[k] >= 0) best[i] = fmaxf(best[i], s[i].war[k]);
    return best[0] - best[1];
}
static void hold_end(const Hold *h, int season, const char *how) {
    int all = 0, own = 0, most = 0; float days[HOLD_CAUSES]; for (int i = 0; i < HOLD_CAUSES; i++) { days[i] = (float)h->days[i]; all += h->days[i]; if (!hold_rule((HoldCause)i)) own += h->days[i]; if (h->days[i] > h->days[most]) most = i; }
    char nm[96] = "", other[96] = ""; uint8_t *p = g_player(h->h.id), *q = g_player(h->h.instead); if (p) g_player_name(p, nm, sizeof nm); if (q) g_player_name(q, other, sizeof other);
    open_line("hold", season); line_num(&line, "id", h->h.id); line_text(&line, "name", nm); line_num(&line, "from", h->from); line_num(&line, "days", all); line_text(&line, "cause", hold_name((HoldCause)most)); line_nums(&line, "by_cause", days, HOLD_CAUSES);
    line_num(&line, "club_days", own); line_num(&line, "missed_days", h->days[HOLD_MISSED]); line_num(&line, "ovr", h->h.ovr); line_num(&line, "instead", h->h.instead); line_text(&line, "instead_name", other); line_num(&line, "instead_ovr", h->h.instead_ovr);
    line_num(&line, "gap_war", h->gap); line_num(&line, "lost_war", own ? h->gap * own / SEASON_DAYS : 0); line_text(&line, "how", how); done();
}
static void holds_day(int season, bool playing) {
    IlHold now[HOLDS]; int n = playing ? il_holds(now, HOLDS) : 0; for (int i = 0; i < nholds; i++) holds[i].seen = false;
    for (int i = 0; i < n; i++) {
        Hold *h = NULL; for (int k = 0; k < nholds && !h; k++) if (holds[k].h.id == now[i].id) h = &holds[k];
        if (!h) { if (nholds == HOLDS) continue; h = &holds[nholds++]; *h = (Hold){ .from = today(), .gap = gap_of(&now[i]) }; }
        h->h = now[i]; h->seen = true; h->last = serial(); h->days[hold_cause(now[i].facts)]++;
    }
    for (int k = 0; k < nholds;) { if (holds[k].seen) { k++; continue; } uint8_t *p = g_player(holds[k].h.id); hold_end(&holds[k], season, !playing ? "시즌 끝" : p && g_mine(p) ? "복귀 또는 이동" : "조직을 떠남"); holds[k] = holds[--nholds]; }
}

// ---- the season as it was played ----
static double level_time(const uint8_t *p, int season, int league, int team, double *inn) { StatBat b; StatPit t; sl_bat(p, season, league, 1, team, &b); sl_pit(p, season, league, team, &t); *inn = t.ip; return b.ab + b.bb + b.hp + b.sf; }
static void season_played(uint8_t *league, uint8_t *team, int season) {
    static ClubLine c[CLUB_MAX]; static ClubForecast used[CLUB_MAX]; static char men[9000]; int n = club_lines(c, CLUB_MAX), me = rd32(team, TEAM_ID), cap = g_player_count(); int id = rd32(team, TEAM_LEAGUE); if (!n) return;
    ManRate *late = malloc(sizeof *late * (size_t)(cap + 1)); int nlate = late ? stove_rates(late, cap) : 0; if (late) qsort(late, (size_t)nlate, sizeof *late, by_id);
    if (!rates || opened != season) rates_read(season);
    double sum = 0, known = 0, seen = 0; for (int i = 0; i < n; i++) used[i] = (ClubForecast){ .club = c[i].id };
    strlcpy(men, "[", sizeof men); size_t at = 1; int nmen = 0;
    for (int i = 0; i < cap; i++) {
        uint8_t *p = g_player_at(i); if (!p) continue; double inn, pa = level_time(p, season, id, 0, &inn); if (pa + inn <= 0) continue;
        bool pit = p[P_POSITION] == 1; int who = rd32(p, P_ID); float r = rate_of(rates, nrates, who); bool old = isfinite(r); if (!old) r = rate_of(late, nlate, who);
        for (int k = 0; k < n; k++) {
            double in, at_bats = level_time(p, season, id, c[k].id, &in), time = pit ? in : at_bats; if (time <= 0) continue;
            if (c[k].id == me) { seen += time; if (old) known += time; }
            if (isfinite(r)) used[k].war += (float)(r * time);
            if (c[k].id != me) continue;
            int gs[10] = { 0 }; for (int s = 1; s <= 9; s++) { AdvFldLine f; if (adv_fld_season(p, season, id, s, me, &f) > 0) gs[s] = (int)f.gs; }
            char nm[96] = ""; g_player_name(p, nm, sizeof nm); double war = record_war(p, season, 1, me); if (at < sizeof men - 260) { at += (size_t)snprintf(men + at, sizeof men - at, "%s[%d,\"%.40s\",%.0f,%.0f,%.2f,%.2f,[%d,%d,%d,%d,%d,%d,%d,%d,%d]]", nmen ? "," : "", who, nm, at_bats, in, isfinite(war) ? war : 0, isfinite(r) ? r * time : 0, gs[1], gs[2], gs[3], gs[4], gs[5], gs[6], gs[7], gs[8], gs[9]); nmen++; }
        }
    }
    strlcat(men, "]", sizeof men); free(late); for (int k = 0; k < n; k++) sum += used[k].war;
    (void)league; EnvRec env; double x = env_get(season, &env) && env.x > 0 ? env.x : 1.86; open_line("season", season);
    for (int k = 0; k < n; k++) { double g = c[k].w + c[k].l; used[k].wins = (float)(g / 2 + used[k].war - sum / n); }
    for (int k = 0; k < n; k++) if (c[k].id == me) { line_num(&line, "won", c[k].w); line_num(&line, "lost", c[k].l); line_num(&line, "scored", c[k].r); line_num(&line, "allowed", c[k].ra); line_num(&line, "exponent", x); line_num(&line, "pythagoras", pythagoras(c[k].r, c[k].ra, x, c[k].w + c[k].l)); line_num(&line, "played_wins", used[k].wins); }
    line_num(&line, "known_from_opening", seen > 0 ? known / seen : NAN); clubs_in(used, n);
    { static char s[4000]; size_t q = 1; strlcpy(s, "[", sizeof s); for (int i = 0; i < n && q < sizeof s - 60; i++) q += (size_t)snprintf(s + q, sizeof s - q, "%s[%d,%d,%d,%d,%d]", i ? "," : "", c[i].id, c[i].w, c[i].l, c[i].r, c[i].ra); strlcat(s, "]", sizeof s); line_raw(&line, "table", s); }
    done();
    open_line("men", season); line_text(&line, "columns", "id, name, PA, IP, WAR, expected WAR for that time, starts at P C 1B 2B 3B SS LF CF RF"); line_raw(&line, "men", men); done();
}
void clublog_day(uint8_t *league, uint8_t *team, int phase) {
    if (g_league_editor() != LEAGUE_EDITOR_MLB) return;
    if (of != g_solo_db()) { of = g_solo_db(); nholds = opened = closed = 0; free(rates); rates = NULL; nrates = 0; engine_mark(); }
    int season = g_league_season(rd32(team, TEAM_LEAGUE)); if (season <= 0) return;
    if (phase == SEASON_REGULAR && opened != season) { if (!rates_read(season)) opening(team, season); opened = season; }
    if (phase == SEASON_REGULAR || nholds) holds_day(season, phase == SEASON_REGULAR);
    if (phase == SEASON_PLAYOFFS && closed != season) { closed = season; season_played(league, team, season); }
}
void clublog_end(int season, int won, int lost, int place, int champion) { if (g_league_editor() != LEAGUE_EDITOR_MLB) return; open_line("october", season); line_num(&line, "won", won); line_num(&line, "lost", lost); line_num(&line, "place", place); line_num(&line, "champion", champion); done(); }
