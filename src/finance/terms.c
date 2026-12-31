#include "terms.h"
#include "dollars.h"
#include "options.h"
#include "../core.h"
#include "../dice.h"
#include "../game.h"
#include "../statline.h"
#include "../planning/layout.h"
#include "../core/append.h"
#include <stdlib.h>
#include <math.h>

// ---- contract terms, checked with the game's own acceptance rule ------------------------------
// PLAYER::react_to_offers asks get_contract_demand(player, team, extension, 0, 0, 0), copies it into a
// CONTRACT_OFFER and calls offer.compare_contract(&demand, status); status +6 == 1 is a yes. The same
// calls here price the lowest flat salary he takes and read the clauses his demand carries
// (PLAYER_CONTRACT fields as PLAYER_PAGE::draw_contract_details reads them).
static void (*offer_from_pc)(void *offer, const void *pc);                    // CONTRACT_OFFER::operator=(const PLAYER_CONTRACT&)
static void (*compare_fn)(const void *offer, const void *demand, void *status); // CONTRACT_OFFER::compare_contract
static int (*cev_fn)(const void *pc, int a);
static int (*view_demand_fn)(void *p, int team);   // PLAYER::get_fa_demand: the a-year value his FA screen shows (rival offers counted)   // PLAYER_CONTRACT::get_expected_value(0): what the game expects it to pay (vesting, incentives)
static bool terms_ok;
static uint8_t *(*draft_fn)(void *p, int team, uint8_t ext, uint8_t *made, uint8_t reuse); static void (*submit_fn)(void *p, uint8_t **offer); static uint8_t (*afford_fn)(void *team, void *offer);   // PLAYER::get_unsubmitted_offer, PLAYER::submit_offer
static int (*round_fn)(int, uint8_t, uint8_t);   // round_money: up to the next figure the screen uses
static bool least_ok; static int buy_least;      // a team option's smallest buyout, % of its year (LEAGUE +0x3a8, "Minimum buyout amount")
static OfferAPI native;
void terms_init(OfferAPI api) {
    native=api;
    offer_from_pc = (void *)sym("__ZN14CONTRACT_OFFERaSERK15PLAYER_CONTRACT");
    compare_fn = (void *)sym("__ZNK14CONTRACT_OFFER16compare_contractEPKS_R21CONTRACT_OFFER_STATUS");
    cev_fn = (void *)sym("__ZNK15PLAYER_CONTRACT18get_expected_valueEi");
    view_demand_fn = (void *)sym("__ZN6PLAYER13get_fa_demandEi");
    round_fn = (void *)sym("__Z11round_moneyihh");
    draft_fn = (void *)sym("__ZN6PLAYER21get_unsubmitted_offerEihRhh"); submit_fn = (void *)sym("__ZN6PLAYER12submit_offerERP14CONTRACT_OFFER"); afford_fn = (void *)sym("__ZNK4TEAM32can_afford_player_contract_offerEP14CONTRACT_OFFER");
    least_ok = find_in_function("__ZN20PLAYER_CONTRACT_PAGE11check_offerEP14CONTRACT_OFFERR11PISD_STRING", "0f b6 88 a8 03 00 00", NULL) > 0;
    const uint8_t *dc = (const uint8_t *)sym("__ZN11PLAYER_PAGE21draw_contract_detailsEP6PLAYERP7WM_GRIDRsRK15PLAYER_CONTRACT");
    static const uint8_t last_opt[] = { 0x41, 0x0f, 0xb6, 0x4f, 0x0f }, prev_opt[] = { 0x41, 0x8a, 0x47, 0x0e }, role[] = { 0x41, 0x0f, 0xb6, 0x77, 0x20 },
                         sal[] = { 0x4b, 0x63, 0x74, 0xaf, 0x38 }, opt_out[] = { 0x41, 0x0f, 0xb6, 0x47, 0x76 }, bonus[] = { 0x41, 0x8b, 0x47, 0x24 },
                         pa[] = { 0x49, 0x63, 0x77, 0x7c }, ip[] = { 0x49, 0x63, 0xb7, 0x84, 0x00, 0x00, 0x00 };
    const struct { const uint8_t *b; size_t n; } pat[] = { { last_opt, 5 }, { prev_opt, 4 }, { role, 5 }, { sal, 5 }, { opt_out, 5 }, { bonus, 4 }, { pa, 4 }, { ip, 7 } };
    bool all = dc && offer_from_pc && compare_fn && native.create && native.destroy;
    for (size_t k = 0; all && k < sizeof pat / sizeof pat[0]; k++) {
        bool f = false; for (int i = 0; i < 0x2400 && !f; i++) f = !memcmp(dc + i, pat[k].b, pat[k].n);
        all = f;
    }
    terms_ok = all;
    ed_log("stove", terms_ok ? "계약 세부 안내: 사용 가능 (게임 수락 규칙)" : "계약 세부 안내: 계약 구조가 이 게임 빌드와 달라 끔");
}
const char *role_kr(int r) {
    return r == 1 ? "주전 라인업" : r == 11 ? "선발 로테이션" : r == 13 ? "마무리" : NULL;
}
static const char *reaction_kr(int st) {
    switch (st) {
    case 0: case 14: return "더 좋은 제안이 있다고 봄";
    case 2: return "마이너 계약은 거부";
    case 3: return "금액·기간이 모자람";
    case 4: return "이 리그를 싫어함";
    case 5: return "우승권 팀을 원함";
    case 6: return "트레이드 거부권을 원함";
    case 7: return "협상을 끊음";
    case 11: return "보장 역할을 원함";
    case 12: return "강등 시 옵트아웃을 원함";
    default: return "조건이 맞지 않음";
    }
}
// ---- contract structures (spec 06) -------------------------------------------------------------
// Besides the flat deal: the last year a team, player or vesting option (options.h; the caller settles the
// buyout or the requirement), salary shaped to the budget (front- or back-loaded), playing-time
// incentives, a no-trade clause; the last three only when this league's own contracts use them (opt_setup),
// incentives at the league's median. Each is priced with the game's acceptance rule against the flat
// deal of the same length.
typedef struct { int n, per; double ratio; } IncRule;        // incentives: $ per `per` PA (IP), as a share of salary
static IncRule inc_rule[3];   // by group: 0 hitter, 1 starter, 2 reliever
static int season_games, rotation, inc_cap_pa, inc_cap_ip;   // the most PA / IP one player had last season (opt_setup)
static int ntc_n, shape_n;                                  // contracts with a no-trade clause, with uneven salaries
static const Shape *SH;          // the structure try_salary writes (NULL: flat)
int pgroup(const uint8_t *p) { return p[P_POSITION] != 1 ? 0 : p[P_ROLE] == 11 ? 1 : 2; }
// Salary in each year for a total of sal x years. Shaped: the money goes where the budget has room,
// so that what is left of each season's budget ends up as even as it can (water-filling), none
// under the league minimum.
void shape_sal(const Shape *s, int years, int sal, int *out) {
    if (!s || s->kind != ST_SHAPE || years < 2) { for (int k = 0; k < years; k++) out[k] = sal; return; }
    double T = (double)sal * years, floor_s = s->min_sal > 0 ? s->min_sal : 0;
    if (floor_s * years >= T) { for (int k = 0; k < years; k++) out[k] = sal; return; }
    double lo = -1e10, hi = 1e10;   // level L: salary k = max(floor, room k - L)
    for (int it = 0; it < 100; it++) {
        double L = 0.5 * (lo + hi), sum = 0;
        for (int k = 0; k < years; k++) sum += fmax(floor_s, s->room[k] - L);
        if (sum > T) lo = L; else hi = L;
    }
    long long tot = 0;
    for (int k = 0; k < years; k++) { out[k] = (int)(llround(fmax(floor_s, s->room[k] - hi) / (terms_step(s->min_sal) / 5.0)) * (terms_step(s->min_sal) / 5)); tot += out[k]; }
    out[years - 1] += (int)((long long)sal * years - tot);   // rounding into the last year
}
int terms_buyout_least(void) { return buy_least; }
static int money_up(int v) { return round_fn ? round_fn(v, 0, 0) : v; }
int money_places = 2;
int terms_step(int min_sal) { int s = round_fn && min_sal > 0 ? money_step(min_sal, money_up) : 0; return s > 0 ? s : 50000; }   // 50000: the game's rounding could not be read
int terms_buyout(int salary, int share) { return option_buyout(salary, share, buy_least, money_up); }
int terms_vest_most(int kind) {
    return kind == VEST_PA ? inc_cap_pa : kind == VEST_INNINGS ? inc_cap_ip : kind == VEST_STARTS ? season_games / (rotation > 0 ? rotation : 5) : season_games;
}
static void shape_apply(uint8_t *O, int years, int sal) {
    int s_k[PC_MAX_YEARS]; shape_sal(SH, years, sal, s_k);
    for (int k = 0; k < PC_MAX_YEARS; k++) wr32(O, PC_SAL + 4 * k, k < years ? s_k[k] : 0);
    O[PC_YEARS] = (uint8_t)years;
    for (int i = 0; i < 2; i++) if (years >= 2 && O[PC_OPT_TYPE + i] == OPT_TEAM) {   // a team option of his own asking: the screen refuses a buyout under the minimum
        int year = s_k[years - 2 + i], least = terms_buyout(year, 0), b = rd32(O, PC_BUYOUT + 4 * i); wr32(O, PC_BUYOUT + 4 * i, b < least ? least : b > year ? year : b);
    }
    if (!SH || years < 1) return;
    int g = SH->grp;
    switch (SH->kind) {
    case ST_TOPT: if (years >= 2) { O[PC_OPT_TYPE + 1] = OPT_TEAM; wr32(O, PC_BUYOUT + 4, terms_buyout(s_k[years - 1], SH->buy)); } break;
    case ST_POPT: if (years >= 2) { O[PC_OPT_TYPE + 1] = OPT_PLAYER; wr32(O, PC_BUYOUT + 4, 0); } break;
    case ST_VEST: if (years >= 2) { O[PC_OPT_TYPE + 1] = OPT_VESTING; O[PC_VEST_KIND + 1] = (uint8_t)SH->vkind; wr16(O, PC_VEST_REQ + 2, SH->vreq); wr32(O, PC_BUYOUT + 4, 0); } break;
    case ST_INC: if (g == 0) { wr16(O, PC_PA_N, inc_rule[0].per); wr32(O, PC_PA_BONUS, (int)lround(sal * inc_rule[0].ratio)); }
                 else { wr16(O, PC_IP_N, inc_rule[g].per); wr32(O, PC_IP_BONUS, (int)lround(sal * inc_rule[g].ratio)); } break;
    case ST_NTC: O[PC_NO_TRADE] = 1; break;
    default: break;
    }
}
static int try_salary(uint8_t *O, const uint8_t *D, int years, int sal) {
    shape_apply(O, years, sal);
    _Alignas(16) uint8_t st[64]; memset(st, 0, sizeof st);
    compare_fn(O, D, st);
    return rd16(st, 6);
}

