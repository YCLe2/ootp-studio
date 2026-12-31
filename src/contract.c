#include "evaluation/outcomes.h"
// Contracts: FA / extension acceptance, arbitration at the club's figure, no demotion refusal.
#include "features.h"
#include "core.h"
#include "game.h"
#include "store.h"

// CONTRACT_OFFER
enum { O_TEAM = 0x28, O_PLAYER = 0x2c, O_LEAGUE = 0x30, O_DISCUSSION = 0xb0, O_B1 = 0xb1, O_B2 = 0xb2,
       O_STATUS = 0xb6, O_EXTENSION = 0xd8, O_ID = 0xdc, O_DELETED = 0xe0 };
// PLAYER contract fields
enum { P_RETIRED = 0x40, P_7EA = 0x7ea, P_OFFERS = 0x1768, P_OFFER_COUNT = 0x1774, P_SELECTED_OFFER = 0x1788 };
enum { DB_OFFERS = 0x1e8, DB_OFFER_COUNT = 0x1f4 };


static SaveFlags options(void) {
    const char *save = g_solo_db() ? g_save_raw() : NULL;
    return save ? store_flags(save) : (SaveFlags){ 0 };
}

// ---- FA ------------------------------------------------------------------
static void (*orig_react)(void *, int);
static void (*orig_compare)(const void *, const void *, void *);
static uint8_t (*can_afford)(void *, void *);
static uint8_t (*can_sign_intl)(void *team, int bonus, int player);   // TEAM::can_sign_international_fa
enum { P_INTL_AMATEUR = 0xdfb, O_BONUS = 0x24 };
static uintptr_t react_fn;

typedef struct { uint8_t *offer; int player, team; } FAContext;
static _Thread_local FAContext fa_ctx;
static _Thread_local bool fa_request;  // set by the negotiation-preview call site only

static bool offer_valid(const uint8_t *p, const uint8_t *o, int own, bool discussion) {
    if (!p || !o || own <= 0 || rd32(p, P_ID) <= 0 || p[P_DELETED] || p[P_RETIRED] || p[P_7EA]) return false;
    int status = rd16(o, O_STATUS);
    if (status == 15) return false;                         // broke off: never resurrect
    if (!discussion && (status < 0 || status > 1)) return false;
    if (o[O_EXTENSION] == 1) { if (rd32(p, P_TEAM) != own && rd32(p, P_ORG) != own) return false; }
    else if (o[O_EXTENSION] != 0 || rd32(p, P_TEAM) || rd32(p, P_ORG)) return false;
    return rd32(o, O_TEAM) == own && rd32(o, O_PLAYER) == rd32(p, P_ID) && rd32(o, O_ID) > 0 &&
           o[O_DISCUSSION] == (discussion ? 1 : 0) && o[O_B2] == 1 && !o[O_DELETED];
}

// Reuse the same validation as negotiation, independently of forced acceptance.
const uint8_t *contract_pending(const uint8_t *p, int own, int league) {
    if (!p || p[P_INTL_AMATEUR]) return NULL;
    int count = rd32(p, P_OFFER_COUNT);
    const uint8_t *db = g_solo_db();
    if (!db || count <= 0 || count > 5000) return NULL;
    uint8_t **list = rdptr(p, P_OFFERS), **all = rdptr(db, DB_OFFERS);
    const uint8_t *latest = NULL;
    for (int i = 0; list && all && i < count; i++) {
        const uint8_t *o = list[i];
        if (!offer_valid(p, o, own, false) || rd32(o, O_LEAGUE) != league) continue;
        int id = rd32(o, O_ID);
        if (id <= rd32(db, DB_OFFER_COUNT) && all[id-1] == o && (!latest || id > rd32(latest, O_ID))) latest = o;
    }
    return latest;
}

