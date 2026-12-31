// Next-result reservation for the game on screen. The panel reads which of my players is at
// the plate or on the mound; the result chosen there is bound to that player and replaces the
// outcome of the pitch that ends his next plate appearance in this game. The game's own play
// processing then scores it. Hits skip the fielding physics that could change them.
#include "features.h"
#include "core.h"
#include "game.h"
#include "store.h"
#include <pthread.h>
#include <stdatomic.h>
#include <mach/mach.h>

enum { G_PITCHER = 0x520, G_BATTER = 0x528, G_EVENT = 0x5c0, G_RESULT = 0x804, G_RESULT2 = 0x808, G_KIND = 0x80c,
       G_BALLS = 0x7b6, G_STRIKES = 0x7b8, G_PITCHES = 0x7e2, G_IBB = 0x8d0, G_STRATEGY = 0x8d4,
       G_513 = 0x513, G_4CB = 0x4cb, G_HR = 0x4d9 };
// Read from GAME_PAGE::get_game at install.
static uint32_t PAGE_GAME;

typedef struct { uint8_t *game; uint8_t *event; int batter, pitcher, result; } Marker;
static Marker markers[32];
static _Atomic int marker_count;
static pthread_mutex_t mlock = PTHREAD_MUTEX_INITIALIZER;
static _Thread_local Marker active;
static uintptr_t geometry_resume, clamp_resume;

// The game on the live game screen, and the one pending result (bound to a player id).
static _Atomic(uint8_t *) live_game;
static _Atomic(uint8_t *) my_game;   // last game seen pitching with one of my players in it
static _Atomic(void *) open_page;
static _Atomic int next_result, next_player, applied_result, applied_seq;

static bool terminal(const uint8_t *g) {
    if (!g || !rdptr(g, G_PITCHER) || !rdptr(g, G_BATTER) || !rdptr(g, G_EVENT)) return false;
    if (rd32(g, G_IBB) == 8) return false;
    int strategy = rd32(g, G_STRATEGY); if (strategy >= 3 && strategy <= 5) return false; // bunts
    const uint8_t *e = rdptr(g, G_EVENT); int v = rd32(g, G_RESULT);
    if (v == 1) return rd16(g, G_STRIKES) == 2 && (e[7] == 1 || e[7] == 2);
    if (v == 2) return rd16(g, G_BALLS) == 3 && e[7] == 0;
    return v >= 3 && v <= 11 && e[7] == 4;
}

static void normalize(uint8_t *g, int result) {
    uint8_t *e = rdptr(g, G_EVENT);
    wr32(g, G_RESULT, result);
    if (result == PA_K) { wr32(g, G_KIND, 1); wr16(g, G_STRIKES, 2); e[7] = 1; }
    else if (result == PA_BB) { wr32(g, G_KIND, 0); wr16(g, G_BALLS, 3); e[7] = 0; }
    else { wr32(g, G_KIND, 4); e[7] = 4; }
}

static int pid(const uint8_t *g, int off, int32_t *birth) {
    const uint8_t *p = rdptr(g, off);
    *birth = p ? rd32(p, P_BIRTH) : 0;
    return p ? rd32(p, P_ID) : 0;
}

// Before `incw pitches` in GAME::make_pitch: the pitch outcome is decided.
static void pitch_handler(HookCtx *c) {
    uint8_t *g = (uint8_t *)c->rbx;
    if (!atomic_load(&open_page)) return;
    if (g != atomic_load(&my_game)) {
        uint8_t *b = rdptr(g, G_BATTER), *p = rdptr(g, G_PITCHER);
        if ((b && g_mine(b)) || (p && g_mine(p))) atomic_store(&my_game, g);
    }
    int result = atomic_load(&next_result);
    if (!result || !terminal(g)) return;
    int32_t bb, pb; int batter = pid(g, G_BATTER, &bb), pitcher = pid(g, G_PITCHER, &pb);
    int who = atomic_load(&next_player);
    if (who != batter && who != pitcher) return;
    if (!atomic_compare_exchange_strong(&next_result, &result, 0)) return;
    pthread_mutex_lock(&mlock);
    int slot = -1;
    for (int i = 0; i < 32; i++) { if (markers[i].game == g) { slot = i; atomic_fetch_sub(&marker_count, 1); break; } if (slot == -1 && !markers[i].game) slot = i; }
    if (slot >= 0) { markers[slot] = (Marker){ g, rdptr(g, G_EVENT), batter, pitcher, result }; atomic_fetch_add(&marker_count, 1); }
    pthread_mutex_unlock(&mlock);
    normalize(g, result);
    atomic_store(&applied_result, result); atomic_fetch_add(&applied_seq, 1);
    ed_log("atbat", "예약 적용: 타자 %d / 투수 %d → 결과 %d", batter, pitcher, result);
}

