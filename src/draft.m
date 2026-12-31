#include "evaluation/outcomes.h"
#include "finance/dollars.h"
// Amateur draft: my team's picks made by the club model (stove.m), best player available.
//
// Game flow (27.6.89): DRAFT::draft_to_human runs DRAFT::computer_pick for every club until the
// pick belongs to the human manager's team (db+0x2f0 -> +0x58), then waits for the human. A
// computer pick takes the club's draft list first, then the game's own best player, and makes it
// with DRAFT::pick_player, which moves the draft on. DRAFT: +0xf draft over, +0x14 kind (4 = Rule 5),
// +0x48 eligible players (PLAYER*), +0x54 their count. DRAFT::get_current_pick returns the club's
// index in the database's team table (db+0x88, 1-based).
//
// With the option on: at my pick (in computer_pick, or where draft_to_human stops for me) the
// editor values every eligible player like a draft pick is valued in this league - projected WAR at
// the market price less the minimum salary over the control years he'd give, the uncertainty of a
// prospect's development included - and drafts the most valuable. The Rule 5 draft is left alone.
#import <Foundation/Foundation.h>
#include "decision.h"
#include "features.h"
#include "core.h"
#include "game.h"
#include "store.h"
#include "stove.h"
#include "rosterplan.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>

enum { D_DONE = 0xf, D_KIND = 0x14, D_POOL = 0x48, D_NPOOL = 0x54, KIND_RULE5 = 4 };

static void (*orig_cpick)(uint8_t *d), (*orig_to_human)(uint8_t *d);
static int (*cur_pick_fn)(uint8_t *d);
static void (*pick_fn)(uint8_t *d, void *player);
// Signing a draftee (DRAFT_PAGE shows the same): his bonus demand for a club (0: no demands in this
// league, -1: none shown), his signability 1-5 for a club and year (<= 0: he won't sign, e.g. he
// refuses to negotiate or to play for the club), the money the club has left for draftees.
static int (*demand_fn)(void *player, int team);
static int (*sign_fn)(void *player, int team, short year);
static int (*money_fn)(void *team, uint8_t less_offers);
// Reserve the confirmed picks' demands before the club has made their offers.
static struct { const void *db; uint8_t *draft; char save[600]; int team, year; long long spent; } bud;

// Draft lines also go to a file kept across launches (editor.log starts over each time).
static void draft_note(const char *fmt, ...) {
    char line[900]; va_list ap; va_start(ap, fmt); vsnprintf(line, sizeof line, fmt, ap); va_end(ap);
    ed_log("draft", "%s", line);
    char path[1100]; snprintf(path, sizeof path, "%s/draft.log", store_directory());
    FILE *f = fopen(path, "a"); if (!f) return;
    int y, m, dd; g_date(&y, &m, &dd);
    fprintf(f, "%04d-%02d-%02d %s\n", y, m, dd, line); fclose(f);
}

static bool auto_on(void) {
    const char *save = g_save_raw();
    return save && g_solo_db() && store_flags(save).draft_auto && g_league_editor() == LEAGUE_EDITOR_MLB;
}
static bool my_pick(uint8_t *d) {
    if (!d || d[D_DONE] || d[D_KIND] == KIND_RULE5) return false;
    int ix = cur_pick_fn(d); uint8_t *db = g_db();
    if (!db || ix <= 0 || ix > rd32(db, DB_TEAM_COUNT)) return false;
    uint8_t **teams = rdptr(db, DB_TEAMS); uint8_t *t = teams ? teams[ix - 1] : NULL;
    return t && rd32(t, TEAM_ID) == g_my_team();
}
static bool still_eligible(uint8_t *d, const uint8_t *p) {
    int n = rd32(d, D_NPOOL); uint8_t **pool = rdptr(d, D_POOL);
    for (int i = 0; pool && i < n; i++) if (pool[i] == p) return true;
    return false;
}