// The structure fits his own ask (no clause of his in the way).
static bool shape_fits(const Shape *s, const uint8_t *pc, int years) {
    if (!s) return true;
    switch (s->kind) {
    case ST_TOPT: case ST_POPT: case ST_VEST: return years >= 2 && !pc[PC_OPT_TYPE + 1];
    case ST_INC: return inc_rule[s->grp].n && !(rd16(pc, PC_PA_N) > 0 && rd32(pc, PC_PA_BONUS) > 0) && !(rd16(pc, PC_IP_N) > 0 && rd32(pc, PC_IP_BONUS) > 0);
    case ST_NTC: return ntc_n && !pc[PC_NO_TRADE];
    case ST_SHAPE: return years >= 2 && shape_n;
    default: return true;
    }
}
// The contract to put in front of him for `years` years at about `aav` a year (bonus included), and
// at most `max_aav`: his clauses, the salary schedule, and the lowest flat salary the game's rule
// accepts. Returns that lowest a-year value (salary + bonus spread over the years; 0 = none found).
// The offer in one line, as contract_terms last made it: years, a year's salary at the first offer,
// bonus and clauses ("" when the game's rule could not be read).
// TERMS_STATUS: 0 the rule could not be read, 1 no salary at that length passes, 2 one does.
static char TERMS_BRIEF[400]; static int TERMS_STATUS;
int contract_terms(uint8_t *p, int team, bool ext, int years, int aav, int max_aav, int min_sal, const Shape *sh, char *out, size_t n) {
    out[0] = 0; TERMS_BRIEF[0] = 0; TERMS_STATUS = 0;
    if (!terms_ok || !p || years < 1 || years > PC_MAX_YEARS) return 0;
    _Alignas(16) uint8_t pc[0x400], D[0x400], O[0x400];
    memset(pc, 0, sizeof pc); memset(D, 0, sizeof D); memset(O, 0, sizeof O);
    native.demand(pc, p, team, ext ? 1 : 0, 0, 0, 0);
    int dy = pc[PC_YEARS];
    if (dy < 1 || dy > PC_MAX_YEARS) { native.release(pc); return 0; }
    native.create(D); offer_from_pc(D, pc); native.create(O); offer_from_pc(O, pc);
    D[CO_EXTENSION] = O[CO_EXTENSION] = ext ? 1 : 0;
    if (rd32(O, PC_TEAM) != team) wr32(O, PC_TEAM, team);
    int bonus = rd32(pc, PC_BONUS); if (bonus < 0) bonus = 0;
    int per_bonus = bonus / years;
    int dem_avg = native.average(pc);
    if (!shape_fits(sh, pc, years)) sh = NULL;   // his own ask already sets that clause
    // his own ask, unchanged, must pass his own test
    int self;
    { int keep[PC_MAX_YEARS]; for (int k = 0; k < PC_MAX_YEARS; k++) keep[k] = rd32(pc, PC_SAL + 4 * k);
      for (int k = 0; k < PC_MAX_YEARS; k++) wr32(O, PC_SAL + 4 * k, keep[k]); O[PC_YEARS] = (uint8_t)dy;
      _Alignas(16) uint8_t st[64]; memset(st, 0, sizeof st); compare_fn(O, D, st); self = rd16(st, 6); }
    // lowest flat salary at these years: the rule is monotone in money
    int unit = terms_step(min_sal), floor_s = min_sal > 0 ? min_sal : unit;
    long long top = (long long)(dem_avg > aav ? dem_avg : aav); if (max_aav > top) top = max_aav; top *= 2;
    if (top > 400000000) top = 400000000;
    SH = sh;
    int lo = floor_s / unit, hi = (int)((top + unit - 1) / unit), min_s = 0, st_hi = try_salary(O, D, years, hi * unit), st_low = -1;
    if (st_hi == 1) {
        if (try_salary(O, D, years, salary_at(lo, unit, floor_s)) == 1) hi = lo;
        else { while (hi - lo > 1) { int mid = (lo + hi) / 2; if (try_salary(O, D, years, mid * unit) == 1) hi = mid; else lo = mid; } }
        min_s = salary_at(hi, unit, floor_s);
        if (min_s - unit >= floor_s) st_low = try_salary(O, D, years, min_s - unit);
    }
    // An outside free agent picks the best of the offers he holds: get_contract_demand(.., 0, ..) is his
    // ask with no other club in the way, while his FA screen (get_fa_demand) answers the offer that
    // leads now. The lowest he takes from me is raised by the same share, the rule's length pricing kept.
    int view = 0; double lead = 1;
    if (!ext && view_demand_fn && rd32(p, P_TEAM) <= 0) {
        view = view_demand_fn(p, team);
        if (view > dem_avg && dem_avg > 0) lead = (double)view / dem_avg;
    }
    if (min_s && lead > 1) {
        long long raised = (long long)ceil(min_s * lead / unit) * unit;
        if (raised > 400000000) raised = 400000000;
        while (try_salary(O, D, years, (int)raised) != 1 && raised < 400000000) raised += unit;   // monotone: never fails above the floor
        min_s = (int)raised;
    }
    int min_aav = min_s ? min_s + per_bonus : 0;
    TERMS_STATUS = min_s ? 2 : 1;
    // salary I put in: the plan's a-year value, never under his floor
    int sal = aav - per_bonus; if (min_s && sal < min_s) sal = min_s; if (sal < floor_s) sal = floor_s;
    long long total = (long long)sal * years + bonus;
    try_salary(O, D, years, sal);   // the clauses at the salary shown
    SH = NULL;
    int s_k[PC_MAX_YEARS]; for (int k = 0; k < years; k++) s_k[k] = rd32(O, PC_SAL + 4 * k);

    cat(out, n, "■ 계약서 (게임 수락 규칙으로 확인)\n");
    cat(out, n, "· 기간 %d년 · 총액 %s (평균 연 %s)\n", years, money_text(total, money_places), money_text((sal + per_bonus), money_places));
    cat(out, n, "· 연봉: ");
    int peak = 0;
    for (int k = 0; k < years; k++) { cat(out, n, "%s%d년차 %s", k ? " / " : "", k + 1, money_text(s_k[k], money_places)); if (s_k[k] > peak) peak = s_k[k]; }
    if (sh && sh->kind == ST_SHAPE) cat(out, n, " (%s: 예산 여유가 있는 시즌에 더 많이)", s_k[0] > s_k[years - 1] ? "전반 집중" : "후반 집중");
    {   // the four numbers (spec 05): guaranteed, the game's expected payout, the most it can pay, the biggest year
        long long g = 0, mx = 0; int t1 = O[PC_OPT_TYPE + 1], buy = rd32(O, PC_BUYOUT + 4);
        for (int k = 0; k < years; k++) { bool opt_year = k == years - 1 && (t1 == 2 || t1 == 3); g += opt_year ? buy : s_k[k]; mx += s_k[k]; }
        g += bonus; mx += bonus;
        long long inc = 0;   // incentives at most: every plate appearance (inning) a season can hold
        if (rd16(O, PC_PA_N) > 0 && rd32(O, PC_PA_BONUS) > 0) inc = (long long)rd32(O, PC_PA_BONUS) * (inc_cap_pa / rd16(O, PC_PA_N));
        if (rd16(O, PC_IP_N) > 0 && rd32(O, PC_IP_BONUS) > 0) inc = (long long)rd32(O, PC_IP_BONUS) * (inc_cap_ip / rd16(O, PC_IP_N));
        mx += inc * years;
        int ev = cev_fn ? cev_fn(O, 0) : 0;
        cat(out, n, "\n· 보장 %s", money_text(g, money_places));
        if (ev > 0) cat(out, n, " · 기대 지급 %s (게임 계산)", money_text(ev, money_places));
        cat(out, n, " · 최대 %s · 한 해 최대 현금 %s", money_text(mx, money_places), money_text(peak + (years ? bonus / years : 0) + inc, money_places));
    }
    cat(out, n, "\n· 계약금: %s", bonus > 0 ? "" : "없음");
    if (bonus > 0) cat(out, n, "%s (요구에 포함된 금액)", money_text(bonus, money_places));
    cat(out, n, "\n");
    // options: slot 0 the year before last, slot 1 the last year (1 player, 2 team, 3 vesting)
    for (int i = 0; i < 2; i++) {
        int t = O[PC_OPT_TYPE + i]; if (t < 1 || t > 3) continue;
        int yr = years - 2 + i; if (yr < 0) continue;
        int buy = rd32(O, PC_BUYOUT + 4 * i), req = rd16(O, PC_VEST_REQ + 2 * i);
        cat(out, n, "· %d년차: %s", yr + 1, option_name(t));
        if (t == OPT_VESTING && req > 0) cat(out, n, " (%d%s 이상이면 자동 보장)", req, vest_name(O[PC_VEST_KIND + i]));
        if (t == OPT_TEAM) cat(out, n, " · 바이아웃 %s (그해 연봉의 %.0f%% · 리그 최소 %d%%)", money_text(buy, money_places), 100.0 * buy / fmax(1, s_k[yr]), buy_least);
        cat(out, n, "\n");
    }
    if (O[PC_NO_TRADE]) cat(out, n, "· 트레이드 거부권 포함 (요구 조항)\n");
    if (O[PC_OPT_OUT] && O[PC_OPT_OUT] < years) cat(out, n, "· %d시즌 후 선수 옵트아웃\n", O[PC_OPT_OUT]);
    if (O[PC_RELEGATE]) cat(out, n, "· 팀 강등 시 옵트아웃\n");
    if (role_kr(O[PC_ROLE])) cat(out, n, "· 보장 역할: %s\n", role_kr(O[PC_ROLE]));
    if (O[PC_MINOR]) cat(out, n, "· 마이너리그 계약\n");
    if (O[PC_NOT_GUAR]) cat(out, n, "· 비보장 계약\n");
    if (rd16(O, PC_PA_N) > 0 && rd32(O, PC_PA_BONUS) > 0) cat(out, n, "· 인센티브: %d타석마다 %s\n", rd16(O, PC_PA_N), money_text(rd32(O, PC_PA_BONUS), money_places));
    if (rd16(O, PC_IP_N) > 0 && rd32(O, PC_IP_BONUS) > 0) cat(out, n, "· 인센티브: %d이닝마다 %s\n", rd16(O, PC_IP_N), money_text(rd32(O, PC_IP_BONUS), money_places));
    if (rd32(O, PC_HIT_AWARD) > 0) cat(out, n, "· 타자 수상 보너스 %s\n", money_text(rd32(O, PC_HIT_AWARD), money_places));
    if (rd32(O, PC_PIT_AWARD) > 0) cat(out, n, "· 투수 수상 보너스 %s\n", money_text(rd32(O, PC_PIT_AWARD), money_places));
    if (rd32(O, PC_ALLSTAR) > 0) cat(out, n, "· 올스타 보너스 %s\n", money_text(rd32(O, PC_ALLSTAR), money_places));
    cat(out, n, "■ 협상\n· 선수 요구: %d년 평균 연 %s%s\n", dy, money_text(dem_avg, money_places), self == 1 ? "" : " (요구 그대로도 게임 판정 불확실)");
    if (view > 0) cat(out, n, "· FA 화면 요구액: 연 %s%s\n", money_text(view, money_places), lead > 1 ? " — 다른 팀 제안이 있어 그만큼 올려 잡았어요" : "");
    if (min_s) {
        cat(out, n, "· %d년 기준 수락 최저: 연봉 %s (평균 연 %s)", years, money_text(min_s, money_places), money_text(min_aav, money_places));
        if (st_low >= 0) cat(out, n, " — 그 아래는 '%s'", reaction_kr(st_low));
        cat(out, n, "\n· 첫 제시는 수락 최저로, 경쟁이 붙으면 평균 연 %s까지 올려도 계획상 이득\n", money_text(max_aav, money_places));
        if (max_aav > 0 && min_aav > max_aav) cat(out, n, "· 주의: 수락 최저가 계획상 상한보다 높아요 — 기간을 바꾸거나 넘기는 게 나아요\n");
    } else cat(out, n, "· %d년으로는 금액을 올려도 받지 않음: '%s' — 요구 기간(%d년)에 맞추세요\n", years, reaction_kr(st_hi), dy);
    cat(out, n, "· 같은 조항 그대로 제시하세요. 다른 팀이 더 좋은 제안을 하면 거절될 수 있어요");
    {   // the offer alone: what to type into the game's offer screen first
        char *b = TERMS_BRIEF; size_t bn = sizeof TERMS_BRIEF, bl = 0;
        #define BR(...) do { if (bl < bn) bl += (size_t)snprintf(b + bl, bn - bl, __VA_ARGS__); } while (0)
        int first = min_aav ? min_aav : sal + per_bonus, f_k[PC_MAX_YEARS];
        SH = sh; try_salary(O, D, years, min_s ? min_s : sal); SH = NULL;   // the schedule at the first offer
        long long ftot = bonus; for (int k = 0; k < years; k++) { f_k[k] = rd32(O, PC_SAL + 4 * k); ftot += f_k[k]; }
        BR("%d년 총 %s (평균 연 %s)", years, money_text(ftot, money_places), money_text(first, money_places));
        for (int k = 0; k < years; k++) BR("%s%d년차 %s", k ? " · " : " — ", k + 1, money_text(f_k[k], money_places));
        if (bonus > 0) BR(" · 계약금 %s", money_text(bonus, money_places));
        for (int i = 0; i < 2; i++) {
            int t = O[PC_OPT_TYPE + i]; if (t < 1 || t > 3) continue;
            int yr = years - 2 + i; if (yr < 0) continue;
            int buy = rd32(O, PC_BUYOUT + 4 * i);
            BR(" · %d년차 %s", yr + 1, option_name(t));
            if (t == OPT_TEAM) BR(" (바이아웃 %s)", money_text(buy, money_places));
            if (t == OPT_VESTING) BR(" (%d%s 이상)", rd16(O, PC_VEST_REQ + 2 * i), vest_name(O[PC_VEST_KIND + i]));
        }
        if (rd16(O, PC_PA_N) > 0 && rd32(O, PC_PA_BONUS) > 0) BR(" · %d타석마다 %s", rd16(O, PC_PA_N), money_text(rd32(O, PC_PA_BONUS), money_places));
        if (rd16(O, PC_IP_N) > 0 && rd32(O, PC_IP_BONUS) > 0) BR(" · %d이닝마다 %s", rd16(O, PC_IP_N), money_text(rd32(O, PC_IP_BONUS), money_places));
        if (O[PC_NO_TRADE]) BR(" · 트레이드 거부권");
        if (O[PC_OPT_OUT] && O[PC_OPT_OUT] < years) BR(" · %d시즌 뒤 옵트아웃", O[PC_OPT_OUT]);
        if (role_kr(O[PC_ROLE])) BR(" · 보장 역할 %s", role_kr(O[PC_ROLE]));
        if (!min_s) b[0] = 0;   // no salary at these years passes his test
        #undef BR
    }
    native.destroy(O); native.destroy(D); native.release(pc);
    return min_aav;
}