static uint8_t *fa_candidate(uint8_t *p, int reacting_team, bool discussion) {
    uint8_t *db = g_solo_db();
    int own = g_my_team();
    bool intl = p && p[P_INTL_AMATEUR];
    SaveFlags opt = options();
    if (!db || !p || own <= 0 || (reacting_team && reacting_team != own) || !(intl ? opt.iafa_accept : opt.fa_accept)) return NULL;
    LeagueEditor league = g_league_editor();
    if (league == LEAGUE_EDITOR_GENERAL || (intl && (league != LEAGUE_EDITOR_MLB || !can_sign_intl))) return NULL;
    int count = rd32(p, P_OFFER_COUNT);
    uint8_t **list = rdptr(p, P_OFFERS);
    uint8_t *team = g_team(own);
    if (count < 1 || count > 5000 || !list || !team || rd32(team, TEAM_ID) != own) return NULL;
    uint8_t **all = rdptr(db, DB_OFFERS);
    uint8_t *chosen = NULL;
    for (int i = 0; i < count; i++) {
        uint8_t *o = list[i];
        if (!offer_valid(p, o, own, discussion)) continue;
        int id = rd32(o, O_ID);
        if (id > rd32(db, DB_OFFER_COUNT) || !all || all[id - 1] != o) continue;
        if (rd32(o, O_LEAGUE) != rd32(team, TEAM_LEAGUE)) continue;
        if (intl ? !can_sign_intl(team, rd32(o, O_BONUS), rd32(p, P_ID)) : !can_afford(team, o)) continue;
        if (!chosen || id > rd32(chosen, O_ID)) chosen = o;
    }
    return chosen;
}

static void mark_accepted(uint8_t *p, uint8_t *o) {
    o[O_B1] = 1; wr16(o, O_STATUS, 1); wr16(o, O_STATUS + 2, 0); wr16(o, O_STATUS + 4, 0);
    wr32(p, P_SELECTED_OFFER, rd32(o, O_ID));
}
// Negotiation preview: answer "accepted" without counteroffer, but keep it a discussion record.
static void accept_request(uint8_t *p, uint8_t *o) {
    o[O_B1] = 1; o[O_B2] = 1; wr16(o, O_STATUS, 1); wr16(o, O_STATUS + 2, 0); wr16(o, O_STATUS + 4, 0);
    if (rd32(p, P_SELECTED_OFFER) == rd32(o, O_ID)) wr32(p, P_SELECTED_OFFER, 0);
}

static void hook_react(uint8_t *p, int team) {
    bool discussion = fa_request; fa_request = false;
    uint8_t *o = fa_candidate(p, team, discussion);
    if (discussion && o) {
        accept_request(p, o);
        static int last_req; int oid = rd32(o, O_ID);
        if (oid != last_req) { last_req = oid; ed_log("contract", "FA 요청 응답 수락: 선수 %d, 제안 %d", rd32(p, P_ID), oid); }
        return;
    }
    FAContext prev = fa_ctx;
    if (o) {
        mark_accepted(p, o);
        fa_ctx = (FAContext){ o, rd32(p, P_ID), rd32(o, O_TEAM) };
        // the game asks again on every refresh until the signing goes through: log each offer once
        static int logged[32]; static int nlog;
        int oid = rd32(o, O_ID); bool seen = false;
        for (int i = 0; i < 32; i++) if (logged[i] == oid) { seen = true; break; }
        if (!seen) { logged[nlog++ % 32] = oid; ed_log("contract", "%s 수락: 선수 %d, 팀 %d, 제안 %d", p[P_INTL_AMATEUR] ? "국제 아마추어" : "FA", fa_ctx.player, fa_ctx.team, oid); }
    } else fa_ctx = (FAContext){ 0 };
    orig_react(p, team);
    fa_ctx = prev;
}

static void request_react(uint8_t *p, int team) { fa_request = true; ((void (*)(void *, int))react_fn)(p, team); fa_request = false; }

static void hook_compare(const uint8_t *a, const uint8_t *b, uint8_t *out) {
    orig_compare(a, b, out);
    if (!out || !fa_ctx.offer || !a || !b) return;
    int16_t status = 0;
    if (a == fa_ctx.offer && rd32(a, O_PLAYER) == fa_ctx.player && rd32(a, O_TEAM) == fa_ctx.team) status = 1;
    else if (b == fa_ctx.offer && rd32(a, O_PLAYER) == fa_ctx.player && rd32(b, O_PLAYER) == fa_ctx.player &&
             rd32(a, O_TEAM) != fa_ctx.team) status = 2;
    if (status) { memset(out, 0, 14); wr16(out, 6, status); }
}