static int (*orig_process)(void *);
static int hook_process(uint8_t *g) {
    if (!atomic_load(&marker_count)) return orig_process(g);
    Marker m = { 0 };
    pthread_mutex_lock(&mlock);
    for (int i = 0; i < 32; i++) if (markers[i].game == g) {
        int32_t b; Marker x = markers[i];
        if (x.event == rdptr(g, G_EVENT) && x.batter == pid(g, G_BATTER, &b) && x.pitcher == pid(g, G_PITCHER, &b)) m = x;
        markers[i] = (Marker){ 0 }; atomic_fetch_sub(&marker_count, 1); break;
    }
    pthread_mutex_unlock(&mlock);
    Marker prev = active; active = m;
    int r = orig_process(g);
    active = prev;
    return r;
}

// process_play, after the ball's fielders are chosen: for reserved hits skip the
// fielding geometry that could turn them into outs.
static bool geometry_apply(uint8_t *g) {
    if (active.game != g || active.result < PA_SINGLE || active.result > PA_HR) return false;
    wr32(g, G_RESULT, active.result); wr32(g, G_RESULT2, active.result);
    g[G_513] = 0; g[G_4CB] = 0; g[G_HR] = active.result == PA_HR;
    return true;
}
static void geometry_handler(HookCtx *c) { if (geometry_apply((uint8_t *)c->rbx)) c->resume = geometry_resume; }
// Later clamp that can shorten a home run: skip it for reserved home runs.
static void clamp_handler(HookCtx *c) {
    uint8_t *g = (uint8_t *)c->rbx;
    if (active.game == g && active.result == PA_HR) c->resume = clamp_resume;
}

// GAME_PAGE (the live game screen) open/close drives the panel and names the live game.
static void *(*orig_monitor)(void *);
static void (*orig_page_dtor)(void *);
static uint8_t *page_game(const uint8_t *page) {
    // GAME_PAGE::get_game returns holder + 8 (an interface inside it); make_pitch works on the
    // GAME at the holder itself.
    return PAGE_GAME ? rdptr(page, PAGE_GAME) : NULL;
}
static _Atomic double seen;
bool atbat_on_screen(void) { return orig_monitor && core_seconds() - seen < 2; }
static void *hook_monitor(void *page) {
    seen = core_seconds();
    uint8_t *game = page_game(page);
    if (atomic_exchange(&live_game,game) != game) {
        atomic_store(&next_result,0);
        atomic_store(&my_game,NULL);
    }
    if (atomic_exchange(&open_page, page) != page) ui_game_screen_opened();
    return orig_monitor(page);
}
static void hook_page_dtor(void *page) {
    void *expected = page;
    if (atomic_compare_exchange_strong(&open_page, &expected, NULL)) {
        atomic_store(&live_game, NULL); atomic_store(&my_game, NULL); atomic_store(&next_result, 0);
        ui_game_screen_closed();
    }
    orig_page_dtor(page);
}