enum { TERMS_LEN = 0x8c, OFFER_IDENTITY_LEN = 0x10 };   // from +8, as submit_offer carries the terms over to a new offer

static bool beats_rival(uint8_t *offer, const uint8_t *rival, const uint8_t *terms, int years, int salary) {
    memcpy(offer + 8, terms, TERMS_LEN);
    Dice dice;
    dice_hold(&dice, 0);
    if (!dice.at) return false;
    __typeof__(dice.kept) seeded;
    memcpy(&seeded, dice.at, sizeof seeded);
    int status = try_salary(offer, rival, years, salary);
    bool used_rng = memcmp(&seeded, dice.at, sizeof seeded) != 0;
    dice_give(&dice);
    return status == 1 && !used_rng;
}

static int rival_salary(uint8_t *offer, const uint8_t *rival, int years, int low, int high, int unit) {
    uint8_t terms[TERMS_LEN];
    memcpy(terms, offer + 8, sizeof terms);
    int lo = (int)(((long long)low + unit - 1) / unit), hi = high / unit;
    if (lo > hi || !beats_rival(offer, rival, terms, years, hi * unit)) return 0;
    // Same terms throughout the search. A candidate must actually beat the rival before submission.
    while (lo < hi) {
        int mid = lo + (hi - lo) / 2;
        if (beats_rival(offer, rival, terms, years, mid * unit)) hi = mid;
        else lo = mid + 1;
    }
    return beats_rival(offer, rival, terms, years, lo * unit) ? lo * unit : 0;
}