// Looking one pick ahead: the order of the draft (DRAFT +0x88 picks, +0x94 of them: +4 club's place in the team table,
// +8 round, +10 number; +0xa8 supplemental picks after the first round, +0xb4 of them, each starting with the club's place;
// now: round +8, number +0xc, or +0x1c in the supplemental round at +0x20, 1-based; +0x18 1: even rounds run backwards,
// as DRAFT::next_pick moves) and the game's own mock draft (DRAFT::run_mock_draft: player ids in pick order at +0xe8..+0xf0).
enum { D_ROUND = 8, D_NUM = 0xc, D_SNAKE = 0x18, D_IN_SUPP = 0x1c, D_SUPP_AT = 0x20, D_PICKS = 0x88, D_NPICKS = 0x94, D_SUPP = 0xa8, D_NSUPP = 0xb4, D_MOCK = 0xe8 };
typedef struct { int club, round, num; bool supp; } DSlot;
static int cmp_slot(const void *a, const void *b) { const DSlot *x = a, *y = b; return x->round != y->round ? x->round - y->round : x->supp != y->supp ? x->supp - y->supp : x->num - y->num; }
static int picks_before_my_next(uint8_t *d, int me) {   // other clubs' picks between this one (mine) and my next; -1 none
    int np = rd32(d, D_NPICKS), ns = rd32(d, D_NSUPP), n = 0; uint8_t **pk = rdptr(d, D_PICKS), **sp = rdptr(d, D_SUPP);
    if (!pk || np <= 0 || np > 4000 || ns < 0 || ns > 400) return -1;
    DSlot *s = malloc(sizeof *s * (size_t)(np + ns)); if (!s) return -1;
    bool snake = rd32(d, D_SNAKE) == 1;
    for (int i = 0; i < np; i++) if (pk[i]) { int r = rd16(pk[i], 8), k = rd16(pk[i], 10); s[n++] = (DSlot){ rd32(pk[i], 4), r, snake && r % 2 == 0 ? -k : k, false }; }
    for (int i = 0; sp && i < ns; i++) if (sp[i]) s[n++] = (DSlot){ rd32(sp[i], 0), 1, i + 1, true };
    qsort(s, (size_t)n, sizeof *s, cmp_slot);
    int r = rd16(d, D_ROUND), k = rd16(d, D_NUM), at = -1;
    for (int i = 0; i < n && at < 0; i++) if (d[D_IN_SUPP] ? s[i].supp && s[i].num == rd32(d, D_SUPP_AT) : !s[i].supp && s[i].round == r && (snake && r % 2 == 0 ? -s[i].num : s[i].num) == k) at = i;
    int gap = -1; for (int i = at + 1; at >= 0 && i < n; i++) if (s[i].club == me) { gap = i - at - 1; break; }
    free(s); return gap;
}
static void mock_ranks(uint8_t *d, uint8_t **pool, int n, int *rank) {   // place among the men still on the board, -1 not in the mock
    for (int i = 0; i < n; i++) rank[i] = -1;
    const int32_t *b = rdptr(d, D_MOCK), *e = rdptr(d, D_MOCK + 8); if (!b || e <= b || e - b > 5000) return;
    int r = 0; for (const int32_t *m = b; m < e; m++) for (int i = 0; i < n; i++) if (pool[i] && rd32(pool[i], P_ID) == *m) { rank[i] = r++; break; }
}