// The panel polls from the main thread while a finished game may already be freed: read the
// game's memory through the kernel so a stale pointer gives an error instead of a crash.
static bool peek(const void *addr, void *out, size_t n) {
    if (!addr || (uintptr_t)addr < 0x100000000ULL || (uintptr_t)addr >= 0x800000000000ULL) return false;
    vm_size_t got = 0;
    return vm_read_overwrite(mach_task_self(), (vm_address_t)addr, n, (vm_address_t)out, &got) == KERN_SUCCESS && got == n;
}
static uint8_t *peek_ptr(const uint8_t *base, size_t off) { uint8_t *v = NULL; return peek(base + off, &v, sizeof v) ? v : NULL; }
static bool real_player(const uint8_t *p) {
    int32_t id = 0;
    return p && peek(p + P_ID, &id, sizeof id) && id > 0 && g_player(id) == p;
}
// Batter and pitcher of a live game, both real players, or false.
static bool game_players(const uint8_t *g, uint8_t **b, uint8_t **p) {
    *b = *p = NULL;
    if (!g) return false;
    uint8_t *x = peek_ptr(g, G_BATTER), *y = peek_ptr(g, G_PITCHER);
    if (x == y || !real_player(x) || !real_player(y)) return false;
    *b = x; *p = y; return true;
}
static bool game_ok(const uint8_t *g) { uint8_t *b, *p; return game_players(g, &b, &p); }

void atbat_live(AtBatLive *out) {
    memset(out, 0, sizeof *out);
    out->applied = atomic_load(&applied_result); out->applied_seq = atomic_load(&applied_seq);
    if (!atomic_load(&open_page)) return;
    out->state = AB_OTHER;
    uint8_t *page = atomic_load(&live_game), *seen = atomic_load(&my_game);
    uint8_t *b = NULL, *p = NULL;
    uint8_t *g = game_players(page, &b, &p) ? page : game_players(seen, &b, &p) ? seen : NULL;
    static uint8_t *logged;
    if (g != logged) {
        logged = g;
        ed_log("atbat", "경기 %s: 화면 %p(%s) / 투구 %p · 내 팀 %d · 타자 %d(팀 %d) · 투수 %d(팀 %d)",
               g ? "찾음" : "못 찾음", page, game_ok(page) ? "정상" : "아님", seen, g_my_team(),
               b ? rd32(b, P_ID) : 0, b ? rd32(b, P_TEAM) : 0, p ? rd32(p, P_ID) : 0, p ? rd32(p, P_TEAM) : 0);
    }
    if (!g) return;
    uint8_t *me = g_mine(b) ? b : g_mine(p) ? p : NULL;
    if (!me) return;
    out->state = me == b ? AB_BATTING : AB_PITCHING;
    out->player = me; out->player_id = rd32(me, P_ID);
    int r = atomic_load(&next_result);
    if (r && atomic_load(&next_player) == out->player_id) out->pending = r;
}

bool atbat_set_next(int player_id, int result) {
    if (!atomic_load(&open_page) || !g_solo_db()) return false;
    if (result && atomic_load(&next_result) && atomic_load(&next_player)!=player_id) {
        atomic_store(&next_result,0);
        return false;
    }
    if (result && (!g_player(player_id) || !g_mine(g_player(player_id)))) return false;
    atomic_store(&next_result, 0);
    atomic_store(&next_player, player_id);
    atomic_store(&next_result, result);
    return true;
}

