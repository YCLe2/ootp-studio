#include "playlog.h"
#include "clubbook.h"
#include "league.h"
#include "ratings.h"
#include "../core.h"
#include "../core/calendar.h"
#include "../game.h"
#include "../record.h"
#include "../statline.h"
#include "../advstats.h"
#include "../profile.h"
#include "../planning/season.h"
#include <dirent.h>
#include <dispatch/dispatch.h>
#include <limits.h>
#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
enum { PLAYED = 4, P_ROLE = 0xcb1, KIN = 4, APART = 10000000, LG_PHASE = 0x4640, LG_BALLS = 0x4684, LG_PITCHES = 0x4685, WINTER = 4, PLAYING = 2, NUMBERS = 2 + PLAY_PARTS + PLAY_DID + PLAY_ROUND + 3 };   // PLAYED: the kept file's version; APART: between two saves' player numbers
typedef struct { PlayLine *l; int n, cap; } Lines;
typedef struct { int version, size, done, saves; Gloves gloves; PlayModel model; PlayYear years[PLAY_YEARS]; int nyears; } Kept;
static Kept now; static Lines own; static char file[1200]; static int done_season; static bool grown; static LearnNote growth;   // main thread
static atomic_bool busy, fresh; static Gloves gloves;

static bool add(Lines *a, PlayLine l) {
    if (a->n == a->cap) { int cap = a->cap ? a->cap * 2 : 2048; PlayLine *q = realloc(a->l, sizeof *q * (size_t)cap); if (!q) return false; a->l = q; a->cap = cap; }
    a->l[a->n++] = l; return true;
}
static Lines read_lines(const char *path, int until, int shift) {   // season id pos age ovr pot, then the numbers as they stand in PlayLine
    _Static_assert(offsetof(PlayLine, missed) + 3 * sizeof(float) - offsetof(PlayLine, time) == NUMBERS * sizeof(float), "the row's numbers lie side by side");
    Lines a = { 0 }; FILE *f = fopen(path, "r"); char row[2000]; if (!f) return a;
    while (fgets(row, sizeof row, f)) {
        PlayLine l = { 0 }; int whole[6], n = 0; char *at = row, *end; while (n < 6 && (whole[n] = (int)strtol(at, &end, 10), end != at)) at = end, n++;
        float *q = &l.time; int k = 0; while (n == 6 && k < NUMBERS && (q[k] = strtof(at, &end), end != at)) at = end, k++;
        if (k != NUMBERS) continue;
        l.season = whole[0]; l.id = whole[1]; l.pos = whole[2]; l.age = whole[3]; l.ovr = whole[4]; l.pot = whole[5];
        if (l.season > until || l.id <= 0 || l.id >= APART || !isfinite(l.time) || !isfinite(l.war)) continue;
        l.id += shift; if (!add(&a, l)) break;
    }
    fclose(f); return a;
}
static bool write_lines(const char *path, const Lines *a) {   // whole or not at all
    char tmp[1300]; snprintf(tmp, sizeof tmp, "%s.new", path); FILE *f = fopen(tmp, "w"); if (!f) return false;
    for (int i = 0; i < a->n; i++) { const PlayLine *l = &a->l[i]; const float *q = &l->time; fprintf(f, "%d %d %d %d %d %d", l->season, l->id, l->pos, l->age, l->ovr, l->pot); for (int j = 0; j < NUMBERS; j++) fprintf(f, " %.4g", q[j]); fputc('\n', f); }
    bool ok = !ferror(f); ok = !fclose(f) && ok; return ok && !rename(tmp, path);
}
static void with_glove(PlayLine *l, const Gloves *g) {   // his overall and potential with what his fielding is worth beyond them; the file keeps them as the game has them
    if (l->pos < 2 || l->pos > 9 || l->ovr <= 0) return;
    int more = gloves_kept(g, l->pos, l->part + 8); if (more < 1 - l->ovr) more = 1 - l->ovr;
    l->ovr += more; l->pot += more;
}
static int order(const void *a, const void *b) { const PlayLine *x = a, *y = b; return x->id != y->id ? (x->id < y->id ? -1 : 1) : x->season - y->season; }

