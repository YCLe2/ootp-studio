#include "league_now.h"
#include "core.h"
#include "advstats.h"
#include "evaluation/gloves.h"
#include "evaluation/league.h"
#include "profile.h"
#include "statline.h"
#include "stove.h"
#include <string.h>

enum { TM_LEAGUE = TEAM_LEAGUE, FULL_IP = 1300, PRIOR = 20, P_XP = 0xc20, KNOWS = 150, MEN = 4000, USEFUL = 40, P_RETIRED = 0x40 };   // innings a regular fields; full seasons the usual worth of a position counts for beside the league's own
typedef struct { double n, x, xx, y, xy; } Line;
// Runs saved a full season against fielding tools, at every position, over the league's regulars.
static void fielding(int league, int season, double worth[11]) {
    Line fit[11] = { { 0 } };
    for (int i = 0, count = g_player_count(); i < count; i++) {
        uint8_t *p = g_player_at(i), *t = p && rd32(p, P_TEAM) > 0 && p[P_POSITION] != 1 ? g_team(rd32(p, P_TEAM)) : NULL; if (!t || rd32(t, TM_LEAGUE) != league) continue;
        for (int y = season - 1; y <= season; y++) for (int pos = 2; pos < 10; pos++) {
            AdvFldLine f; GameZr z; if (!adv_fld_season(p, y, league, pos, 0, &f) || f.ip < FULL_IP / 10.0) continue;
            double tools = profile_field(p, pos); if (tools <= 0 || !g_season_zr(p, y, league, 0, pos, &z)) continue;
            double runs = (z.zr + (pos == 2 ? f.framing : 0) + (pos > 6 ? f.arm : 0)) * FULL_IP / f.ip, w = f.ip / FULL_IP, x = (tools - 50) / 10.0; if (!isfinite(runs)) continue;
            Line *l = &fit[pos]; l->n += w; l->x += w * x; l->xx += w * x * x; l->y += w * runs; l->xy += w * x * runs;
        }
    }
    for (int pos = 2; pos < 10; pos++) {
        Line *l = &fit[pos]; double apart = l->n > 0 ? l->xx - l->x * l->x / l->n : 0; if (apart <= 0) continue;
        worth[pos] = fmax(0, (l->xy - l->x * l->y / l->n + PRIOR * worth[pos]) / (apart + PRIOR));
    }
}
// What the game's overall already counts of fielding: its own ratings tell, whatever league the men play in.
static void counted(LeagueRuns *L) {
    typedef struct { double bat[MEN], field[MEN], all[MEN]; int n; } Men; Men *m = calloc(11, sizeof *m); if (!m) return;
    for (int i = 0, count = g_player_count(); i < count; i++) {
        uint8_t *p = g_player_at(i); int pos = p ? p[P_POSITION] : 0; if (pos < 2 || pos > 9 || p[P_DELETED] || p[P_RETIRED] || p[P_XP + pos] < KNOWS || m[pos].n == MEN) continue;
        int bat = g_ovr(p, 10), all = g_ovr(p, pos); double tools = all >= USEFUL && bat > 0 ? profile_field(p, pos) : 0; if (tools <= 0) continue;
        Men *q = &m[pos]; q->bat[q->n] = bat; q->all[q->n] = all; q->field[q->n++] = tools;
    }
    for (int pos = 2; pos < 10; pos++) overall_counts(m[pos].bat, m[pos].field, m[pos].all, m[pos].n, &L->counted[pos], &L->usual[pos]);   // too few: as it usually is
    free(m);
}
static bool measure(int league, LeagueRuns *out) {
    StatBat s = { 0 }; double ip = 0, er = 0; static struct { double pa, ovr; } men[MEN]; static StatBat line[MEN]; int nmen = 0; int season = g_league_season(league);
    for (int i = 0, count = g_player_count(); i < count; i++) {
        uint8_t *p = g_player_at(i), *t = p && rd32(p, P_TEAM) > 0 ? g_team(rd32(p, P_TEAM)) : NULL; if (!t || rd32(t, TM_LEAGUE) != league) continue;
        for (int y = season - 1; y <= season; y++) {
            StatBat b; sl_bat(p, y, league, 1, 0, &b); int bat = p[P_POSITION] != 1 ? g_ovr(p, 10) : 0;
            if (bat > 0 && nmen < MEN && b.ab + b.bb + b.hp + b.sf > 0) { men[nmen].pa = b.ab + b.bb + b.hp + b.sf; men[nmen].ovr = bat; memcpy(&line[nmen++], &b, sizeof b); }
            double *a = (double *)&s; const double *q = (const double *)&b; for (size_t k = 0; k < sizeof s / sizeof(double); k++) a[k] += q[k];
            if (p[P_POSITION] == 1) { StatPit h; sl_pit(p, y, league, 0, &h); ip += h.ip; er += h.er; }
        }
    }
    double pa = s.ab + s.bb + s.hp + s.sf, single = s.h - s.d - s.t - s.hr; if (pa < 5000 || ip < 1000) return false;   // a week of a league's games
    double rate[EV_N] = { pa - s.h - s.bb - s.hp, s.bb + s.hp, single, s.d, s.t, s.hr }, weight[EV_N] = { 0 }, scale = 0; const double *game = stove_woba(league);
    if (game) { weight[EV_WALK] = (game[2] * (s.bb - s.ibb) + game[3] * s.hp) / fmax(1, s.bb + s.hp); for (int k = 0; k < 4; k++) weight[EV_1B + k] = game[4 + k]; scale = game[1]; }
    EnvRec e; double runs = env_get(season, &e) || env_get(season - 1, &e) ? e.r : 9 * er / ip;
    LeagueRuns L = league_runs_of(rate, 9 * pa / ip, runs, game ? weight : NULL, scale); fielding(league, season, L.glove); counted(&L);
    static double pa_[MEN], bat_[MEN], runs_[MEN];
    for (int i = 0; i < nmen; i++) { const StatBat *b = &line[i]; double one = b->h - b->d - b->t - b->hr; pa_[i] = men[i].pa; bat_[i] = men[i].ovr; runs_[i] = (L.weight[EV_WALK] * (b->bb + b->hp) + L.weight[EV_1B] * one + L.weight[EV_2B] * b->d + L.weight[EV_3B] * b->t + L.weight[EV_HR] * b->hr) / men[i].pa / L.scale; }
    L.bat_point = bat_point_of(pa_, bat_, runs_, nmen, L.bat_point);
    *out = L; return true;
}
void league_now(LeagueRuns *out) {
    static struct { const uint8_t *db; int league, y, m, d; } seen; static LeagueRuns now; static LeagueRuns usual; if (!usual.scale) usual = *league_runs();
    uint8_t *mine = g_solo_db() ? g_team(g_my_team()) : NULL; int league = mine ? rd32(mine, TM_LEAGUE) : 0, y = 0, m = 0, d = 0;
    if (league <= 0 || !g_owner_thread()) { *out = *league_runs(); return; }
    g_date(&y, &m, &d);
    if (seen.db != g_solo_db() || seen.league != league || seen.y != y || seen.m != m || seen.d != d) {
        seen.db = g_solo_db(); seen.league = league; seen.y = y; seen.m = m; seen.d = d; if (!measure(league, &now)) { now = usual; counted(&now); }
        ed_log("league", "리그 득점 환경(%s): 타석당 %.3f점 · 9이닝 %.2f점 · 평균 wOBA %.3f (배율 %.2f) · 볼넷 %.2f 1루타 %.2f 2루타 %.2f 3루타 %.2f 홈런 %.2f · 수비 10점의 시즌 득점: 포 %.1f 1루 %.1f 2루 %.1f 3루 %.1f 유 %.1f 좌 %.1f 중 %.1f 우 %.1f · 타격 10점 %.1f점 · 종합이 세는 수비 비중: 포 %.2f 1루 %.2f 2루 %.2f 3루 %.2f 유 %.2f 좌 %.2f 중 %.2f 우 %.2f · 보통 수비 %.0f %.0f %.0f %.0f %.0f %.0f %.0f %.0f",
               now.measured ? "이 세이브" : "기록 전, 기본값", now.runs_pa, now.runs_game, now.woba, now.scale, now.weight[1], now.weight[2], now.weight[3], now.weight[4], now.weight[5],
               now.glove[2], now.glove[3], now.glove[4], now.glove[5], now.glove[6], now.glove[7], now.glove[8], now.glove[9], now.bat_point * 6000,
               now.counted[2], now.counted[3], now.counted[4], now.counted[5], now.counted[6], now.counted[7], now.counted[8], now.counted[9],
               now.usual[2], now.usual[3], now.usual[4], now.usual[5], now.usual[6], now.usual[7], now.usual[8], now.usual[9]);
    }
    league_runs_use(&now); *out = now;
}
