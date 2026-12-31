#include "votes.h"
#include "club.h"
#include "core.h"
#include "evaluation/awards.h"
#include "game.h"
#include <stdlib.h>
#include <string.h>

// LEAGUE::get_award_winners draws a voter (1-1024, whose taste is seeded by his number) for every club in the league and adds up the
// points of his ballot; PLAYER::get_award_performance is a man's score in the eyes of a voter (0: without taste).
static double (*score_fn)(void *player, void *league, int sub, int voter, int award, int pos);
static int (*position_fn)(const void *player, int year, int league, int sub, uint8_t fielders, uint8_t x), (*dh_fn)(const void *player, int year, int league, int x, int sub);
static uint8_t (*rookie_fn)(const void *player, int league);
static int (*teams_fn)(void *league, short sub);
enum { LG_YEAR = 0x4644, LG_ID = 0x4e80, LG_GAMES = 0x3dc, LG_PITCHER_MVP = 0x38d, TM_SUB = 0x124,
       A_PA = 0x134, A_G = 0x2cc, A_GS = 0x2d0, A_IP = 0x298, VOTERS = 60, VOTER_STEP = 17, POSITIONS = 10 };
void votes_init(void) {
    score_fn = (void *)sym("__ZN6PLAYER21get_award_performanceEP6LEAGUEii9AW_AWARDSi");
    position_fn = (void *)sym("__ZNK6PLAYER17get_position_yearEiiihh"); dh_fn = (void *)sym("__ZNK6PLAYER12get_dh_gamesEiiii"); rookie_fn = (void *)sym("__ZNK6PLAYER9is_rookieEi"); teams_fn = (void *)sym("__ZN6LEAGUE19get_number_of_teamsEs");
    if (!score_fn || !position_fn || !dh_fn || !rookie_fn || !teams_fn) ed_log("votes", "어워드 점수 함수를 찾지 못해 에디터 추정 점수를 써요");
}
// Scoring refills what the player keeps about the split he shows (batting +0x100, pitching +0x260, fielding +0x470): put it back, except the
// text each block owns at +8.
static const struct { int from, to; } KEPT[] = { { 0x120, 0x260 }, { 0x280, 0x470 }, { 0x490, 0x560 } };
typedef struct { uint8_t bytes[0x500]; } Kept;
static void keep(Kept *k, uint8_t *p, bool back) { size_t at = 0; for (int i = 0; i < 3; i++) { size_t n = (size_t)(KEPT[i].to - KEPT[i].from); if (back) memcpy(p + KEPT[i].from, k->bytes + at, n); else memcpy(k->bytes + at, p + KEPT[i].from, n); at += n; } }
typedef struct { uint8_t *p; int id, spot, bat; bool starter, reliever, rookie; } Man;