// ---- from the game --------------------------------------------------------------------------
static int spot(const uint8_t *p) { return p[P_POSITION] != 1 ? p[P_POSITION] : p[P_ROLE] == 11 ? 11 : 12; }
static float glove(const uint8_t *p, int pos) {   // of the tools his position asks for
    int at = pos == 2 ? 0xc1d : pos <= 6 ? 0xc16 : pos <= 9 ? 0xc1a : 0, n = pos >= 3 && pos <= 6 ? 4 : 3, sum = 0; if (!at) return 0;
    for (int i = 0; i < n; i++) sum += p[at + i];
    return (float)sum / n;
}
enum { P_PRONE = 0x804, P_SERVICE = 0x86c, P_BATS = 0x7e, P_THROWS = 0x7f, P_HEIGHT = 0x82, P_WEIGHT = 0x80, P_EXPERIENCE = 0xc20, EXPERIENCED = 150, P_GROUND = 0xc07, BAT = 0xa84, BAT_R = 0xa92, BAT_L = 0xaa0, PIT = 0xb1a, PIT_R = 0xb26, PIT_L = 0xb32, PITCHES = 0xb86, NPITCH = 12, LEFT = 2, BOTH = 3 };   // as in profile.c
static void parts(const uint8_t *p, int pos, float *out) {   // offsets as in words.c; the order is play.h's: ratings, sides and pitches, body and character
    memset(out, 0, sizeof *out * PLAY_PARTS); float *side = out + PLAY_RATED, *body = out + PLAY_BODY;
    if (pos > 10) {
        for (int i = 0; i < 4; i++) out[i] = (float)rd16(p, PIT + 2 * (size_t)i);   // stuff, control, movement, hits on balls in play
        out[4] = p[0xbfe]; out[5] = p[0xbff]; out[6] = p[0xc01]; out[7] = p[P_GROUND];   // velocity, stamina, holding runners, ground balls
        for (int i = 0; i < 3; i++) side[i] = (float)(rd16(p, PIT_L + 2 * (size_t)i) - rd16(p, PIT_R + 2 * (size_t)i));
        side[3] = p[P_THROWS] == LEFT; float best[3] = { 0 }, hard = 0, soft = 0; int n = 0; static const bool fast[NPITCH] = { [0] = true, [6] = true, [9] = true };   // four-seamer, sinker, cutter
        for (int i = 0; i < NPITCH; i++) { float v = (float)rd16(p, PITCHES + 2 * (size_t)i); if (v <= 0) continue; n++; if (fast[i]) hard = fmaxf(hard, v); else soft = fmaxf(soft, v); for (int k = 0; k < 3; k++) if (v > best[k]) { float t = best[k]; best[k] = v; v = t; } }
        side[4] = (float)n; for (int k = 0; k < 3; k++) side[5 + k] = best[k]; side[8] = hard - soft;
    } else {
        for (int i = 0; i < 5; i++) out[i] = (float)rd16(p, BAT + 2 + 2 * (size_t)i);   // power, gap, eye, strikeouts, hits on balls in play
        out[5] = p[0xc2e]; out[6] = p[0xc2f]; out[7] = glove(p, pos);   // speed, stealing, glove; then that glove's parts, baserunning, contact
        int at = pos == 2 ? 0xc1d : pos <= 6 ? 0xc16 : pos <= 9 ? 0xc1a : 0; static const int order_c[] = { 2, 1, 0 }; for (int i = 0; at && i < 3; i++) out[8 + i] = p[at + (pos == 2 ? order_c[i] : i)];   // a catcher's framing first, else his range
        out[11] = at == 0xc16 ? p[0xc19] : 0; out[12] = p[0xc31]; out[13] = (float)rd16(p, BAT);
        for (int i = 0; i < 5; i++) side[i] = (float)(rd16(p, BAT_L + 2 * (size_t)i) - rd16(p, BAT_R + 2 * (size_t)i));
        side[5] = p[P_BATS] == LEFT; side[6] = p[P_BATS] == BOTH; side[7] = p[P_THROWS] == LEFT; for (int s = 2; s <= 9; s++) side[8] += p[P_EXPERIENCE + s] >= EXPERIENCED;   // the positions he has learned
    }
    body[0] = p[P_PRONE]; body[1] = (float)rd16(p, P_HEIGHT); body[2] = (float)rd16(p, P_WEIGHT); body[3] = (float)rd16(p, P_SERVICE); body[4] = (float)log1p(fmax(0, g_salary_now(p))); body[5] = (float)(g_contract_years(p) - p[P_SALARY_YEAR]); for (int i = 0; i < PF_PERSONA; i++) body[6 + i] = (float)profile_trait(p, i);
}
static void deeds(const uint8_t *p, int pos, int season, int league, int team, int level, float *out) {   // the season's batted balls, pitches and glove
    for (int i = 0; i < PLAY_DID; i++) out[i] = NAN;
    bool pit = pos > 10; AdvBBD b; AdvPVD v; if (adv_bbd_season(p, pit, season, league, 0, &b) && b.bip > 0) { out[0] = (float)adv_bbd_avg_ev(&b); out[1] = (float)adv_bbd_barrel_pct(&b); out[2] = (float)adv_bbd_hard_pct(&b); out[3] = (float)(100 * b.gb / b.bip); out[4] = (float)b.xwoba; }
    if (adv_pvd_season(p, pit, season, league, 0, &v) && v.pitches > 0) { out[5] = (float)adv_pvd_chase_pct(&v); out[6] = (float)adv_pvd_whiff_pct(&v); out[7] = (float)adv_pvd_zone_pct(&v); if (pit) out[8] = (float)adv_pvd_velo(&v); }
    if (pit) { StatPit t; sl_pit(p, season, league, 0, &t); if (t.ip > 0) out[9] = (float)((t.k - t.bb) / t.ip); return; }
    GameZr z; AdvFldLine f; if (pos <= 9 && g_season_zr(p, season, league, team, pos, &z) && adv_fld_season(p, season, league, pos, team, &f) && f.ip > 0) out[8] = (float)((z.zr + (pos == 2 ? f.framing : 0) + (pos >= 7 ? f.arm : 0)) / f.ip * 1000);
    GameAdv a; if (b.bip > 0 && g_season_adv(p, false, season, league, team, level, &a)) out[9] = (float)(a.woba - b.xwoba);   // luck
}

