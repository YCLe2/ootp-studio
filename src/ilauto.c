// Injured list automation for my club (부상자 명단 자동 관리).
//
// Once per sim day, right after WORLD::advance_world moved the date, with the save option on, my club a
// parent club (TEAM+0x130 == 0) whose league is in its regular season (LEAGUE+0x4640 == 2) and has an
// injured list, and the game's own AI not already running my roster (TEAM::may_update(0) false):
//   1. Placement. An active player out at least the IL minimum (LEAGUE+0x270 days for hitters, +0x271
//      for pitchers, as TEAM::put_on_dl picks them) goes on the IL; out at least the long IL length
//      (+0x272) or for good, on the long list. Wait for a diagnosis when the game has
//      no duration estimate. Day-to-day knocks are left alone.
//   2. Activation. An IL player whose minimum stint is served (PLAYER+0x7eb counted down to 0 by
//      PLAYER::update_injury) and who is healthy comes off: after a long injury (original length 31+
//      days, the game AI's threshold in TEAM::activate_from_dl, or the long list) a pitcher first goes on a rehab
//      assignment - activate_from_dl + rehab_player, the AI's own sequence - and is recalled in step 3;
//      otherwise he is activated as the UI does it (put_on_active_roster, then activate_from_dl).
//   3. Rehab over. advance_world counts PLAYER+0x8b2 down and ends the assignment at 0; that player is
//      recalled.
//   4. Roster. Every move keeps the active roster optimal with safe moves only: a spot opened by an IL
//      placement is filled by the best healthy 40-man player of the same kind (pitcher, catcher, the
//      vacated fielding position); a returning player takes the place of the weakest same-kind active
//      player who can be optioned (options left, no refusal, not on waivers), or is optioned himself when
//      he is the weakest. Nobody is released, designated for assignment or put on waivers.
// Every move goes through the game's own transaction functions, so it shows in the transaction news.
//
// Layout (27.6.88): TEAM +0x130 parent club id, +0x134 int[40] affiliate ids, +0x2aa0 int[200] active
// roster, +0x2dc0 int[200] 40-man roster, +0x30e0 int[200] injured list. PLAYER +0x7eb IL days left,
// +0x863 on the IL, +0x864 on the long IL, +0x882 / +0x8ae waiver states, +0x89c restricted list,
// +0x8b2 rehab days left, +0x8be military service (the last two read by activate_from_dl's news).
#include "features.h"
#include "core.h"
#include "game.h"
#include "core/membership.h"
#include "store.h"
#include "roles.h"
#include "roster.h"
#include "fa.h"
#include <stdio.h>
#include <string.h>

enum { T_PARENT = 0x130, T_AFFIL = 0x134, AFFIL_MAX = 40, T_ACTIVE = 0x2aa0, T_FORTY = 0x2dc0, T_IL = 0x30e0, LIST_MAX = 200 };
enum { LG_OPTIONS = 0x23d, LG_FORTY = 0x24c, LG_IL_HIT = 0x270, LG_IL_PIT = 0x271, LG_IL_LONG = 0x272, LG_PHASE = 0x4640 };
enum { PHASE_SEASON = 2, PHASE_PLAYOFFS = 3 };
enum { P_CAREER_ENDING = 0x7ea, P_IL_DAYS = 0x7eb, P_ON_IL = 0x863, P_IL_LONG = 0x864, P_RETURNED = 0x869, P_WAIVER = 0x882, P_RESTRICTED = 0x89c, P_WAIVER2 = 0x8ae,
       P_REHAB = 0x8b2, P_MILITARY = 0x8be };
enum { POS_P = 1, POS_C = 2, REHAB_AFTER = 31, INJURY_SPECIAL = 1000 };

static uint8_t (*put_on_dl_fn)(void *team, void *p, uint8_t long_il, uint8_t silent);
static uint8_t (*activate_fn)(void *team, void *p, uint8_t no_rehab, uint8_t silent);
static uint8_t (*rehab_fn)(void *team, void *p, uint8_t silent, uint8_t any_level);
static uint8_t (*put_active_fn)(void *team, void *p);
static uint8_t (*put_forty_fn)(void *team, void *p, uint8_t flag);
static uint8_t (*forty_full_fn)(void *team);
static uint8_t (*active_full_fn)(void *team);
static uint8_t (*demote_fn)(void *team, void *p, int dest, uint8_t silent);   // moves p from his club to dest
static uint8_t (*promote_fn)(void *team, void *p, int dest);                  // moves p from his club to dest
static uint8_t (*may_update_fn)(const void *team, int what, uint8_t flag);
static void *(*highest_minor_fn)(void *team);
static int (*inj_left_fn)(void *p, void *injury);
static int (*inj_orig_fn)(void *p);
static uint8_t (*dtd_fn)(const void *p);
static uint8_t (*can_pitch_fn)(const void *p, int flag);
static uint8_t (*out_of_options_fn)(const void *p);
static uint8_t (*refuses_fn)(void *p, int kind);