// Each player's value as a pick (stove_prospect_values) less the bonus he asks of my club; a player
// who won't sign with me, or asks more than my draft money left, is passed over (the pick would be
// lost: he goes back to school).
typedef struct { int i; double v, net; int demand, sign; } DCand;
static int cmp_dc(const void *a, const void *b) {
    const DCand *x = a, *y = b;
    if (x->net != y->net) return x->net > y->net ? -1 : 1;
    if (x->demand != y->demand) return x->demand < y->demand ? -1 : 1;
    return x->i - y->i;
}
// The men worth a pick, best first; at my pick the first is the one to take now (he may go before a better one who will still be there).
typedef struct { DCand *c; int n, unsignable, too_dear, gap; long long money; char ahead[200]; } DBoard;
static bool board_read(uint8_t *d, uint8_t **pool, int n, bool now, DBoard *b) {   // the caller frees b->c
    *b = (DBoard){ .gap = -1, .money = -1 }; if (!pool || n <= 0 || n > 20000) return false;
    double *v = malloc(sizeof(double) * (size_t)n); DCand *c = malloc(sizeof(DCand) * (size_t)n);
    if (!v || !c) { free(v); free(c); return false; }
    int my = g_my_team(), y, m, dd; g_date(&y, &m, &dd);
    uint8_t *team = g_team(my);
    if (stove_prospect_values(pool, n, v) <= 0) { free(v); free(c); return false; }
    const void *db = g_db();
    const char *save = g_save_raw();
    bool same = bud.db == db && bud.draft == d && bud.team == my && bud.year == y && save && !strcmp(bud.save, save);
    b->money = team && money_fn ? draft_remaining(money_fn(team, 1), same ? bud.spent : 0) : -1;
    Observations observed[6]; draft_observations(observed);
    int nc = 0;
    for (int i = 0; i < n; i++) {
        if (!pool[i] || v[i] < 0) continue;
        int sign = sign_fn ? sign_fn(pool[i], my, (short)y) : 5;
        int dem = demand_fn ? demand_fn(pool[i], my) : 0;
        if (sign <= 0) { b->unsignable++; continue; }
        if (dem < 0) dem = 0;
        if (b->money >= 0 && dem > 0 && dem > b->money) { b->too_dear++; continue; }
        double factor=sign_fn && sign<=5 ? observed_factor(observed[sign],observed[0]) : 1;
        double net=v[i]-dem;
        c[nc++] = (DCand){ i, v[i], net>0 ? net*factor : net, dem, sign };
    }
    free(v); b->c = c; b->n = nc; if (!nc) return true;
    qsort(c, nc, sizeof *c, cmp_dc);
    int me = 0; uint8_t **teams = rdptr(db, DB_TEAMS); for (int t = 1; teams && t <= rd32(db, DB_TEAM_COUNT); t++) if (teams[t - 1] && rd32(teams[t - 1], TEAM_ID) == my) me = t;
    if (me) b->gap = picks_before_my_next(d, me);
    int *rank = malloc(sizeof(int) * (size_t)n), *cr = malloc(sizeof(int) * (size_t)nc); double *cv = malloc(sizeof(double) * (size_t)nc);
    if (now && rank && cr && cv && b->gap >= 0) {
        mock_ranks(d, pool, n, rank); for (int k = 0; k < nc; k++) { cv[k] = c[k].net; cr[k] = rank[c[k].i]; }
        int k = draft_pick_now(cv, cr, nc, b->gap);
        if (k > 0) { char a[96] = "?", b2[96] = "?"; g_player_name(pool[c[0].i], a, sizeof a); g_player_name(pool[c[k].i], b2, sizeof b2);
            snprintf(b->ahead, sizeof b->ahead, " · %s는 게임 모의 드래프트상 다음 차례(%d픽 뒤)까지 남을 것 같아 %s를 먼저 지명", a, b->gap, b2);
            DCand t = c[k]; memmove(c + 1, c, sizeof *c * (size_t)k); c[0] = t; }
    }
    free(rank); free(cr); free(cv); return true;
}
// Makes my pick and returns the player once the game removes him from the pool.
static uint8_t *model_pick(uint8_t *d) {
    int n = rd32(d, D_NPOOL); uint8_t **pool = rdptr(d, D_POOL); DBoard b;
    int my = g_my_team(), y, m, dd; g_date(&y, &m, &dd); const void *db = g_db(); const char *save = g_save_raw();
    if (!board_read(d, pool, n, true, &b)) return NULL;
    if (bud.db != db || bud.draft != d || bud.team != my || bud.year != y || !save || strcmp(bud.save, save)) {
        bud.db = db; bud.draft = d; bud.team = my; bud.year = y; bud.spent = 0;
        strlcpy(bud.save, save ? save : "", sizeof bud.save);
    }
    DCand *c = b.c; int nc = b.n; long long money = b.money;
    if (nc == 0) {
        free(c);
        draft_note("에디터가 지명을 진행하지 않았어요 (사인 거부 %d명 · 예산 초과 %d명)", b.unsignable, b.too_dear);
        return NULL;
    }
    char list[700] = ""; size_t l = 0;
    for (int k = 0; k < nc && k < 5; k++) {
        char nm[96] = "?"; uint8_t *p = pool[c[k].i]; g_player_name(p, nm, sizeof nm);
        if (l >= sizeof list) break;
        l += snprintf(list + l, sizeof list - l, "%s%s(%d세 %d/%d 가치 %s 요구 %s 사인 %d)",
                           k ? " · " : "", nm, rd16(p, P_AGE), g_ovr(p, 0), g_pot(p, 0), money_text(c[k].v, 1),
                           money_text(c[k].demand, 2), c[k].sign);
    }
    uint8_t *p = pool[c[0].i]; char pick_nm[96] = "?"; g_player_name(p, pick_nm, sizeof pick_nm);
    int demand = c[0].demand, grade=c[0].sign, id=rd32(p,P_ID);
    free(c);
    if (!still_eligible(d, p)) return NULL;
    pick_fn(d, p);
    if (still_eligible(d, p)) {
        draft_note("게임에서 %s의 지명을 확인하지 못했어요.", pick_nm);
        return NULL;
    }
    bud.spent += demand;
    if (sign_fn) observe_draft(id,grade,demand);
    char left[32]; if (money >= 0) snprintf(left, sizeof left, "%s", money_text(money, 2)); else strlcpy(left, "모름", sizeof left);
    draft_note("내 지명: %s 선택%s. 입단 관측 보정 후 순가치 상위 %s · 후보 %d명 (사인 거부 %d명 · 남은 드래프트 예산 %s 넘는 요구 %d명 제외)",
                   pick_nm, b.ahead, list, nc, b.unsignable, left, b.too_dear);
    return p;
}