// ---- where he plays --------------------------------------------------------------------------
enum { T_PARK = 0x11c, DB_PARKS = 0x108, DB_PARK_COUNT = 0x114, PARK_AVG = 0x768, PARK_AVG_L = 0x770, PARK_AVG_R = 0x778, PARK_HR = 0x790, PARK_HR_R = 0x798, PARK_HR_L = 0x7a0 };   // TEAM::get_park_factor
static void park(const uint8_t *p, int pos, int team, float *out) {   // for his side of the plate
    out[0] = out[1] = NAN; const uint8_t *t = g_team(team), *db = g_db(); int id = t ? rd32(t, T_PARK) : 0; uint8_t **all = rdptr(db, DB_PARKS); const uint8_t *k = all && id > 0 && id <= rd32(db, DB_PARK_COUNT) ? all[id - 1] : NULL; if (!k) return;
    double l = rdf64(k, PARK_AVG_L), r = rdf64(k, PARK_AVG_R), hl = rdf64(k, PARK_HR_L), hr = rdf64(k, PARK_HR_R); if (!(l > 0 && r > 0 && hl > 0 && hr > 0)) return;
    bool both = pos > 10 || p[P_BATS] == BOTH; out[0] = (float)(both ? (l + r) / 2 : p[P_BATS] == LEFT ? l : r); out[1] = (float)(both ? (hl + hr) / 2 : p[P_BATS] == LEFT ? hl : hr);
}
typedef struct { double glove[11], n[11], frame; } Norm;   // the league's average glove by position
static Norm norm_of(const PlayLine *l, int n, int season) {
    Norm a = { 0 }; for (int i = 0; i < n; i++) if (l[i].season == season && l[i].pos <= 10 && l[i].time > 0) { a.glove[l[i].pos] += l[i].time * l[i].part[7]; a.n[l[i].pos] += l[i].time; if (l[i].pos == 2) a.frame += l[i].time * l[i].part[8]; }
    for (int k = 2; k <= 10; k++) if (a.n[k] > 0) a.glove[k] /= a.n[k];
    if (a.n[2] > 0) a.frame /= a.n[2];
    return a;
}
static void behind(const PlayLine *l, int n, int season, const Norm *a, bool (^there)(int), float *out) {   // the gloves behind a club's pitchers and its catchers' framing, above the league's, by playing time
    double d = 0, dt = 0, c = 0, ct = 0; for (int i = 0; i < n; i++) if (l[i].season == season && l[i].pos <= 9 && l[i].time > 0 && there(i)) { if (l[i].pos > 2) { d += l[i].time * (l[i].part[7] - a->glove[l[i].pos]); dt += l[i].time; } else { c += l[i].time * (l[i].part[8] - a->frame); ct += l[i].time; } }
    out[0] = dt > 0 ? (float)(d / dt) : NAN; out[1] = ct > 0 ? (float)(c / ct) : NAN;
}