static bool il_on(void) {
    const char *save = g_solo_db() ? g_save_raw() : NULL;
    if (!save || !store_flags(save).il_auto) return false;
    return g_league_editor() != LEAGUE_EDITOR_GENERAL;
}

// ---- small helpers -------------------------------------------------------------------
static bool in_list(const uint8_t *team, int off, int id) { return list_has(team + off, id); }
static int list_ids(const uint8_t *team, int off, int *out) { return list_members(team + off, out); }
static int pos_of(const uint8_t *p) { return p[P_POSITION]; }
static bool is_pitcher(const uint8_t *p) { return pos_of(p) == POS_P; }
static int injury_left(uint8_t *p) { int d = inj_left_fn(p, NULL); return d < 0 ? 0 : d; }
static bool healthy(uint8_t *p) { return injury_left(p) == 0; }
// Rating used to rank players for a spot: the overall at a fielding position when one is given.
static int score(const uint8_t *p, int pos) { return g_ovr(p, pos >= 2 && pos <= 9 ? pos : 0); }
static const char *name_of(uint8_t *p, char *buf, size_t cap) {
    if (!g_player_name(p, buf, cap)) snprintf(buf, cap, "선수 %d", rd32(p, P_ID));
    return buf;
}
static int active_catchers(const uint8_t *team) {
    int ids[LIST_MAX], n = list_ids(team, T_ACTIVE, ids), c = 0;
    for (int i = 0; i < n; i++) { uint8_t *q = g_player(ids[i]); if (q && pos_of(q) == POS_C) c++; }
    return c;
}
static int affiliate_dest(uint8_t *team) {
    uint8_t *t = highest_minor_fn(team);
    return t ? rd32(t, TEAM_ID) : 0;
}
// Some affiliate is playing, so rehab_player has a club to send him to (it picks the first one in season).
static bool rehab_possible(const uint8_t *team) {
    int my = rd32(team, TEAM_ID);
    for (int i = 0; i < AFFIL_MAX; i++) {
        uint8_t *a = g_team(rd32(team, T_AFFIL + i * 4));
        uint8_t *lg = a && rd32(a, TEAM_ID) != my ? g_league(rd32(a, TEAM_LEAGUE)) : NULL;
        if (lg && lg[LG_PHASE] <= PHASE_PLAYOFFS) return true;
    }
    return false;
}
static bool can_option(uint8_t *p, const uint8_t *lg, int dest) {
    if (!foreigner_fits(g_team(dest), p, NULL)) return false;
    if (p[P_WAIVER] || p[P_WAIVER2] || rd16(p, P_REHAB) > 0) return false;
    if (lg[LG_OPTIONS] && out_of_options_fn(p)) return false;
    return !refuses_fn(p, 0);
}
// A 40-man spot, when the league keeps a 40-man roster (the long IL takes players off it).
static bool ensure_forty(uint8_t *team, const uint8_t *lg, uint8_t *p) {
    if (!rd16(lg, LG_FORTY) || in_list(team, T_FORTY, rd32(p, P_ID))) return true;
    if (forty_full_fn(team)) return false;
    put_forty_fn(team, p, 0);
    return in_list(team, T_FORTY, rd32(p, P_ID));
}

// Report a stuck player once, not every day.
static int stuck_ids[64], stuck_n;
static void report_stuck(uint8_t *p, const char *why) {
    int id = rd32(p, P_ID);
    for (int i = 0; i < 64; i++) if (stuck_ids[i] == id) return;
    stuck_ids[stuck_n++ % 64] = id;
    char nm[96]; ed_log("il", "%s: %s", name_of(p, nm, sizeof nm), why);
}
static void clear_stuck(const uint8_t *p) {
    int id = rd32(p, P_ID);
    for (int i = 0; i < 64; i++) if (stuck_ids[i] == id) stuck_ids[i] = 0;
}