int contract_submit(uint8_t *p, int team, bool ext, int years, int *pay, int min_sal, const Shape *sh, const uint8_t *rival, const uint8_t *prior, int ceiling, const char **why) {
    enum { OFFER_ID = 0xdc, OFFER_DELETED = 0xe0 };
    *why = "계약 함수를 찾지 못했어요"; uint8_t *club = g_team(team); if (!terms_ok || !draft_fn || !submit_fn || !afford_fn || !p || !club || years < 1 || years > PC_MAX_YEARS) return 0;
    if (rival && (!prior || ext || !g_owner_thread() || rd32(prior, PC_TEAM) != team ||
                  memcmp(prior + PC_TEAM + 4, rival + PC_TEAM + 4, OFFER_IDENTITY_LEN - 4))) {
        *why = "경쟁 제안의 선수·리그·계약 시작연도를 확인하지 못했어요";
        return 0;
    }
    _Alignas(16) uint8_t pc[0x400], O[0x400]; memset(pc, 0, sizeof pc); memset(O, 0, sizeof O);
    native.demand(pc, p, team, ext ? 1 : 0, 0, 0, 0); int dy = pc[PC_YEARS]; *why = "지금은 계약 이야기를 하지 않는 선수예요"; if (dy < 1 || dy > PC_MAX_YEARS) { native.release(pc); return 0; }
    native.create(O); offer_from_pc(O, pc); if (!shape_fits(sh, pc, years)) sh = NULL;
    int bonus = rd32(pc, PC_BONUS);
    int per_bonus = bonus > 0 ? bonus / years : 0;
    int sal = *pay - per_bonus;
    if (sal < min_sal) sal = min_sal;
    SH = sh;
    if (rival) {
        memcpy(O + PC_TEAM, prior + PC_TEAM, OFFER_IDENTITY_LEN);
        O[CO_EXTENSION] = 0;
        O[8] = O[PC_MINOR] ? 0 : 1;
        int cap = ceiling - per_bonus - (bonus > 0 && bonus % years != 0);
        sal = rival_salary(O, rival, years, sal, cap, terms_step(min_sal));
        if (sal) {
            long long total = bonus > 0 ? bonus : 0;
            for (int y = 0; y < years; y++) total += rd32(O, PC_SAL + 4 * y);
            if (total > (long long)ceiling * years || total < (long long)*pay * years) sal = 0;
            else *pay = (int)(total / years);
        }
    } else {
        shape_apply(O, years, sal);
    }
    SH = NULL;
    if (rival && !sal) {
        *why = "가치 상한 안에서 이길 경쟁 제안을 확인하지 못했어요";
        native.destroy(O); native.release(pc); return 0;
    }
    uint8_t made = 0, *o = draft_fn(p, team, ext ? 1 : 0, &made, 0); int id = 0;
    if (o) {
        uint8_t whose[OFFER_IDENTITY_LEN]; memcpy(whose, o + PC_TEAM, sizeof whose);   // club, player, league and first year: the game has set them
        if (rival && (!made || memcmp(whose, O + PC_TEAM, sizeof whose))) {
            *why = "비교한 조건에 맞는 새 계약 제안을 만들지 못했어요";
            if (made) o[OFFER_DELETED] = 1;
            native.destroy(O); native.release(pc); return 0;
        }
        memcpy(o + 8, O + 8, TERMS_LEN); memcpy(o + PC_TEAM, whose, sizeof whose); o[8] = O[PC_MINOR] ? 0 : 1;
        if (!afford_fn(club, o)) { *why = "예산이 모자라요"; o[OFFER_DELETED] = 1; }
        else { submit_fn(p, &o); id = o ? rd32(o, OFFER_ID) : 0; *why = id ? "" : "게임이 제안을 받지 않았어요"; }
    }
    native.destroy(O); native.release(pc); return id;
}

