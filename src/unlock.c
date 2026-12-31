// Challenge mode unlock: commissioner-only editors and the "Challenge" restrictions become
// available in offline Challenge saves. Applied once at launch.
#include "features.h"
#include "core.h"
#include "game.h"

static uint8_t (*is_commish)(void *);

static uint8_t commish_wrapper(uint8_t *manager) {
    uint8_t *db = g_solo_db();
    if (db && g_mode() == MODE_CHALLENGE && manager && manager == rdptr(db, DB_MANAGER)) return 1;
    return is_commish(manager);
}

// `mov 0x3148(reg),r32` followed within a few instructions by `cmp $2,r32`.
// Collect the address of each `cmp` immediate byte.
static int find_mode_checks(uintptr_t s, uintptr_t e, uintptr_t *out, int max) {
    int n = 0;
    for (uintptr_t a = s; a + 6 <= e && n < max; a++) {
        const uint8_t *p = (const uint8_t *)a;
        if (p[0] != 0x8b || ((p[1] >> 6) != 2) || (p[1] & 7) == 4 || memcmp(p + 2, "\x48\x31\x00\x00", 4)) continue;
        bool rexr = a > s && (p[-1] & 0xf4) == 0x44 && (p[-1] & 0xf0) == 0x40;
        int reg = ((p[1] >> 3) & 7) + (rexr ? 8 : 0);
        for (uintptr_t b = a + 6; b + 3 <= a + 40 && b + 3 <= e; b++) {
            const uint8_t *q = (const uint8_t *)b;
            if (reg < 8 && q[0] == 0x83 && q[1] == (0xf8 | reg) && q[2] == 2 && (q[-1] & 0xf0) != 0x40) { out[n++] = b + 2; break; }
            if (reg >= 8 && q[0] == 0x41 && q[1] == 0x83 && q[2] == (0xf8 | (reg - 8)) && b + 4 <= e && q[3] == 2) { out[n++] = b + 3; break; }
        }
    }
    return n;
}

typedef struct {
    const char *fn;
    int commish_total;      // expected is_commish calls in the function (0 = none redirected)
    unsigned commish_mask;  // which of them to redirect (bit i = i-th call)
    int mode_total;         // expected mode checks
    unsigned mode_mask;     // which mode checks to neutralise; ~0u = all
    bool mode_after_call;   // instead: the first mode check after each redirected call
} Site;

static const Site sites[] = {
    { "__ZN11PLAYER_PAGE11create_pageEv", 2, 0x3, 2, 0, true },
    { "__ZN11PLAYER_PAGE11draw_editorEv", 3, 0x1, 0, 0, false },
    { "__ZN10COACH_PAGE11create_pageEv", 1, 0x1, 1, 0, true },
    { "__ZN10COACH_PAGE11draw_editorEv", 5, 0x1, 0, 0, false },
    { "__ZN9TEAM_PAGE17draw_front_officeEv", 1, 0x1, 0, 0, false },
    { "__ZN9TEAM_PAGE12draw_optionsEv", 5, 0x2, 0, 0, false },
    { "__ZN18COMPLEX_MENU_POPUP5setupEv", 0, 0, 6, 0x1e, false },
    { "__ZN13APP_FRAMEWORK22global_handle_callbackEP16WM_SCREEN_OBJECTPvS2_", 0, 0, 4, 0xf, false },
};

typedef struct { uintptr_t at; uint8_t kind; uintptr_t target; } Patch; // kind 0 = imm byte, 1 = call redirect