// ---- moves ------------------------------------------------------------------------------
// Onto my active roster: off the IL (as the UI's activate), from my own club or from an affiliate.
static bool bring_up(uint8_t *team, const uint8_t *lg, uint8_t *p) {
    int my = rd32(team, TEAM_ID), id = rd32(p, P_ID);
    if (!foreigner_fits(team, p, NULL)) return false;
    if (!ensure_forty(team, lg, p)) return false;
    if (p[P_ON_IL]) {
        if (!put_active_fn(team, p)) return false;
        activate_fn(team, p, 1, 0);
    } else if (rd32(p, P_TEAM) == my || rd16(p, P_REHAB) > 0) {
        // on a rehab assignment: the recall (put_on_active_roster) also ends it; promote_to would not
        if (!put_active_fn(team, p)) return false;
    } else {
        if (active_full_fn(team)) return false;
        promote_fn(team, p, my);
    }
    return in_list(team, T_ACTIVE, id) && !p[P_ON_IL];
}
// To the top affiliate (an option). From the IL: activated and optioned, as the UI does it.
static bool send_down(uint8_t *team, uint8_t *p, int dest) {
    if (!dest) return false;
    if (p[P_ON_IL]) {
        activate_fn(team, p, 1, 0);
        if (p[P_ON_IL]) return false;
    }
    demote_fn(team, p, dest, 0);
    return rd32(p, P_TEAM) == dest;
}

// The weakest active player of p's kind who can be optioned; catchers stay at two or more.
static uint8_t *weakest(uint8_t *team, const uint8_t *lg, const uint8_t *p, int dest, int *out_score) {
    int ids[LIST_MAX], n = list_ids(team, T_ACTIVE, ids), catchers = active_catchers(team);
    uint8_t *best = NULL; int bs = 0;
    for (int i = 0; i < n; i++) {
        uint8_t *q = g_player(ids[i]);
        if (!q || q == p || is_pitcher(q) != is_pitcher(p)) continue;
        if (pos_of(q) == POS_C && pos_of(p) != POS_C && catchers <= 2) continue;
        if (!can_option(q, lg, dest) || !foreigner_fits(team, (void *)p, q)) continue;
        int s = score(q, 0);
        if (!best || s < bs) { best = q; bs = s; }
    }
    if (out_score) *out_score = bs;
    return best;
}

// Spots opened today by IL placements, by the position of the player who left.
enum { VAC_STARTER = 11 };
typedef struct { int pos[LIST_MAX]; int n; StaminaScale scale; } Vacancies;
static int find_vacancy(const Vacancies *v, const uint8_t *p) {
    for (int k = 0; k < v->n; k++)
        if (v->pos[k] == VAC_STARTER ? is_pitcher(p) && starter_eligible(g_stamina(p, v->scale)) :
            v->pos[k] == POS_P ? is_pitcher(p) : v->pos[k] == pos_of(p)) return k;
    return -1;
}

// A player coming back (off the IL, or from a rehab assignment) gets a spot opened today for his kind,
// or room nobody else waits for, or the place of the weakest same-kind active player who can be
// optioned when he is better than him (or must come up: off the IL with no option left). Otherwise
// he is optioned (off the IL) or stays in the minors (after rehab). False: nothing could be done.
static bool place_returning(uint8_t *team, const uint8_t *lg, uint8_t *p, Vacancies *vac, int *moves) {
    char nm[96], vn[96];
    int my = rd32(team, TEAM_ID), dest = affiliate_dest(team);
    // off the IL, activated already, or at the end of a rehab assignment (the game will not advance a
    // day until he is placed): he has to land somewhere
    bool rehab_end = rd32(p, P_TEAM) != my && rd16(p, P_REHAB) > 0;
    bool must = p[P_ON_IL] || rd32(p, P_TEAM) == my || rehab_end;
    name_of(p, nm, sizeof nm);
    int vacancy = find_vacancy(vac, p);
    bool fits = foreigner_fits(team, p, NULL);
    if (fits && !active_full_fn(team) && (vacancy >= 0 || vac->n == 0)) {
        if (bring_up(team, lg, p)) {
            if (vacancy >= 0) vac->pos[vacancy] = vac->pos[--vac->n];
            (*moves)++; clear_stuck(p); ed_log("il", "%s 복귀: 빈 자리로 액티브 등록", nm); return true;
        }
        report_stuck(p, "복귀 보류 — 게임에서 액티브 등록을 완료하지 못했어요");
        return false;
    }
    int vs; uint8_t *v = weakest(team, lg, p, dest, &vs);
    int ps = score(p, 0);
    bool p_optionable = dest && can_option(p, lg, dest);
    if (v && dest && (vs < ps || (must && !p_optionable))) {
        if (!ensure_forty(team, lg, p)) { report_stuck(p, "복귀 보류 — 40인 로스터에 자리가 없어요"); return false; }
        name_of(v, vn, sizeof vn);
        if (!send_down(team, v, dest)) { report_stuck(p, "복귀 보류 — 자리를 비울 선수를 내리지 못했어요"); return false; }
        if (bring_up(team, lg, p)) {
            (*moves) += 2; clear_stuck(p);
            ed_log("il", "%s 복귀: %s(능력 %d)를 마이너로 내리고 액티브 등록(능력 %d)", nm, vn, vs, ps);
            return true;
        }
        bring_up(team, lg, v);   // put the optioned player back where he was
        report_stuck(p, "복귀 보류 — 액티브 로스터 등록에 실패했어요");
        return false;
    }
    if (rehab_end && p_optionable) {   // stays down: the assignment ends, he is optioned to the top affiliate
        wr16(p, P_REHAB, 0);
        if (rd32(p, P_TEAM) != dest) demote_fn(team, p, dest, 0);
        (*moves)++; clear_stuck(p);
        ed_log("il", "%s: 재활 종료 → 마이너 잔류(같은 유형 액티브 선수보다 능력이 낮음, 소속 팀 %d)", nm, rd32(p, P_TEAM));
        return true;
    }
    if (must && p_optionable) {
        bool il = p[P_ON_IL];
        if (send_down(team, p, dest)) {
            (*moves)++; clear_stuck(p);
            ed_log("il", "%s: %s마이너로(같은 유형 액티브 선수보다 능력이 낮음)", nm, il ? "IL 해제 후 " : "");
            return true;
        }
        report_stuck(p, "IL 해제 보류 — 마이너로 보내지 못했어요");
        return false;
    }
    if (!must) { clear_stuck(p); ed_log("il", "%s: 재활 종료, 액티브 선수들보다 능력이 낮아 마이너에 남겨요", nm); return true; }
    report_stuck(p, fits ? "IL 해제 보류 — 액티브 자리가 없고 내릴 수 있는 선수가 없어요" : "IL 해제 보류 — 리그의 외국인 등록 한도 안에서 비울 자리가 없어요");
    return false;
}