// How this league's contracts use each structure (spec 06: only what the build is seen to do):
// incentives ($ per so many PA / IP as a share of the average salary), no-trade clauses, uneven
// salaries; and what its rules say of options: the smallest buyout, a season's games. inc_cap_*: the
// most PA / IP one player had last season (what incentives can pay at most).
static int cmp_dbl(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
static double median_d(double *v, int n) { if (n <= 0) return 0; qsort(v, n, sizeof *v, cmp_dbl); return n & 1 ? v[n / 2] : 0.5 * (v[n / 2 - 1] + v[n / 2]); }
void opt_setup(int league_id, int season) {
    const uint8_t *lg = g_league(league_id);
    buy_least = lg && least_ok ? lg[0x3a8] : 10; season_games = lg ? rd16(lg, 0x3dc) : 0; rotation = lg ? lg[0x3cb] : 0;   // 10: what the screen itself falls back on
    ntc_n = 0; shape_n = 0; inc_cap_pa = inc_cap_ip = 0;
    memset(inc_rule, 0, sizeof inc_rule);
    int count = g_player_count(), cap = (count > 0 ? count : 1) * 2;
    double *ir[3], *in[3]; int ni[3] = { 0 }, used[4] = { 0 };
    for (int g = 0; g < 3; g++) { ir[g] = malloc(cap * sizeof(double)); in[g] = malloc(cap * sizeof(double)); }
    bool ok = true; for (int g = 0; g < 3; g++) ok = ok && ir[g] && in[g];
    for (int i = 0; ok && i < count; i++) {
        const uint8_t *p = g_player_at(i);
        if (!p || p[0xb8]) continue;
        if (season > 0) {   // incentive ceilings: the busiest season in the league
            if (p[P_POSITION] == 1) { StatPit t; sl_pit(p, season, league_id, 0, &t); if (t.ip > inc_cap_ip) inc_cap_ip = (int)t.ip; }
            else { StatBat b; sl_bat(p, season, league_id, 1, 0, &b); int pa = (int)(b.ab + b.bb + b.hp + b.sf); if (pa > inc_cap_pa) inc_cap_pa = pa; }
        }
        if (!p[P_HAS_CONTRACT]) continue;
        int yrs = p[P_CONTRACT_YEARS], g = pgroup(p);
        if (yrs < 1 || yrs > 15) continue;
        long long tot = 0; int smin = INT32_MAX, smax = 0;
        for (int k = 0; k < yrs; k++) { int v = rd32(p, P_SALARY + 4 * k); tot += v; if (v < smin) smin = v; if (v > smax) smax = v; }
        double avg = (double)tot / yrs;
        if (yrs >= 2 && smin > 0 && smax - smin >= 100000) shape_n++;
        if (p[PB + PC_NO_TRADE]) ntc_n++;
        for (int s = 0; s < 2; s++) if (yrs >= 2 && p[P_OPT_TYPE + s] <= OPT_VESTING) used[p[P_OPT_TYPE + s]]++;
        int pn = rd16(p, PB + PC_PA_N), pb = rd32(p, PB + PC_PA_BONUS), qn = rd16(p, PB + PC_IP_N), qb = rd32(p, PB + PC_IP_BONUS);
        if (avg > 0 && g == 0 && pn > 0 && pb > 0) { in[0][ni[0]] = pn; ir[0][ni[0]++] = pb / avg; }
        if (avg > 0 && g > 0 && qn > 0 && qb > 0) { in[g][ni[g]] = qn; ir[g][ni[g]++] = qb / avg; }
    }
    if (ok) {
        for (int g = 0; g < 3; g++) {
            if (ni[g]) { double per = median_d(in[g], ni[g]), rat = median_d(ir[g], ni[g]); if (per >= 1) inc_rule[g] = (IncRule){ ni[g], (int)lround(per), rat }; }
        }
    }
    for (int g = 0; g < 3; g++) { free(ir[g]); free(in[g]); }
    ed_log("stove", "계약 옵션: 리그에 팀 %d건 · 선수 %d건 · 베스팅 %d건 · 팀 옵션 바이아웃 최소 %d%%%s", used[OPT_TEAM], used[OPT_PLAYER], used[OPT_VESTING], buy_least, least_ok ? "" : " (리그 설정을 읽지 못해 게임 기본값)");
    static const char *const gk[3] = { "타자", "선발", "불펜" };
    for (int g = 0; g < 3; g++) {
        if (inc_rule[g].n) ed_log("stove", "인센티브(%s): 리그 계약 %d건 · %d%s마다 평균 연봉의 %.1f%%", gk[g], inc_rule[g].n, inc_rule[g].per, g ? "이닝" : "타석", inc_rule[g].ratio * 100);
    }
    ed_log("stove", "계약 구조 관찰: 트레이드 거부권 %d건 · 해마다 다른 연봉 %d건 · 한 시즌 최다 %d타석 / %d이닝%s%s",
           ntc_n, shape_n, inc_cap_pa, inc_cap_ip,
           inc_rule[0].n + inc_rule[1].n + inc_rule[2].n ? "" : " · 인센티브 없음(제안 안 함)", ntc_n ? "" : " · 거부권 없음(제안 안 함)");
}
typedef struct { uint8_t *O; const uint8_t *D; int years, unit, floor_s; } Haggle;
static bool he_takes(int steps, void *x) { Haggle *h = x; return try_salary(h->O, h->D, h->years, salary_at(steps, h->unit, h->floor_s)) == 1; }
static int min_flat(uint8_t *O, const uint8_t *D, int years, int floor_s, long long top, int unit, int guess) {   // guess: a salary thought to be near it
    Haggle h = { O, D, years, unit, floor_s }; int lo = floor_s / unit, steps = least_taken(lo, (int)((top + unit - 1) / unit), guess / unit, he_takes, &h);
    return steps < lo ? 0 : salary_at(steps, unit, floor_s);
}
// A structure for `years` years against the same years flat, by the game's acceptance rule: the lowest
// salary he takes with it over the lowest without (r; 0 = can't tell). For a vesting option, the
// chance it vests (p) as the game's own expected payout has it: the vesting year counted at its
// chance, against that year guaranteed. For incentives, what the game expects them to pay a year.
Price struct_price(uint8_t *p, int team, bool ext, int years, int min_sal, const Shape *sh, Lowest *known) {
    Price R = { 0, 1, 0 };
    if (!terms_ok || !p || !sh || years < 1 || years > PC_MAX_YEARS) return R;
    _Alignas(16) uint8_t pc[0x400], D[0x400], O0[0x400], O1[0x400];
    memset(pc, 0, sizeof pc); memset(D, 0, sizeof D); memset(O0, 0, sizeof O0); memset(O1, 0, sizeof O1);
    native.demand(pc, p, team, ext ? 1 : 0, 0, 0, 0);
    int dy = pc[PC_YEARS];
    if (dy < 1 || dy > PC_MAX_YEARS) { native.release(pc); return R; }
    native.create(D); offer_from_pc(D, pc); native.create(O0); offer_from_pc(O0, pc); native.create(O1); offer_from_pc(O1, pc);
    D[CO_EXTENSION] = O0[CO_EXTENSION] = O1[CO_EXTENSION] = ext ? 1 : 0;
    if (rd32(O0, PC_TEAM) != team) { wr32(O0, PC_TEAM, team); wr32(O1, PC_TEAM, team); }
    if (shape_fits(sh, pc, years)) {
        int unit = terms_step(min_sal), floor_s = min_sal > 0 ? min_sal : unit;
        long long top = 3LL * native.average(pc); if (top < floor_s) top = floor_s; if (top > 400000000) top = 400000000;
        SH = NULL; if (!known->flat_asked) { known->flat = min_flat(O0, D, years, floor_s, top, unit, native.average(pc)); known->flat_asked = true; }
        int m0 = known->flat;
        SH = sh; int m1 = 0; if (m0 > 0) { m1 = known->shaped = min_flat(O1, D, years, floor_s, top, unit, known->shape_asked ? known->shaped > 0 ? known->shaped : (int)top : m0); known->shape_asked = true; }
        if (m0 > 0 && m1 > 0) {
            R.r = (double)m1 / m0;
            if (sh->kind == ST_VEST || sh->kind == ST_INC) {
                if (!cev_fn) R.r = 0;
                else {
                    shape_apply(O1, years, m1); int e1 = cev_fn(O1, 0);
                    if (sh->kind == ST_VEST) {
                        O1[PC_OPT_TYPE + 1] = OPT_NONE; int e0 = cev_fn(O1, 0);
                        R.p = e0 <= e1 ? 1 : fmax(0, fmin(1, 1 - (double)(e0 - e1) / fmax(1, m1)));
                        if (e1 <= 0 || e0 <= 0) R.r = 0;
                    } else {
                        wr16(O1, PC_PA_N, 0); wr32(O1, PC_PA_BONUS, 0); wr16(O1, PC_IP_N, 0); wr32(O1, PC_IP_BONUS, 0);
                        int e0 = cev_fn(O1, 0); R.einc = (int)fmax(0, (double)(e1 - e0) / years);
                        if (e1 <= 0 || e0 <= 0) R.r = 0;
                    }
                }
            }
        }
        SH = NULL;
    }
    native.destroy(O1); native.destroy(O0); native.destroy(D); native.release(pc);
    return R;
}

bool terms_available(void) { return terms_ok; }
int terms_view_demand(void *p,int team) { return view_demand_fn ? view_demand_fn(p,team) : 0; }
int terms_status(void) { return TERMS_STATUS; }
const char *terms_brief(void) { return TERMS_BRIEF; }
int terms_incentive_period(int group) { return inc_rule[group].per; }