void unlock_install(bool enabled) {
    if (!enabled) { feature_skip(F_UNLOCK, "설정에서 꺼져 있어요 (다음 실행부터 적용)"); return; }
    uintptr_t commish = sym("__ZNK13HUMAN_MANAGER10is_commishEv");
    uintptr_t deflt = sym("__ZN6LEAGUE17is_default_leagueEi"), live = sym("__ZN6LEAGUE19supports_live_startEv");
    if (!commish || !deflt || !live) { feature_fail(F_UNLOCK, "권한 확인 함수를 찾지 못했어요"); return; }
    is_commish = (void *)commish;

    // Collect every site first; patch nothing unless all are found.
    Patch plan[64]; int np = 0;
    for (size_t i = 0; i < sizeof sites / sizeof sites[0]; i++) {
        const Site *t = &sites[i]; uintptr_t s, e;
        if (!sym_range(t->fn, &s, &e)) { feature_fail(F_UNLOCK, "함수 없음: %s", t->fn); return; }
        uintptr_t calls[16], modes[32];
        int nc = find_calls(s, e, commish, calls, 16), nm = find_mode_checks(s, e, modes, 32);
        if (t->commish_total && nc != t->commish_total) { feature_fail(F_UNLOCK, "%s: 권한 확인 %d곳 (예상 %d)", t->fn, nc, t->commish_total); return; }
        if (t->mode_total && nm != t->mode_total) { feature_fail(F_UNLOCK, "%s: 모드 확인 %d곳 (예상 %d)", t->fn, nm, t->mode_total); return; }
        for (int k = 0; k < nc; k++) {
            if (!(t->commish_mask & (1u << k))) continue;
            plan[np++] = (Patch){ calls[k], 1, (uintptr_t)commish_wrapper };
            if (t->mode_after_call) {
                int m = 0; while (m < nm && modes[m] < calls[k]) m++;
                if (m == nm || modes[m] - calls[k] > 0x60) { feature_fail(F_UNLOCK, "%s: 권한 확인 뒤 모드 확인이 없어요", t->fn); return; }
                plan[np++] = (Patch){ modes[m], 0, 0 };
            }
        }
        for (int k = 0; k < nm; k++) if (t->mode_mask & (1u << k)) plan[np++] = (Patch){ modes[k], 0, 0 };
    }
    // SIM_PAGE::monitor: `cmpl $2, 0x3148(%rax)`
    uintptr_t at;
    if (find_in_function("__ZN8SIM_PAGE7monitorEv", "83 b8 48 31 00 00 02", &at) != 1) { feature_fail(F_UNLOCK, "SIM_PAGE 모드 확인이 달라졌어요"); return; }
    plan[np++] = (Patch){ at + 6, 0, 0 };
    // Live ratings in game setup: redirect is_default_league -> supports_live_start, then the next mode check.
    const char *setup[] = { "__ZN15GAME_SETUP_PAGE11create_pageEv", "__ZN15GAME_SETUP_PAGE14draw_functionsEv" };
    for (int i = 0; i < 2; i++) {
        uintptr_t s, e, calls[4], modes[32];
        if (!sym_range(setup[i], &s, &e)) { feature_fail(F_UNLOCK, "함수 없음: %s", setup[i]); return; }
        int nc = find_calls(s, e, deflt, calls, 4), nm = find_mode_checks(s, e, modes, 32);
        if (nc != 1) { feature_fail(F_UNLOCK, "%s: 기본 리그 확인 %d곳", setup[i], nc); return; }
        int m = 0; while (m < nm && modes[m] < calls[0]) m++;
        if (m == nm || modes[m] - calls[0] > 0x80) { feature_fail(F_UNLOCK, "%s: 라이브 능력치 모드 확인이 없어요", setup[i]); return; }
        plan[np++] = (Patch){ calls[0], 2, live };
        plan[np++] = (Patch){ modes[m], 0, 0 };
    }

    int done = 0;
    for (int i = 0; i < np; i++) {
        bool ok;
        if (plan[i].kind == 0) { uint8_t two = 2, ff = 0xff; ok = patch_bytes(plan[i].at, &two, &ff, 1); }
        else if (plan[i].kind == 1) ok = redirect_call(plan[i].at, commish, (void *)plan[i].target);
        else ok = redirect_call(plan[i].at, deflt, (void *)plan[i].target);
        if (!ok) { feature_fail(F_UNLOCK, "%d번째 패치 실패 (%#lx), 일부만 적용됨", i, (unsigned long)(plan[i].at - core_slide())); return; }
        done++;
        ed_log("unlock", "%s %#lx", plan[i].kind ? "call" : "mode", (unsigned long)(plan[i].at - core_slide()));
    }
    ed_log("unlock", "%d곳 적용", done);
    feature_ok(F_UNLOCK);
}