// ---- time lost to injuries -------------------------------------------------------------------
static int open_month = 3, open_day = 27, open_days = 186;   // playlog_setup's
static float lost(const uint8_t *p, int season) {   // the share of that season's days he was out, from the game's list of his injuries
    enum { LIST = 0x16c0, COUNT = 0x16cc, PAST = 0x20, LENGTH = 0x10, PLAYS_HURT = 0x1e, YEAR = 0x28, DAY = 0x2a, MONTH = 0x2b, LONG = 400 }; bool out[LONG] = { 0 }; int days = open_days < LONG ? open_days : LONG, sum = 0; long first = days_from_civil(season, open_month, open_day);
    for (int a = 0; a <= PAST; a += PAST) {   // those he has now, those behind him
        int n = rd32(p, COUNT + a); uint8_t **l = rdptr(p, LIST + a); if (!l || n <= 0 || n > 2000) continue;
        for (int i = 0; i < n; i++) {
            const uint8_t *r = l[i]; if (!r || r[PLAYS_HURT]) continue;
            int y = rd16(r, YEAR), m = r[MONTH], d = r[DAY], len = rd32(r, LENGTH); if (y < season - 2 || y > season || m < 1 || m > 12 || d < 1 || d > 31 || len <= 0) continue;
            long at = days_from_civil(y, m, d) - first; for (long k = at < 0 ? 0 : at; k < at + len && k < days; k++) out[k] = true;
        }
    }
    for (int k = 0; k < days; k++) sum += out[k];
    return days > 0 ? (float)sum / (float)days : NAN;
}
static bool season_line(const uint8_t *p, int season, int league, PlayLine *out, int *club) {
    *out = (PlayLine){ .season = season, .id = rd32(p, P_ID), .pos = spot(p), .age = rd16(p, P_AGE), .ovr = g_ovr(p, 0), .pot = g_pot(p, 0) }; *club = 0;
    if (out->pos < 2 || out->pos > 12 || out->ovr <= 0) return false;
    if (out->pot < out->ovr) out->pot = out->ovr;
    if (out->pos > 10) { StatPit t; sl_pit(p, season, league, 0, &t); out->time = (float)t.ip; } else { StatBat b; sl_bat(p, season, league, 1, 0, &b); out->time = (float)(b.ab + b.bb + b.hp + b.sf); }
    out->missed[0] = lost(p, season); int level = 1;
    if (out->time <= 0) {   // a big leaguer who lost it whole
        const uint8_t *t = rd32(p, P_TEAM) > 0 ? g_team(rd32(p, P_TEAM)) : NULL; if (!t || rd32(t, TEAM_PARENT) || rd32(t, TEAM_LEAGUE) != league || !(out->missed[0] > 0)) return false;
        *club = rd32(p, P_TEAM); out->time = 0;
    } else {
        bool pit = out->pos > 10; int clubs[8], n = 0, k = rd32(p, pit ? 0x1454 : 0x1354), most = -1; uint8_t **arr = rdptr(p, pit ? 0x1448 : 0x1348); double war = 0; if (!arr || k <= 0 || k > 5000) return false;
        for (int i = 0; i < k; i++) {
            const uint8_t *l = arr[i]; if (!sl_key(l, season, league, 1, 0)) continue;
            int team = rd32(l, 0x24), j = 0; while (j < n && clubs[j] != team) j++;
            if (j == n && n < 8) { clubs[n++] = team; war += record_war(p, season, l[0x30], team); }
            if (rd16(l, 0x34) > most) { most = rd16(l, 0x34); *club = team; level = l[0x30]; }   // at bats or innings: where he played most
        }
        out->war = (float)war; if (!n || !isfinite(war)) return false;
    }
    parts(p, out->pos, out->part); deeds(p, out->pos, season, league, *club, level, out->did); park(p, out->pos, *club, out->round); out->missed[1] = lost(p, season - 1); out->missed[2] = lost(p, season - 2); return true;
}
static bool strange(int id, int season, int age, int now_season) { uint8_t *p = g_player(id); return p && abs(rd16(p, P_AGE) - (now_season - season) - age) > 1; }   // a birthday may lie between
static bool put_aside(const char *path, const char *what) {   // kept for other saves to learn from, out of this one's way
    char aside[1300]; const char *name = strrchr(path, '/'); size_t at = name ? (size_t)(name + 1 - path) : 0; snprintf(aside, sizeof aside, "%.*sold-%ld-%s", (int)at, path, (long)time(NULL), path + at);
    bool ok = !rename(path, aside); ed_log("learn", "%s이 이 세이브의 선수와 맞지 않아요: 같은 이름의 예전 게임 것이라 %s", what, ok ? "따로 치웠어요" : "치우려 했지만 실패했어요"); return ok;
}
static void check_notes(const char *notes, int season) {   // a new game under an old save's name finds the old one's rating notes
    int y, m, d; g_date(&y, &m, &d); Ratings h = { 0 }; FILE *f = fopen(notes, "r"); if (!f) return;
    int odd = 0, n = 0; if (ratings_read(f, season, (int)days_from_civil(y, m, d), &h)) for (int i = 0; i < h.count; i++) if (g_player(h.rows[i].id)) { n++; odd += strange(h.rows[i].id, h.rows[i].season, h.rows[i].age, season); }
    fclose(f); free(h.rows); if (odd * 2 > n) put_aside(notes, "레이팅 기록");
}
static void gather(int league, int done, int season, int phase) {   // the season just over is read afresh: the save may have been played again from an earlier day
    bool read = phase != PLAYING && phase != PLAYING + 1; Lines a = read_lines(file, read ? done - 1 : done, 0); int had = a.n, odd = 0;
    for (int i = 0; i < a.n; i++) odd += strange(a.l[i].id, a.l[i].season, a.l[i].age, season);
    if (odd * 2 > a.n) { put_aside(file, "시즌 활약 기록"); a.n = had = 0; }
    int count = read ? g_player_count() : 0, from = a.n, *club = calloc((size_t)count + 1, sizeof *club);
    for (int i = 0; club && i < count; i++) { uint8_t *p = g_player_at(i); PlayLine l; if (p && !p[0xb8] && season_line(p, done, league, &l, &club[a.n - from]) && !add(&a, l)) break; }   // once a new season is under way his ratings are no longer those he played with
    PlayLine *l = a.l + from; int fresh_lines = a.n - from; bool played = false, told[3] = { 0 };   // told: that season's injuries are on record at all
    for (int i = 0; i < fresh_lines; i++) { played |= isfinite(l[i].did[0]); for (int j = 0; j < 3; j++) told[j] |= l[i].missed[j] > 0; }
    if (fresh_lines && !played && !told[0]) { ed_log("learn", "%d 시즌은 이 게임이 치른 시즌이 아니라 불러온 기록이라 배우지 않아요", done); a.n = from; fresh_lines = 0; }   // no batted ball, nobody hurt
    for (int i = 0; i < fresh_lines; i++) for (int j = 0; j < 3; j++) if (!told[j]) l[i].missed[j] = NAN;
    if (club && fresh_lines) {
        Norm avg = norm_of(l, fresh_lines, done); for (int i = 0; i < fresh_lines; i++) if (l[i].pos > 10) { int his = club[i]; behind(l, fresh_lines, done, &avg, ^bool(int k) { return club[k] == his; }, l[i].round + 2); }
    }
    free(club);
    free(own.l); own = a; if (a.n > had && !write_lines(file, &a)) ed_log("learn", "시즌 활약 기록을 저장하지 못했어요");
    int balls = 0; for (int i = 0; i < fresh_lines; i++) balls += isfinite(l[i].did[0]);
    if (fresh_lines) { const uint8_t *lg = g_league(league); ed_log("learn", "타구 기록이 있는 선수 %d/%d명 (리그 설정: 타구 %d, 투구 %d. 0 안 남김, 1 이번 시즌만, 2 전부)", balls, fresh_lines, lg[LG_BALLS], lg[LG_PITCHES]); }
    if (a.n) qsort(own.l, (size_t)own.n, sizeof *own.l, order);
    ed_log("learn", "시즌 활약 기록: %d 시즌까지 %d건 (새로 %d건)", done, a.n, a.n - had);
}