// Best healthy call-up from my affiliates for a spot left by a player of kind `pos`: from the 40-man
// roster when the league keeps one (from_forty), otherwise from the whole organisation. Counts why
// players were passed over, for the log when nobody is found.
typedef struct { int seen, active, kind, il, waiver, rehab, hurt, org, foreign; } CallupWhy;
static uint8_t *best_callup(uint8_t *team, StaminaScale scale, int pos, const int *taken, int ntaken, bool from_forty, CallupWhy *why) {
    int my = rd32(team, TEAM_ID);
    bool want_catcher = pos == POS_C && active_catchers(team) < 2;
    uint8_t *best = NULL; int bs = 0;
    int forty[LIST_MAX], nforty = from_forty ? list_ids(team, T_FORTY, forty) : 0;
    for (int i = 0, n = from_forty ? nforty : g_player_count(); i < n; i++) {
        uint8_t *q = from_forty ? g_player(forty[i]) : g_player_at(i);
        if (!q) continue;
        why->seen++;
        int t = rd32(q, P_TEAM); if (t <= 0 || t == my) { why->active++; continue; }
        if (((pos == POS_P || pos == VAC_STARTER) != is_pitcher(q)) || (want_catcher && pos_of(q) != POS_C) || (pos == VAC_STARTER && !starter_eligible(g_stamina(q, scale)))) { why->kind++; continue; }
        int id = rd32(q, P_ID); bool skip = false;
        for (int k = 0; k < ntaken; k++) if (taken[k] == id) skip = true;
        if (skip) { why->kind++; continue; }
        if (q[P_ON_IL] || q[P_RESTRICTED] || q[P_MILITARY]) { why->il++; continue; }
        if (q[P_WAIVER] || q[P_WAIVER2]) { why->waiver++; continue; }
        if (rd16(q, P_REHAB) > 0) { why->rehab++; continue; }
        if (!healthy(q)) { why->hurt++; continue; }
        if (!from_forty && in_list(team, T_FORTY, id)) continue;   // already looked at
        if (!g_mine(q)) { why->org++; continue; }
        if (!foreigner_fits(team, q, NULL)) { why->foreign++; continue; }
        int s = pos == VAC_STARTER ? g_ovr(q, 11) : pos == POS_P ? g_ovr(q, 12) : score(q, pos);
        if (s <= 0) { why->kind++; continue; }
        if (!best || s > bs) { best = q; bs = s; }
    }
    return best;
}

