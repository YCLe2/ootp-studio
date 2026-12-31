// Development focus, assigned once a month (육성 포커스 자동 배정).
//
// The game keeps each player's development focus as int sliders 0..100 on PLAYER (PLAYER_PAGE::
// update_development_focus draws them; DEVELOP_PERSON::develop_batter / develop_pitcher / age_*
// read them as (slider - 50) added to the chance that a rating moves): development/slots.h.
// Every slider starts at 50, and the screen spends a fixed budget per group: 50 per slider (pitches
// 600, pitching 150, batting 350; TEAM::make_player_development treats a player as set when the
// pitches sum to 600 and the other ten to 500). PLAYER+0xdfc is "Prevent AI from Adjusting Focus".
//
// With the save option on, the first day the game is about to play in a month sets the sliders of my
// whole organization (team and affiliates): within a group, the sliders whose rating has a potential
// ceiling are given the group's points in proportion to the room left to grow (potential - current)
// times what a point of that rating adds to
// the overall rating of this league's players in his role. Ratings, roles and the league's
// numbers are read anew each month. Sliders with no ceiling in the game (stamina, speed, defense)
// stay at 50, and so does a group in which nothing can grow, or that does not apply (batting for a
// pitcher, pitching for a hitter).
#include "game.h"
#include "features.h"
#include "core.h"
#include "store.h"
#include "development/fit.h"
#include "development/focus.h"
#include "development/slots.h"
#include <pthread.h>

static int room_of(const uint8_t *p, int cur, int pot) { int r = rd16(p, pot) - rd16(p, cur); return r > 0 ? r : 0; }

// The sliders the rule gives this player (all 22, in slot order F_PITCH.. F_DEF).
static void focus_plan(const uint8_t *p, int v[22], const double *gain) {
    for (int i = 0; i < 22; i++) v[i] = SL_MID;
    bool pitcher = p[P_POSITION] == 1;
    if (pitcher) {
        int w[NPITCH], t[NPITCH], o[NPITCH], tw = 0;
        for (int i = 0; i < NPITCH; i++) {
            bool has = rd16(p, PITCH_CUR + 2 * i) > 0;
            w[i] = has ? room_of(p, PITCH_CUR + 2 * i, PITCH_POT + 2 * i) : 0; t[i] = has ? 0 : 1; tw += w[i];
        }
        if (tw > 0) { focus_allocate(w, t, NULL, NPITCH, SL_MID * NPITCH, o); for (int i = 0; i < NPITCH; i++) v[i] = o[i]; }
        int pw[2], pt[2] = { 0, 0 }, po[2]; tw = 0;
        for (int i = 0; i < 2; i++) { pw[i] = room_of(p, pit_slots[i].cur, pit_slots[i].pot); tw += pw[i]; }
        if (tw > 0) { focus_allocate(pw, pt, gain, 2, SL_MID * 2, po); v[12] = po[0]; v[13] = po[1]; }   // movement, control
    } else {
        int w[5], t[5] = { 0 }, o[5], tw = 0;
        for (int i = 0; i < 5; i++) { w[i] = room_of(p, bat_slots[i].cur, bat_slots[i].pot); tw += w[i]; }
        if (tw > 0) { focus_allocate(w, t, gain, 5, SL_MID * 5, o); for (int i = 0; i < 5; i++) v[15 + i] = o[i]; }
    }
}

static int slot_off(int i) { return i < NPITCH ? F_PITCH + 4 * i : F_MOVE + 4 * (i - NPITCH); }

static int focus_assign(int *players_seen) {   // players changed, -1 with no club
    uint8_t *team = g_my_team() > 0 ? g_team(g_my_team()) : NULL; *players_seen = 0;
    if (!team) return -1;
    int league = rd32(team, TEAM_LEAGUE), changed = 0;
    StaminaScale scale = g_stamina_scale(league);
    double gain[13][5] = {{0}};   // by role: 10 hitter, 11 starter, 12 reliever
    for (int role = 10; role <= 12; role++) {
        double c[5] = {0};
        if (!camp_fit(league, role >= 11, role, c)) continue;
        // Regression inputs are POW, GAP, EYE, AVK, BABIP or stuff, control, movement.
        const int map[] = {4,1,0,3,2};
        if (role == 10) for (int j=0; j<5; j++) gain[role][j] = c[map[j]];
        else { gain[role][0] = c[2]; gain[role][1] = c[1]; }
    }
    for (int i = 0, n = g_player_count(); i < n; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || !g_mine(p)) continue;
        ++*players_seen;
        int role = p[P_POSITION] != 1 ? 10 : p[0xcb1] == 11 && starter_eligible(g_stamina(p, scale)) ? 11 : 12;
        int v[22]; focus_plan(p, v, gain[role]);
        bool diff = !p[FOCUS_LOCKED];
        for (int k = 0; k < 22 && !diff; k++) diff = rd32(p, slot_off(k)) != v[k];
        if (!diff) continue;
        for (int k = 0; k < 22; k++) wr32(p, slot_off(k), v[k]);
        p[FOCUS_LOCKED] = 1;
        changed++;
    }
    return changed;
}

static void focus_month(void) {
    static const void *done_in;   // the loaded save the last assignment went into
    const char *save = g_save_raw();
    if (!save || !g_solo_db() || !store_flags(save).focus_auto) return;
    int y, m, d; g_date(&y, &m, &d); int today = y * 10000 + m * 100 + d;
    SaveOptions o = store_options(save);
    if (!focus_due(o.focus_day, today, done_in == g_db())) return;
    int seen, changed = focus_assign(&seen);
    if (changed < 0) return;
    done_in = g_db(); o.focus_day = today; store_set_options(save, o);
    ed_log("focus", "%d-%02d-%02d 육성 포커스 월간 배정: 조직 %d명 중 %d명 바꿈", y, m, d, seen, changed);
}

void focus_day(void) {   // the game's screen asks whether the day can be played while its simulation thread does too: one at a time
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&lock); focus_month(); pthread_mutex_unlock(&lock);
}

void focus_install(void) {
    // Layout this code relies on: the game's own assignment leaves a player locked at +0xdfc alone and writes the sliders from +0x10b4 on.
    static const char *const at[] = { "41 80 bc 24 fc 0d 00 00 00", "41 89 ?? 24 b4 10 00 00", "41 89 ?? 24 e4 10 00 00", "41 89 ?? 24 f0 10 00 00", "41 89 ?? 24 08 11 00 00" };
    for (unsigned i = 0; i < sizeof at / sizeof *at; i++) if (find_in_function("__ZN4TEAM23make_player_developmentEhP6PLAYER", at[i], NULL) <= 0) { feature_fail(F_FOCUS, "육성 포커스 데이터 위치가 이 게임 빌드에서 달라졌어요"); return; }
    if (!day_install()) { feature_fail(F_FOCUS, "하루 진행 훅 설치 실패"); return; }
    feature_ok(F_FOCUS);
}