static void install_fa(void) {
    react_fn = sym("__ZN6PLAYER15react_to_offersEi");
    uintptr_t cmp = sym("__ZNK14CONTRACT_OFFER16compare_contractEPKS_R21CONTRACT_OFFER_STATUS");
    can_afford = (void *)sym("__ZNK4TEAM32can_afford_player_contract_offerEP14CONTRACT_OFFER");
    can_sign_intl = (void *)sym("__ZN4TEAM25can_sign_international_faEii");   // missing: international offers are left to the game
    uintptr_t demand = sym("__ZN6PLAYER19get_contract_demandEihhhh"), s, e;
    if (!react_fn || !cmp || !can_afford || !demand ||
        !sym_range("__ZN20PLAYER_CONTRACT_PAGE11handle_pageEP16WM_SCREEN_OBJECTPvS2_", &s, &e)) {
        feature_fail(F_FA, "계약 함수를 찾지 못했어요"); return;
    }
    // Negotiation preview = first react_to_offers call after the first contract-demand call.
    uintptr_t dcalls[16], rcalls[16], site = 0;
    int nd = find_calls(s, e, demand, dcalls, 16), nr = find_calls(s, e, react_fn, rcalls, 16);
    for (int i = 0; nd && i < nr; i++) if (rcalls[i] > dcalls[0]) { site = rcalls[i]; break; }
    if (!site || nr < 2) { feature_fail(F_FA, "협상 응답 위치를 찾지 못했어요 (호출 %d/%d)", nd, nr); return; }
    if (!hook_function(react_fn, hook_react, (void **)&orig_react) ||
        !hook_function(cmp, hook_compare, (void **)&orig_compare) ||
        !redirect_call(site, react_fn, request_react)) { feature_fail(F_FA, "훅 설치 실패"); return; }
    ed_log("contract", "FA 협상 응답 위치 %#lx", (unsigned long)(site - core_slide()));
    feature_ok(F_FA);
}

// ---- arbitration ----------------------------------------------------------------
// In LEAGUE::rule_arbitration_offers: `mov ebx,[r12+0x8a8]` (player's figure) followed by
// `cmp eax,ebx; jge club_wins` with eax = club's figure. Making ebx equal eax picks the club figure.
static void arb_handler(HookCtx *c) {
    uint8_t *p = (uint8_t *)c->r12, *team = (uint8_t *)c->r15;
    int own = g_my_team();
    if (!own || !p || !team || !options().arbitration_club) return;
    if (rd32(team, TEAM_ID) != own) return;
    if ((rd32(p, P_TEAM) != own && rd32(p, P_ORG) != own) || p[P_DELETED]) return;
    int club = (int32_t)c->rax;
    if (club <= 0 || club >= (int32_t)c->rbx) return;
    ed_log("contract", "연봉조정: 선수 %d 요구 %d → 구단액 %d", rd32(p, P_ID), (int32_t)c->rbx, club);
    c->rbx = (uint32_t)club;
}

static void install_arbitration(void) {
    uintptr_t site;
    int n = find_in_function("__ZN6LEAGUE23rule_arbitration_offersEv", "41 8b 9c 24 a8 08 00 00 39 d8 0f 8d", &site);
    if (n != 1) { feature_fail(F_ARBITRATION, "연봉조정 판정 위치를 찾지 못했어요 (%d곳)", n); return; }
    uintptr_t prev; // the club figure must be loaded into eax from [r12+0x8a4] just before
    if (find_pattern(site - 16, site, "41 8b 84 24 a4 08 00 00 85 c0", &prev) != 1) {
        feature_fail(F_ARBITRATION, "구단 제시액 읽는 위치가 달라졌어요"); return;
    }
    if (!hook_mid(site, arb_handler, true)) { feature_fail(F_ARBITRATION, "훅 설치 실패"); return; }
    feature_ok(F_ARBITRATION);
}

// ---- demotion ------------------------------------------------------------------
static uint8_t (*orig_refuses)(void *, int);
static uint8_t hook_refuses(uint8_t *p, int kind) {
    if (options().no_demotion_refusal && g_mine(p)) return 0;
    return orig_refuses(p, kind);
}
static void install_demotion(void) {
    uintptr_t fn = sym("__ZN6PLAYER16refuses_demotionEi");
    if (!fn || !hook_function(fn, hook_refuses, (void **)&orig_refuses)) { feature_fail(F_DEMOTION, "강등 거부 함수를 찾지 못했어요"); return; }
    feature_ok(F_DEMOTION);
}