// ---- rehab tracking ------------------------------------------------------------------------
// Players on a rehab assignment, followed by id from the day they are seen on one (sent by step 2, or
// found by the daily scan, e.g. after the game was restarted) until they are placed: days left when
// last seen, 0 once the assignment is over and he still waits for a place (hurt again, or no room).
typedef struct { int id, days; } Rehab;
enum { REHAB_MAX = 128 };
static Rehab rehab[REHAB_MAX]; static int nrehab;
static uint64_t rehab_save_hash;
static const void *rehab_db;

static uint64_t il_save_key(int team) {
    uint64_t key = (uint32_t)team;
    for (const char *s = g_save_raw(); s && *s; s++) key = key * 31 + (unsigned char)*s;
    return key;
}

static Rehab *rehab_find(int id) {
    for (int k = 0; k < nrehab; k++) if (rehab[k].id == id) return &rehab[k];
    return NULL;
}
static void rehab_track(uint8_t *p, const char *how) {
    int id = rd32(p, P_ID);
    if (rehab_find(id) || nrehab >= REHAB_MAX) return;
    rehab[nrehab++] = (Rehab){ id, rd16(p, P_REHAB) };
    char nm[96]; ed_log("il", "%s: 재활 추적 시작(%s, 남은 %d일, 소속 팀 %d)", name_of(p, nm, sizeof nm), how, rd16(p, P_REHAB), rd32(p, P_TEAM));
}
static void rehab_drop(int id) {
    for (int k = 0; k < nrehab; k++) if (rehab[k].id == id) { rehab[k] = rehab[--nrehab]; return; }
}

// P_RETURNED: set by activate_from_dl and when advance_world ends a rehab assignment, cleared by
// TEAM::make_player_roster_status once he is on the active roster - "back, owed a roster spot".

// Picks up assignments not seen yet (on the first pass for a save, also players whose assignment
// already ended - before the game was restarted - still waiting in the minors), then returns the followed players whose assignment is over
// (fresh: it ended since the last call). Players settled by someone else are let go.
static int rehab_scan(uint8_t *team, bool first_pass, uint8_t **ended, bool *fresh, int max) {
    int my = rd32(team, TEAM_ID), ne = 0;
    for (int i = 0, n = g_player_count(); i < n; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || rehab_find(rd32(p, P_ID))) continue;
        if (rd16(p, P_REHAB) > 0) { if (g_mine(p)) rehab_track(p, "발견"); continue; }
        if (first_pass && p[P_RETURNED] && !p[P_ON_IL] && rd32(p, P_TEAM) != my && g_mine(p)) {
            rehab_track(p, "재활을 마치고 마이너에 남아 있음");
            Rehab *r = rehab_find(rd32(p, P_ID)); if (r) r->days = 1;   // handled as ending now
        }
    }
    char nm[96];
    for (int k = 0; k < nrehab;) {
        Rehab *r = &rehab[k];
        uint8_t *p = g_player(r->id);
        int days = p ? rd16(p, P_REHAB) : 0;
        // the last day is the end: for a club the AI does not run, WORLD::can_advance_world stops at
        // 1 day left until he is placed, so the count never reaches 0
        if (p && days > 1) { r->days = days; k++; continue; }
        const char *gone = !p ? "선수 정보 없음" : p[P_ON_IL] ? "다시 IL에 오름"
                         : (rd32(p, P_TEAM) == my && in_list(team, T_ACTIVE, r->id)) ? "이미 액티브 로스터에 있음"
                         : !g_mine(p) ? "조직을 떠남" : NULL;
        if (gone) {
            if (p) ed_log("il", "%s: 재활 추적 종료(%s)", name_of(p, nm, sizeof nm), gone);
            rehab_drop(r->id); continue;   // the last entry moved into slot k
        }
        if (ne < max) { fresh[ne] = r->days != 0; ended[ne++] = p; }
        r->days = 0; k++;
    }
    return ne;
}