// ---- learning -------------------------------------------------------------------------------
static void kept_name(const char *plays, char *out, size_t cap) { snprintf(out, cap, "%s.learned", plays); }
static bool take(void) {
    char path[1300]; kept_name(file, path, sizeof path); Kept *k = malloc(sizeof *k); FILE *f = k ? fopen(path, "r") : NULL;
    bool ok = f && fread(k, sizeof *k, 1, f) == 1 && k->version == PLAYED && k->size == (int)sizeof *k && k->done <= done_season; if (f) fclose(f);
    if (ok) now = *k; free(k); return ok;
}
static Lines listen_to(const char *plays, int *saves) {   // the other saves of the same kind of league
    Lines all = { 0 }; char dir[1200]; snprintf(dir, sizeof dir, "%s", plays); char *name = strrchr(dir, '/'); if (!name) return all;
    *name++ = 0; const char *kind = strrchr(name, '.'); DIR *d = kind ? opendir(dir) : NULL; if (!d) return all;
    for (struct dirent *e; (e = readdir(d)) && *saves < KIN;) {
        const char *x = strrchr(e->d_name, '.'); if (!x || strcmp(x, kind) || !strcmp(e->d_name, name)) continue;
        char path[2300]; snprintf(path, sizeof path, "%s/%s", dir, e->d_name); Lines a = read_lines(path, INT_MAX, APART * (*saves + 1)); if (a.n) ++*saves;
        for (int i = 0; i < a.n && add(&all, a.l[i]); i++) {} free(a.l);
    }
    closedir(d); return all;
}
static void learn(Kept *k, const char *plays, Lines mine, int done, Gloves g) {
    Lines kin = listen_to(plays, &k->saves); for (int i = 0; i < kin.n; i++) with_glove(&kin.l[i], &g);
    for (int i = 0; i < mine.n; i++) with_glove(&mine.l[i], &g);
    PlayLine *past = malloc(sizeof *past * (size_t)(mine.n + 1)); PlayModel *then = malloc(sizeof *then); int first = INT_MAX, n = 0;
    for (int i = 0; i < mine.n; i++) if (mine.l[i].season < first) first = mine.l[i].season;
    if (first != INT_MAX && first < done - PLAY_YEARS + 1) first = done - PLAY_YEARS + 1;   // no room to keep how an older one went: it would be judged again every year
    if (past && then) for (int s = first + (kin.n < PLAY_LEAST); first != INT_MAX && s <= done; s++) {   // a season is judged by what was known before it
        bool known = false; for (int i = 0; i < k->nyears; i++) known |= k->years[i].season == s;
        if (known) continue;
        n = 0; for (int i = 0; i < mine.n; i++) if (mine.l[i].season < s) past[n++] = mine.l[i];
        PlayYear r; if (!play_learn(past, n, kin.l, kin.n, then) || !play_judge(then, mine.l, mine.n, s, &r)) continue;
        if (k->nyears == PLAY_YEARS) { memmove(k->years, k->years + 1, sizeof *k->years * (PLAY_YEARS - 1)); k->nyears--; }
        k->years[k->nyears++] = r; ed_log("learn", "활약 신경망: %d 시즌을 미리 맞혀 보니 오차 %.2f → %.2f (선수 %d명), 결장 오차 %.3f → %.3f", s, r.plain, r.taught, r.players, r.plain_well, r.taught_well);
    }
    double began = core_seconds(); play_learn(mine.l, mine.n, kin.l, kin.n, &k->model); began = core_seconds() - began; k->version = PLAYED; k->size = (int)sizeof *k; k->done = done; k->gloves = g;
    char path[1300], tmp[1400]; kept_name(plays, path, sizeof path); snprintf(tmp, sizeof tmp, "%s.new", path); FILE *f = fopen(tmp, "w"); bool ok = f && fwrite(k, sizeof *k, 1, f) == 1; if (f) ok = !fclose(f) && ok;
    model_keep(path, done, "", "before the next one was learned"); if (ok && !rename(tmp, path)) { char note[200]; snprintf(note, sizeof note, "error %.4f -> %.4f, time lost %.4f -> %.4f, %d seasons of players", k->model.plain, k->model.taught, k->model.well.plain, k->model.well.taught, k->model.own); model_keep(path, done, CLUB_ENGINE, note); atomic_store(&fresh, true); }
    const PlayModel *m = &k->model; if (m->plain <= 0) ed_log("learn", "활약 신경망: 이 세이브 %d건, 다른 세이브 %d개 %d건으로는 아직 배우지 않아요. 시즌이 더 쌓이면 시작해요", m->own, k->saves, m->other); else ed_log("learn", "활약 신경망 학습: 이 세이브 %d건, 다른 세이브 %d개 %d건 · 처음 보는 선수의 오차 %.2f → %.2f (반영 %.0f%%)", m->own, k->saves, m->other, m->plain, m->taught, 100 * m->share);
    ed_log("learn", "결장 신경망: 시즌 결장 비율 오차 %.3f → %.3f (반영 %.0f%%) · 평균 결장 타자 %.0f%% 선발 %.0f%% 불펜 %.0f%% · 쓰는 정보 활약 %d 결장 %d · 배우는 데 %.1f초", m->well.plain, m->well.taught, 100 * m->well.share, 100 * m->lost[0], 100 * m->lost[1], 100 * m->lost[2], m->uses, m->well.uses, began);
    free(past); free(then); free(kin.l);
}
static float my_round[2]; static bool told[2];   // the men behind my pitchers now
static void my_club(void) {
    told[0] = told[1] = false; for (int i = 0; i < own.n; i++) if (own.l[i].season == done_season) for (int j = 0; j < 2; j++) told[j] |= isfinite(own.l[i].missed[j]);
    my_round[0] = my_round[1] = NAN; int team = g_my_team(); if (!own.n || team <= 0) return;
    Norm avg = norm_of(own.l, own.n, done_season); behind(own.l, own.n, done_season, &avg, ^bool(int k) { const uint8_t *p = g_player(own.l[k].id); return p && rd32(p, P_TEAM) == team; }, my_round);
}
void playlog_setup(int league, int month, int day, int days, const Gloves *g) {
    gloves = *g;
    open_month = month; open_day = day; open_days = days;
    char notes[1200], plays[1200]; ratings_file(notes, sizeof notes); if (!notes[0]) return;
    save_file(g_rating_league() ? "kbo-plays" : "plays", plays, sizeof plays); uint8_t *lg = g_league(league); int season = g_league_season(league); if (!lg || season <= 0) return;
    int done = lg[LG_PHASE] == WINTER ? season : season - 1; bool moved = strcmp(plays, file) || done != done_season;
    if (moved) {
        snprintf(file, sizeof file, "%s", plays); done_season = done; memset(&now, 0, sizeof now); check_notes(notes, season); gather(league, done, season, lg[LG_PHASE]); atomic_store(&fresh, false); take();
    } else if (atomic_exchange(&fresh, false)) take();
    my_club();
    if (!own.n || (now.done == done && now.model.own == own.n) || atomic_exchange(&busy, true)) return;
    Lines mine = { malloc(sizeof *own.l * (size_t)own.n), own.n, own.n }; Kept *k = calloc(1, sizeof *k); char *path = strdup(file);
    if (!mine.l || !k || !path) { free(mine.l); free(k); free(path); atomic_store(&busy, false); return; }
    memcpy(mine.l, own.l, sizeof *own.l * (size_t)own.n); for (int i = 0; i < now.nyears; i++) if (now.years[i].season < done) k->years[k->nyears++] = now.years[i];
    Gloves then = gloves; dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ learn(k, path, mine, done, then); free(mine.l); free(k); free(path); atomic_store(&busy, false); });
}
const Gloves *playlog_gloves(void) { return now.done ? &now.gloves : &gloves; }
enum { SEEN = 4 };   // the network looks back two seasons
static const PlayLine *lines_of(int id, int *n) {
    int lo = 0, hi = own.n; while (lo < hi) { int m = (lo + hi) / 2; if (own.l[m].id < id) lo = m + 1; else hi = m; }
    int e = lo; while (e < own.n && own.l[e].id == id) e++;
    static PlayLine his[SEEN]; if (e - lo > SEEN) lo = e - SEEN;
    for (int i = lo; i < e; i++) { his[i - lo] = own.l[i]; with_glove(&his[i - lo], playlog_gloves()); }
    *n = e - lo; return his;
}
static PlayLine to_come(const uint8_t *p, int pos, int age, int ovr, int pot) {   // playing for me
    PlayLine man = { .season = done_season + 1, .id = rd32(p, P_ID), .pos = pos, .age = age, .ovr = ovr, .pot = pot, .missed = { NAN, told[0] ? lost(p, done_season) : NAN, told[1] ? lost(p, done_season - 1) : NAN } };
    parts(p, pos, man.part); park(p, pos, g_my_team(), man.round); if (pos > 10) memcpy(man.round + 2, my_round, sizeof my_round); with_glove(&man, playlog_gloves()); return man;
}
double playlog_edge(const uint8_t *p, int pos, int age, int ovr, int pot) {
    if (now.model.share <= 0 || !own.n) return 0;
    PlayLine man = to_come(p, pos, age, ovr, pot); int n; const PlayLine *his = lines_of(man.id, &n); return play_edge(&now.model, his, n, &man);
}
double playlog_health(const uint8_t *p, int pos, int age, int ovr, int pot, int ahead) {
    if (now.model.well.share <= 0 || !own.n) return 1;
    PlayLine man = to_come(p, pos, age + ahead, ovr, pot); man.season += ahead; if (ahead) { man.missed[2] = ahead == 1 ? man.missed[1] : NAN; man.missed[1] = NAN; }   // the seasons between are not played yet
    int n; const PlayLine *his = lines_of(man.id, &n); return play_health(&now.model, his, n, &man);
}
void playlog_growth(const LearnNote *n) { growth = *n; grown = true; }
bool play_report(PlayReport *o) {
    if (atomic_load(&fresh) && atomic_exchange(&fresh, false)) take();
    const PlayModel *m = &now.model; *o = (PlayReport){ .own = own.n, .other = m->other, .saves = now.saves, .seasons = m->seasons, .share = m->share, .uses = m->uses, .well_share = m->well.share, .well_plain = m->well.plain, .well_taught = m->well.taught, .plain = m->plain, .taught = m->taught, .nyears = now.nyears, .growth = growth, .grown = grown, .busy = atomic_load(&busy) };
    memcpy(o->years, now.years, sizeof o->years); steerlog_report(&o->steer); return own.n > 0;
}