static void hook_cpick(uint8_t *d) {
    if (auto_on() && my_pick(d)) {
        uint8_t *p; @autoreleasepool { p = model_pick(d); }
        if (p) return;
    }
    orig_cpick(d);
}
// "Draft to my pick": with the option on, my picks are made too, on to the end of the draft. Stops
// if a pick didn't take (the player is still on the board), so it can't loop.
static void hook_to_human(uint8_t *d) {
    orig_to_human(d);
    for (int guard = 0; guard < 2000 && auto_on() && my_pick(d); guard++) {
        uint8_t *p; @autoreleasepool { p = model_pick(d); }
        if (!p) break;
        orig_to_human(d);
    }
}

void draft_install(void) {
    uintptr_t cp = sym("__ZN5DRAFT13computer_pickEv"), th = sym("__ZN5DRAFT14draft_to_humanEv");
    cur_pick_fn = (void *)sym("__ZN5DRAFT16get_current_pickEv");
    pick_fn = (void *)sym("__ZN5DRAFT11pick_playerEP6PLAYER");
    demand_fn = (void *)sym("__ZN6PLAYER21get_view_draft_demandEi");
    sign_fn = (void *)sym("__ZN6PLAYER21get_draft_signabilityEis");
    money_fn = (void *)sym("__ZN4TEAM25get_draft_available_moneyEh");
    if (!demand_fn || !sign_fn || !money_fn) ed_log("draft", "계약금 요구·사인 가능성·드래프트 예산 함수 중 일부를 찾지 못해 그 부분 없이 골라요");
    if (!cp || !th || !cur_pick_fn || !pick_fn) { feature_fail(F_DRAFT, "드래프트 지명 함수를 이 게임 빌드에서 찾지 못했어요"); return; }
    // Layout this code relies on: computer_pick reads the eligible list at +0x48 / +0x54 and checks
    // the kind at +0x14; draft_to_human checks +0xf.
    if (find_in_function("__ZN5DRAFT13computer_pickEv", "4c 8b 43 48", NULL) <= 0 ||
        find_in_function("__ZN5DRAFT13computer_pickEv", "8b 53 54", NULL) <= 0 ||
        find_in_function("__ZN5DRAFT13computer_pickEv", "83 7b 14 04", NULL) <= 0 ||
        find_in_function("__ZN5DRAFT14draft_to_humanEv", "80 7b 0f 00", NULL) <= 0) {
        feature_fail(F_DRAFT, "드래프트 데이터 위치가 이 게임 빌드와 달라요"); return;
    }
    if (!hook_function(cp, hook_cpick, (void **)&orig_cpick) || !hook_function(th, hook_to_human, (void **)&orig_to_human)) {
        feature_fail(F_DRAFT, "드래프트 지명 함수를 고치지 못했어요"); return;
    }
    feature_ok(F_DRAFT);
}