// ---- daily pass -------------------------------------------------------------------------------
static bool il_day(void) {
    int my = g_my_team();
    uint8_t *team = g_team(my);
    if (!team || rd32(team, T_PARENT) != 0) return false;
    uint8_t *lg = g_league(rd32(team, TEAM_LEAGUE));
    if (!lg || lg[LG_PHASE] != PHASE_SEASON || (!lg[LG_IL_HIT] && !lg[LG_IL_PIT])) return false;
    if (may_update_fn(team, 0, 0)) return false;   // the game's AI already runs this club's roster
    // a new save (or team) starts a fresh rehab table
    uint64_t key = il_save_key(my);
    const void *db = g_db();
    bool first_pass = key != rehab_save_hash || db != rehab_db;
    if (first_pass) { rehab_db = db; rehab_save_hash = key; nrehab = 0; stuck_n = 0; memset(stuck_ids, 0, sizeof stuck_ids); }

    int moves = 0, ids[LIST_MAX], n;
    char nm[96];

    // 1. injured active players onto the IL
    Vacancies vac = { .scale = g_stamina_scale(rd32(team, TEAM_LEAGUE)) };
    n = list_ids(team, T_ACTIVE, ids);
    for (int i = 0; i < n; i++) {
        uint8_t *p = g_player(ids[i]);
        if (!p || p[P_ON_IL]) continue;
        int left = injury_left(p);
        if (left <= 0) continue;
        bool career_ending = left >= INJURY_SPECIAL && p[P_CAREER_ENDING];
        // The game returns 1000 for diagnosis pending as well as career-ending injuries.
        if (left >= INJURY_SPECIAL && !career_ending) {
            report_stuck(p, "IL 등록 보류 — 진단 또는 예상 결장 기간을 기다려요");
            continue;
        }
        if (!career_ending && dtd_fn(p)) continue;
        int min = can_pitch_fn(p, 0) ? lg[LG_IL_PIT] : lg[LG_IL_HIT];
        if (!min || left < min) continue;
        bool lng = lg[LG_IL_LONG] && left >= lg[LG_IL_LONG];
        int pos = pos_of(p);
        if (pos == POS_P) for (int j=0; j<6; j++)
            if (rd32(team,0x1894 + j*4) == rd32(p,P_ID)) pos = VAC_STARTER;
        put_on_dl_fn(team, p, lng, 0);
        if (!p[P_ON_IL]) { report_stuck(p, "게임에서 IL 등록을 완료하지 못했어요"); continue; }
        moves++; vac.pos[vac.n++] = pos;
        clear_stuck(p);
        int period = p[P_IL_LONG] ? lg[LG_IL_LONG] : min;
        if (career_ending) ed_log("il", "%s: 선수 생활을 끝내는 부상 → %d일 IL 등록", name_of(p, nm, sizeof nm), period);
        else ed_log("il", "%s: 예상 결장 %d일 → %d일 IL 등록", name_of(p, nm, sizeof nm), left, period);
    }

    // 2. the IL: served and healthy players come off; long injuries rehab first
    n = list_ids(team, T_IL, ids);
    for (int i = 0; i < n; i++) {
        uint8_t *p = g_player(ids[i]);
        if (!p || !p[P_ON_IL] || p[P_RESTRICTED] || p[P_MILITARY] || p[P_IL_DAYS] > 0 || !healthy(p)) continue;
        // rehab assignments for pitchers only (my rule): a position player comes straight back
        bool long_injury = p[P_IL_LONG] || inj_orig_fn(p) >= REHAB_AFTER;
        if (long_injury && is_pitcher(p) && !foreigner_here(p) && rehab_possible(team)) {
            activate_fn(team, p, 1, 0);
            if (rehab_fn(team, p, 0, 0) && rd32(p, P_TEAM) != my) {
                moves++; clear_stuck(p);
                ed_log("il", "%s: IL 기간 종료 → 재활 경기 %d일", name_of(p, nm, sizeof nm), rd16(p, P_REHAB));
                rehab_track(p, "재활 배정");
                continue;
            }
            ed_log("il", "%s: 재활 배정 실패, 바로 복귀 처리", name_of(p, nm, sizeof nm));
            if (!place_returning(team, lg, p, &vac, &moves) && rd32(p, P_TEAM) == my && !in_list(team, T_ACTIVE, rd32(p, P_ID)))
                put_on_dl_fn(team, p, 0, 1);   // nowhere to go: back on the IL rather than off every roster
            continue;
        }
        place_returning(team, lg, p, &vac, &moves);
    }

    // 3. rehab assignments that ended today
    uint8_t *ended[32]; bool fresh[32];
    int ne = rehab_scan(team, first_pass, ended, fresh, 32);
    for (int i = 0; i < ne; i++) {
        uint8_t *p = ended[i];
        if (fresh[i]) ed_log("il", "%s: 재활 종료 (소속 팀 %d)", name_of(p, nm, sizeof nm), rd32(p, P_TEAM));
        if (!healthy(p)) { report_stuck(p, "재활 종료, 다시 다쳐서 나을 때까지 기다려요"); continue; }
        if (place_returning(team, lg, p, &vac, &moves)) rehab_drop(rd32(p, P_ID));
    }

    // 4. call-ups for the spots step 1 opened and nobody came back to: from the 40-man roster, or,
    // with nobody there and room on it, the best organisation player off it (added to the 40-man)
    int taken[LIST_MAX], ntaken = 0;
    bool forty_rule = rd16(lg, LG_FORTY) != 0;
    for (int i = 0; i < vac.n && !active_full_fn(team); i++) {
        const char *kind = vac.pos[i] == VAC_STARTER ? "선발" : vac.pos[i] == POS_P ? "투수" : vac.pos[i] == POS_C ? "포수" : "야수";
        CallupWhy w40 = { 0 }, wall = { 0 };
        uint8_t *q = best_callup(team, vac.scale, vac.pos[i], taken, ntaken, forty_rule, &w40);
        bool added = false;
        if (!q && forty_rule && !forty_full_fn(team)) {
            q = best_callup(team, vac.scale, vac.pos[i], taken, ntaken, false, &wall);
            added = q != NULL;
        }
        if (!q) {
            ed_log("il", "빈 자리(%s)를 채울 선수가 없어요 — %s %d명: 1군·무소속 %d · 다른 유형 %d · IL 등 %d · 웨이버 %d · 재활 %d · 부상 %d · 조직 밖 %d · 외국인 한도 %d%s",
                   kind, forty_rule ? "40인 후보" : "전체 후보", w40.seen, w40.active, w40.kind, w40.il, w40.waiver, w40.rehab, w40.hurt, w40.org, w40.foreign + wall.foreign,
                   forty_rule && forty_full_fn(team) ? " (40인 로스터가 꽉 차서 40인 밖 선수는 못 올려요)" : "");
            continue;
        }
        taken[ntaken++] = rd32(q, P_ID);
        if (bring_up(team, lg, q)) {
            moves++;
            ed_log("il", "%s 콜업: IL 등록으로 빈 자리(%s)%s", name_of(q, nm, sizeof nm), kind, added ? ", 40인 로스터에 새로 등록" : "");
        } else ed_log("il", "%s 콜업 실패(%s)", name_of(q, nm, sizeof nm), kind);
    }
    if (moves) {
        int y, m, d; g_date(&y, &m, &d);
        ed_log("il", "%d-%02d-%02d 부상자 명단 자동 관리: %d건", y, m, d, moves);
        // the roster changed: the role tab's lineups, rotation and bullpen for the new roster
        if (feature_state(F_ROLES)->ok && roles_apply_club(NULL, 0) < 0) ed_log("il", "라인업·뎁스 차트·투수진 자동 적용을 하지 못했어요");
    }
    return moves > 0;
}