void atbat_install(void) {
    uintptr_t s, e, pitch, geo, geo_end, clamp;
    if (!sym_range("__ZN4GAME10make_pitchEv", &s, &e)) { feature_fail(F_ATBAT, "make_pitch 없음"); return; }
    int n1 = find_pattern(s, e, "66 ff 83 e2 07 00 00", &pitch);
    int n2 = find_in_function("__ZN4GAME12process_playEv", "c6 83 13 05 00 00 00 44 8b b3 04 08 00 00", &geo);
    int n3 = find_in_function("__ZN4GAME12process_playEv", "80 bb d9 04 00 00 00 74 ?? 83 bb 04 08 00 00 09", &geo_end);
    int n4 = find_in_function("__ZN4GAME12process_playEv", "48 8b 03 48 89 df ff 50 48 3c 09 0f 82", &clamp);
    uintptr_t process = sym("__ZN4GAME12process_playEv");
    if (n1 != 1 || n2 != 1 || n3 != 1 || n4 != 1 || !process || geo_end <= geo) {
        feature_fail(F_ATBAT, "경기 엔진 위치가 달라졌어요 (%d/%d/%d/%d)", n1, n2, n3, n4); return;
    }
    int32_t rel; memcpy(&rel, (void *)(clamp + 13), 4);
    geometry_resume = geo_end;
    clamp_resume = clamp + 17 + rel;
    if (!hook_mid(pitch, pitch_handler, false) || !hook_function(process, hook_process, (void **)&orig_process) ||
        !hook_mid(geo, geometry_handler, false) || !hook_mid(clamp, clamp_handler, false)) {
        feature_fail(F_ATBAT, "훅 설치 실패"); return;
    }
    ed_log("atbat", "투구 %#lx, 타구 %#lx→%#lx, 보정 %#lx→%#lx", (unsigned long)(pitch - core_slide()),
           (unsigned long)(geo - core_slide()), (unsigned long)(geo_end - core_slide()),
           (unsigned long)(clamp - core_slide()), (unsigned long)(clamp_resume - core_slide()));

    uintptr_t a1;
    if (find_in_function("__ZN9GAME_PAGE8get_gameEv", "48 8b 8f ?? ?? ?? ?? 48 8d 41 08", &a1) == 1) memcpy(&PAGE_GAME, (void *)(a1 + 3), 4);
    else ed_log("atbat", "경기 화면의 경기 위치를 못 찾아서 투구로 찾아요");
    uintptr_t mon = sym("__ZN9GAME_PAGE7monitorEv"), dtor = sym("__ZN9GAME_PAGED2Ev");
    if (!mon || !dtor || !hook_function(mon, hook_monitor, (void **)&orig_monitor) ||
        !hook_function(dtor, hook_page_dtor, (void **)&orig_page_dtor))
        { feature_fail(F_ATBAT, "경기 화면을 찾지 못했어요"); return; }
    feature_ok(F_ATBAT);
}

const char *atbat_self_test(void) {
    static uint8_t g[0x1000], ev[16], bat[0x100], pit[0x100];
    memset(g, 0, sizeof g);
    memcpy(g + G_PITCHER, &(uint8_t *){ pit }, 8); memcpy(g + G_BATTER, &(uint8_t *){ bat }, 8);
    memcpy(g + G_EVENT, &(uint8_t *){ ev }, 8);
    wr32(g, G_RESULT, 1); if (terminal(g)) return "2스트라이크 전 삼진 판정";
    wr16(g, G_STRIKES, 2); ev[7] = 1; if (!terminal(g)) return "삼진 판정";
    wr32(g, G_RESULT, 2); ev[7] = 0; if (terminal(g)) return "3볼 전 볼넷 판정";
    wr16(g, G_BALLS, 3); if (!terminal(g)) return "볼넷 판정";
    wr32(g, G_RESULT, 9); ev[7] = 1; if (terminal(g)) return "인플레이 아닌 타구";
    ev[7] = 4; if (!terminal(g)) return "인플레이 판정";
    wr32(g, G_IBB, 8); if (terminal(g)) return "고의사구 제외"; wr32(g, G_IBB, 0);
    wr32(g, G_STRATEGY, 4); if (terminal(g)) return "번트 제외"; wr32(g, G_STRATEGY, 0);
    const int results[] = { PA_K, PA_BB, PA_GROUND, PA_FLY, PA_SINGLE, PA_DOUBLE, PA_TRIPLE, PA_HR };
    for (int i = 0; i < 8; i++) {
        normalize(g, results[i]);
        int kind = results[i] == PA_K ? 1 : results[i] == PA_BB ? 0 : 4;
        if (rd32(g, G_RESULT) != results[i] || rd32(g, G_KIND) != kind || !terminal(g)) return "결과 정규화";
    }
    active = (Marker){ g, ev, 0, 0, PA_HR };
    if (!geometry_apply(g) || rd32(g, G_RESULT2) != PA_HR || !g[G_HR]) return "홈런 물리 우회";
    active = (Marker){ g, ev, 0, 0, PA_GROUND };
    if (geometry_apply(g)) return "땅볼은 원래 물리 사용";
    active = (Marker){ 0 };
    if (geometry_apply(g)) return "예약 없는 타구";
    return NULL;
}