// ---- waivers ------------------------------------------------------------------
// TEAM::claim_player(this = claiming team, player): another team taking my player off waivers.
static uint8_t (*orig_claim)(void *, void *);
static uint8_t hook_claim(uint8_t *team, uint8_t *p) {
    int own = g_my_team();
    if (own && team && p && rd32(team, TEAM_ID) != own && options().no_waiver_claims && g_mine(p)) {
        ed_log("contract", "웨이버 클레임 막음: 선수 %d, 팀 %d", rd32(p, P_ID), rd32(team, TEAM_ID));
        return 0;
    }
    return orig_claim(team, p);
}
static void install_waiver(void) {
    uintptr_t fn = sym("__ZN4TEAM12claim_playerEP6PLAYER");
    if (!fn || !hook_function(fn, hook_claim, (void **)&orig_claim)) { feature_fail(F_WAIVER, "웨이버 클레임 함수를 찾지 못했어요"); return; }
    feature_ok(F_WAIVER);
}

void contract_install(void) { install_fa(); install_arbitration(); install_demotion(); install_waiver(); }

// ---- development lab --------------------------------------------------------------
// DEVELOPMENT_STRUCT: +0 player, +4 team, +8 score, +0xc plan, +0xe days left
static uint8_t (*get_success)(void *, int);
static int (*goal_fail)(void *), (*goal_normal)(void *), (*goal_critical)(void *);

static uint8_t lab_success(uint8_t *ds, int score) {
    int own = g_my_team();
    if (own && ds && options().lab_critical && rd32(ds, 4) == own && rd16(ds, 0xc) >= 1 && rd16(ds, 0xc) <= 25 &&
        rd16(ds, 0xe) == 0) {
        uint8_t *p = g_player(rd32(ds, 0));
        if (p && g_mine(p)) {
            int best = goal_fail(ds), g = goal_normal(ds), c = goal_critical(ds);
            if (g > best) best = g;
            if (c > best) best = c;
            if (best > score) { score = best; wr32(ds, 8, best); }
            uint8_t r = get_success(ds, score);
            ed_log("lab", "육성센터: 선수 %d 프로그램 %d → 결과 %d", rd32(ds, 0), rd16(ds, 0xc), r);
            return r;
        }
    }
    int player=0,plan=0,goal=0;
    if (own>0 && ds && rd32(ds,4)==own && rd16(ds,0xe)==0 && !options().lab_critical &&
        rd16(ds,0xc)>=1 && rd16(ds,0xc)<=25 && g_owner_thread()) {
        player=rd32(ds,0); plan=rd16(ds,0xc); goal=goal_normal(ds);
    }
    uint8_t result=get_success(ds,score);
    if (player>0 && goal>0) observe_lab(player,plan,score>=goal);
    return result;
}

bool contract_club_arbitration(void) { return options().arbitration_club && feature_state(F_ARBITRATION)->ok; }
bool lab_forced(void) { return options().lab_critical && feature_state(F_LAB)->ok; }
bool lab_goals(void *ds, int goal[3]) {
    if (!goal_fail || !goal_normal || !goal_critical) return false;
    goal[0] = goal_fail(ds); goal[1] = goal_normal(ds); goal[2] = goal_critical(ds);
    return goal[0] > 0 && goal[1] >= goal[0] && goal[2] >= goal[1];
}
void lab_install(void) {
    uintptr_t gs = sym("__ZN18DEVELOPMENT_STRUCT11get_successEi"), s, e, sites[4];
    goal_fail = (void *)sym("__ZN18DEVELOPMENT_STRUCT16get_failure_goalEv");
    goal_normal = (void *)sym("__ZN18DEVELOPMENT_STRUCT8get_goalEv");
    goal_critical = (void *)sym("__ZN18DEVELOPMENT_STRUCT25get_critical_success_goalEv");
    get_success = (void *)gs;
    if (!gs || !goal_fail || !goal_normal || !goal_critical ||
        !sym_range("__ZN14DEVELOP_PERSON26update_development_programEP18DEVELOPMENT_STRUCTh", &s, &e)) {
        feature_fail(F_LAB, "육성센터 함수를 찾지 못했어요"); return;
    }
    int n = find_calls(s, e, gs, sites, 4);
    if (n != 1) { feature_fail(F_LAB, "결과 판정 호출이 %d곳이에요", n); return; }
    if (!redirect_call(sites[0], gs, lab_success)) { feature_fail(F_LAB, "훅 설치 실패"); return; }
    feature_ok(F_LAB);
}