// Runs once per game date (day.c): after WORLD::advance_world moved the date, and in WORLD::can_advance_world
// before the game checks rosters for the next day (a save opened on a day with a rehab assignment at
// its end would otherwise stop there before the editor saw it).
static int last_y, last_m, last_d;
static const void *last_db;
static uint64_t last_save_key;
int il_holds(IlHold *out, int cap) {   // looks only
    uint8_t *team = g_team(g_my_team()), *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL; int ids[LIST_MAX], act[LIST_MAX], n = 0, my = g_my_team(); if (!lg || !feature_state(F_IL)->ok || rd32(team, T_PARENT)) return 0;
    int na = list_ids(team, T_ACTIVE, act), dest = affiliate_dest(team), ni = list_ids(team, T_IL, ids);
    for (int i = 0, all = g_player_count(); i < all && ni < LIST_MAX; i++) { uint8_t *p = g_player_at(i); if (p && !p[P_ON_IL] && rd16(p, P_REHAB) > 0 && g_mine(p)) ids[ni++] = rd32(p, P_ID); }
    for (int i = 0; i < ni && n < cap; i++) {
        uint8_t *p = g_player(ids[i]); if (!p || p[P_RESTRICTED] || p[P_MILITARY] || (p[P_ON_IL] && rd32(p, P_TEAM) != my) || !healthy(p)) continue;
        int least; uint8_t *v = weakest(team, lg, p, dest, &least); int his = score(p, 0); IlHold *h = &out[n++]; *h = (IlHold){ .id = ids[i], .ovr = his };
        h->facts = (HoldFacts){ .least = p[P_ON_IL] ? p[P_IL_DAYS] : 0, .rehab = rd16(p, P_REHAB), .foreign_full = !v && !foreigner_fits(team, p, NULL), .seat = !active_full_fn(team), .swap = v && dest && (least < his || !can_option(p, lg, dest)) };
        for (int k = 0; k < na; k++) { uint8_t *q = g_player(act[k]); if (!q || is_pitcher(q) != is_pitcher(p)) continue; int o = score(q, 0); if (!h->instead || o < h->instead_ovr) { h->instead = act[k]; h->instead_ovr = o; } }
        h->facts.worse = h->instead && h->instead_ovr < his;
    }
    return n;
}
bool il_seat(uint8_t *p) {
    uint8_t *team = g_team(g_my_team()), *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL; int moves = 0; Vacancies none = { .n = 0 };
    return feature_state(F_IL)->ok && lg && rd32(p, P_TEAM) == g_my_team() && place_returning(team, lg, p, &none, &moves) && in_list(team, T_ACTIVE, rd32(p, P_ID));
}
void il_maybe(void) {
    if (!feature_state(F_IL)->ok || !g_solo_db() || !il_on()) return;
    int y, m, d; g_date(&y, &m, &d);
    const void *db = g_db();
    uint64_t key = il_save_key(g_my_team());
    if (y == last_y && m == last_m && d == last_d && db == last_db && key == last_save_key) return;
    last_y = y; last_m = m; last_d = d;
    last_db = db; last_save_key = key;
    il_day();
}
void il_install(void) {
    put_on_dl_fn = (void *)sym("__ZN4TEAM9put_on_dlEP6PLAYERhh");
    activate_fn = (void *)sym("__ZN4TEAM16activate_from_dlEP6PLAYERhh");
    rehab_fn = (void *)sym("__ZN4TEAM12rehab_playerEP6PLAYERhh");
    put_active_fn = (void *)sym("__ZN4TEAM20put_on_active_rosterEP6PLAYER");
    put_forty_fn = (void *)sym("__ZN4TEAM23put_on_secondary_rosterEP6PLAYERh");
    forty_full_fn = (void *)sym("__ZN4TEAM17is_secondary_fullEv");
    active_full_fn = (void *)sym("__ZN4TEAM14is_active_fullEv");
    demote_fn = (void *)sym("__ZN4TEAM9demote_toEP6PLAYERih");
    promote_fn = (void *)sym("__ZN4TEAM10promote_toEP6PLAYERi");
    may_update_fn = (void *)sym("__ZNK4TEAM10may_updateEih");
    highest_minor_fn = (void *)sym("__ZN4TEAM29get_highest_minor_league_teamEv");
    inj_left_fn = (void *)sym("__ZN6PLAYER15get_injury_leftEP13PLAYER_INJURY");
    inj_orig_fn = (void *)sym("__ZN6PLAYER26get_injury_original_lengthEv");
    dtd_fn = (void *)sym("__ZNK6PLAYER13is_dtd_injuryEv");
    can_pitch_fn = (void *)sym("__ZNK6PLAYER16can_play_pitcherEi");
    out_of_options_fn = (void *)sym("__ZNK6PLAYER19out_of_option_yearsEv");
    refuses_fn = (void *)sym("__ZN6PLAYER16refuses_demotionEi");
    void *need[] = { put_on_dl_fn, activate_fn, rehab_fn, put_active_fn, put_forty_fn, forty_full_fn, active_full_fn,
                     demote_fn, promote_fn, may_update_fn, highest_minor_fn, inj_left_fn, inj_orig_fn, dtd_fn,
                     can_pitch_fn, out_of_options_fn, refuses_fn };
    for (unsigned i = 0; i < sizeof need / sizeof need[0]; i++)
        if (!need[i]) { feature_fail(F_IL, "로스터 이동 함수를 찾지 못했어요 (%u번)", i); return; }
    if (!day_install()) { feature_fail(F_IL, "하루 진행 훅 설치 실패"); return; }
    // Layout this code relies on: put_on_dl keeps the IL in TEAM+0x30e0 and sets PLAYER+0x863;
    // activate_from_dl clears +0x7eb; rehab_player sets the rehab days at +0x8b2.
    if (find_in_function("__ZN4TEAM9put_on_dlEP6PLAYERhh", "89 8c 86 e0 30 00 00", NULL) <= 0 ||
        find_in_function("__ZN4TEAM9put_on_dlEP6PLAYERhh", "c6 83 63 08 00 00 01", NULL) <= 0 ||
        find_in_function("__ZN4TEAM16activate_from_dlEP6PLAYERhh", "66 c7 83 eb 07 00 00 00 00", NULL) <= 0 ||
        find_in_function("__ZN4TEAM12rehab_playerEP6PLAYERhh", "66 89 8e b2 08 00 00", NULL) <= 0 ||
        find_in_function("__ZN6PLAYER15get_injury_leftEP13PLAYER_INJURY", "80 bf ea 07 00 00 00 74 ?? b8 e8 03 00 00", NULL) <= 0) {
        feature_fail(F_IL, "부상자 명단 데이터 위치가 이 게임 빌드에서 달라졌어요"); return;
    }
    feature_ok(F_IL);
}