static void run(uint8_t *lg, int sub, int award, int pos, const Man *m, int n, int clubs, VoteRace *r) {
    *r = (VoteRace){ .award = award, .pos = pos }; const Man *top[VOTE_MEN];
    for (int i = 0; i < n; i++) {
        bool in = award == VOTE_MVP ? m[i].spot != 1 || lg[LG_PITCHER_MVP] : award == VOTE_CY ? m[i].spot == 1 && m[i].starter : award == VOTE_RELIEF ? m[i].spot == 1 && m[i].reliever : award == VOTE_ROOKIE ? m[i].rookie : award == VOTE_BAT ? m[i].bat == pos : m[i].spot == pos;
        double s = in ? score_fn(m[i].p, lg, sub, 0, award, m[i].spot == 10 ? 0 : m[i].spot) : 0; if (!(s > 0)) continue;
        int j = r->n < VOTE_MEN ? r->n++ : s > r->score[VOTE_MEN - 1] ? VOTE_MEN - 1 : -1; if (j < 0) continue;
        while (j > 0 && r->score[j - 1] < s) { r->score[j] = r->score[j - 1]; top[j] = top[j - 1]; j--; }
        r->score[j] = s; top[j] = &m[i];
    }
    if (!r->n) return;
    double see[VOTERS * VOTE_MEN], pt[VOTE_MEN], first[VOTE_MEN], win[VOTE_MEN], plain[VOTE_MEN];
    for (int v = 0; v < VOTERS; v++) for (int i = 0; i < r->n; i++) see[v * r->n + i] = score_fn(top[i]->p, lg, sub, 1 + v * VOTER_STEP, award, top[i]->spot == 10 ? 0 : top[i]->spot);
    award_vote(award, see, r->n, VOTERS, clubs, pt, first, win); memcpy(plain, r->score, sizeof plain);
    bool used[VOTE_MEN] = { false };
    for (int k = 0; k < r->n; k++) {
        int b = -1; for (int i = 0; i < r->n; i++) if (!used[i] && (b < 0 || pt[i] > pt[b])) b = i;
        used[b] = true; r->id[k] = top[b]->id; r->score[k] = plain[b]; r->points[k] = pt[b]; r->firsts[k] = first[b]; r->chance[k] = win[b];
    }
}
int vote_races(int sub, VoteRace *out, int cap) {
    uint8_t *mine = g_solo_db() ? g_team(g_my_team()) : NULL, *lg = mine ? g_league(rd32(mine, TEAM_LEAGUE)) : NULL; int nr = 0, n = 0, count = g_player_count(), clubs = 0;
    if (!lg || !score_fn || !position_fn || !dh_fn || !rookie_fn || !teams_fn || !g_owner_thread() || cap < VOTE_RACES) return 0;
    int id = rd32(lg, LG_ID), year = rd16(lg, LG_YEAR), games = rd16(lg, LG_GAMES); if (id != rd32(mine, TEAM_LEAGUE) || club_viewed() != year) return 0;
    clubs = teams_fn(lg, -1);
    enum { MEN = 1600 }; Man *m = calloc(MEN, sizeof *m); Kept *was = calloc(MEN, sizeof *was); if (!m || !was) { free(m); free(was); return 0; }
    for (int i = 0; i < count && n < MEN; i++) {
        uint8_t *p = g_player_at(i), *t = p && rd32(p, P_TEAM) > 0 ? g_team(rd32(p, P_TEAM)) : NULL; if (!t || rd32(t, TEAM_LEAGUE) != id || rd32(t, TM_SUB) != sub) continue;
        Man *x = &m[n]; Kept *k = &was[n]; keep(k, p, false); *x = (Man){ .p = p, .id = rd32(p, P_ID) };
        double any = score_fn(p, lg, sub, 0, VOTE_ROOKIE, 0);   // fills his season
        int g = rd32(p, A_G), gs = rd32(p, A_GS); x->starter = gs > 10 || gs > g / 3; x->reliever = !x->starter && g > games / 4;
        x->spot = position_fn(p, year, id, 0, 0, 0); if (!x->spot) x->spot = p[P_POSITION];
        int fields = position_fn(p, year, id, 0, 1, 0); x->bat = fields ? fields : dh_fn(p, year, id, 0, sub) > games / 3 ? 10 : x->spot;
        if (!(any > 0) && rd32(p, A_PA) <= 0 && g <= 0) { keep(k, p, true); continue; }
        x->rookie = rookie_fn(p, id); n++;
    }
    static const int whole[] = { VOTE_MVP, VOTE_CY, VOTE_RELIEF, VOTE_ROOKIE };
    for (int a = 0; n && a < 4; a++) run(lg, sub, whole[a], 0, m, n, clubs, &out[nr++]);
    for (int pos = 1; n && pos <= POSITIONS; pos++) { if (pos < 10) run(lg, sub, VOTE_GLOVE, pos, m, n, clubs, &out[nr++]); if (pos > 1) run(lg, sub, VOTE_BAT, pos, m, n, clubs, &out[nr++]); }
    for (int i = 0; i < n; i++) keep(&was[i], m[i].p, true);
    free(m); free(was); return nr;
}
