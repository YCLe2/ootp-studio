// Off-season planning for my team ("스토브리그" tab).
//
// Rebuild the joint internal/external plan from this club's current roster and budget.
// Project each playable role over five seasons, discount cash and stance-weighted team
// wins, then search feasible combinations. Re-run without each selected player to
// price the alternatives. Never restore an earlier winter's shortlist.
//
// Game layout (27.6.89):
//   PLAYER: +0x41 free agent; GET_FA_TASK also skips +0x40, +0xb8, +0xded, +0xdee, +0xdfb, +0xde6,
//   +0x7ea; +0x86c service years; +0x8d0 has contract; +0x900 int salary[15]; +0x93c years;
//   +0x93d current year; +0xcb1 pitcher role (11 SP, 12 RP, 13 CL).
//   PLAYER::get_overall_rating(league, pos, 1, 1): ratings against MLB (league 0), pos 0 = his own, 2-10 fielding, 11 SP, 12 RP.
//   PLAYER::get_contract_demand(out PLAYER_CONTRACT, team, extension, 1, 0, 0) like
//   get_extension_demand (1) / get_fa_demand (0). PLAYER_CONTRACT: +0x24 bonus, +0x38 int
//   salary[15], +0x74 years; get_average_value = (bonus + salaries) / years.
//   LEAGUE: +0x25a service years for free agency, +0x25c for arbitration, +0x4e80 id, +0x3dc games.
#import <Foundation/Foundation.h>
#include "finance/dollars.h"
#include "dice.h"
#include "evaluation/steerlog.h"
#include "evaluation/playlog.h"
#include "stove.h"
#include "league_now.h"
#include "profile.h"
#include "evaluation/rules.h"
#include "evaluation/scenarios.h"
#include "rules.h"
#include "evaluation/winter.h"
enum { PEERS = 800, LG_RESERVE = 0x310 };
#include "fa.h"
#include "planning/contract_report.h"
#include "record.h"
#include "trade.h"
#include "rosterplan.h"
#include "features.h"
#include "core.h"
#include "game.h"
#include "core/snapshot.h"
#include "store.h"
#include "statline.h"
#include <math.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <sys/stat.h>

#include "planning/layout.h"
static short (*posr_fn)(void *player, short pos, uint8_t a, uint8_t b, const void *fielding, uint8_t c, short d);
static void (*demand_fn)(void *out, void *p, int team, uint8_t ext, uint8_t b, uint8_t c, uint8_t d);
static void (*arb_fn)(void *league, const void *p, void *out, uint8_t a, int b);   // LEAGUE::get_arbitration_contract
static void (*offer_ctor)(void *), (*offer_dtor)(void *);                          // CONTRACT_OFFER
static int (*avg_fn)(const void *contract);
static uint8_t (*optout_fn)(const void *contract, uint8_t a, uint8_t b, uint8_t c);   // PLAYER_CONTRACT::should_player_opt_out
static double (*perf_fn)(const void *p, int season, int b);   // PLAYER::get_season_performance
                                                           // THREAD_POOL::get_rng: this thread's std::mt19937
static void (*dtor_fn)(void *contract);
static uint8_t (*wbfa_fn)(void *p, int x);
static int (*lab_morale)(const void *p), (*lab_length)(void *program);
static void (*dp_ctor)(void *dp, void *person, int x), (*dp_dtor)(void *dp);
static void (*dp_decrease)(void *dp, uint8_t big, uint8_t hurt);          // DEVELOP_PERSON::decrease_talent: what an injury takes
static int16_t (*stuff_fn)(const void *p, const void *pitches, int bullpen, uint8_t gap);   // PLAYER::get_stuff_rating
static double (*inj_rarity_fn)(int days, void *league);
static int (*dp_dev_age)(void *dp), (*dp_speed)(void *dp), (*dp_aging)(void *dp, uint8_t flag);
static uint8_t (*may_sign_fn)(void *p, int league);
static int (*inj_left_fn)(void *p, void *injury);                       // PLAYER::get_injury_left(NULL): days, 1000 = career over
// PLAYER_CONTRACT::reduce_by_retained(salary, keep%): what the new club pays; TEAM::get_secondary_nr; DATABASE::get_parent_league
static int (*reduce_fn)(const void *contract, int salary, uint8_t keep_pct);
static int (*secnr_fn)(const void *team);              // TEAM::get_secondary_nr: 40-man roster count
static void *(*parent_lg_fn)(void *db, int league);    // DATABASE::get_parent_league
static uint8_t (*rule5_fn)(const void *player);        // PLAYER::rule_5_eligible (the game's own check, today)
static uint8_t (*fa_elig_fn)(const void *lg, int pid);                  // LEAGUE::is_fa_eligible
static uint8_t (*fa_poss_fn)(const void *lg, int pid, int season);      // LEAGUE::is_possibly_fa_eligible (service by season's end)
static uint8_t (*arb_elig_fn)(void *lg, int pid);                       // LEAGUE::is_arbitration_eligible (incl. Super 2)
static uint8_t (*super2_fn)(const void *lg, int pid, uint8_t b);        // LEAGUE::is_super2
static uint8_t (*svc_poss_fn)(const void *p, int season);               // PLAYER::get_possible_service_years
static const uint8_t *(*team_stats_fn)(const void *team, int kind);      // TEAM::get_stats(0): wins +0x882, losses +0x884, runs +0x64, allowed +0x1bc
static const double *(*woba_fn)(void *lg, int force);                    // LEAGUE::get_woba_coefficients
static bool results_layout;                                              // game results readable (run_env)
// Trade philosophy can request a roster projection while the stove model holds this lock.
static pthread_mutex_t stove_lock = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;

// ---- projections and roster value (pure) ---------------------------------------------------
#include "planning/optimizer.h"
#include "planning/club_policy.h"
static const int slot_pos[SL_N] = { 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 };
static const char *const slot_kr[SL_N] = { "포수", "1루수", "2루수", "3루수", "유격수", "좌익수", "중견수", "우익수", "지명타자", "선발 투수", "불펜 투수" };
// Playing time past the regulars, against a regular's (usage_setup measures it in the league):
// each bullpen rank (by rating), the two arms after it, the bench and the sixth/seventh starters.
static double pen_lev[PEN] = { 1, 1, 1, 1, 1, 1, 1, 1 }, pen_extra[2], bench_w[4], sp_depth_w[2];
#include "evaluation/league.h"
static float team_pct[TEAM_IDS];   // each club's projected winning pct (calibrate; -1 unknown)
static double arb_pct[4];          // arbitration pay as a share of market value, arbitration years 1-4 (calibrate)

// Rating `steps` seasons ahead: young players close part of the gap to their potential each
// season, players past 30 lose a little more every year.
// A player's own development clock (the game's hidden DEVELOP_PERSON values): he grows toward
// his potential until dev_age at a pace scaled by spd, holds, and declines from aging_age on.
static const Dev DEV_DEFAULT = { 29, 30, 1, 0, false };   // the league-wide curve
#include "evaluation/projection.h"
static DevFit DF;
static double proj(double o, double pot, int age, double steps) { return proj_d(&DF, o, pot, age, steps, &DEV_DEFAULT); }
// WAR of a full season from a rating, each role on its own scale: WAR(v) = b (v - repl) + c (v^2 - repl^2),
// zero at the role's replacement level. war_setup measures b, c and repl in the league each season
// (runs above average per PA or inning against the rating, a regular's playing time, runs per win,
// the rating of the players who actually filled in). Until it has stats: a plain line per role.
// Playing time grows with the rating (a better starter goes deeper, a better hitter sits less):
// the season is scaled by f(v) = 1 + pt (v - pm), fitted on the league's regulars (pt = 0: flat).
static WarScale WS_HIT = { 0.20, 0, 38, 0, 0 }, WS_SP = { 0.17, 0, 38, 0, 0 }, WS_RP = { 0.06, 0, 38, 0, 0 };
static double war_time[3];   // the PA or innings the hitters', starters' and relievers' scales stand for, 0 unknown
static double war_games = 162;   // season length the scales are built for (league's, once measured)
static WarScale ws_slot(int s) { return s == SL_SP ? WS_SP : s == SL_RP ? WS_RP : WS_HIT; }

static int cmp_desc_d(const void *a, const void *b) { double d = *(const double *)b - *(const double *)a; return d > 0 ? 1 : d < 0 ? -1 : 0; }
static int cmp_desc_f(const void *a, const void *b) { float d = ((const float *)b)[0] - ((const float *)a)[0]; return d > 0 ? 1 : d < 0 ? -1 : 0; }


static LineupModel lineup_model(void) {
    LineupModel m={.hit=WS_HIT,.sp=WS_SP,.rp=WS_RP,.games=war_games};
    memcpy(m.leverage,pen_lev,sizeof pen_lev);
    memcpy(m.relief,pen_extra,sizeof pen_extra);
    memcpy(m.bench,bench_w,sizeof bench_w);
    memcpy(m.starters,sp_depth_w,sizeof sp_depth_w);
    return m;
}
static double assign(const Cand *players,const int *ids,int n,int year,Lineup *out) {
    LineupModel model=lineup_model();
    return lineup_assign(&model,players,ids,n,year,out);
}


#include "finance/contracts.h"
static LenRule LR;
static void (*adequate_fn)(int pid, int league, uint8_t flag, int *sal, uint8_t *yrs, int years, uint8_t a, uint8_t b);
static uint8_t (*desired_pos_fn)(const void *p, uint8_t a, uint8_t b);
// Per analysis: the game's "adequate" salary and length for a player at a given length (cached).
static struct { int pid, league, years, sal, yrs; } adq_cache[256]; static int adq_n;
static void adequate(int pid, int league, int years, int *sal, int *yrs) {
    for (int i = 0; i < adq_n; i++)
        if (adq_cache[i].pid == pid && adq_cache[i].league == league && adq_cache[i].years == years) { *sal = adq_cache[i].sal; *yrs = adq_cache[i].yrs; return; }
    int s = 0; uint8_t y = 0;
    adequate_fn(pid, league, 1, &s, &y, years, 0, 0);
    *sal = s; *yrs = y;
    if (adq_n < 256) adq_cache[adq_n++] = (typeof(adq_cache[0])){ pid, league, years, s, y };
}
// What he takes a year for `years` when he asked `dy` years at `aav`; -1: not priced (only his ask).
static int aav_for_years(const uint8_t *p, int league, int aav, int dy, int years) {
    if (years == dy) return aav;
    if (!LR.ok || !adequate_fn || !p) return -1;
    int sal, yrs; adequate(rd32(p, P_ID), league, years > dy ? dy : years, &sal, &yrs);
    if (sal <= 0) sal = aav;
    bool rp = desired_pos_fn && desired_pos_fn(p, 0, 0) >= LR.rp_pos;
    return len_price(&LR, aav, dy, years, rd16(p, P_AGE), rp, sal, yrs);
}
// Reads compare_contract's numbers: each instruction's opcode bytes are checked first.
static bool cc_imm(const uint8_t *fn, int at, const char *op, int oplen, int size, int *out) {
    if (memcmp(fn + at, op, oplen)) return false;
    *out = size == 1 ? (int8_t)fn[at + oplen] : (int32_t)rd32(fn, at + oplen);
    return true;
}
static bool cc_dbl(const uint8_t *fn, int at, const char *op, int oplen, int idx, double *out) {
    if (memcmp(fn + at, op, oplen)) return false;
    int32_t disp = (int32_t)rd32(fn, at + oplen);
    const double *v = (const double *)(fn + at + oplen + 4 + disp);
    *out = v[idx];
    return isfinite(*out);
}
static void len_rule_init(void) {
    const uint8_t *fn = (const uint8_t *)sym("__ZNK14CONTRACT_OFFER16compare_contractEPKS_R21CONTRACT_OFFER_STATUS");
    LR.ok = false; if (!fn) return;
    LenRule L = { 0 }; double m1 = 0, m2 = 0; int sub = 0;
    bool ok = cc_imm(fn, 0xfb6, "\xbe", 1, 4, &L.pivot) && cc_imm(fn, 0xfbd, "\x83\xfa", 2, 1, &L.pivot_gt) &&
              cc_dbl(fn, 0xfde, "\x66\x0f\x5e\x0d", 4, 0, &L.div_y) && cc_dbl(fn, 0xfde, "\x66\x0f\x5e\x0d", 4, 1, &L.div_a) &&
              cc_dbl(fn, 0xfee, "\xf2\x0f\x10\x05", 4, 0, &L.one) && cc_imm(fn, 0xffe, "\x80\x7d\xd3", 3, 1, &L.rp_pos) &&
              cc_dbl(fn, 0x1004, "\xf2\x0f\x59\x05", 4, 0, &m1) && cc_dbl(fn, 0x100c, "\xf2\x0f\x59\x05", 4, 0, &m2) &&
              cc_dbl(fn, 0x1017, "\xf2\x0f\x10\x0d", 4, 0, &L.lo1) && cc_dbl(fn, 0x1025, "\xf2\x0f\x10\x0d", 4, 0, &L.hi1) &&
              cc_imm(fn, 0x10cb, "\x83\xf8", 2, 1, &L.young_max) && cc_dbl(fn, 0x10e2, "\xf2\x0f\x5e\x05", 4, 0, &L.young_div) &&
              cc_imm(fn, 0x1165, "\x83\xf8", 2, 1, &L.mid_max) && cc_imm(fn, 0x116a, "\x83\xc0", 2, 1, &sub) &&
              cc_dbl(fn, 0x1174, "\xf2\x0f\x5e\x05", 4, 0, &L.mid_div) && cc_dbl(fn, 0x1186, "\xf2\x0f\x10\x05", 4, 0, &L.old_v) &&
              cc_dbl(fn, 0x119f, "\xf2\x0f\x5e\x0d", 4, 0, &L.yrs_div) && cc_dbl(fn, 0x11ab, "\xf2\x0f\x10\x05", 4, 0, &L.lo2) &&
              cc_dbl(fn, 0x11b9, "\xf2\x0f\x10\x05", 4, 0, &L.hi2);
    if (!ok || L.div_y == 0 || L.div_a == 0 || L.young_div == 0 || L.mid_div == 0 || L.yrs_div == 0) {
        ed_log("stove", "게임의 계약 기간 규칙을 읽지 못해 요구한 기간만 제안해요"); return;
    }
    L.rp_mul = m1 * m2; L.mid_sub = sub; L.ok = true; LR = L;
    ed_log("stove", "계약 기간 규칙(게임): 기준 나이 %d · 연장 %.2f~%.2f (불펜 ×%.2f) · 단축 %.2f~%.2f",
           L.pivot, L.lo1, L.hi1, L.rp_mul, L.lo2, L.hi2);
}

// ---- symbols ------------------------------------------------------------------------------
#include "planning/international.h"
#include "finance/options.h"
#include "finance/terms.h"
#include "core/append.h"
bool stove_init(void) {
    posr_fn = (void *)sym("__ZNK6PLAYER19get_position_ratingEshhRK16FIELDING_RATINGShs");
    demand_fn = (void *)sym("__ZN6PLAYER19get_contract_demandEihhhh");
    avg_fn = (void *)sym("__ZNK15PLAYER_CONTRACT17get_average_valueEv");
    dtor_fn = (void *)sym("__ZN15PLAYER_CONTRACTD1Ev");
    arb_fn = (void *)sym("__ZN6LEAGUE24get_arbitration_contractEPK6PLAYERR15PLAYER_CONTRACThi");
    optout_fn = (void *)sym("__ZNK15PLAYER_CONTRACT21should_player_opt_outEhhh"); dice_init((void *(*)(void))sym("__ZN11THREAD_POOL7get_rngEv")); perf_fn = (void *)sym("__ZNK6PLAYER22get_season_performanceEii");
    offer_ctor = (void *)sym("__ZN14CONTRACT_OFFERC2Ev"); offer_dtor = (void *)sym("__ZN14CONTRACT_OFFERD1Ev");
    wbfa_fn = (void *)sym("__ZN6PLAYER18will_be_free_agentEi");
    dp_decrease = (void *)sym("__ZN14DEVELOP_PERSON15decrease_talentEhh"); stuff_fn = (void *)sym("__ZNK6PLAYER16get_stuff_ratingERK24PITCHING_RATINGS_PITCHEShh"); inj_rarity_fn = (void *)sym("__Z20get_injury_frequencyiP6LEAGUE");
    dp_ctor = (void *)sym("__ZN14DEVELOP_PERSONC1EP6PERSONi"); dp_dtor = (void *)sym("__ZN14DEVELOP_PERSOND1Ev");
    dp_dev_age = (void *)sym("__ZN14DEVELOP_PERSON25get_player_developing_ageEv");
    dp_speed = (void *)sym("__ZN14DEVELOP_PERSON27get_player_developing_speedEv");
    dp_aging = (void *)sym("__ZNK14DEVELOP_PERSON20get_player_aging_ageEh");
    lab_morale = (void *)sym("__ZNK6PLAYER10get_moraleEv"); lab_length = (void *)sym("__ZN18DEVELOPMENT_STRUCT15get_plan_lengthEv");
    may_sign_fn = (void *)sym("__ZN6PLAYER20may_sign_with_leagueEi");
    inj_left_fn = (void *)sym("__ZN6PLAYER15get_injury_leftEP13PLAYER_INJURY");
    fa_elig_fn = (void *)sym("__ZNK6LEAGUE14is_fa_eligibleEi");
    fa_poss_fn = (void *)sym("__ZNK6LEAGUE23is_possibly_fa_eligibleEii");
    arb_elig_fn = (void *)sym("__ZN6LEAGUE23is_arbitration_eligibleEi");
    super2_fn = (void *)sym("__ZNK6LEAGUE9is_super2Eih");
    svc_poss_fn = (void *)sym("__ZNK6PLAYER26get_possible_service_yearsEi");
    team_stats_fn = (void *)sym("__ZNK4TEAM9get_statsEi");
    adequate_fn = (void *)sym("__Z29get_adequate_salary_and_yearsiihRiRhihh");
    desired_pos_fn = (void *)sym("__ZNK6PLAYER20get_desired_positionEhh");
    reduce_fn = (void *)sym("__ZNK15PLAYER_CONTRACT18reduce_by_retainedEih");
    secnr_fn = (void *)sym("__ZNK4TEAM16get_secondary_nrEv");
    parent_lg_fn = (void *)sym("__ZN8DATABASE17get_parent_leagueEi");
    rule5_fn = (void *)sym("__ZNK6PLAYER15rule_5_eligibleEv");
    len_rule_init();
    terms_init((OfferAPI){demand_fn,offer_ctor,offer_dtor,avg_fn,dtor_fn});
    {   // the game's wOBA coefficients live at LEAGUE+0x46e8
        const uint8_t *w = (const uint8_t *)sym("__ZN6LEAGUE21get_woba_coefficientsEh");
        static const uint8_t lea[] = { 0x48, 0x8d, 0x9f, 0xe8, 0x46, 0x00, 0x00 };
        bool ok = false; for (int i = 0; w && i < 0x20; i++) ok |= !memcmp(w + i, lea, sizeof lea);
        woba_fn = ok ? (void *)w : NULL;
        if (!woba_fn) ed_log("stove", "게임의 wOBA 가중치 함수를 찾지 못해 기본 가중치를 써요");
    }
    {   // game results, as PLAYOFFS_STRUCT::run_diff walks them
        const uint8_t *r = (const uint8_t *)sym("__ZN15PLAYOFFS_STRUCT8run_diffEP4TEAMS1_h");
        static const uint8_t cnt[] = { 0x49, 0x63, 0x88, 0x8c, 0x02, 0x00, 0x00 }, arr[] = { 0x4d, 0x8b, 0x80, 0x80, 0x02, 0x00, 0x00 },
                             skip[] = { 0x41, 0x80, 0x79, 0x2d, 0x00 }, stat_[] = { 0x45, 0x0f, 0xb7, 0x51, 0x26 },
                             t1[] = { 0x45, 0x8b, 0x59, 0x14 }, t2[] = { 0x41, 0x8b, 0x59, 0x18 }, runs[] = { 0x4d, 0x8d, 0x91, 0x80, 0x00, 0x00, 0x00 };
        const struct { const uint8_t *b; size_t n; } pat[] = { { cnt, 7 }, { arr, 7 }, { skip, 5 }, { stat_, 5 }, { t1, 4 }, { t2, 4 }, { runs, 7 } };
        bool all = r != NULL;
        for (size_t k = 0; all && k < sizeof pat / sizeof pat[0]; k++) {
            bool f = false; for (int i = 0; i < 0xd0; i++) if (!memcmp(r + i, pat[k].b, pat[k].n)) { f = true; break; }
            all = f;
        }
        results_layout = all;
        if (!all) ed_log("stove", "경기 결과 위치가 이 게임 빌드와 달라 1승당 득점을 저장값·기본값으로 잡아요");
    }
    if (!inj_left_fn) ed_log("stove", "부상 일수 함수를 찾지 못해 부상 상태 없이 계산해요");
    // offsets checked against the code that reads them
    static const uint8_t yrs[] = { 0x0f, 0xb6, 0x4f, 0x74 }, fa_years[] = { 0x5a, 0x02, 0x00, 0x00 }, arb_years[] = { 0x5c, 0x02, 0x00, 0x00 },
                         service[] = { 0x6c, 0x08, 0x00, 0x00 };
    const uint8_t *av = (const uint8_t *)avg_fn, *el = (const uint8_t *)sym("__ZN6LEAGUE23is_arbitration_eligibleEi");
    bool layout = false, a = false, b = false, c = false;
    for (int i = 0; av && i < 0x20; i++) layout |= !memcmp(av + i, yrs, 4);
    for (int i = 0; el && i < 0xa0; i++) { a |= !memcmp(el + i, fa_years, 4); b |= !memcmp(el + i, arb_years, 4); c |= !memcmp(el + i, service, 4); }
    layout = layout && a && b && c;
    if (!g_econ_ok() || !posr_fn || !demand_fn || !avg_fn || !dtor_fn || !fa_elig_fn || !fa_poss_fn || !arb_elig_fn || !super2_fn || !svc_poss_fn) {
        feature_fail(F_STOVE, "계약 요구액·예산 함수를 이 게임 빌드에서 찾지 못했어요"); return false;
    }
    if (!layout) { feature_fail(F_STOVE, "계약·서비스 연수 데이터 위치가 이 게임 빌드와 달라요"); return false; }
    feature_ok(F_STOVE);
    if (iafa_check()) ed_log("stove", "국제 아마추어 추천: 사용 가능");
    return true;
}

// ---- reading the game ---------------------------------------------------------------------
typedef struct { int years, aav; } Demand;
static Demand demand_of(uint8_t *p, int team, bool extension) {
    Demand d = { 0, 0 };
    _Alignas(16) uint8_t buf[0x400]; memset(buf, 0, sizeof buf);
    demand_fn(buf, p, team, extension ? 1 : 0, 1, 0, 0);
    int y = buf[PC_YEARS], a = avg_fn(buf);
    dtor_fn(buf);
    if (y >= 1 && y <= 15 && a > 0 && a < 500000000) { d.years = y; d.aav = a; }
    return d;
}
// What arbitration gives him next season, the way the game's arbitration screen asks it
// (LEAGUE::get_arbitration_contract(player, contract, 0, 0)); 0 if the game can't tell.
static int arb_salary_of(uint8_t *lg, uint8_t *p, int what) {   // what 1: his ask (LEAGUE::rule_arbitration_offers fills +0x8a8 so)
    if (!arb_fn || !offer_ctor || !offer_dtor || !lg) return 0;
    _Alignas(16) uint8_t buf[0x400]; memset(buf, 0, sizeof buf);
    offer_ctor(buf);
    arb_fn(lg, p, buf, (uint8_t)what, 0);
    int y = buf[PC_YEARS], a = avg_fn(buf);
    offer_dtor(buf);
    return y >= 1 && y <= 15 && a > 0 && a < 500000000 ? a : 0;
}
// Would he take a qualifying offer? Asked the way LEAGUE::rule_arbitration_offers asks it: a one-year contract at the
// league's offer for next season, PLAYER_CONTRACT::should_player_opt_out(0, 1, 0) (true: he turns it down). The game's
// market estimate rolls one die: held (dice.h), so asking changes nothing and asking again says the same.
// 1 takes it, 0 turns it down, -1 the game can't tell.
// The answer fills only what the game itself caches when it prices him (his season line at PLAYER +0x120.., his demand at +0x1790..),
// as the editor's other demand reads do.
enum { LG_YEAR = 0x4644 };
int stove_qo_answer(const uint8_t *lg, const uint8_t *p, int team, int qo) {
    if (!optout_fn || !offer_ctor || !offer_dtor || !lg || !p || qo <= 0 || team <= 0 || !g_owner_thread()) return -1;
    _Alignas(16) uint8_t c[0x400]; memset(c, 0, sizeof c); offer_ctor(c);
    wr32(c, PC_TEAM, team); wr32(c, PC_TEAM + 4, rd32(p, P_ID)); wr32(c, PC_TEAM + 8, rd32(lg, LG_ID)); wr16(c, PC_TEAM + 12, (int16_t)(rd16(lg, LG_YEAR) + 1)); wr32(c, PC_SAL, qo); c[PC_YEARS] = 1;
    Dice d; dice_hold(&d, (uint32_t)rd32(p, P_ID)); bool no = optout_fn(c, 0, 1, 0); dice_give(&d);
    offer_dtor(c); return no ? 0 : 1;
}
static int seasons_left(const uint8_t *p) {   // contract seasons after this one
    if (!p[P_HAS_CONTRACT]) return 0;
    int l = g_contract_years(p) - p[P_SALARY_YEAR] - 1;   // a signed extension included
    return l < 0 || l > 30 ? 0 : l;
}
// Contract season k (0 = the current slot) is an option year: slot 0 the year before last, slot 1 the last.
static int option_slot(const uint8_t *p, int k) {
    int yrs = p[P_CONTRACT_YEARS], j = p[P_SALARY_YEAR] + k;
    for (int s = 0; s < 2; s++) { int t = p[P_OPT_TYPE + s]; if (t >= 1 && t <= 3 && j == yrs - 2 + s) return s; }
    return -1;
}
// Retained salary (trade spec 04): the guaranteed salary is shared, an option year is not (whoever holds
// him then decides it and pays it). v: the season's cost; sal: the salary the game's reducer was given;
// reduced: what it says the new club pays of it.
static double retain_rule(double v, double sal, double reduced, bool option) {
    if (option || sal <= 0) return v;
    return v * fmin(1, fmax(0, reduced / sal));
}
const char *const tt_kr[TT_N] = { "임대(이번 시즌만)", "유망주 묶음", "연봉 정리", "옵션·옵트아웃 스타", "뎁스 교환" };
// Before opening day (0 games played, or after the game's season rollover) the current contract
// slot already is the coming season; during the season, and in October/November until the rollover,
// it is the season just played and plans start next year. The rollover is when the league's season
// moves past the calendar year (seen: still 2031 on 2031-11-02, contract slots not yet advanced).
// Where my league is in its year: the league's phase (LEAGUE+0x4640: 0 new season, 1 spring, 2 regular
// season, 3 playoffs, 4 after the playoffs) and season number (rosterplan.c: season_plan).
enum { LG_PHASE = 0x4640 };
static SeasonPlan plan_now(void) {
    int y, m, d; g_date(&y, &m, &d);
    uint8_t *team = g_team(g_my_team()), *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL;
    if (!lg) return season_plan(0, y);
    int season = g_league_season(rd32(team, TEAM_LEAGUE));
    return season_plan(lg[LG_PHASE], season > 0 ? season : y);
}
static bool before_season(int games, int month) { (void)games; (void)month; return plan_now().pre; }
// In-place relabel of "다음 시즌" for an analysis that plans the season about to start.
static void relabel(char *s, const char *with) {
    static const char key[] = "다음 시즌";
    size_t kl = strlen(key), wl = strlen(with);
    if (wl > kl) return;
    for (char *q = strstr(s, key); q; q = strstr(q + wl, key)) { memcpy(q, with, wl); memmove(q + wl, q + kl, strlen(q + kl) + 1); }
}
bool is_free_agent(const uint8_t *p) {
    // +0xded: amateur draft pool, +0xdee/+0xdfb: international amateur free agents (signing bonus) —
    // none of them signs a free-agent contract.
    return p[P_FA] && !p[0x40] && !p[0xb8] && !p[0xded] && !p[0xdee] && !p[0xdfb] && !p[0xde6] && !p[0x7ea];
}
static bool ok_rating(int v) { return v > 0 && v <= 100; }

// Fills a candidate: ratings at every slot he can play, projected `hy` seasons from `step0`.
static StaminaScale sp_scale; // protected by stove_lock
static bool can_start(const uint8_t *p) { return starter_eligible(g_stamina(p, sp_scale)); }
// ---- the game's development values ---------------------------------------------------------
// His own sequence fixes all of it but the age he starts to fade at: there the game tosses a coin for one more year every time it asks.
// What to expect of him is the middle of the two; the toss may also change nothing (the game's own limits, or the editor's curve for him).
static bool dev_raw(uint8_t *p, int *dev_age, int *speed, double *aging) {
    enum { TOSSES = 16 };
    if (!dp_ctor || !dp_dtor || !dp_dev_age || !dp_speed || !dp_aging || !p) return false;
    static _Alignas(16) uint8_t buf[0x4000];   // DEVELOP_PERSON (the game keeps it in a ~0x1500 frame); under stove_lock
    memset(buf, 0, sizeof buf); Dice d; dice_hold(&d, (uint32_t)rd32(p, P_ID));
    dp_ctor(buf, p, 0);
    bool ok = rdptr(buf, DEV_PLAYER) == p;
    if (ok) { *dev_age = dp_dev_age(buf); *speed = dp_speed(buf); int one = dp_aging(buf, 0), two = one; for (int i = 0; i < TOSSES && two == one; i++) two = dp_aging(buf, 0); *aging = (one + two) / 2.0; }
    dp_dtor(buf); dice_give(&d);
    return ok && *dev_age >= 15 && *dev_age <= 45 && *aging >= 18 && *aging <= 45 && *speed >= 0 && *speed <= 30;
}
// Read once per game day (speed moves a little with morale).
enum { DEVC = 16384 };
static struct { int id, key; Dev d; } dev_cache[DEVC];
static float spd_ref = 0; static int spd_key = -1;
// Cache key: the game day in this save with this team (another save opened on the same date must not
// reuse a calibration, a projection or development values read for the first one).
static int dev_day(void) {
    int y, m, d; g_date(&y, &m, &d);
    uint32_t h = (uint32_t)(y * 400 + m * 32 + d) * 2654435761u ^ (uint32_t)g_my_team() * 40503u;
    uintptr_t db=(uintptr_t)g_db();
    h^=(uint32_t)(db^(db>>32));
    const char *s = g_save_raw();
    for (const unsigned char *c = (const unsigned char *)(s ? s : ""); *c; c++) h = (h ^ *c) * 16777619u;
    return (int)(h & 0x7fffffff);
}
static Dev dev_read(uint8_t *p, int key) {
    int id = rd32(p, P_ID); unsigned h = (unsigned)id * 2654435761u % DEVC;
    for (int i = 0; i < 8; i++) { unsigned j = (h + i) % DEVC; if (dev_cache[j].id == id && dev_cache[j].key == key) return dev_cache[j].d; }
    Dev d = DEV_DEFAULT; int da, sp; double ag;
    if (dev_raw(p, &da, &sp, &ag)) { d.dev_age = da; d.aging_age = (float)fmax(ag, da + 1); d.raw_speed = sp; d.known = true; }
    dev_cache[h] = (typeof(dev_cache[0])){ id, key, d };
    return d;
}
static void dev_reference(void) {   // the league's typical speed: a player's pace is relative to it
    int key = dev_day(); if (key == spd_key) return;
    spd_key = key; spd_ref = 0;
    int sp[600], n = 0, count = g_player_count(); double da = 0, ag = 0;
    for (int i = 0; i < count && n < 600; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || p[0xb8] || rd16(p, P_AGE) > 27 || rd32(p, P_TEAM) <= 0) continue;
        Dev d = dev_read(p, key); if (!d.known) continue;
        sp[n++] = d.raw_speed; da += d.dev_age; ag += d.aging_age;
    }
    if (n < 30) { ed_log("stove", "성장 수치를 충분히 읽지 못해 공통 나이 곡선을 써요 (%d명)", n); return; }
    for (int i = 1; i < n; i++) { int v = sp[i], j = i - 1; while (j >= 0 && sp[j] > v) { sp[j + 1] = sp[j]; j--; } sp[j + 1] = v; }
    spd_ref = sp[n / 2] > 0 ? sp[n / 2] : 1;
    ed_log("stove", "성장 수치 표본 %d명: 속도 중앙값 %d (범위 %d~%d) · 성장 나이 평균 %.1f · 노화 나이 평균 %.1f", n, sp[n / 2], sp[0], sp[n - 1], da / n, ag / n);
}
static Dev dev_of(uint8_t *p) {
    dev_reference();
    if (spd_ref <= 0) return DEV_DEFAULT;
    Dev d = dev_read(p, spd_key);
    if (d.known) d.spd = (float)fmin(1.6, fmax(0.5, d.raw_speed / spd_ref));
    return d;
}
// Who is worth planning for (rosterplan.c): at least this league's replacement level now (calibrate:
// WS_*.repl), or a prospect - still developing, and the save's growth curve, run to his own developing
// age, takes him at least to the league's average regular for his role (WS_*.reg).
static Gloves gloves;   // dev_setup's
static double glove_at(const uint8_t *p, int pos) {   // points his fielding there is worth that the game's overall does not count
    if (pos < 2 || pos > 9 || p[P_POSITION] == 1) return 0;
    float raw[10]; for (int i = 0; i < 10; i++) raw[i] = p[FIELDING + i];
    return gloves_add(playlog_gloves(), pos, raw);
}
static int valued(const uint8_t *p, int rating) { return ok_rating(rating) ? (int)fmax(1, fmin(100, lround(rating + glove_at(p, p[P_POSITION])))) : rating; }
static double repl_of(const uint8_t *p) { return p[P_POSITION] == 1 ? fmin(WS_SP.repl, WS_RP.repl) : WS_HIT.repl; }
static double regular_of(const uint8_t *p) {
    double r = p[P_POSITION] != 1 ? WS_HIT.reg : p[P_ROLE] == 11 ? WS_SP.reg : WS_RP.reg;
    return r > 0 ? r : INFINITY;   // not calibrated: nobody is a prospect
}
static double peak_of(uint8_t *p, int ovr, int pot, const Dev *dv) {
    int age = rd16(p, P_AGE);
    return proj_d(&DF, ovr, ok_rating(pot) ? pot : ovr, age, fmax(0, dv->dev_age - age), dv);
}
static bool prospect_of(uint8_t *p, int ovr, int pot) {
    if (!ok_rating(ovr)) return false;
    ovr = valued(p, ovr); pot = valued(p, pot); Dev dv = dev_of(p);
    return is_prospect(peak_of(p, ovr, pot, &dv), rd16(p, P_AGE), (int)dv.dev_age, regular_of(p));
}
static bool worth_of(uint8_t *p, int ovr, int pot) {
    if (!ok_rating(ovr)) return false;
    ovr = valued(p, ovr); pot = valued(p, pot); Dev dv = dev_of(p);
    return cand_worth(ovr, peak_of(p, ovr, pot, &dv), rd16(p, P_AGE), (int)dv.dev_age, repl_of(p), regular_of(p));
}

// ---- this season's performance ------------------------------------------------------------
// Stats move a player's ratings toward what he did: among the league's regulars, how far his wOBA
// (hitters, against his batting-only rating, the DH slot) or FIP (pitchers, against his overall)
// stands from where his rating puts him, in rating points. How much a sample is trusted comes from
// the league itself: the chance spread of a season of that length (outcome variance per PA or per
// inning) against the real spread of talent among the regulars, i.e. n / (n + noise / talent).
// FIP's constant puts league FIP on league ERA. The season played (with no games yet: the one before).
typedef struct { int key, season, league; double wm, wsd, hm, hsd, fm, fsd, pm, psd, k_bat, k_pit, fip_c, v_pa, v_ip,
                 f_hr, f_bb, f_hp, f_k; bool ok; } PerfRef;
static PerfRef PR = { .key = -1, .f_hr = 13, .f_bb = 3, .f_hp = 3, .f_k = -2 };
static const bool use_stats = false;   // a player's own stats move his rating (off: ratings alone)
static int dev_day(void);
// wOBA weights (uBB, HBP, 1B, 2B, 3B, HR) and scale: the game's own, worked out from the league's
// run environment (LEAGUE::get_woba_coefficients: at LEAGUE+0x46e8 lgwOBA, scale, the six weights).
// Only if that function is missing: the usual MLB values.
static double WW[6] = { 0.69, 0.72, 0.89, 1.27, 1.62, 2.10 }, w_scale = 1.2;
static bool woba_game;
const double *stove_woba(int league) {
    uint8_t *lg = g_league(league); const double *c = lg && woba_fn ? woba_fn(lg, 0) : NULL;
    for (int i = 1; c && i < 8; i++) if (!isfinite(c[i]) || c[i] <= 0) return NULL;
    return c;
}
static void woba_setup(int league) {
    const double *c = stove_woba(league); woba_game = false; if (!c) return;
    for (int i = 0; i < 6; i++) WW[i] = c[2 + i];
    w_scale = c[1]; woba_game = true;
}
static double woba_of(const StatBat *b, double *pa) {
    double ubb = b->bb - b->ibb, d = b->ab + ubb + b->sf + b->hp, s1 = b->h - b->d - b->t - b->hr;
    *pa = b->ab + b->bb + b->hp + b->sf;
    return d > 0 ? (WW[0] * ubb + WW[1] * b->hp + WW[2] * s1 + WW[3] * b->d + WW[4] * b->t + WW[5] * b->hr) / d : 0;
}
// FIP with weights from the same run values: each event against a ball in play, per nine innings.
static double fip_raw(const StatPit *t) {
    return t->ip > 0 ? (PR.f_hr * t->hr + PR.f_bb * (t->bb - t->ibb) + PR.f_hp * t->hp + PR.f_k * t->k) / t->ip : 0;
}
static int league_teams(int league) {
    int teams = rd32(g_db(), DB_TEAM_COUNT), n = 0;
    for (int t = 1; t <= teams; t++) { if (g_club_in(league, t)) n++; }
    return n;
}
// Runs per win from whole seasons: each club's record this season (TEAM stats) against the runs it scored and allowed. The stored game results
// may hold only the last few dozen games; this uses every game the clubs have played.
static bool season_fit(int league, int season, RunEnv *S) {
    if (!team_stats_fn || season != g_league_season(league)) return false;   // the clubs' records are this season's only
    static ClubRuns c[TEAM_IDS]; int n = 0, teams = rd32(g_db(), DB_TEAM_COUNT); double games = 0;
    for (int t = 1; t <= teams && n < TEAM_IDS; t++) {
        uint8_t *tm = g_club_in(league, t); const uint8_t *st = tm ? team_stats_fn(tm, 0) : NULL; if (!st) continue;
        c[n] = (ClubRuns){ (uint16_t)rd16(st, TS_WINS), (uint16_t)rd16(st, TS_LOSSES), rd32(st, TS_SCORED), rd32(st, TS_ALLOWED) };
        if (c[n].won + c[n].lost > 0) games += c[n].won + c[n].lost, n++;
    }
    double x, r; if (!runs_fit(c, n, &x, &r)) return false;
    *S = (RunEnv){ .x = x, .r = r, .gp = games / n, .runs = r * games, .rpw = 4 * r / x, .now = true }; return true;
}
// Playing time against the rating among the regulars (least squares line of PA / IP on the rating),
// as a share of their mean per rating point.
static bool war_setup(Obs *H, int nh, int rh, Obs *P, int np, int nteam, int league, int season,
                      const StatBat *tb, const StatPit *tp, double er_now, double prev_games) {
    uint8_t *lg = g_league(league);
    double G = lg ? (uint16_t)rd16(lg, LG_GAMES) : 0; if (G < 20 || G > 200) G = 162;
    RunEnv E; run_env(results_layout,league, 9 * tp->er / tp->ip, &E);
    // games each club has played in the season these stats come from
    double gp = G, team_games = 0;
    if (season == g_league_season(league)) {
        int teams = rd32(g_db(), DB_TEAM_COUNT); double sum = 0; int n = 0;
        for (int t = 1; t <= teams; t++) {
            uint8_t *tm = g_club_in(league, t); if (!tm) continue;
            const uint8_t *st = team_stats_fn ? team_stats_fn(tm, 0) : NULL;
            if (st) { sum += (uint16_t)rd16(st, TS_WINS) + (uint16_t)rd16(st, TS_LOSSES); n++; }
        }
        if (n && sum > 0) { gp = sum / n; team_games = sum; } else if (E.now) gp = E.gp; else gp = 0;
    }
    gp += prev_games;   // the stats hold last season's games as well
    if (gp <= 0) gp = G;
    double scale_t = G / gp;
    double pa_tot, lg_w = woba_of(tb, &pa_tot);
    {   // runs per win from the clubs' whole seasons when they hold more games than the stored results
        RunEnv S; double res_games = E.now && E.r > 0 ? E.runs / E.r : 0;
        if (season_fit(league, season, &S) && S.runs / S.r > res_games) {
            ed_log("stove", "1승당 득점: 구단 시즌 기록 %.0f경기로 지수 %.2f · 경기당 %.2f점 → %.1f점 (경기 결과 %.0f경기분 대신)", S.runs / S.r, S.x, S.r, S.rpw, res_games);
            E = S;
        }
    }
    // runs per earned run, both per team-game: this season and the last one, each by its games, as the pitchers' lines are
    double rer = E.now && er_now > 0 && team_games > 0 && E.r > 0 && season == g_league_season(league) ? E.r / (er_now / team_games) : 1;
    bool measured = rer > 0.5 && rer < 2 && E.now && er_now > 0 && team_games > 0; if (!measured) rer = 1;
    if (E.now && E.r > 0) env_put((EnvRec){ season, E.x, E.r, E.runs / E.r, E.gp, measured ? rer : 0 });
    EnvRec last;
    if (prev_games > 0 && env_get(season - 1, &last) && last.rer > 0.5 && last.rer < 2 && last.games > 0) rer = (last.rer * last.games + (measured ? rer * team_games : 0)) / (last.games + (measured ? team_games : 0));
    ed_log("stove", "실점/자책점 비율 %.3f (경기당 실점 %.2f · 경기당 자책점 %.2f, 결과 기록 %.0f경기분)",
           rer, E.r, team_games > 0 ? er_now / team_games : 0, E.runs > 0 && E.r > 0 ? E.runs / E.r : 0);
    double lgra = 9 * tp->er / tp->ip;
    double fit_games = E.r > 0 ? E.runs / E.r : 0;   // games behind the exponent
    {   // the runs scored: this season and the last one together, each by the games behind it. The exponent: every season still noted
        EnvRec pv; double gc = E.now ? fit_games : 0;
        if (prev_games > 0 && env_get(season - 1, &pv) && pv.games > 0) {
            double r = (E.now ? E.r * gc : 0) + pv.r * pv.games, g = gc + pv.games, x = E.now ? E.x * gc : 0; int seasons = 0; fit_games = gc;
            for (int y = season - 1; y > season - 4; y--) if (env_get(y, &pv) && pv.games > 0) { x += pv.x * pv.games; fit_games += pv.games; seasons++; }
            E.x = x / fit_games; E.r = r / g; E.runs = E.r * g; E.now = true; E.saved = false;
            ed_log("stove", "1승당 득점: 이번 시즌 %.0f경기 + 지난 %d시즌 → 지수 %.2f · 경기당 %.2f점", gc, seasons, E.x, E.r);
        }
    }
    if (E.r > 0 && fit_games > 0 && nteam > 0) {   // (an old note does not say how many games it rests on)
        double played = fit_games / nteam, x = run_exponent(E.x, E.r, played, G);
        ed_log("stove", "1승당 득점: 구단당 %.0f경기로 잰 지수 %.2f → %.2f · %.1f점", played, E.x, x, 4 * E.r / x);
        E.x = x; E.rpw = 4 * E.r / x;
    }
    double *y = malloc(sizeof(double) * (size_t)(nh > np ? nh : np) + 8);
    Obs *S = malloc(sizeof(Obs) * (size_t)(np + 1)), *R = malloc(sizeof(Obs) * (size_t)(np + 1));
    if (!y || !S || !R) { free(y); free(S); free(R); return false; }
    WarScale wh = WS_HIT, wsp = WS_SP, wrp = WS_RP; bool ok_h = false, ok_s = false, ok_r = false;
    // hitters: runs above average per PA against the batting rating (H is sorted by PA)
    for (int i = 0; i < nh; i++) y[i] = (H[i].x - lg_w) / w_scale;
    double b, c;
    if (fit_rating(H, y, nh, &b, &c)) {
        double k = mean_n(H, rh) * scale_t / E.rpw, rl = fill_in(H, nh, rh);
        if (k > 0 && isfinite(rl)) { wh = (WarScale){ k * b, k * c, rl, 0, 0, mean_r(H, rh) }; pt_fit(H, rh, &wh); ok_h = true; war_time[0] = mean_n(H, rh) * scale_t; }
    }
    // pitchers: runs saved per inning (earned runs x runs per earned run), starters and relievers apart, on their slot rating
    // a pitcher whose slot rating the game did not give (r2 = 0) is no point at rating 0: leave him out
    int ns = 0, nr = 0, nskip = 0;
    for (int i = 0; i < np; i++) { Obs o = P[i]; o.r = o.r2; if (o.r2 <= 0) { nskip++; continue; } if (o.sp) S[ns++] = o; else R[nr++] = o; }
    qsort(S, ns, sizeof *S, cmp_obs_n); qsort(R, nr, sizeof *R, cmp_obs_n);
    for (int pass = 0; pass < 2; pass++) {
        Obs *O = pass ? R : S; int n = pass ? nr : ns, reg = (pass ? PEN : ROT) * nteam; if (reg > n) reg = n;
        for (int i = 0; i < n; i++) y[i] = (lgra - O[i].ra) / 9 * rer;   // runs he kept off the board per inning (all of them, not FIP's three)
        if (!fit_rating(O, y, n, &b, &c)) continue;
        double k = mean_n(O, reg) * scale_t / E.rpw, rl = fill_in(O, n, reg);
        if (!(k > 0 && isfinite(rl))) continue;
        if (pass) { wrp = (WarScale){ k * b, k * c, rl, 0, 0, mean_r(O, reg) }; ok_r = true; war_time[2] = mean_n(O, reg) * scale_t; }   // relievers: the bullpen order's leverage carries playing time
        else { wsp = (WarScale){ k * b, k * c, rl, 0, 0, mean_r(O, reg) }; pt_fit(O, reg, &wsp); ok_s = true; war_time[1] = mean_n(O, reg) * scale_t; }
        double lo = INFINITY, hi = -INFINITY; for (int i = 0; i < n; i++) { if (O[i].r < lo) lo = O[i].r; if (O[i].r > hi) hi = O[i].r; }
        ed_log("stove", "WAR 척도 %s: %d명 (주전 %d명, 레이팅 %.0f~%.0f) · 이닝당 실점 억제 = %.4f r %+.6f r² · 주전 평균 %.0f이닝 → 1승당 %.3f",
               pass ? "불펜" : "선발", n, reg, lo, hi, b, c, mean_n(O, reg), k);
    }
    if (nskip) ed_log("stove", "WAR 척도: 보직 레이팅이 없는 투수 %d명은 회귀에서 뺐어요", nskip);
    free(y); free(S); free(R);
    if (ok_h && ok_s && ok_r) {
        WS_HIT = wh; WS_SP = wsp; WS_RP = wrp; war_games = G;
        ed_log("stove", "주전 평균 레이팅 (유망주 기준): 타자 %.1f · 선발 %.1f · 불펜 %.1f", wh.reg, wsp.reg, wrp.reg);
        ed_log("stove", "WAR 척도 (%d 시즌, %d경기 기준): 1승 %.1f점 (지수 %.2f%s) · wOBA 가중치 %s · 대체 수준 타자 %.1f 선발 %.1f 불펜 %.1f · "
               "50→60 WAR 타자 %.1f 선발 %.1f 불펜 %.1f · 출전량 레이팅 1점당 타자 %+.1f%% 선발 %+.1f%%", season, (int)G, E.rpw, E.x, E.now ? "" : E.saved ? ", 저장값" : ", 기본",
               woba_game ? "게임 값" : "기본값", wh.repl, wsp.repl, wrp.repl,
               war_of(wh, 60) - war_of(wh, 50), war_of(wsp, 60) - war_of(wsp, 50), war_of(wrp, 60) - war_of(wrp, 50), wh.pt * 100, wsp.pt * 100);
        return true;
    }
    ed_log("stove", "%d 시즌 기록으로 WAR 척도를 맞추지 못했어요 (타자 %d 선발 %d 불펜 %d)", season, ok_h, ok_s, ok_r);
    return false;
}

static void perf_setup(int league) {
    int key = dev_day(); if (PR.key == key && PR.league == league) return;
    PR = (PerfRef){ .key = key, .league = league };
    woba_setup(league);
    int count = g_player_count(), nteam = league_teams(league);
    Obs *H = calloc(count > 0 ? count : 1, sizeof *H), *P = calloc(count > 0 ? count : 1, sizeof *P);
    StatPit *SP = calloc(count > 0 ? count : 1, sizeof *SP);
    if (!H || !P || !SP || nteam <= 0) { free(H); free(P); free(SP); return; }
    double er_now = -1; PerfRef first = { 0 };
    // this season and the last one together: early in a season this one holds a few weeks, and a
    // regular's last season keeps the scales steady (each player's line is his two seasons summed)
    for (int pass = 0, season = g_league_season(league); pass < 1 && !PR.ok; pass++) {
        int nh = 0, np = 0; double er_cur = 0, pa_prev = 0;
        StatBat tb = { 0 }; StatPit tp = { 0 };
        for (int i = 0; i < count; i++) {
            uint8_t *p = g_player_at(i); if (!p || p[0xb8]) continue;
            if (p[P_POSITION] != 1) {
                StatBat b, b2; sl_bat(p, season, league, 1, 0, &b); sl_bat(p, season - 1, league, 1, 0, &b2);
                { double q; woba_of(&b2, &q); pa_prev += fmax(0, q); }
                b.ab += b2.ab; b.h += b2.h; b.d += b2.d; b.t += b2.t; b.hr += b2.hr; b.bb += b2.bb; b.ibb += b2.ibb; b.hp += b2.hp; b.sf += b2.sf;
                double pa, w = woba_of(&b, &pa);
                if (pa <= 0) continue;
                tb.ab += b.ab; tb.h += b.h; tb.d += b.d; tb.t += b.t; tb.hr += b.hr; tb.bb += b.bb; tb.ibb += b.ibb; tb.hp += b.hp; tb.sf += b.sf;
                int r = g_ovr(p, 10), r2 = g_ovr(p, p[P_POSITION]);
                if (ok_rating(r)) H[nh++] = (Obs){ w, pa, r, ok_rating(r2) ? r2 : 0, 0, 0 };
            } else {
                StatPit t, t2; sl_pit(p, season, league, 0, &t); sl_pit(p, season - 1, league, 0, &t2);
                if (t.ip > 0) er_cur += t.er;
                t.ip += t2.ip; t.k += t2.k; t.bb += t2.bb; t.ibb += t2.ibb; t.hp += t2.hp; t.hr += t2.hr; t.er += t2.er;
                if (t.ip <= 0) continue;
                tp.ip += t.ip; tp.k += t.k; tp.bb += t.bb; tp.ibb += t.ibb; tp.hp += t.hp; tp.hr += t.hr; tp.er += t.er;
                bool sp = p[P_ROLE] == 11; int r = g_ovr(p, 0), r2 = g_ovr(p, sp ? 11 : 12);
                if (ok_rating(r)) { SP[np] = t; P[np] = (Obs){ 0, t.ip, r, ok_rating(r2) ? r2 : 0, sp, np, 9 * t.er / t.ip }; np++; }
            }
        }
        er_now = er_cur;   // this season's alone: runs per earned run is read on this season's games
        double pa_tot; woba_of(&tb, &pa_tot);
        if (pa_tot <= 0 || tp.ip <= 0) continue;
        // FIP weights: each event's run value (the wOBA weights over the scale) against a ball in play
        double s1 = tb.h - tb.d - tb.t - tb.hr, bip_n = tb.ab - tp.k - tb.hr + tb.sf;
        if (bip_n <= 0) continue;
        double bip = (WW[2] * s1 + WW[3] * tb.d + WW[4] * tb.t) / w_scale / bip_n;
        PR.f_hr = 9 * (WW[5] / w_scale - bip); PR.f_bb = 9 * (WW[0] / w_scale - bip); PR.f_hp = 9 * (WW[1] / w_scale - bip); PR.f_k = -9 * bip;
        PR.fip_c = 9 * tp.er / tp.ip - fip_raw(&tp);
        for (int i = 0; i < np; i++) P[i].x = fip_raw(&SP[P[i].i]) + PR.fip_c;
        // the regulars: nine hitters and a staff (rotation + bullpen) per club, by playing time
        qsort(H, nh, sizeof *H, cmp_obs_n); qsort(P, np, sizeof *P, cmp_obs_n);
        int rh = nh < 9 * nteam ? nh : 9 * nteam, rp = np < (ROT + PEN) * nteam ? np : (ROT + PEN) * nteam;
        if (rh < 2 || rp < 2) continue;
        double inv_h, inv_p;
        moments(H, rh, &PR.wm, &PR.wsd, &PR.hm, &PR.hsd, &inv_h);
        moments(P, rp, &PR.fm, &PR.fsd, &PR.pm, &PR.psd, &inv_p);
        // outcome variance of one PA (wOBA weights on the league's event rates) and of one inning (FIP)
        double ubb = tb.bb - tb.ibb, n = pa_tot;
        double ev[6][2] = { { WW[0], ubb / n }, { WW[1], tb.hp / n }, { WW[2], s1 / n }, { WW[3], tb.d / n }, { WW[4], tb.t / n }, { WW[5], tb.hr / n } };
        double e1 = 0, e2 = 0; for (int i = 0; i < 6; i++) { e1 += ev[i][0] * ev[i][1]; e2 += ev[i][0] * ev[i][0] * ev[i][1]; }
        PR.v_pa = e2 - e1 * e1;
        PR.v_ip = (PR.f_hr * PR.f_hr * tp.hr + PR.f_bb * PR.f_bb * (tp.bb - tp.ibb) + PR.f_hp * PR.f_hp * tp.hp + PR.f_k * PR.f_k * tp.k) / tp.ip;
        double true_h = PR.wsd * PR.wsd - PR.v_pa * inv_h, true_p = PR.fsd * PR.fsd - PR.v_ip * inv_p;
        PR.k_bat = true_h > 0 ? PR.v_pa / true_h : INFINITY;   // no talent spread left over chance: stats tell nothing
        PR.k_pit = true_p > 0 ? PR.v_ip / true_p : INFINITY;
        if (PR.wsd <= 0 || PR.fsd <= 0 || PR.hsd <= 0 || PR.psd <= 0) continue;
        PR.season = season; PR.ok = true;
        ed_log("stove", "%d 시즌+지난 시즌 성적 기준: 주전 타자 %d명 wOBA %.3f±%.3f (절반 신뢰 %.0f타석) · 투수 %d명 FIP %.2f±%.2f (절반 신뢰 %.0f이닝, 상수 %.2f, 가중치 HR %.1f BB %.1f K %.1f)",
               season, rh, PR.wm, PR.wsd, PR.k_bat, rp, PR.fm, PR.fsd, PR.k_pit, PR.fip_c, PR.f_hr, PR.f_bb, PR.f_k);
        double prev_games = 0;   // games per club behind last season's lines
        if (pa_prev > 0) {
            EnvRec pv; uint8_t *lgp = g_league(league);
            prev_games = env_get(season - 1, &pv) && pv.gp > 0 ? pv.gp : lgp && rd16(lgp, LG_GAMES) > 0 ? (uint16_t)rd16(lgp, LG_GAMES) : 162;
        }
        if (war_setup(H, nh, rh, P, np, nteam, league, season, &tb, &tp, er_now, prev_games)) break;
        if (!first.ok) first = PR;
        PR.ok = false;
    }
    free(H); free(P); free(SP);
    if (!PR.ok && first.ok) { PR = first; ed_log("stove", "지난 시즌 기록으로도 WAR 척도를 맞추지 못해 기본 직선을 써요"); }
    if (!PR.ok) ed_log("stove", "이번 시즌 기록이 충분하지 않아 레이팅만으로 예측해요");
}
// Players are valued on their ratings alone; the league's stats only set the scales (rating -> WAR).
// With use_stats, how far this season's stats would move him, and how sure that shift is: the shift's own chance error
// (outcome spread of his sample, in rating points) times the weight it gets.
static double proj_c(const Cand *c, int s, double steps) {
    double v = proj_d(&DF, c->o[s], c->pt[s], c->age, steps, &c->dv); return c->nogrow && v > c->o[s] ? c->o[s] : v;   // aging still lowers him
}
static void perf_of(Cand *c) {
    c->perf = 0; c->perf_sd = 0; c->sample = 0;
    if (c->ovr0 > 0) c->perf = (float)playlog_edge(c->p, !c->pitcher ? c->pos : c->role == 11 ? 11 : 12, c->age, c->ovr0, c->pot0);   // what the seasons played taught of men like him
    if (!PR.ok || !use_stats) return;   // the season's own stats do not move him by themselves
    const uint8_t *p = c->p; double z, w, sd, noise;
    // the last two seasons together: one season of a reliever is a few dozen innings, and the weight
    // the stats get (sample / (sample + the league's noise-to-talent ratio)) grows with the sample
    if (!c->pitcher) {
        StatBat b, b2; sl_bat(p, PR.season, PR.league, 1, 0, &b); sl_bat(p, PR.season - 1, PR.league, 1, 0, &b2);
        b.ab += b2.ab; b.h += b2.h; b.d += b2.d; b.t += b2.t; b.hr += b2.hr; b.bb += b2.bb; b.ibb += b2.ibb; b.hp += b2.hp; b.sf += b2.sf;
        double pa, wo = woba_of(&b, &pa);
        int r = g_ovr(p, 10); if (pa <= 0 || !ok_rating(r)) return;
        z = (wo - PR.wm) / PR.wsd - (r - PR.hm) / PR.hsd; w = pa / (pa + PR.k_bat); sd = PR.hsd; c->sample = (int)pa;
        noise = sqrt(PR.v_pa / pa) / PR.wsd;
    } else {
        StatPit t, t2; sl_pit(p, PR.season, PR.league, 0, &t); sl_pit(p, PR.season - 1, PR.league, 0, &t2);
        t.ip += t2.ip; t.k += t2.k; t.bb += t2.bb; t.ibb += t2.ibb; t.hp += t2.hp; t.hr += t2.hr; t.er += t2.er;
        if (t.ip <= 0) return;
        z = -(fip_raw(&t) + PR.fip_c - PR.fm) / PR.fsd - (c->ovr0 - PR.pm) / PR.psd; w = t.ip / (t.ip + PR.k_pit); sd = PR.psd; c->sample = (int)t.ip;
        noise = sqrt(PR.v_ip / t.ip) / PR.fsd;
    }
    c->perf = (float)(w * z * sd);
    c->perf_sd = (float)(w * noise * sd);
}

// Days from today to the first game of season k=0 (set by each analysis; injuries that end before
// it cost nothing).
static int inj_offset, inj_rest;   // inj_rest > 0: season k=0 is under way with this many days left
static double inj_season = 186;    // days in a regular season (season_days sets it for each analysis)
static int days_until(int y, int m, int d, int y2, int m2, int d2) {
    struct tm a = { .tm_year = y - 1900, .tm_mon = m - 1, .tm_mday = d, .tm_hour = 12 }, b = { .tm_year = y2 - 1900, .tm_mon = m2 - 1, .tm_mday = d2, .tm_hour = 12 };
    double s = difftime(timegm(&b), timegm(&a)) / 86400;
    return s > 0 ? (int)lround(s) : 0;
}
static double avail_in(const Cand *c, int k) {
    if (c->inj >= 1000) return 0;
    if (k == 0 && inj_rest > 0) return 1 - fmin(c->inj, inj_rest) / (double)inj_rest;
    double missed = c->inj - (inj_offset + 365.0 * k);
    return 1 - fmin(inj_season, fmax(0, missed)) / inj_season;
}

static bool fill_nogrow;   // set around fill_cand for my own contract cases
static bool fill_cand(Cand *c, uint8_t *p, int hy, double step0) {
    memset(c, 0, sizeof *c);
    c->nogrow = fill_nogrow;
    c->p = p; c->id = rd32(p, P_ID); c->age = rd16(p, P_AGE); c->pos = p[P_POSITION];
    c->pitcher = c->pos == 1; c->role = p[P_ROLE]; c->service = p[P_SERVICE]; c->salary = g_salary_now(p);
    c->ovr0 = g_ovr(p, 0); c->pot0 = g_pot(p, 0);
    if (!ok_rating(c->ovr0)) return false;
    if (!ok_rating(c->pot0)) c->pot0 = c->ovr0;
    c->dv = dev_of(p);
    perf_of(c);
    c->inj = inj_left_fn ? inj_left_fn(p, NULL) : 0; if (c->inj < 0) c->inj = 0;
    c->avail0 = (float)avail_in(c, 0);
    for (int k = 0; k < HY; k++) c->sd[k] = (float)sd_at(&DF, c, step0 + k);
    for (int s = 0; s < SL_N; s++) { c->o[s] = c->pt[s] = -1; for (int k = 0; k < HY; k++) c->v[s][k] = -1; }
    double bw = -1e9; c->bslot = c->pitcher ? SL_RP : SL_DH;
    for (int k = 0; k < HY; k++) c->fit[k] = c->ovr0 > 0 && k < hy ? (float)playlog_health(p, !c->pitcher ? c->pos : c->role == 11 ? 11 : 12, c->age, c->ovr0, c->pot0, k) : 1;
    for (int s = 0; s < SL_N; s++) {
        int pos = slot_pos[s];
        if (c->pitcher != (s >= SL_SP)) continue;
        if (s == SL_SP && !can_start(p)) continue;
        if (!c->pitcher && s != SL_DH && c->pos != pos && posr_fn(p, (short)pos, 0, 0, p + FIELDING, 0, (short)-2) < POS_PLAYABLE) continue;
        int o = g_ovr(p, pos), pt = g_pot(p, pos);
        if (!ok_rating(o)) continue;
        if (!ok_rating(pt) || pt < o) pt = o;
        if (!DF.ok && pt > o) pt = o + (int)((pt - o) * (pt - o >= 15 ? 0.65 : 0.80));   // default curve: many prospects never reach it (the save's own curves move potential themselves)
        c->glove[s] = (float)fmax(1 - o, glove_at(p, pos)); c->o[s] = o + c->glove[s] + c->perf; c->pt[s] = pt + c->glove[s] + c->perf;   // his glove and what he did this season move both
        if (!c->pitcher && (s != SL_DH || c->pos == 10)) { double w = o + c->glove[s]; if (w > bw) { bw = w; c->bslot = s; } }   // a club has one DH: only its own and who can field nowhere are valued as one. Pitchers: slot from role below
    }
    for (int s = 0; s < SL_N; s++) if (c->o[s] > 0) {
        for (int k = 0; k < hy && k < HY; k++) {
            double v = proj_c(c, s, step0 + k), a = avail_in(c, k) * c->fit[k];
            double rl = ws_slot(s).repl; if (v > rl) v = rl + a * (v - rl);   // the injured part of the season goes to a replacement
            c->v[s][k] = (float)v;
        }
    }
    // a pitcher's own slot: the rotation if the game makes him a starter (or he can start and is
    // no worse there), otherwise the bullpen
    if (c->pitcher) c->bslot = c->o[SL_SP] > 0 && (c->role == 11 || c->o[SL_RP] <= 0 || c->o[SL_SP] >= c->o[SL_RP]) ? SL_SP : SL_RP;
    return c->o[c->bslot] > 0;
}
// A player's own WAR in season k (no team context), for money beyond the plan's horizon.
static double own_war(const Cand *c, double steps) {
    int s = c->bslot; if (c->o[s] <= 0) return 0;
    double v = proj_c(c, s, steps), sd = sd_at(&DF, c, steps), rl = ws_slot(s).repl; if (v > rl) v = rl + c->fit[(int)fmax(0, fmin(HY - 1, steps))] * (v - rl);   // as in fill_cand
    return war_e(ws_slot(s), v, sd);
}
static void pos_label(const Cand *c, char *out, size_t cap) {
    static const char *const hp[] = { "", "P", "C", "1B", "2B", "3B", "SS", "LF", "CF", "RF", "DH" };
    if (c->pitcher) snprintf(out, cap, "%s", c->role == 11 ? "SP" : c->role == 13 ? "CL" : "RP");
    else snprintf(out, cap, "%s", c->pos >= 1 && c->pos <= 10 ? hp[c->pos] : "?");
}

// ---- the plan -----------------------------------------------------------------------------
enum { PRE_TOP = 4 };   // pre-arbitration players looked at for an extension each time (the plan picks among them)

static Cand *U; static int nU;
// Every season is valued at today's market price of a win and paid in today's money: the league
// gives no data on how prices or budgets will move, so none is assumed.
static Item IT[MAXI]; static int nIT;
static Ctx X;

// Seasons after the plan's five, the way a front office values them: his own WAR (aged) times an
// inflating $/WAR, discounted, against the salary. A player who has sunk below replacement sits.
static void item_beyond(Item *it, const Cand *c, double step0) {
    it->beyond_value = it->beyond_cost = 0;
    for (int k = HY; k < it->years; k++) {
        it->beyond_value += fmax(0, own_war(c, step0 + k)) * X.dpw;
        it->beyond_cost += it->aav;
    }
}
// A team option on his season `steps` ahead, exercised when he is worth more than its salary less the
// buyout: against the same season guaranteed, it saves E[(strike - V)+], strike = salary - buyout,
// V = his value that season ($ of WAR above replacement; a player under it is benched).
static double opt_put(const Cand *c, double steps, double strike) {
    int s = c->bslot; if (c->o[s] <= 0) return fmax(0, strike);
    if (strike <= 0) return 0;
    double mu = proj_c(c, s, steps), sd = sd_at(&DF, c, steps);
    WarScale w = ws_slot(s); double e = 0;
    for (int i = -60; i <= 60; i++) { double z = i / 15.0, v = war_of(w, fmax(mu + sd * z, w.repl)) * X.dpw; e += fmax(0, strike - v) * npdf(z) / 15.0; }
    return e;
}
// His value `steps` seasons ahead over salary `s`: what a player option takes from me, E[(V - s)+] - he
// stays only when nobody pays him more.
static double opt_call(const Cand *c, double steps, double s) {
    int b = c->bslot; if (c->o[b] <= 0) return 0;
    double mu = proj_c(c, b, steps), sd = sd_at(&DF, c, steps), e = 0;
    WarScale w = ws_slot(b);
    for (int i = -60; i <= 60; i++) { double z = i / 15.0; e += fmax(0, war_of(w, fmax(mu + sd * z, w.repl)) * X.dpw - s) * npdf(z) / 15.0; }
    return e;
}
// His value over the worst `share` of what may become of him: what is lost when a vesting option does
// not vest (he plays less when he is worse, so those are the seasons it lapses in).
static double opt_lapse(const Cand *c, double steps, double share) {
    int b = c->bslot; if (c->o[b] <= 0 || share <= 0) return 0;
    double mu = proj_c(c, b, steps), sd = sd_at(&DF, c, steps), e = 0, seen = 0;
    WarScale w = ws_slot(b);
    for (int i = -60; i <= 60 && seen < share; i++) {
        double z = i / 15.0, m = fmin(npdf(z) / 15.0, share - seen); seen += m;
        e += fmax(0, war_of(w, fmax(mu + sd * z, w.repl)) * X.dpw) * m;
    }
    return e;
}
// His value ($ of WAR above replacement) `steps` seasons ahead, z sd from his projected rating, with
// share `avail` of the season healthy (the rest goes to a replacement).
static double v_at(const Cand *c, double steps, double z, double avail) {
    int s = c->bslot; WarScale ws = ws_slot(s);
    double mu = c->o[s] > 0 ? proj_c(c, s, steps) : ws.repl;
    double v = fmax(mu + z * sd_at(&DF, c, steps), ws.repl);
    return war_of(ws, ws.repl + avail * (v - ws.repl)) * X.dpw;
}
#include "development/fit.h"
// Injuries (spec 07: the fourth path). From the league's own injury records: of the players in the
// majors one season, how many lost half the next season or more to injuries that began in it (a lost
// season), and how much of it they lost. A player's own chance: his record shrunk toward the league
// (beta prior, its weight from how much players really differ beyond chance).
static bool line_team(const uint8_t *p, int season, int league, bool pit, int *teams, int max);
enum { P_INJ_CUR = 0x16c0, P_INJ_CUR_N = 0x16cc, P_INJ_HIST = 0x16e0, P_INJ_HIST_N = 0x16ec, INJ_LEN = 0x10, INJ_YEAR = 0x28, INJ_SEASONS = 5, INJ_TYPE = 8, INJ_KINDS = 64 };
// kind, days: the long injuries themselves, what the next one may be; bat, pit: what a point of each rating is worth to the overall one.
static struct { bool ok, talent; double p, loss, m, half, bat[5], pit[3]; int league, s0, n, k, kind[2][INJ_KINDS], days[2][INJ_KINDS], have[2]; } INJ;
static struct { int id, key; float drop, lose; } inj_drops[4096];
static int inj_days(const uint8_t *p, int year) {
    int d = 0;
    for (int a = 0; a < 2; a++) {
        int n = rd32(p, a ? P_INJ_HIST_N : P_INJ_CUR_N); uint8_t **arr = rdptr(p, a ? P_INJ_HIST : P_INJ_CUR);
        for (int i = 0; arr && n > 0 && n < 2000 && i < n; i++) {
            const uint8_t *r = arr[i]; if (!r || rd16(r, INJ_YEAR) != year) continue;
            int len = rd32(r, INJ_LEN); if (len > 0 && len <= 1000) d += len;
        }
    }
    return d;
}
static void inj_record(const uint8_t *p, int *k, int *n) {   // his lost seasons over the window
    *k = *n = 0; bool pit = p[P_POSITION] == 1; int t[4];
    for (int S = INJ.s0 - INJ_SEASONS + 1; S <= INJ.s0; S++) {
        if (!line_team(p, S - 1, INJ.league, pit, t, 4)) continue;
        (*n)++; if (inj_days(p, S) >= INJ.half) (*k)++;
    }
}
static void inj_kinds(const uint8_t *p) {   // his long ones
    bool pit = p[P_POSITION] == 1;
    for (int a = 0; a < 2; a++) {
        int n = rd32(p, a ? P_INJ_HIST_N : P_INJ_CUR_N); uint8_t **arr = rdptr(p, a ? P_INJ_HIST : P_INJ_CUR);
        for (int i = 0; arr && n > 0 && n < 2000 && i < n; i++) {
            const uint8_t *r = arr[i]; int len = r ? rd32(r, INJ_LEN) : 0, y = r ? rd16(r, INJ_YEAR) : 0;
            if (y <= INJ.s0 - INJ_SEASONS || y > INJ.s0 || len < INJ.half || len > 1000 || INJ.have[pit] >= INJ_KINDS) continue;
            int k = INJ.have[pit]++; INJ.kind[pit][k] = rd32(r, INJ_TYPE); INJ.days[pit][k] = len;
        }
    }
}
static void inj_setup(int league, int s0, double season_days) {
    memset(&INJ, 0, sizeof INJ);
    INJ.league = league; INJ.s0 = s0; INJ.half = season_days / 2;
    int count = g_player_count(); long long K = 0, N = 0, P = 0; double frac = 0, sq = 0;
    for (int i = 0; i < count; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[0xb8]) continue;
        int k, n; inj_record(p, &k, &n); if (!n) continue;
        K += k; N += n; P++;
        for (int S = s0 - INJ_SEASONS + 1; k && S <= s0; S++) { int d = inj_days(p, S); if (d >= INJ.half) frac += fmin(1, d / season_days); }
        if (k) inj_kinds(p);
    }
    if (N < 50 || K < 3) { ed_log("stove", "부상 경로: 리그 부상 기록이 적어 넣지 않아요 (선수-시즌 %lld · 큰 부상 %lld)", N, K); return; }
    INJ.p = (double)K / N; INJ.loss = frac / K; INJ.n = (int)N; INJ.k = (int)K;
    for (int i = 0; i < count; i++) {   // between-player spread of the rate, against chance alone
        uint8_t *p = g_player_at(i); if (!p || p[0xb8]) continue;
        int k, n; inj_record(p, &k, &n); if (!n) continue;
        double r = (double)k / n - INJ.p; sq += n * r * r;
    }
    double s2 = sq / N, chance = INJ.p * (1 - INJ.p) * P / N, tau2 = s2 - chance;
    INJ.m = tau2 > 1e-12 ? fmax(1, INJ.p * (1 - INJ.p) / tau2 - 1) : INFINITY;
    INJ.ok = true; memset(inj_drops, 0, sizeof inj_drops);
    INJ.talent = dp_ctor && dp_dtor && dp_decrease && stuff_fn && inj_rarity_fn && camp_fit(league, false, 0, INJ.bat) && camp_fit(league, true, 0, INJ.pit);
    ed_log("stove", "부상 경로: 리그 %d시즌 선수-시즌 %lld개 중 시즌 절반 이상 잃은 경우 %.1f%% · 그때 평균 %.0f%% 결장 · 개인 기록 가중 %s",
           INJ_SEASONS, N, INJ.p * 100, INJ.loss * 100, isfinite(INJ.m) ? "" : "없음 (선수 간 차이가 우연 수준)");
}
#include "evaluation/injury.h"
// The rating points a lost season is expected to take from him for good: the game's own cut (DEVELOP_PERSON::decrease_talent) made on a
// copy of him, once small and once big for each long injury the league has seen at his trade, weighed by the odds it rolls the day he is hurt.
static double inj_drop_lose(uint8_t *p, double *lose);
static double inj_drop(uint8_t *p) { double l; return inj_drop_lose(p, &l); }
// ... and the chance it leaves him unable to play his own position (an arm cut takes his rating there below playable)
static double inj_lose(uint8_t *p) { double l = 0; inj_drop_lose(p, &l); return l; }
static double inj_drop_lose(uint8_t *p, double *lose) {
    enum { COPY = 0x1a00, DP_PLAYER = 0x10, RECORD = 0x48, BAT_T = 0xabe, PIT_T = 0xb4c, PITCHES_T = 0xbb6, GAP_T = 0xc03, WORLD_OFF = 0x410, WORLD_SETTING = 0x480, DRAWS = 24 };
    bool pit = p[P_POSITION] == 1; const uint8_t *world = rdptr(g_db(), DB_WORLD); int n = INJ.have[pit], id = rd32(p, P_ID), key = dev_day();
    *lose = 0; if (!INJ.ok || !INJ.talent || !n || !world || world[WORLD_OFF]) return 0;
    typeof(inj_drops[0]) *memo = &inj_drops[(unsigned)id * 2654435761u % 4096]; if (memo->id == id && memo->key == key) { *lose = memo->lose; return memo->drop; }
    int own = p[P_POSITION]; bool fields = !pit && posr_fn && own >= 2 && own <= 9 && posr_fn(p, (short)own, 0, 0, p + FIELDING, 0, (short)-2) >= POS_PLAYABLE; double gone = 0;
    static _Alignas(16) uint8_t dev[0x4000], him[COPY]; uint8_t record[RECORD], *records = record; double sum = 0; int draws = n < DRAWS ? DRAWS / n * n : n;
    int age = rd16(p, P_AGE); bool pen = pit && p[P_ROLE] > 11; void *lg = g_league(INJ.league);
    Dice dice; dice_hold(&dice, (uint32_t)id);
    memset(dev, 0, sizeof dev); dp_ctor(dev, p, 0); if (rdptr(dev, DP_PLAYER) != p) { dp_dtor(dev); dice_give(&dice); return 0; }
    for (int i = 0; i < draws; i++) {
        int days = INJ.days[pit][i % n]; double odds = injury_drop_odds(days, age, pit, inj_rarity_fn(days, lg), world[WORLD_SETTING]), big = injury_big_odds(days);
        for (int b = 0; b < 2 && odds > 0; b++) {
            memcpy(him, p, COPY); memset(record, 0, sizeof record); wr32(record, INJ_TYPE, INJ.kind[pit][i % n]);
            *(uint8_t ***)(him + P_INJ_CUR) = &records; wr32(him, P_INJ_CUR_N, 1);
            *(uint8_t **)(dev + DP_PLAYER) = him; dp_decrease(dev, (uint8_t)b, 1); *(uint8_t **)(dev + DP_PLAYER) = p;
            double less = 0;
            if (!pit) for (int k = 0; k < 5; k++) less += INJ.bat[k] * (rd16(p, BAT_T + 2 * k) - rd16(him, BAT_T + 2 * k));
            else less = INJ.pit[0] * (stuff_fn(p, p + PITCHES_T, pen, p[GAP_T]) - stuff_fn(him, him + PITCHES_T, pen, him[GAP_T])) +
                        INJ.pit[1] * (rd16(p, PIT_T) - rd16(him, PIT_T)) + INJ.pit[2] * (rd16(p, PIT_T + 2) - rd16(him, PIT_T + 2));
            sum += odds * (b ? big : 1 - big) * fmax(0, less);
            if (fields && posr_fn(him, (short)own, 0, 0, him + FIELDING, 0, (short)-2) < POS_PLAYABLE) gone += odds * (b ? big : 1 - big);
        }
    }
    dp_dtor(dev); dice_give(&dice); *memo = (typeof(*memo)){ id, key, (float)(sum / draws), (float)(gone / draws) }; *lose = gone / draws; return sum / draws;
}
// Him after such a season: the game cuts his potential, and what is above it comes down to it.
// An arm cut may also leave him unable to play his own position: there he is worth, on average, what he'd be at his best other spot.
static double other_pt(const Cand *c, int own) { double b = -1; for (int s = 0; s < SL_N; s++) if (s != own && c->o[s] > 0 && (c->pitcher == (s >= SL_SP)) && c->pt[s] > b) b = c->pt[s]; return b; }
static int own_slot(const Cand *c) { for (int s = 0; s < SL_N; s++) if (slot_pos[s] == c->pos && c->o[s] > 0) return s; return -1; }
static Cand inj_after(const Cand *c, double drop) {
    Cand h = *c; int own = own_slot(c); double lose = !c->pitcher && own >= 0 ? inj_lose(c->p) : 0, alt = lose > 0 ? other_pt(c, own) : -1;
    if (alt > 0) h.pt[own] = (float)(h.pt[own] - injury_position_cost(lose, h.pt[own], alt));
    for (int s = 0; s < SL_N; s++) if (h.o[s] > 0) { h.pt[s] = (float)fmax(1, h.pt[s] - drop); h.o[s] = fminf(h.o[s], h.pt[s]); } return h;
}
static double inj_p(const uint8_t *p) {
    if (!INJ.ok || injury_protected(p)) return 0;   // the editor's own rule keeps him from getting hurt
    if (!isfinite(INJ.m)) return INJ.p;
    int k, n; inj_record(p, &k, &n);
    return (k + INJ.m * INJ.p) / (n + INJ.m);
}
// A long deal against running his years without it, path by path (spec 07/08): on path i (chance
// p) the same seasons cost `base` without the deal and the option season alone costs `mkt`; the deal
// costs its guarantee, `add` on that path, and, in its option season, the cheaper of the option and
// buyout + mkt. Savings per path, their expectation, and the success chance where it breaks even
// (the normal path's chance held; the rest moves to the bad paths in their proportion).
typedef struct { double p, base, mkt, add; } ExtPath;
typedef struct { int n; double diff[4], cost[4], ev, be; bool exer[4]; double wait[4], wait_ev, pinj, loss, drop; } ExtEval;
static ExtEval ext_eval(double guar, double opt, double buy, const ExtPath *P, int n) {
    ExtEval e = { 0 }; e.n = n;
    for (int i = 0; i < n; i++) {
        e.exer[i] = opt > 0 && opt <= buy + P[i].mkt;
        e.cost[i] = guar + P[i].add + (opt > 0 ? fmin(opt, buy + P[i].mkt) : 0);
        e.diff[i] = P[i].base - e.cost[i];
        e.ev += P[i].p * e.diff[i];
    }
    double pb = 0, db = 0; for (int i = 2; i < n; i++) { pb += P[i].p; db += P[i].p * e.diff[i]; }
    db = pb > 0 ? db / pb : e.diff[2];
    double d = e.diff[0] - db, pn = P[1].p / (P[0].p + P[1].p + pb);
    e.be = fabs(d) > 1e-9 ? -(pn * e.diff[1] + (1 - pn) * db) / d : NAN;
    return e;
}
// The budget room each season before any new deal (for salaries shaped to it), set per analysis.
static double room_now[PC_MAX_YEARS]; static int room_min_sal;
static Shape shape_for(int kind, const uint8_t *p) {
    Shape s = { .kind = kind, .grp = pgroup(p), .min_sal = room_min_sal }; memcpy(s.room, room_now, sizeof s.room); return s;
}
static Shape item_shape(const Item *it, const uint8_t *p) { Shape s = shape_for(it->st, p); s.buy = it->share; s.vkind = it->vkind; s.vreq = it->vreq; return s; }
static bool option_year(const Item *it) { return it->st == ST_TOPT || it->st == ST_POPT || it->st == ST_VEST; }
static void item_sal(const Item *it, const Cand *c, int *s_k) {   // salary each year of the deal
    Shape sh = item_shape(it, c->p); shape_sal(&sh, it->years, it->aav, s_k);
}
// The paths for one of my players: his rating at +sqrt3 sd, the mean and -sqrt3 sd (3-point
// Gauss-Hermite, chances 1/6, 2/3, 1/6), and, when the league's records give one, an injury path (his
// chance of a lost season, the others scaled down): the mean rating with the league's usual share of
// the first season lost, and the seasons after it at what such an injury leaves of his talent. Without the deal: pre-arbitration seasons at his salary, arbitration seasons
// at the arbitration share of his value (non-tendered, so no dearer than his value, when he is worth
// less), free-agent seasons at what the same production costs on the market.
// Waiting a year (spec 07, offer timing): the first season run as it is, then the same deal for the
// years left, its price moved with what his value next season does on the path against what it is
// expected to be now (the way his later asks are priced); on a path where that costs more than his
// years without a deal, no deal. The chance he turns it down later is not modelled.
static ExtEval ext_paths(const Cand *c, const Item *it, double step0, int s_next, int arb_years, int fa_years, int sal, int min_sal) {
    static const double z[4] = { 1.7320508075688772, 0, -1.7320508075688772, 0 }, w[4] = { 1 / 6.0, 2 / 3.0, 1 / 6.0, 0 };
    double pi = inj_p(c->p); int n = INJ.ok && pi > 0 ? 4 : 3;
    ExtPath P[4]; double b0[4], vnext[4];
    int y = it->years, ctl = fa_years > 0 ? fa_years - s_next : 0;
    int s_k[PC_MAX_YEARS] = { 0 }; item_sal(it, c, s_k);
    double vnow = v_at(c, step0, 0, 1), drop = n == 4 ? inj_drop(c->p) : 0; Cand hurt = inj_after(c, drop);
    for (int i = 0; i < n; i++) {
        P[i] = (ExtPath){ i < 3 ? w[i] * (n == 4 ? 1 - pi : 1) : pi, 0, 0, 0 };
        for (int k = 0; k < y; k++) {
            double V = v_at(i == 3 && k ? &hurt : c, step0 + k, z[i], i == 3 && k == 0 ? 1 - INJ.loss : 1), cost;
            if (k < ctl) {
                int sv = s_next + k;
                if (arb_years <= 0 || sv < arb_years) cost = fmax(sal, min_sal);
                else { int ai = sv - arb_years; if (ai > 3) ai = 3; cost = fmin(fmax(fmax(sal, min_sal), arb_pct[ai] * V), V); }
            } else cost = V;
            P[i].base += cost;
            if (k == 0) b0[i] = cost;
            if (option_year(it) && k == y - 1) P[i].mkt = cost;
        }
        vnext[i] = v_at(i == 3 ? &hurt : c, step0 + 1, z[i], 1);
    }
    double guar = (double)it->einc * y, opt = 0, buy = 0;
    for (int k = 0; k < y; k++) if (!(option_year(it) && k == y - 1)) guar += s_k[k];
    if (it->topt) { opt = s_k[y - 1]; buy = it->buy; }
    if (it->st == ST_VEST) for (int i = 0; i < n; i++) P[i].add = it->vp * s_k[y - 1] + (1 - it->vp) * P[i].mkt;
    if (it->st == ST_POPT) for (int i = 0; i < n; i++) P[i].add = fmax(s_k[y - 1], P[i].mkt);   // worth more: he goes, and the season costs the market
    ExtEval e = ext_eval(guar, opt, buy, P, n);
    e.pinj = n == 4 ? pi : 0; e.loss = INJ.loss; e.drop = drop;
    if (y >= 2 && vnow > 0) {
        double per = e.cost[1] / y;   // the deal's cost a season (normal path)
        for (int i = 0; i < n; i++) {
            double later = per * (y - 1) * vnext[i] / vnow, rest_base = P[i].base - b0[i];
            e.wait[i] = P[i].base - (b0[i] + fmin(rest_base, later));
            e.wait_ev += P[i].p * e.wait[i];
        }
    } else e.wait_ev = NAN;
    return e;
}
// A structure (ST_*) on the same deal as IT[base], priced by the game's acceptance rule against it
// (struct_price). Its costs per season follow the structure:
// · team option: the option year in the plan as exercised; what declining it in his bad seasons saves,
//   E[(salary - buyout - V)+], in beyond_value
//   The buyout is the one that makes the deal cheapest, from the league's minimum up to the whole year:
//   more of it leaves me less to save, and only on a two-year deal can it bring his salary down
//   (compare_contract weighs get_expected_value, which looks the buyout up by season, not by option)
// · player option: he leaves in the seasons he is worth more, E[(V - salary)+] lost in beyond_value
// · vesting option: the last year paid at the vesting chance; when it does not vest he leaves, so his
//   value in those worst seasons is lost (opt_lapse). What he has to play is the cheapest of what the
//   offer screen can ask of his kind, up to a full season of it
// · shaped salary: each season's salary as the shape puts it
// · incentives: the lower salary plus what the game expects them to pay each season
// · no-trade clause: in each season after the first, the salary above his value I could otherwise have
//   traded away, E[(salary - V)+] (the most it can cost)
// A variant that costs more every season for nothing more is dropped. NULL when it is not offered.
static void option_tail(Item *it, const Cand *c) {   // the option year at the salary it stands at now, in place of what was counted before
    if (it->st == ST_TOPT) it->buy = terms_buyout(it->aav, it->share);
    double v = it->st == ST_TOPT ? opt_put(c, it->tail_at, (double)it->aav - it->buy) : it->st == ST_POPT ? -opt_call(c, it->tail_at, it->aav) : 0;
    it->beyond_value += v - it->tail; it->tail = v;
}
typedef struct { const Cand *c; int team, years, aav, min_sal; bool ext; double at; Shape sh; Price pr; Lowest low; } Terms;   // at: the option year, seasons from now
static int terms_aav(Terms *t) {   // a year's salary he takes with these terms; 0: none
    t->pr = struct_price(t->c->p, t->team, t->ext, t->years, t->min_sal, &t->sh, &t->low);
    return t->pr.r > 0 ? (int)fmax(t->min_sal, lround(t->aav * t->pr.r)) : 0;
}
static double buyout_cost(int share, void *x) {
    Terms *t = x; t->sh.buy = share; int a = terms_aav(t);
    return a ? (double)a * t->years - opt_put(t->c, t->at, a - terms_buyout(a, share)) : INFINITY;
}
enum { VEST_STEPS = 20 };   // the requirement in twentieths of a season
static double vest_cost(int part, void *x) {
    Terms *t = x; t->sh.vreq = (int)lround((double)terms_vest_most(t->sh.vkind) * part / VEST_STEPS); if (t->sh.vreq < 1) return INFINITY;
    int a = terms_aav(t); return a ? a * (t->years - 1 + t->pr.p) + opt_lapse(t->c, t->at, 1 - t->pr.p) : INFINITY;
}
static bool best_terms(Terms *t) {   // the buyout or the requirement; t->pr is its price
    if (t->sh.kind == ST_TOPT) { int s = option_cheapest(terms_buyout_least(), 100, buyout_cost, t); return s >= terms_buyout_least() && isfinite(buyout_cost(s, t)); }
    if (t->sh.kind == ST_VEST) {
        int kind[2], n = vest_kinds(t->sh.grp, kind), best = -1, part = 0; double low = INFINITY;
        for (int k = 0; k < n; k++) for (int i = 1; i <= VEST_STEPS; i++) { t->sh.vkind = kind[k]; double v = vest_cost(i, t); if (v < low) { low = v; best = kind[k]; part = i; } }
        if (best < 0) return false;
        t->sh.vkind = best; return isfinite(vest_cost(part, t));
    }
    return terms_aav(t) > 0;
}
static Item *struct_add(int base, int kind, const Cand *c, int team, bool ext, double step0, int min_sal) {
    if (base < 0 || nIT >= MAXI || IT[base].st != ST_FLAT || IT[base].later || IT[base].topt) return NULL;
    Item b = IT[base]; int y = b.years;
    if ((kind == ST_TOPT || kind == ST_POPT || kind == ST_VEST || kind == ST_SHAPE) && y < 2) return NULL;
    Terms t = { .c = c, .team = team, .years = y, .aav = b.aav, .min_sal = min_sal, .ext = ext, .at = step0 + y - 1, .sh = shape_for(kind, c->p) };
    if (kind == ST_SHAPE && b.least) return NULL;   // no season of it may fall under what he asks a year
    if (!best_terms(&t)) return NULL;
    Price pr = t.pr;
    Item *it = &IT[nIT++]; *it = b; it->later = 0; it->st = kind; it->topt = kind == ST_TOPT; it->share = t.sh.buy; it->vkind = t.sh.vkind; it->vreq = t.sh.vreq; it->tail_at = t.at;
    it->aav = (int)fmax(fmax(min_sal, b.least), lround(b.aav * pr.r));
    int s_k[PC_MAX_YEARS] = { 0 }; item_sal(it, c, s_k);
    if (kind == ST_SHAPE) {
        int lo = INT32_MAX, hi = 0; for (int k = 0; k < y; k++) { if (s_k[k] < lo) lo = s_k[k]; if (s_k[k] > hi) hi = s_k[k]; }
        if (hi - lo < 2 * terms_step(min_sal)) { nIT--; return NULL; }   // the budget is as even as it gets: nothing to shape
    }
    double extra[PC_MAX_YEARS] = { 0 };
    for (int k = 0; k < y; k++) extra[k] = s_k[k] - (double)b.aav;
    switch (kind) {
    case ST_TOPT: case ST_POPT:
        option_tail(it, c); break;
    case ST_VEST:
        it->vp = (float)pr.p; extra[y - 1] -= (1 - pr.p) * s_k[y - 1];
        it->beyond_value -= opt_lapse(c, t.at, 1 - pr.p);
        break;
    case ST_INC:
        it->einc = pr.einc; for (int k = 0; k < y; k++) extra[k] += pr.einc;
        break;
    case ST_NTC:
        for (int k = 1; k < y; k++) it->ntc += opt_put(c, step0 + k, s_k[k]);
        it->beyond_value -= it->ntc;
        break;
    default: break;
    }
    for (int k = 0; k < y; k++) { if (k < HY) it->cost[k] += llround(extra[k]); else it->beyond_cost += extra[k]; }
    bool worse = it->beyond_value - it->beyond_cost <= b.beyond_value - b.beyond_cost + 1;
    for (int k = 0; k < HY && worse; k++) worse = it->cost[k] >= b.cost[k];
    if (worse) { nIT--; return NULL; }
    return it;
}
// Every structure the league uses from `from` on, on the same deal; returns the first added (NULL if none).
static Item *structs_add(int base, int from, const Cand *c, int team, bool ext, double step0, int min_sal) {
    Item *first = NULL;
    for (int kind = from; kind < ST_N; kind++) { Item *o = struct_add(base, kind, c, team, ext, step0, min_sal); if (o && !first) first = o; }
    return first;
}

static LineupMemo *war_cache;
static PlanView plan_view(const LineupModel *model) {
    return (PlanView){U,nU,IT,nIT,&X,model,war_cache};
}
static long long offer_now(const uint8_t *sel) {
    PlanView p=plan_view(NULL);
    return plan_offers(&p,sel);
}
static bool optimize(uint8_t *best,double *score,int excluded) {
    LineupModel m=lineup_model();
    PlanView p=plan_view(&m);
    return plan_optimize(&p,best,score,excluded);
}
static void describe_alternative(char *out, size_t cap, const uint8_t *best, const uint8_t *alt,
                                 int u, const Lineup *lineup, Lineup other, double w0, double w1) {
    int role=-1, replacement=-1;
    for (int j=0;j<9;j++) if (lineup->hit[j]==u) { role=j; replacement=other.hit[j]; }
    for (int j=0;j<ROT;j++) if (lineup->sp[j]==u) { role=SL_SP; replacement=other.sp[j]; }
    for (int j=0;j<PEN;j++) if (lineup->rp[j]==u) { role=SL_RP; replacement=other.rp[j]; }
    char name[96]="공석";
    if (replacement>=0) g_player_name(U[replacement].p,name,sizeof name);
    snprintf(out,cap,"%s · 차선안 %.1f승 → 선택안 %.1f승",role<0 ? "백업·향후 전력" : slot_kr[role],w0,w1);
    if (role>=0) cat(out,cap," · 차선안 같은 자리 %s",name);
    int added=0;
    for (int i=0;i<nIT;i++) if (alt[i] && !best[i] && added<3) {
        if (!g_player_name(U[IT[i].u].p,name,sizeof name)) continue;
        cat(out,cap,"%s%s",added++ ? ", " : " · 대신 선택할 계약 ",name);
    }
}

// ---- self test ----------------------------------------------------------------------------
// Deterministic public preflight fixture. Run before any save is loaded.
static const char *joint_plan_test(void) {
    Cand players[2] = {{0}};
    for (int i=0; i<2; i++)
        for (int j=0; j<SL_N; j++) players[i].v[j][0] = -1;
    players[0].v[SL_SS][0] = 44; // +1.2 WAR with default calibration
    players[1].pitcher = true;
    players[1].v[SL_SP][0] = 38 + 2/.17;
    Ctx saved = X; Cand *old = U; int count=nU, options=nIT;
    Item first=IT[0], second=IT[1];
    X = (Ctx){.G=162,.dpw=8e6,.wk={1,1,1,1,1},.slots=2,.budget=17e6,.reserve=5e6,.room0=17e6};
    U=players; nU=nIT=2;
    IT[0]=(Item){.type=IT_RESIGN,.stay=1,.years=1,.cost={9000000}};
    IT[1]=(Item){.u=1,.group=1,.type=IT_SIGN,.stay=1,.years=1,.cost={8000000}};
    uint8_t pick[MAXI]; double score;
    bool ok=optimize(pick,&score,-1) && !pick[0] && pick[1];
    ok &= optimize(pick,&score,1) && pick[0] && !pick[1];
    players[1].v[SL_SP][0]=38+.3/.17;
    ok &= optimize(pick,&score,-1) && pick[0] && !pick[1];
    players[1].v[SL_SP][0]=38+2/.17;
    X.budget=22e6;
    ok &= optimize(pick,&score,-1) && pick[0] && pick[1];
    X.slots=0;
    ok &= optimize(pick,&score,-1) && !pick[0] && !pick[1];
    X.slots=2; X.room0=-1;
    ok &= optimize(pick,&score,-1) && !pick[0] && !pick[1];
    Item third=IT[2];
    X.room0=22e6;
    nIT=3;
    IT[2]=IT[1]; IT[2].years=IT[2].stay=2;
    IT[2].cost[0]=IT[2].cost[1]=7000000;
    players[1].v[SL_SP][1]=38+2/.17;
    ok &= optimize(pick,&score,-1) && pick[0] && !pick[1] && pick[2];
    X.committed[1]=17000000;
    ok &= optimize(pick,&score,-1) && pick[0] && pick[1] && !pick[2];
    IT[2]=third;
    IT[0]=first; IT[1]=second; X=saved; U=old; nU=count; nIT=options;
    return ok ? NULL : "FA 통합 계획의 전력·예산·40인 제약 또는 차선안 오류";
}

const char *stove_model_self_test(void) {
    const char *joint = joint_plan_test(); if (joint) return joint;
    {   // trade spec p.5: $12M at 50% retained is $6M to the new club; the $16M option year is not
        // retained; this season's share (half the season left) of the retained $12M is $3M
        if (fabs(retain_rule(12e6, 12e6, 6e6, false) - 6e6) > 1 || fabs(retain_rule(16e6, 16e6, 8e6, true) - 16e6) > 1 ||
            fabs(retain_rule(6e6, 12e6, 6e6, false) - 3e6) > 1 || fabs(retain_rule(12e6, 12e6, 12e6, false) - 12e6) > 1)
            return "연봉 보조 예제(5쪽 $12M 50% → $6M, 옵션 해 $16M 그대로)가 재현되지 않아요";
    }
    {   // spec p.9: a 6-year extension 1/2/4/6/8/12 (33 guaranteed), a 7th-year team option of 16 with a
        // buyout of 2; success 30% (rights 32 + FA 25 + 26), normal 50% (20 + 16 + 13), stall 20% (7 + 0)
        ExtPath P[4] = { { 0.3, 32 + 25 + 26, 26, 0 }, { 0.5, 20 + 16 + 13, 13, 0 }, { 0.2, 7, 0, 0 }, { 0, 0, 0, 0 } };
        ExtEval e = ext_eval(1 + 2 + 4 + 6 + 8 + 12, 16, 2, P, 3);
        if (fabs(e.cost[2] - 35) > 1e-9 || fabs(e.cost[0] - 49) > 1e-9) return "유망주 연장 예제: 총액 35/49가 재현되지 않아요";
        if (fabs(e.diff[0] - 34) > 1e-9 || fabs(e.diff[1] - 1) > 1e-9 || fabs(e.diff[2] + 28) > 1e-9) return "유망주 연장 예제: 경로별 차이 34/1/-28이 재현되지 않아요";
        if (fabs(e.ev - 5.1) > 1e-9) return "유망주 연장 예제: 기대 절감 5.1이 재현되지 않아요";
        if (fabs(e.be * 100 - 21.8) > 0.05) return "유망주 연장 예제: 손익분기 성공 확률 21.8%가 재현되지 않아요";
        if (!e.exer[0] || e.exer[1] || e.exer[2]) return "유망주 연장 예제: 옵션 행사 경로가 달라요";
        // spec p.7: a $14M option with a $2M buyout costs $12M to pick up
        ExtPath Q[3] = { { 1 / 3.0, 0, 12.5, 0 }, { 1 / 3.0, 0, 11.5, 0 }, { 1 / 3.0, 0, 0, 0 } };
        ExtEval f = ext_eval(0, 14, 2, Q, 3);
        if (!f.exer[0] || f.exer[1] || fabs(f.cost[1] - 13.5) > 1e-9 || fabs(f.cost[2] - 2) > 1e-9) return "팀 옵션 행사 기준(옵션 연봉 - 바이아웃)이 이상해요";
        // the same example split into stall 10% and injury 10% with equal losses: nothing moves
        P[2].p = 0.1; P[3] = P[2];
        ExtEval g = ext_eval(1 + 2 + 4 + 6 + 8 + 12, 16, 2, P, 4);
        if (fabs(g.ev - 5.1) > 1e-9 || fabs(g.be * 100 - 21.8) > 0.05) return "부상 경로를 나눠도 유망주 연장 예제가 같아야 해요";
        // salary shaped to the budget: room 30/10/20 and a total of 30 → 20/0→floor 2/8 (left even at 10/8/12 → water level)
        Shape sh = { ST_SHAPE, 0, 2000000, { 30e6, 10e6, 20e6 } }; int sk[3]; shape_sal(&sh, 3, 10000000, sk);
        if (sk[0] + sk[1] + sk[2] != 30000000 || sk[1] != 2000000 || !(sk[0] > sk[2]) || abs((30000000 - sk[0]) - (20000000 - sk[2])) > 20000)
            return "예산 맞춤 연봉 배분이 이상해요";
    }
    DevFit df = DF; DF.ok = false;   // the default curve
    if (!(proj(50, 70, 21, 3) > 60)) return "어린 선수가 잠재력 쪽으로 크지 않아요";
    if (!(proj(60, 60, 34, 2) < 57)) return "노장 하락이 반영되지 않아요";
    if (fabs(proj(55, 55, 27, 0) - 55) > 1e-6) return "0년 뒤 예측이 현재와 달라요";
    { Dev late = { 29, 34, 1, 0, true }, fast = { 29, 30, 1.5, 0, true };
      if (!(proj_d(&DF, 65, 65, 31, 3, &late) > proj(65, 65, 31, 3) + 2)) { DF = df; return "노화가 늦은 선수를 더 높게 보지 않아요"; }
      if (!(proj_d(&DF, 50, 70, 21, 2, &fast) > proj(50, 70, 21, 2) + 1)) { DF = df; return "성장이 빠른 선수를 더 높게 보지 않아요"; } }
    {   // the save's own curves: fitted from synthetic pairs (young close 30% of their gap, old lose 2)
        static DevPair P[400]; int n = 0;
        for (int a = 18; a <= 40; a++) for (int g = 0; g < 16 && n < 400; g += 1) {
            double gap = a <= 26 ? g * 1.5 : 0, dg = a <= 26 ? 0.3 * gap : a >= 32 ? -2 : 0;
            P[n++] = (DevPair){ a, gap, gap, dg + ((g & 1) ? 1 : -1), a <= 26 ? -0.1 * gap : 0, 1, 50 };
        }
        DF.aging_mean = 0; DF.spd_mean = 0; DF.pairs = 0;
        dev_fit(&DF, P, n);
        bool ok = DF.ok && fabs(dev_c(&DF, 22, 50).r - 0.3) < 0.05 && fabs(dev_c(&DF, 35, 50).a + 2) < 0.2 && dev_c(&DF, 30, 50).u > 0.5 && proj(50, 70, 21, 3) > 55 && proj(60, 60, 34, 2) < 57;
        Cand y = { .age = 21, .ovr0 = 45, .pot0 = 70 }; bool spread = sd_at(&DF, &y, 2) > sd_at(&DF, &y, 1);
        DF = df;
        if (!ok) return "세이브 육성 곡선 맞춤이 이상해요";
        if (!spread) return "세이브 육성 곡선의 예측 폭이 기간에 따라 늘지 않아요";
    }
    DF = df;
    {   // WAR from a quadratic: zero at replacement, slope from b and c, floor in the expectation
        WarScale w = { 0.1, 0.002, 40 };
        if (fabs(war_of(w, 40)) > 1e-12 || !(war_of(w, 70) - war_of(w, 60) > war_of(w, 50) - war_of(w, 40))) return "WAR 곡선이 이상해요";
        if (fabs(war_e(w, 55, 0) - war_of(w, 55)) > 1e-9) return "불확실성이 없을 때 기대 WAR가 달라요";
        if (!(war_e(w, 70, 6) > war_of(w, 70) && war_e(w, 35, 6) > 0)) return "예측 분포가 기대 WAR에 반영되지 않아요";
        // E[WAR(max(X, L))] against a numerical integral
        double mu = 52, sd = 7, num = 0;
        for (int i = -4000; i <= 4000; i++) { double z = i / 500.0, x = mu + sd * z; num += war_of(w, fmax(x, 40)) * npdf(z) / 500.0; }
        if (fabs(num - war_e(w, mu, sd)) > 1e-3) return "기대 WAR 계산이 적분과 달라요";
        Obs o[40]; double y[40];
        for (int i = 0; i < 40; i++) { o[i] = (Obs){ 0, 100 + i, 30 + i, 0, 0, 0 }; y[i] = 0.01 * o[i].r + 0.0002 * o[i].r * o[i].r; }
        double b, c; if (!fit_rating(o, y, 40, &b, &c) || fabs(b - 0.01) > 1e-6 || fabs(c - 0.0002) > 1e-8) return "레이팅-성적 곡선 맞춤이 이상해요";
    }
    { Cand h = { .age = 20, .ovr0 = 45, .pot0 = 70 }, v = { .age = 29, .ovr0 = 60, .pot0 = 60 };
      if (!(sd_at(&DF, &h, 2) > sd_at(&DF, &v, 2) && sd_at(&DF, &v, 3) > sd_at(&DF, &v, 0))) return "예측 폭이 나이·기간에 따라 달라지지 않아요";
      Cand i = { .inj = 120 }; int o = inj_offset; inj_offset = 30;
      double a0 = avail_in(&i, 0), a1 = avail_in(&i, 1); i.inj = 1000; double ac = avail_in(&i, 2); inj_offset = o;
      if (!(a0 < 0.6 && a0 > 0.4 && a1 == 1 && ac == 0)) return "부상 기간 반영이 이상해요"; }
    { Cand i = { .inj = 30 }; inj_rest = 60; double a = avail_in(&i, 0); inj_rest = 0;
      if (fabs(a - 0.5) > 1e-9) return "시즌 중 부상 기간 반영이 이상해요"; }
    // a two-player roster: a catcher fills C; a shortstop who can't catch must not
    static Cand t[2]; memset(t, 0, sizeof t);
    for (int c = 0; c < 2; c++) for (int s = 0; s < SL_N; s++) for (int k = 0; k < HY; k++) t[c].v[s][k] = -1;
    t[0].v[SL_C][0] = 60; t[0].v[SL_DH][0] = 45; t[1].v[SL_SS][0] = 55; t[1].v[SL_DH][0] = 50;
    int ids[2] = { 0, 1 }; Lineup L; assign(t, ids, 2, 0, &L);
    if (L.hit[SL_C] != 0 || L.hit[SL_SS] != 1) return "포지션 배치가 이상해요";
    return NULL;
}

const char *stove_self_test(void) {
    const char *error=stove_model_self_test();
    if (error) return error;
    if (LR.ok) {   // the game's length rule: shorter costs more a year, longer less, the ask itself unchanged
        int a = 10000000;
        if (!(len_price(&LR, a, 4, 2, 28, false, a, 4) > a && len_price(&LR, a, 4, 7, 28, false, a, 4) < a && len_price(&LR, a, 4, 4, 28, false, a, 4) == a))
            return "게임 계약 기간 규칙 계산이 이상해요";
    } else return "게임의 계약 기간 규칙을 읽지 못했어요";
    if (!woba_fn) return "게임의 wOBA 가중치 함수를 찾지 못했어요";
    if (!results_layout) return "경기 결과 데이터 위치가 이 게임 빌드와 달라요";
    return NULL;
}

// ---- the save's own development curves ------------------------------------------------------
// Once a season every player's overall rating, potential, age and development clock go into a file
// for this save; consecutive seasons of the same player give a year of change. dev_setup fits DevFit
// from them (each age from the pairs within a year of it; ages without any borrow the nearest).
#include <errno.h>
#include "evaluation/learner.h"
#include "core/calendar.h"
static int retired_season(int id) {
    uint8_t *p=g_player(id);
    return p && p[0x40] ? (int)fmax(1,rd16(p,0xdd2)) : 0;
}
static void dev_record(const char *path, int season) {
    FILE *f = fopen(path, "a"); if (!f) return;
    int y, m, d; g_date(&y, &m, &d); int day = (int)days_from_civil(y, m, d), n = 0;
    for (int i = 0, count = g_player_count(); i < count; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[0xb8]) continue;
        int o = g_ovr(p, 0), pt = g_pot(p, 0); if (!ok_rating(o)) continue;
        if (!ok_rating(pt) || pt < o) pt = o;
        Dev dv = dev_of(p);
        fprintf(f, "%d %d %d %d %d %d %.2f %.4f %d\n", season, day, rd32(p, P_ID), rd16(p, P_AGE), o, pt, dv.aging_age, dv.spd, dv.known);
        n++;
    }
    fclose(f);
    ed_log("stove", "%d 시즌 레이팅 기록 %d명 저장", season, n);
}
static int *retired_seasons(int *n) {   // by player number, for the learning that runs beside the game
    int top = 0, count = g_player_count(); for (int i = 0; i < count; i++) { uint8_t *p = g_player_at(i); if (p) top = MAX(top, rd32(p, P_ID)); }
    int *out = calloc((size_t)top + 1, sizeof *out); *n = out ? top + 1 : 0;
    for (int i = 0; out && i < count; i++) { uint8_t *p = g_player_at(i); int id = p ? rd32(p, P_ID) : 0; if (id > 0) out[id] = retired_season(id); }
    return out;
}
static void growth_setup(int league) {
    static char last_path[1200];
    static off_t last_size;
    static struct timespec modified;
    static int last_season,from,until;
    char path[1200]={0};
    ratings_file(path,sizeof path);
    int season=g_league_season(league),y,m,d;
    g_date(&y,&m,&d);
    int today=(int)days_from_civil(y,m,d);
    struct stat st;
    bool same=path[0] && season>0 && !stat(path,&st) && !strcmp(path,last_path) &&
        season==last_season && today>=from && today<until && st.st_size==last_size &&
        modified.tv_sec==st.st_mtimespec.tv_sec && modified.tv_nsec==st.st_mtimespec.tv_nsec;
    if (same && !learner_ready()) return;
    LearnNote note; DevFit learned; int out_of_date;
    if (path[0] && season>0 && learner_get(path,season,today,&learned,&note,&out_of_date) && !stat(path,&st)) {
        DF=learned;
        snprintf(last_path,sizeof last_path,"%s",path);
        last_season=season; last_size=st.st_size; modified=st.st_mtimespec; from=today; until=out_of_date;
        playlog_growth(&note);
        ed_log("stove","성장 예측: 학습한 모델 사용 (이 세이브 %d건, 다른 세이브 %d건, 신경망 %.0f%%)",note.own,note.other,100*note.share);
        return;
    }
    if (same) return;
    last_path[0]=0;
    DF=(DevFit){0};
    if (!path[0] || season<=0) return;
    Ratings history={0};
    for (int attempt=0;attempt<2;attempt++) {
        FILE *f=fopen(path,"r");
        if (f) {
            bool ok=ratings_read(f,season,today,&history);
            fclose(f);
            if (!ok) return;
            if (history.current) break;
            free(history.rows);
            history=(Ratings){0};
        } else if (errno!=ENOENT) return;
        if (!attempt) dev_record(path,season);
    }
    if (!history.current) { free(history.rows); return; }
    int n=history.count;
    int n_ret=ratings_fit(&DF,&history,season,retired_season);
    if (!stat(path,&st)) {
        snprintf(last_path,sizeof last_path,"%s",path);
        last_season=season; last_size=st.st_size; modified=st.st_mtimespec;
        from=today; until=history.next_day;
    }
    if (DF.ok) ed_log("stove", "육성 곡선: 이 세이브의 시즌 간 변화 %d건 (은퇴로 뺀 %d건)", DF.pairs, n_ret);
    else ed_log("stove", "시즌 간 레이팅 변화 기록이 아직 없어 기본 육성 곡선을 써요 (기록 %d건)", n);
    int nretired; const int *retired=retired_seasons(&nretired);
    learner_start(path,season,today,history,retired,nretired);   // takes the history over
}
static void opening_day(const uint8_t *lg, int *m, int *d);
static double season_days(const uint8_t *lg, int year, int month, int day, double games_played, double G);
static void dev_setup(int league) {
    const uint8_t *lg = g_league(league); int m = 3, d = 27; if (lg) opening_day(lg, &m, &d);
    league_now(&gloves.runs); profile_tools(&gloves.tools);
    playlog_setup(league, m, d, lg ? (int)lround(season_days(lg, 0, 0, 0, 0, (uint16_t)rd16(lg, LG_GAMES) ?: 162)) : 186, &gloves); growth_setup(league);
}   // what men make of their ratings (it sees to the notes first), and how ratings change
void stove_warm(void) {
    uint8_t *mine = g_solo_db() ? g_team(g_my_team()) : NULL; int league = mine ? rd32(mine, TEAM_LEAGUE) : 0;
    if (league > 0 && g_league(league)) dev_setup(league);
}

// League calibration: stamina a starter needs, minimum salary, $ per WAR on free-market deals,
// the average team's WAR and each slot's average rating.
typedef struct { double dpw, lgwar, lg_slot[SL_N]; int min_sal; DealLadder ladder; int npeer[3]; float peer[3][PEERS]; int market[3][16]; int oldest[64]; int nfree[3]; float free[3][PEERS], freew[3][PEERS]; } Calib;   // peer: next season's WAR of the league's players before free agency, by pgroup; market, free: the same of those past it
// MLB: 12 of 30 clubs reach the playoffs (about .546 to get in). A free agent I bid on is assumed to sign.

// How playing time spreads past the regulars, measured on the league's rosters this season (the
// season perf_setup uses): each bench hitter's PA, the sixth and seventh starters' and each bullpen
// rank's (by rating) innings, against a regular's. Before any data: an even bullpen and no depth.
static void usage_setup(int league_id) {
    for (int j = 0; j < PEN; j++) pen_lev[j] = 1;
    memset(bench_w, 0, sizeof bench_w); memset(sp_depth_w, 0, sizeof sp_depth_w); memset(pen_extra, 0, sizeof pen_extra);
    if (!PR.ok) return;
    int teams = rd32(g_db(), DB_TEAM_COUNT), nt = 0;
    double bench[4] = { 0 }, dep[2] = { 0 }, pen[PEN + 2] = { 0 };
    for (int t = 1; t <= teams; t++) {
        uint8_t *tm = g_club_in(league_id, t);
        if (!tm) continue;
        double hpa[ACTIVE_MAX], sip[ACTIVE_MAX]; Obs rp[ACTIVE_MAX]; int nh = 0, ns = 0, nr = 0;
        for (int i = 0; i < ACTIVE_MAX; i++) {
            int id = rd32(tm, TEAM_ACTIVE + i * 4);
            uint8_t *p = id > 0 ? g_player(id) : NULL; if (!p) continue;
            if (p[P_POSITION] == 1) {
                StatPit s; sl_pit(p, PR.season, league_id, 0, &s);
                if (p[P_ROLE] == 11) sip[ns++] = s.ip; else rp[nr++] = (Obs){ s.ip, g_ovr(p, 12), 0 };
            } else { StatBat b; double pa; sl_bat(p, PR.season, league_id, 1, 0, &b); woba_of(&b, &pa); hpa[nh++] = pa; }
        }
        if (nh < 9 || ns < ROT || nr < PEN) continue;
        qsort(hpa, nh, sizeof *hpa, cmp_desc_d); qsort(sip, ns, sizeof *sip, cmp_desc_d); qsort(rp, nr, sizeof *rp, cmp_obs_n);   // relievers by rating (n)
        double r9 = 0, r5 = 0, rpm = 0;
        for (int i = 0; i < 9; i++) r9 += hpa[i] / 9;
        for (int i = 0; i < ROT; i++) r5 += sip[i] / ROT;
        for (int j = 0; j < PEN; j++) rpm += rp[j].x / PEN;
        if (r9 <= 0 || r5 <= 0 || rpm <= 0) continue;
        for (int i = 0; i < 4; i++) bench[i] += 9 + i < nh ? hpa[9 + i] / r9 : 0;
        for (int i = 0; i < 2; i++) dep[i] += ROT + i < ns ? sip[ROT + i] / r5 : 0;
        for (int j = 0; j < PEN + 2; j++) pen[j] += j < nr ? rp[j].x / rpm : 0;
        nt++;
    }
    if (!nt) return;
    for (int i = 0; i < 4; i++) bench_w[i] = bench[i] / nt;
    for (int i = 0; i < 2; i++) { sp_depth_w[i] = dep[i] / nt; pen_extra[i] = pen[PEN + i] / nt; }
    for (int j = 0; j < PEN; j++) pen_lev[j] = pen[j] / nt;
    ed_log("stove", "출전 비중 (%d팀): 벤치 %.2f/%.2f/%.2f/%.2f · 6·7선발 %.2f/%.2f · 불펜 %.2f→%.2f", nt,
           bench_w[0], bench_w[1], bench_w[2], bench_w[3], sp_depth_w[0], sp_depth_w[1], pen_lev[0], pen_lev[PEN - 1]);
}

static bool calib_today(int league_id, int fa_years, Calib *out);
// The share of his kind in the league, before free agency too, who are better than he is.
static double above_of(const Calib *C, const Cand *c) {
    int g = pgroup(c->p), n = C->npeer[g], up = 0; double w = own_war(c, 0);
    for (int i = 0; i < n; i++) up += C->peer[g][i] > (float)w;
    return n ? (double)up / n : 1;
}
static int market_most(const Calib *C, const Cand *c) {   // the longest deal free agents of his kind and standing get
    int g = pgroup(c->p), n = C->nfree[g]; double w = own_war(c, 0), up = 0, all = 0;
    for (int i = 0; i < n; i++) { all += C->freew[g][i]; if (C->free[g][i] > (float)w) up += C->freew[g][i]; }
    int most = n ? deal_length(C->market[g], up / all) : 1, a = c->age < 0 ? 0 : c->age > 63 ? 63 : c->age;
    return most < C->oldest[a] ? most : C->oldest[a] > 1 ? C->oldest[a] : 1;
}
static bool calibrate(int league_id, int fa_years, Calib *C) {
    int lengths[16] = { 0 }; memset(C->market, 0, sizeof C->market); memset(C->npeer, 0, sizeof C->npeer); memset(C->nfree, 0, sizeof C->nfree); memset(C->oldest, 0, sizeof C->oldest);
    dev_setup(league_id);
    perf_setup(league_id);
    usage_setup(league_id);
    int teams = rd32(g_db(), DB_TEAM_COUNT);
    uint8_t *lg = g_league(league_id);
    int arb_years = lg ? (uint16_t)rd16(lg, LG_ARB_YEARS) : 0;
    sp_scale = g_stamina_scale(league_id);
    // League: minimum salary, $ per WAR (all money on free-market contracts over all their WAR),
    // arbitration pay against market value by arbitration year, the average team, slot benchmarks.
    double lg_slot_sum[SL_N] = { 0 }; int lg_teams = 0; double lg_war_sum = 0;
    double fa_sal = 0, fa_war = 0, arb_sal[4] = { 0 }, arb_war[4] = { 0 }; int min_sal = 0;
    static double team_war[TEAM_IDS]; static bool team_ok[TEAM_IDS];
    memset(team_ok, 0, sizeof team_ok);
    {
        Cand *tc = calloc(ACTIVE_MAX, sizeof *tc);
        if (!tc) return false;
        for (int t = 1; t <= teams; t++) {
            uint8_t *tm = g_club_in(league_id, t);
            if (!tm) continue;
            int ids[ACTIVE_MAX], n = 0;
            for (int i = 0; i < ACTIVE_MAX; i++) {
                int id = rd32(tm, TEAM_ACTIVE + i * 4);
                uint8_t *p = id > 0 ? g_player(id) : NULL;
                if (!p || !fill_cand(&tc[n], p, 1, 0)) continue;
                int sal = tc[n].salary;
                if (sal > 0 && (min_sal == 0 || sal < min_sal)) min_sal = sal;
                if (fa_years > 0 && tc[n].service < fa_years && p[P_HAS_CONTRACT] && !foreigner_here(p)) {
                    int g = pgroup(p), y = p[P_CONTRACT_YEARS]; if (y >= 1 && y < 16) lengths[y]++;
                    if (C->npeer[g] < PEERS) C->peer[g][C->npeer[g]++] = (float)own_war(&tc[n], 0);
                }
                if (fa_years > 0 && tc[n].service >= fa_years && p[P_HAS_CONTRACT]) {
                    int g = pgroup(p), y = p[P_CONTRACT_YEARS]; if (y >= 1 && y < 16) { C->market[g][y]++; int then = tc[n].age - p[P_SALARY_YEAR]; for (int a = 0; a <= then && a < 64; a++) if (y > C->oldest[a]) C->oldest[a] = y; }   // nobody of his age or older was given more
                    if (C->nfree[g] < PEERS) { C->freew[g][C->nfree[g]] = 1.0f / (y > 0 ? y : 1); C->free[g][C->nfree[g]++] = (float)own_war(&tc[n], 0); }
                }
                ids[n] = n; n++;
            }
            if (n < 9 + ROT) continue;
            for (int i = 0; i < n; i++) {
                const Cand *c = &tc[i];
                double w = own_war(c, 0);
                if (w <= 0 || c->salary <= 0) continue;
                if (pay_counts(c->service, fa_years)) { fa_sal += c->salary; fa_war += w; }
                else if (arb_years > 0 && c->service >= arb_years && c->p[P_CONTRACT_YEARS] == 1) {   // one-year deals: arbitration
                    int k = c->service - arb_years; if (k > 3) k = 3;
                    arb_sal[k] += c->salary; arb_war[k] += w;
                }
            }
            Lineup L; double war = assign(tc, ids, n, 0, &L); lg_war_sum += war; lg_teams++;
            if (t < TEAM_IDS) { team_war[t] = war; team_ok[t] = true; }
            for (int s = 0; s < 9; s++) lg_slot_sum[s] += L.hv[s];
            double sp = 0, rp = 0; for (int j = 0; j < ROT; j++) sp += L.spv[j]; for (int j = 0; j < PEN; j++) rp += L.rpv[j];
            lg_slot_sum[SL_SP] += sp / ROT; lg_slot_sum[SL_RP] += rp / PEN;
        }
        free(tc);
    }
    if (lg_teams < 2 || fa_war <= 0 || min_sal <= 0) return false;
    if (lg && rd32(lg, LG_LEAST_PAY) > 0) min_sal = rd32(lg, LG_LEAST_PAY);   // the league's rule, not the lowest pay seen: a man can be on less
    C->ladder = deal_ladder(lengths);
    for (int g = 0; g < 3; g++) ed_log("stove", "FA 계약 길이 %s %d명: 상위 5%% %d년 · 15%% %d년 · 30%% %d년 · 50%% %d년", g == 0 ? "야수" : g == 1 ? "선발" : "불펜", C->nfree[g], deal_length(C->market[g], .05), deal_length(C->market[g], .15), deal_length(C->market[g], .30), deal_length(C->market[g], .50));
    double dpw = fa_sal / fa_war;
    C->dpw = dpw; C->min_sal = min_sal; C->lgwar = lg_war_sum / lg_teams;
    for (int s = 0; s < SL_N; s++) C->lg_slot[s] = lg_slot_sum[s] / lg_teams;
    for (int t = 0; t < TEAM_IDS; t++) team_pct[t] = team_ok[t] ? (float)(0.5 + (team_war[t] - C->lgwar) / war_games) : -1;
    // arbitration years without a case borrow the nearest year that has one; none at all: no raise
    for (int k = 0; k < 4; k++) arb_pct[k] = arb_war[k] > 0 ? arb_sal[k] / (arb_war[k] * dpw) : -1;
    for (int k = 0; k < 4; k++) if (arb_pct[k] < 0)
        for (int d = 1; d < 4 && arb_pct[k] < 0; d++) {
            if (k - d >= 0 && arb_war[k - d] > 0) arb_pct[k] = arb_sal[k - d] / (arb_war[k - d] * dpw);
            else if (k + d < 4 && arb_war[k + d] > 0) arb_pct[k] = arb_sal[k + d] / (arb_war[k + d] * dpw);
        }
    for (int k = 0; k < 4; k++) if (arb_pct[k] < 0) arb_pct[k] = 0;
    ed_log("stove", "리그 보정: 1WAR %s · 연봉조정 시장가 대비 %.0f/%.0f/%.0f/%.0f%% · 선발 체력 기준 %d", money_text(dpw, money_places), arb_pct[0] * 100, arb_pct[1] * 100, arb_pct[2] * 100, arb_pct[3] * 100, STARTER_STAMINA);
    return true;
}

// Luxury tax: the line (a share of the league's average payroll) and the rate above it (0 = none).
static void tax_setup(const uint8_t *lg, int league_id, long long *line, double *rate) {
    *line = 0; *rate = 0;
    if (!(lg[LG_TAX_ON] && lg[LG_TAX_PCT] > 0 && lg[LG_TAX_RATE] > 0)) return;
    int teams = rd32(g_db(), DB_TEAM_COUNT), nt = 0; double sum = 0;
    for (int t = 1; t <= teams; t++) { uint8_t *tm = g_club_in(league_id, t); if (tm) { sum += g_payroll(tm); nt++; } }
    if (nt > 0) { *line = (long long)(sum / nt * lg[LG_TAX_PCT] / 100.0); *rate = lg[LG_TAX_RATE] / 100.0; }
}
// Opt-out after contract season N (or a player option): the chance he takes it (the market for the rest of his deal
// beats what is left) and *kc, the first planned season he would be gone (season 0 = contract
// slot cur + NX). 0 when he has none.
static double opt_out_p(const Cand *c, int NX, double step0, double dpw, bool optouts, int *kc) {
    const uint8_t *p = c->p; int cur = p[P_SALARY_YEAR], N = optouts ? p[P_OPT_OUT] : 0, yrs = p[P_CONTRACT_YEARS];
    *kc = HY;
    if (!p[P_HAS_CONTRACT] || yrs > 15) return 0;
    if (N <= cur || N >= yrs) N = 0;
    // a player option works the same way: declining it, he leaves before that year
    for (int s = 0; s < 2; s++) if (p[P_OPT_TYPE + s] == 1) { int n2 = yrs - 2 + s; if (n2 > cur && (N == 0 || n2 < N)) N = n2; }
    if (N <= cur || N >= yrs) return 0;
    double rem = 0, mkt = 0;
    for (int j = N; j < yrs; j++) {
        int k = j - cur - NX; rem += fmax(0, rd32(p, P_SALARY + 4 * j));
        mkt += fmax(0, own_war(c, step0 + k)) * dpw;
    }
    *kc = N - cur - NX;
    return ncdf((mkt - rem) / (0.3 * mkt + (money_small ? dpw / 8 : 1e6)));
}
// A player whose control ends after this season and who would turn down a qualifying offer (the
// market pays him more) brings his club a compensation pick: its value in $.
static void team_record(int team, double *won, double *played) {
    *won = *played = 0;
    uint8_t *tm = team > 0 ? g_team(team) : NULL;
    const uint8_t *st = tm && team_stats_fn ? team_stats_fn(tm, 0) : NULL;
    if (st) { *won = (uint16_t)rd16(st, TS_WINS); *played = *won + (uint16_t)rd16(st, TS_LOSSES); }
}
// The playoff line: in my sub-league the division winners and the league's wildcards get in
// (LEAGUE: sub-leagues +0x4b88/+0x4b94, each with divisions +0x40/+0x4c holding team ids at
// +0x20..+0x28; wildcards per sub-league +0x4e2, as LEAGUE::get_min_wildcard_pct reads them).
// Every club ends with its wins so far plus its projected rate (calibrate) over the games left, or
// (next) a whole season at that rate; the line is the last club in.
static double playoff_line(const uint8_t *lg, int my, double G, bool next) {
    double fin[96]; int nf = 0, q = 0;
    int nsub = rd32(lg, LG_NSUBS); uint8_t **subs = rdptr(lg, LG_SUBS);
    for (int si = 0; subs && si < nsub && si < 16 && !q; si++) {
        uint8_t *sub = subs[si]; if (!sub) continue;
        int nd = rd32(sub, SUB_NDIVS); uint8_t **divs = rdptr(sub, SUB_DIVS); if (!divs || nd <= 0 || nd > 16) continue;
        bool mine = false; nf = 0;
        for (int d = 0; d < nd; d++) {
            uint8_t *dv = divs[d]; if (!dv) continue;
            const int *b = rdptr(dv, DIV_TEAMS), *e = rdptr(dv, DIV_TEAMS + 8);
            for (const int *t = b; b && e && e - b < 64 && t < e && nf < 96; t++) {
                if (*t == my) mine = true;
                double pct = *t > 0 && *t < TEAM_IDS ? team_pct[*t] : -1; if (pct < 0) continue;
                double won = 0, played = 0; if (!next) team_record(*t, &won, &played);
                fin[nf++] = won + pct * fmax(0, G - played);
            }
        }
        if (mine) q = nd + lg[LG_WILDCARDS];
    }
    if (!q || nf < q) return G / 2;   // structure unreadable: an average club
    qsort(fin, nf, sizeof *fin, cmp_desc_d);
    return fin[q - 1];
}
// The clubs of the league next to each other: their rooms and projected rates, next season's (next) or this one's.
static ClubField league_field(int league_id, double G, double line, double dpw, double budget) {
    double share[96], rate[96]; int ns = 0, nr = 0;
    for (int t = 1; t < TEAM_IDS && nr < 96 && ns < 96; t++) {
        uint8_t *tm = team_pct[t] >= 0 ? g_club_in(league_id, t) : NULL; if (!tm) continue;
        rate[nr++] = team_pct[t]; ClubFunds f = g_club_funds(tm); if (f.valid && f.budget > 0) share[ns++] = (double)f.room / f.budget;
    }
    ClubField f = club_field(share, ns, rate, nr, G, line, budget > 0 ? dpw / budget : 0);
    static ClubField said; if (memcmp(&said, &f, sizeof f)) { said = f; ed_log("stove", "리그 구단 %d곳 기준: 자금 여유 예산의 %.0f%% 이상 · 약팀 승률 %.3f · 강팀 %.3f · 최고 우승 확률 %.0f%%", nr, 100 * f.rich, f.weak, f.strong, 100 * f.favourite); }
    return f;
}
// Draft picks, from the league's recent drafts (PLAYER +0xdc0 draft year, +0xde2 round): every
// player taken in the drafts whose players are still under control (the last fa_years), his
// projected WAR over the control he has left at the market price, less the minimum salary (a season
// only counts when he is worth a roster spot); summed per round and divided by the picks made
// (clubs x drafts) so busts count as nothing. The spread of those values is a pick's uncertainty.
static double pick_val[MAX_ROUND + 2], pick_var[MAX_ROUND + 2]; static int pick_rounds, pick_key = -1, pick_league;
static void pick_setup(int league_id, int fa_years, double dpw, int min_sal) {
    int key = dev_day(); if (key == pick_key && pick_league == league_id) return;
    pick_key = key; pick_league = league_id; pick_rounds = 0;
    memset(pick_val, 0, sizeof pick_val); memset(pick_var, 0, sizeof pick_var);
    int season = g_league_season(league_id), nteam = league_teams(league_id), count = g_player_count();
    if (season <= 0 || nteam <= 0 || fa_years <= 0) return;
    bool seen[64] = { false }; int drafts = 0; double sq[MAX_ROUND + 2] = { 0 };
    clock_t t0 = clock(); Cand c;
    for (int i = 0; i < count; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[0xb8]) continue;
        int r = p[P_DRAFT_ROUND], y = (uint16_t)rd16(p, P_DRAFT_YEAR);
        if (r < 1 || r > MAX_ROUND || y < season - fa_years || y > season) continue;
        if (!seen[season - y]) { seen[season - y] = true; drafts++; }
        if (!fill_cand(&c, p, 1, 0)) continue;
        int ctl = fa_years - p[P_SERVICE]; double v = 0;
        for (int k = 0; k < ctl; k++) v += fmax(0, own_war(&c, k) * dpw - min_sal);
        pick_val[r] += v; sq[r] += v * v; if (r > pick_rounds) pick_rounds = r;
    }
    double picks = (double)nteam * (drafts ? drafts : 1);
    for (int r = 1; r <= pick_rounds; r++) { pick_val[r] /= picks; pick_var[r] = fmax(0, sq[r] / picks - pick_val[r] * pick_val[r]); }
    ed_log("stove", "지명권 가치 (%d드래프트, %.2f초): 1R %s · 2R %s · 3R %s · 5R %s · 10R %s", drafts,
           (double)(clock() - t0) / CLOCKS_PER_SEC, money_text(pick_val[1], 1), money_text(pick_val[2], 1), money_text(pick_val[3], 1), money_text(pick_val[5], 1), money_text(pick_val[10], 1));
}
// Value at a draft position x in rounds (a round's average sits mid-round: x = r), straight between rounds.
static double pick_at(double x, double *var) {
    if (pick_rounds < 1) { if (var) *var = 0; return 0; }
    int lo = (int)floor(x); if (lo < 1) lo = 1; if (lo >= pick_rounds) lo = pick_rounds > 1 ? pick_rounds - 1 : 1;
    int hi = pick_rounds > 1 ? lo + 1 : lo; double f = hi > lo ? x - lo : 0;
    if (var) *var = fmax(0, pick_var[lo] + f * (pick_var[hi] - pick_var[lo]));
    return fmax(0, pick_val[lo] + f * (pick_val[hi] - pick_val[lo]));
}
// A pick of `round` that belongs to `team`: earlier in the round the worse that club's record (its
// projection before any games), among the league's clubs.
static double pick_value(int round, int team, int league_id, double *var) {
    int teams = rd32(g_db(), DB_TEAM_COUNT), n = 0, worse = 0;
    double won, played; team_record(team, &won, &played);
    double mine = played > 0 ? won / played : team > 0 && team < TEAM_IDS ? team_pct[team] : 0.5;
    for (int t = 1; t <= teams; t++) {
        uint8_t *tm = g_club_in(league_id, t); if (!tm || t == team) continue;
        double w2, p2; team_record(t, &w2, &p2);
        double pct = p2 > 0 ? w2 / p2 : t < TEAM_IDS ? team_pct[t] : 0.5;
        n++; if (pct < mine) worse++;
    }
    return pick_at(round - 0.5 + (worse + 0.5) / (n + 1), var);
}
// A player whose control ends after this season and who would turn down a qualifying offer (his
// market asks more a year than the offer) brings his club the compensation pick: after the first
// round under the 2012 system and, from 2017, for a deal of $50M or more; after the second otherwise.
// Bullpen turnover in the league: for each club, the players on its staff in season S who pitched or
// batted for another club of the league in S-1 (signed or traded in). Relievers' share of those and
// the most relievers any club brought in. Several seasons back while the save has them.
typedef struct { int teams, seasons; double rp_mean, rp_share, all_mean; int rp_max; } Turnover;
static bool line_team(const uint8_t *p, int season, int league, bool pit, int *teams, int max) {
    int n = rd32(p, pit ? 0x1454 : 0x1354), k = 0; uint8_t **arr = rdptr(p, pit ? 0x1448 : 0x1348);
    for (int i = 0; arr && n > 0 && n < 5000 && i < n && k < max; i++) {
        const uint8_t *l = arr[i]; if (!sl_key(l, season, league, 1, 0)) continue;
        teams[k++] = rd32(l, 0x24);
    }
    for (int i = k; i < max; i++) teams[i] = 0;
    return k > 0;
}
// After a team option is declined he is a free agent: how often the league's free agents signed again
// with their own club (resign_q, of resign_n), from the contracts signed in the last three seasons by
// players who had free-agent service then, against their club in the season they signed. Extensions
// of veterans count as staying too, so this leans high.
static double resign_q; static int resign_n;
static void resign_setup(int league, int season, int fa_years) {
    resign_q = 0; resign_n = 0;
    if (fa_years <= 0 || season <= 0) return;
    int count = g_player_count(), stay = 0, n = 0;
    for (int i = 0; i < count; i++) {
        const uint8_t *p = g_player_at(i); if (!p || p[0xb8] || !p[P_HAS_CONTRACT]) continue;
        int sg = rd16(p, PB + 0x34), back = season - sg;
        if (back < 0 || back > 2 || p[P_SERVICE] - back < fa_years) continue;
        bool pit = p[P_POSITION] == 1; int t[4];
        if (!line_team(p, sg, league, pit, t, 4) && !line_team(p, sg - 1, league, pit, t, 4)) continue;
        int org = rd32(p, P_ORG); if (org <= 0) org = rd32(p, P_TEAM);
        n++; for (int a = 0; a < 4 && t[a]; a++) if (t[a] == org) { stay++; break; }
    }
    if (n >= 20) { resign_q = (double)stay / n; resign_n = n; }
    if (n < 20) ed_log("stove", "FA 재계약 비율: 표본이 적어(%d건) 쓰지 않아요", n);
    else ed_log("stove", "FA 자격 선수의 최근 3시즌 계약 %d건 중 원소속팀 %.0f%% (연장 포함이라 높게 나올 수 있음)", n, resign_q * 100);
}
static Turnover turnover_setup(int league_id, int season) {
    Turnover T = { 0 };
    int nteam_ids = rd32(g_db(), DB_TEAM_COUNT); if (nteam_ids <= 0 || nteam_ids >= TEAM_IDS) return T;
    static bool in_lg[TEAM_IDS];
    for (int t = 1; t <= nteam_ids; t++) { in_lg[t] = g_club_in(league_id, t) != NULL; }
    long long sum_rp = 0, sum_all = 0; int seasons = 0, count = g_player_count();
    enum { SEASONS = 3 }; bool any[SEASONS] = { false };
    static int rp_new[SEASONS][TEAM_IDS], all_new[SEASONS][TEAM_IDS]; memset(rp_new, 0, sizeof rp_new); memset(all_new, 0, sizeof all_new);
    for (int i = 0; i < count; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[0xb8]) continue;
        bool pit = p[P_POSITION] == 1; int at[SEASONS + 1][4]; bool played[SEASONS + 1];   // his clubs, this season first
        for (int k = 0; k <= SEASONS; k++) played[k] = line_team(p, season - k, league_id, pit, at[k], 4);
        for (int k = 0; k < SEASONS; k++) {
            if (!played[k] || !played[k + 1]) continue;
            const int *now = at[k], *before = at[k + 1]; any[k] = true;
            for (int a = 0; a < 4 && now[a]; a++) {
                if (now[a] <= 0 || now[a] >= TEAM_IDS || !in_lg[now[a]]) continue;
                bool was = false; for (int b = 0; b < 4 && before[b]; b++) if (before[b] == now[a]) was = true;
                if (was) continue;
                all_new[k][now[a]]++;
                if (pit && p[P_ROLE] != 11) rp_new[k][now[a]]++;
            }
        }
    }
    for (int k = 0; k < SEASONS; k++) if (any[k]) {
        seasons++;
        for (int t = 1; t <= nteam_ids; t++) if (in_lg[t]) {
            sum_rp += rp_new[k][t]; sum_all += all_new[k][t]; if (rp_new[k][t] > T.rp_max) T.rp_max = rp_new[k][t];
        }
    }
    for (int t = 1; t <= nteam_ids; t++) T.teams += in_lg[t];
    T.seasons = seasons;
    if (seasons && T.teams) {
        T.rp_mean = (double)sum_rp / (seasons * T.teams); T.all_mean = (double)sum_all / (seasons * T.teams);
        T.rp_share = sum_all ? (double)sum_rp / sum_all : 0;
    }
    ed_log("stove", "불펜 영입 빈도 (%d시즌 · %d팀): 팀당 시즌 새 선수 %.1f명 중 불펜 %.1f명 (%.0f%%) · 최다 %d명",
           seasons, T.teams, T.all_mean, T.rp_mean, T.rp_share * 100, T.rp_max);
    return T;
}

// My club pays the luxury tax: payroll over the league's line (tax_setup), as the 2017 CBA's compensation rule asks.
static bool my_tax_payer(const uint8_t *lg) {
    uint8_t *team = g_team(g_my_team()); long long line; double rate;
    if (!team) return false;
    tax_setup(lg, rd32(team, TEAM_LEAGUE), &line, &rate);
    return rate > 0 && line > 0 && g_payroll(team) > line;
}
static double qo_comp_value(const uint8_t *lg, const Cand *c, int team, double steps_next, double dpw) {
    int comp = lg[LG_COMP]; long long qo = rd32(lg, LG_QO_VALUE);
    if (!((comp == 2 || comp == 3) && qo > 0) || (lg[LG_QO_ONCE] && c->p[P_HAD_QO])) return 0;
    Demand d = demand_of(c->p, team, false);
    double aav = d.years ? d.aav : fmax(0, own_war(c, steps_next)) * dpw, total = d.years ? (double)d.aav * d.years : aav;
    if (aav <= qo) return 0;
    return pick_at(qo_comp_round(comp, total, my_tax_payer(lg)), NULL);
}
// Opening day from the league's season start date (g_league_opening: LEAGUE +0x123 month, +0x122 day, as
// LEAGUE::set_start_date sets it); a regular season's length in days: this season's pace (days since
// opening per game played), before any games the MLB schedule (186 days for 162 games).
static void opening_day(const uint8_t *lg, int *m, int *d) {
    int mm = lg[LG_OPEN_MONTH], dd = lg[LG_OPEN_DAY];
    if (g_league_opening(lg, m, d)) return;
    static bool warned; if (!warned) { warned = true; ed_log("stove", "개막일을 읽지 못해 (%d/%d) MLB 일정(3/27)을 써요", mm, dd); }
    *m = 3; *d = 27;
}
static double season_days(const uint8_t *lg, int year, int month, int day, double games_played, double G) {
    int om, od; opening_day(lg, &om, &od);
    int since = days_until(year, om, od, year, month, day);
    if (games_played >= 1 && since > 0) return since * G / games_played;
    return 186.0 * G / 162;
}
static int days_to_opening(const uint8_t *lg, int year, int month, int day, int season_year) {
    int om, od; opening_day(lg, &om, &od);
    return days_until(year, month, day, season_year, om, od);
}

// ---- analysis -----------------------------------------------------------------------------

typedef bool (^FinishPlan)(const PlanJob *);
static bool prepare_plan(StoveReport *R,FinishPlan *finish);
static uint64_t calibration_epoch;
// One line on the deal's structure for the cards.
// One deal at the game's own price: the lowest salary he accepts at its length and structure
// (CONTRACT_OFFER::compare_contract, as the offer shown later is made) replaces the model's
// estimate in every contract year. 1 repriced or unchanged, 0 the rule could not be read (the
// estimate stays), -1 no salary buys it.
static int game_price(Item *it, const Cand *c, int team, bool ext, int min_sal) {
    if (it->least > min_sal) min_sal = it->least;
    static char scratch[1400];
    Shape sh = item_shape(it, c->p);
    int m = contract_terms(c->p, team, ext, it->years, it->aav, it->aav, min_sal, it->st ? &sh : NULL, scratch, sizeof scratch);
    if (terms_status() == 1) return -1;
    if (terms_status() != 2 || m <= 0) return 0;
    long long delta = (long long)m - it->aav;
    for (int k = 0; k < it->years; k++) {
        double d = it->st == ST_VEST && k == it->years - 1 ? delta * (double)it->vp : delta;   // that year is paid only when it vests
        if (k < HY) it->cost[k] += llround(d); else it->beyond_cost += d;
    }
    it->aav = m; option_tail(it, c);
    return 1;
}
static void struct_note(const Item *it, const Cand *c, char *out, size_t cap) {
    out[0] = 0; int y = it->years, s_k[PC_MAX_YEARS] = { 0 }; item_sal(it, c, s_k);
    long long tot = 0; for (int k = 0; k < y; k++) tot += s_k[k];
    switch (it->st) {
    case ST_TOPT: snprintf(out, cap, " · 마지막 %d년차는 팀 옵션 (바이아웃 %s: 보장 %s · 행사 시 %s)", y, money_text(it->buy, money_places), money_text(tot - s_k[y - 1] + it->buy, 1), money_text(tot, 1)); break;
    case ST_POPT: snprintf(out, cap, " · 마지막 %d년차는 선수 옵션 (선수가 남을지 정해요 · 최대 %s)", y, money_text(tot, 1)); break;
    case ST_VEST: snprintf(out, cap, " · 마지막 %d년차는 베스팅 옵션 (%d%s 이상이면 자동 보장 · 게임 예상 발동 %.0f%% · 보장 %s · 최대 %s)",
                           y, it->vreq, vest_name(it->vkind), it->vp * 100, money_text(tot - s_k[y - 1], 1), money_text(tot, 1)); break;
    case ST_SHAPE: {
        size_t l = (size_t)snprintf(out, cap, " · 연봉 %s (예산 여유에 맞춤):", s_k[0] > s_k[y - 1] ? "전반 집중" : "후반 집중");
        for (int k = 0; k < y && l < cap; k++) l += (size_t)snprintf(out + l, cap - l, "%s %s", k ? " /" : "", money_text(s_k[k], money_places));
        break; }
    case ST_INC: snprintf(out, cap, " · 기본 연봉을 낮추고 출장 인센티브 (%d%s마다 · 게임 예상 연 %s 지급)", terms_incentive_period(pgroup(c->p)), pgroup(c->p) ? "이닝" : "타석", money_text(it->einc, money_places)); break;
    case ST_NTC: snprintf(out, cap, " · 트레이드 거부권 포함: 연봉이 낮아지지만 부진할 때 트레이드로 넘길 길이 막혀요 (그 비용 최대 %s, 계산에 포함)", money_text((long long)it->ntc, 1)); break;
    default: break;
    }
}
// The role his ask promises (start in the lineup, the rotation, close) against where the plan uses
// him next season: a promise the depth chart can't keep is a conflict (spec 06).
static void role_check(const Cand *c, int u, int team, bool ext, const Lineup *L, char *out, size_t cap) {
    out[0] = 0; if (!terms_available() || !c->p) return;
    _Alignas(16) uint8_t pc[0x400]; memset(pc, 0, sizeof pc);
    demand_fn(pc, c->p, team, ext ? 1 : 0, 0, 0, 0);
    int role = pc[PC_ROLE]; dtor_fn(pc);
    const char *r = role_kr(role); if (!r) return;
    bool kept = false;
    if (role == 1) for (int s = 0; s < 9; s++) kept |= L->hit[s] == u;
    if (role == 11) for (int j = 0; j < ROT; j++) kept |= L->sp[j] == u;
    if (role == 13) kept = L->rp[0] == u;
    snprintf(out, cap, kept ? " 요구한 보장 역할(%s)은 계획 뎁스 차트로 지킬 수 있어요." : " 주의: 요구한 보장 역할(%s)을 계획 뎁스 차트로는 지킬 수 없어요 (역할 충돌).", r);
}
// Read only when the stove page is visible. Date alone misses same-day transactions.
// Store only IDs in the report. Never retain a native player across a save change.
uint64_t stove_market_revision(const StoveReport *r) {
    if (!r || !pthread_main_np() || !g_solo_db() || !feature_state(F_STOVE)->ok) return 0;
    int my=g_my_team(); uint8_t *team=g_team(my);
    if (!team) return 0;
    int league=rd32(team,TEAM_LEAGUE);
    uint64_t h=1469598103934665603ULL;
    for (int i=0;i<r->nwatch+r->nin;i++) {
        bool own=i>=r->nwatch;
        uint8_t *p=g_player(own ? r->in[i-r->nwatch].id : r->watched[i]);
        if (!p || (own ? !g_mine(p) : !is_free_agent(p))) return 0;
        Demand d=demand_of(p,my,own);
        h=(h ^ d.aav)*1099511628211ULL;
        h=(h ^ d.years)*1099511628211ULL;
        if (!own && may_sign_fn) h=(h ^ may_sign_fn(p,league))*1099511628211ULL;
        if (!own && rd32(p,P_TEAM)<=0)
            h=(h ^ terms_view_demand(p,my))*1099511628211ULL;
    }
    return h;
}

uint64_t stove_revision(void) {
    if (!pthread_main_np() || !feature_state(F_STOVE)->ok || !g_solo_db() || !g_econ_ok()) return 0;
    int my = g_my_team();
    uint8_t *team = g_team(my);
    if (!team || !g_save_raw()) return 0;
    uint8_t *lg = g_league(rd32(team, TEAM_LEAGUE));
    if (!lg) return 0;
    ClubSnapshot club;
    if (!club_read(&club)) return 0;
    uint64_t h=club.revision;
    #define MIX(v) do { h = (h ^ (uint64_t)(v)) * 1099511628211ULL; } while(0)
    MIX(store_generation());   // any setting: the stance, the arbitration and camp switches, the injury rules
    MIX(rd32(lg,LG_QO_VALUE)); MIX(rd16(lg,LG_GAMES));
    MIX(rd16(lg,LG_FA_YEARS)); MIX(rd16(lg,LG_ARB_YEARS));
    int count = g_player_count();
    if (count <= 0) return 0;
    MIX(count);
    for (int i = 0; i < count; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || p[P_DELETED]) continue;
        bool mine = rd32(p, P_ORG) == my || rd32(p, P_TEAM) == my;
        if (!mine && !is_free_agent(p)) continue;
        MIX(rd32(p,P_ID)); MIX(rd32(p,P_TEAM)); MIX(p[P_ROLE]); MIX(p[P_POSITION]); MIX(p[P_STAMINA]);
        MIX(p[P_HAS_CONTRACT]); MIX(p[P_SALARY_YEAR]); MIX(p[P_CONTRACT_YEARS]); MIX(p[0x863]); MIX(p[0x892]);
        const uint8_t *offer = contract_pending(p, my, rd32(team, TEAM_LEAGUE));
        MIX(rd32(p,0x1774));
        if (offer) {
            MIX(offer[PC_MINOR]); MIX(offer[PC_YEARS]); MIX(rd32(offer,PC_BONUS));
            for (int j = 0; j < offer[PC_YEARS] && j < PC_MAX_YEARS; j++) MIX(rd32(offer,PC_SAL+4*j));
        }
        if (mine) {
            MIX(inj_left_fn ? inj_left_fn(p, NULL) : 0); MIX(p[P_SERVICE]); MIX(rd32(p,0x870));
            for (int j = 0; j < g_contract_years(p) && j < 30; j++) MIX(g_contract_salary(p,j));
        }
        MIX(p[P_FA_TYPE]); MIX(p[P_HAD_QO]); MIX(p[P_OPT_OUT]);
        MIX(rd16(p,P_AGE));
        for (int j=0;j<57;j++) MIX(rating_defs[j].wide ? rd16(p,rating_defs[j].off) : p[rating_defs[j].off]);
    }
    #undef MIX
    return h;
}

// Only the main thread talks to the game. The search uses a private copy,
// and never keeps the stove mutex while waiting for a main queue callback.
static void run_plan(StoveReport *r,bool async,uint64_t revision,void (^done)(bool,bool)) {
    FinishPlan finish=nil;
    pthread_mutex_lock(&stove_lock);
    uint64_t epoch=++calibration_epoch;
    Dice dice; dice_hold(&dice,(uint32_t)g_my_team());
    bool ready=prepare_plan(r,&finish);
    dice_give(&dice);
    LineupModel model=lineup_model();
    PlanView view=plan_view(&model);
    PlanJob *job=ready ? plan_copy(&view) : NULL;
    if (ready && !job) snprintf(r->error,sizeof r->error,"계약 계획 입력 또는 메모리 확인 필요");
    free(U); U=NULL; nU=0;
    pthread_mutex_unlock(&stove_lock);
    if (!job) { done(false,false); return; }

    uint64_t market=async ? stove_market_revision(r) : 0;
    r->market_revision=market;
    void (^publish)(bool)=^(bool solved) {
        pthread_mutex_lock(&stove_lock);
        bool stale=epoch!=calibration_epoch ||
            (async && (!revision || revision!=stove_revision() || !market || market!=stove_market_revision(r)));
        bool ok=false;
        if (!solved) snprintf(r->error,sizeof r->error,"계약 조합 계산 실패");
        if (solved && !stale) {
            U=job->players; nU=job->view.count;
            nIT=job->view.options; memcpy(IT,job->items,sizeof IT); X=job->funds;
            war_cache=&job->cache;
            for (int i=0;i<nU;i++) {
                U[i].p=g_player(U[i].id);
                if (!U[i].p) { stale=true; break; }
            }
            Dice d; dice_hold(&d,(uint32_t)g_my_team());
            if (!stale) ok=finish(job);
            dice_give(&d);
            U=NULL; nU=0; war_cache=NULL;
        }
        pthread_mutex_unlock(&stove_lock);
        free(job);
        done(ok,stale);
    };
    if (!async) { publish(plan_solve(job)); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        bool solved=plan_solve(job);
        dispatch_async(dispatch_get_main_queue(), ^{ publish(solved); });
    });
}
bool stove_analyze(StoveReport *r) {
    __block bool result=false;
    run_plan(r,false,0,^(bool ok,bool stale){ result=ok && !stale; });
    return result;
}
static StoveDeal deals[160]; static int ndeals;   // of the last plan made, in the order of its report
static void deal_add(StoveDeal d) { if (ndeals < (int)(sizeof deals / sizeof *deals)) deals[ndeals++] = d; }
static DealWhy deal_why(const PlanJob *job, const Item *it, double step0, const long long *left) {
    DealWhy w = { .gain = job->best.score - job->alternative[it->group].score, .room = job->funds.room0 }; const Cand *c = &job->players[it->u];
    for (int k = 0; k < PLAN_YEARS; k++) { w.wins[k] = (float)(job->best.wins[k] - job->alternative[it->group].wins[k]); w.war[k] = (float)own_war(c, step0 + k); w.left[k] = left[k]; }
    for (int i = 0; i < job->view.options && !w.instead; i++) if (job->without[it->group][i] && !job->selected[i] && job->items[i].type == IT_SIGN) w.instead = job->players[job->items[i].u].id;
    return w;
}
int stove_deals(StoveDeal *out, int cap, char *error, int size) {
    StoveReport *r = calloc(1, sizeof *r); if (!r) { snprintf(error, (size_t)size, "메모리가 부족해요"); return -1; }
    bool ok = stove_analyze(r); int n = ok ? ndeals < cap ? ndeals : cap : -1; if (ok) memcpy(out, deals, sizeof *out * (size_t)n);
    snprintf(error, (size_t)size, "%s", r->error); free(r); return n;
}
void stove_analyze_async(StoveReport *r,uint64_t revision,void (^done)(bool,bool)) {
    run_plan(r,true,revision,done);
}
static double position_grade(const Lineup *l,int slot) {
    if (slot<SL_SP) return l->hv[slot];
    int count=slot==SL_SP ? ROT : PEN;
    double sum=0;
    for (int i=0;i<count;i++) sum+=slot==SL_SP ? l->spv[i] : l->rpv[i];
    return sum/count;
}
static int fa_pit_logged;
// ---- every club of the league as its season comes, for steer.h's model ----------------------
// For each of the plan's seasons: the best roster of the men a club still holds then, and the pay it has signed for.
static bool club_state(uint8_t *tm, int t, int fa_years, int nx, int svc_add, double step0, int year, double G, ClubYear *y, double *farm) {
    enum { MEN = 400 }; static Cand men[MEN]; static int held[MEN]; int n = 0, low = 1000, count = g_player_count(); double old = 0, weigh = 0; long long owed[HY] = { 0 };   // under stove_lock
    for (int i = 0; i < ACTIVE_MAX; i++) { int id = rd32(tm, TEAM_ACTIVE + 4 * i); uint8_t *p = id > 0 ? g_player(id) : NULL; int o = p ? valued(p, g_ovr(p, 0)) : 0; if (ok_rating(o) && o < low) low = o; }
    *farm = 0; *y = (ClubYear){ .season = year, .club = t, .was = { NAN, NAN } };
    for (int i = 0; i < count && n < MEN; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_DELETED] || (rd32(p, P_ORG) != t && rd32(p, P_TEAM) != t)) continue;
        int left = seasons_left(p) - nx, cur = p[P_SALARY_YEAR]; for (int k = 0; k < HY && k <= left; k++) { int v = g_contract_salary(p, cur + nx + k); if (v > 0 && v < 2000000000 && !p[P_MINOR_DEAL]) owed[k] += v; }
        if (valued(p, g_pot(p, 0)) < low || !fill_cand(&men[n], p, HY, step0)) continue;   // he will never be better than the last man there now
        int h = seasons_held(p[P_SERVICE] + svc_add, fa_years, left + 1 > 0 ? left + 1 : 0, HY > left + 1 ? HY : left + 1); held[n] = h < 0 ? 0 : h;
        double w = fmax(0, own_war(&men[n], step0)); if (h > 0) { old += w * men[n].age; weigh += w; }
        if (!p[P_SERVICE]) *farm += fmax(0, own_war(&men[n], step0 + HY - 1));
        n++;
    }
    if (n < 9 + ROT || !(weigh > 0)) return false;
    y->age = (float)(old / weigh);
    for (int k = 0; k < HY; k++) { int ids[MEN], c = 0; for (int i = 0; i < n; i++) if (held[i] > k) ids[c++] = i;
        for (int i = 1; i < c; i++) { int v = ids[i], j = i - 1; float best = men[v].v[men[v].bslot][k]; while (j >= 0 && men[ids[j]].v[men[ids[j]].bslot][k] < best) { ids[j + 1] = ids[j]; j--; } ids[j + 1] = v; }   // the lineup looks at so many only
        y->strong[k] = (float)(assign(men, ids, c, k, NULL) / G); }
    ClubFunds funds = g_club_funds(tm); y->money = funds.valid && funds.budget > 0 ? (float)funds.budget : NAN; for (int k = 0; k < HY; k++) y->owed[k] = funds.valid && funds.budget > 0 ? (float)((double)owed[k] / (double)funds.budget) : NAN;
    return true;
}
static void clubs_note(int league, int fa_years, int year, bool pre, double G) {   // once a year, after the league has been measured
    _Static_assert(HY == STEER_YEARS, "the plan and the model look as far"); if (!steerlog_lacks(league, year)) return;
    int teams = rd32(g_db(), DB_TEAM_COUNT), n = 0; ClubYear *y = calloc((size_t)teams + 1, sizeof *y); double *farm = calloc((size_t)teams + 1, sizeof *farm), sum[HY] = { 0 }, money = 0, all = 0; int rich = 0; if (!y || !farm) { free(y); free(farm); return; }
    double t0 = CFAbsoluteTimeGetCurrent(); bool nogrow = fill_nogrow; fill_nogrow = false;
    for (int t = 1; t <= teams; t++) { uint8_t *tm = g_club_in(league, t); if (tm && club_state(tm, t, fa_years, pre ? 0 : 1, pre ? 0 : 1, pre ? 0.5 : 1.0, year, G, &y[n], &farm[n])) n++; }
    fill_nogrow = nogrow;
    for (int i = 0; i < n; i++) { for (int k = 0; k < HY; k++) sum[k] += y[i].strong[k]; if (isfinite(y[i].money)) { money += y[i].money; rich++; } all += farm[i]; }
    for (int i = 0; i < n; i++) {
        for (int k = 0; k < HY; k++) y[i].strong[k] -= (float)(sum[k] / n); y[i].money = rich && money > 0 ? (float)(y[i].money / (money / rich) - 1) : NAN; y[i].farm = all > 0 ? (float)(farm[i] / (all / n) - 1) : NAN;
        for (int b = 0; b < 2; b++) y[i].was[b] = steerlog_rate(year - 1 - b, y[i].club);
    }
    steerlog_add(y, n); ed_log("steer", "%d시즌을 앞둔 구단 %d곳의 상태를 기록했어요 (%.1f초)", year, n, CFAbsoluteTimeGetCurrent() - t0); free(y); free(farm);
}

static bool prepare_plan(StoveReport *R,FinishPlan *finish) {
    memset(R, 0, sizeof *R); adq_n = 0; fa_pit_logged = 0;
    if (!feature_state(F_STOVE)->ok) { snprintf(R->error, sizeof R->error, "%s", feature_state(F_STOVE)->why); return false; }
    uint8_t *db = g_solo_db(); int my = g_my_team(); uint8_t *team = db ? g_team(my) : NULL;
    if (!db || !team) { snprintf(R->error, sizeof R->error, "%s", g_context_problem() ?: "세이브를 읽지 못했어요"); return false; }
    if (!g_owner_thread()) { snprintf(R->error, sizeof R->error, "게임의 자료를 읽을 수 있는 때가 아니에요"); return false; }
    uint64_t start_ns=clock_gettime_nsec_np(CLOCK_MONOTONIC);
    int league_id = rd32(team, TEAM_LEAGUE);
    uint8_t *lg = g_league(league_id);
    if (!lg) { snprintf(R->error, sizeof R->error, "내 리그 정보를 읽지 못했어요"); return false; }
    int fa_years = (uint16_t)rd16(lg, LG_FA_YEARS), arb_years = (uint16_t)rd16(lg, LG_ARB_YEARS);
    WinterRules rules = winter_rules(g_league_editor() == LEAGUE_EDITOR_KBO, arb_years, fa_years); bool arb_on = rules.arbitration;
    int year, month, day; g_date(&year, &month, &day);
    TradePhilosophy ph = {0}; if (!trade_philosophy(&ph)) { snprintf(R->error, sizeof R->error, "구단 기조를 읽지 못했어요."); return false; }
    bool pre = before_season(ph.games, month);
    int NX = pre ? 0 : 1;                       // contract slot of the first planned season, from the current one
    double step0 = pre ? 0.5 : 1.0;
    int svc_add = pre ? 0 : 1;
    int plan_year = plan_now().plan;
    inj_offset = days_to_opening(lg, year, month, day, plan_year); inj_rest = 0;   // injuries that heal by opening day cost nothing
    inj_season = season_days(lg, year, month, day, pre ? 0 : ph.games, (uint16_t)rd16(lg, LG_GAMES) ?: 162);

    StoveFinance *F = &R->fin;
    F->year = plan_year;
    F->kind = ph.kind;
    if ((unsigned)ph.kind > 2) { snprintf(R->error, sizeof R->error, "팀 기조 확인 필요"); return false; }
    static const char *const kind_kr[] = { "윈나우", "균형", "리빌딩" };
    F->season_games = (uint16_t)rd16(lg, LG_GAMES); if (F->season_games < 20 || F->season_games > 200) F->season_games = 162;
    ClubSnapshot club;
    if (!club_read(&club)) { snprintf(R->error,sizeof R->error,"구단 명단 확인 필요"); return false; }
    F->payroll=club.payroll;
    ClubFunds funds=club.funds;
    F->room=funds.room;
    F->native_reserved=funds.reserved;
    F->budget=funds.valid ? funds.budget : 0;
    if (!g_econ_ok() || F->payroll < 0 || F->budget <= 0 || g_league_editor() == LEAGUE_EDITOR_GENERAL) {
        R->financeUnavailable=g_league_editor()!=LEAGUE_EDITOR_GENERAL;
        const char *reason=g_league_editor()==LEAGUE_EDITOR_GENERAL ? "MLB·KBO 리그 확인 불가" :
            !g_econ_ok() ? "리그 재정 정보 확인 불가" :
            F->payroll<0 || funds.payroll<0 ? "급여 총액 오류" :
            funds.reserved<0 ? "제안 차감 전보다 차감 후 잔액이 큼" : "선수 예산 확인 불가";
        snprintf(R->error,sizeof R->error,"%s · 재정 갱신 후 다시 분석해 주세요.",reason);
        return false;
    }

    U = calloc(MAXU, sizeof *U); nU = 0; nIT = 0;
    if (!U) { snprintf(R->error, sizeof R->error, "메모리가 부족해요"); return false; }

    Calib CB;
    if (!calib_today(league_id, fa_years, &CB)) { snprintf(R->error, sizeof R->error, "리그 팀 로스터를 충분히 읽지 못했어요"); return false; }
    double dpw = CB.dpw, lg_slot[SL_N]; int min_sal = CB.min_sal;
    memcpy(lg_slot, CB.lg_slot, sizeof lg_slot);
    F->arbitration = arb_on; F->dollars_per_war = dpw; F->min_salary = min_sal;
    pick_setup(league_id, fa_years, dpw, min_sal);
    opt_setup(league_id, PR.ok ? PR.season : g_league_season(league_id));
    Turnover TO = turnover_setup(league_id, PR.ok ? PR.season : g_league_season(league_id));

    X = (Ctx){ 0 };
    X.dpw = dpw; X.step = terms_step(min_sal); money_places = X.step < 10000 ? 3 : 2; X.G = F->season_games; X.lgwar = CB.lgwar;
    // compensation, the luxury tax and opt-outs, as the league is set up
    int comp = lg[LG_COMP]; long long qo = rd32(lg, LG_QO_VALUE); bool qo_once = lg[LG_QO_ONCE];
    bool qo_sys = rules.offers && (comp == 2 || comp == 3) && qo > 0, optouts = lg[LG_OPT_OUTS];
    int npick_fa = 0; char optnote[400] = "";
    ed_log("stove", "리그 규정: FA %d년 · 연봉조정 %d년 · 보상 방식 %d · 외국인 %d명 (연봉 상한 %s · 계약 %d년)", fa_years, arb_years, comp, (int16_t)rd16(lg, 0x274), money_text(rd32(lg, 0x2c4), money_places), lg[0x2c8]);
    tax_setup(lg, league_id, &X.tax_line, &X.tax_rate);
    X.line = playoff_line(lg, my, X.G, true);
    // season weights follow the club's policy; set with the postseason model below
    X.budget = F->budget;

    static const double weights[3][HY] = {{1.3,1.2,.9,.8,1},{1,1,1,1,1},{.6,.9,1.2,1.3,1}};
    memcpy(X.wk,weights[ph.kind],sizeof X.wk);
    clubs_note(league_id, fa_years, plan_year, pre, X.G); double learned[HY]; bool steered = steerlog_weights(league_id, plan_year, my, 0, 0, 0, learned); if (steered) memcpy(X.wk, learned, sizeof X.wk);
    F->wins_league = X.G / 2; F->playoff_line = X.line;
    if (steered) snprintf(F->stance, sizeof F->stance, "구단 운영 신경망 · 시즌별 비중 %.2f/%.2f/%.2f/%.2f/%.2f", learned[0], learned[1], learned[2], learned[3], learned[4]);
    else snprintf(F->stance, sizeof F->stance, "%s · %s", kind_kr[ph.kind], ph.why);

    // My organisation: money already owed, renewals, the roster universe and my decisions.
    typedef struct { int u, kind, s_next; bool super2, qo; int buy, oleft, ctl, sal; } Case;
    Case cases[48]; int ncase = 0;
    // pre-arbitration players I could extend now (spec 07): kept on the roster as they are; the best few become cases
    typedef struct { int u, s_next, ctl, sal; double key; } PreArb;
    PreArb prearb[64]; int nprearb = 0;
    int n_opt = 0;
    const int *active_ids=club.active;
    int nact=club.active_count;
    int count=g_player_count();
    int limit=club.limit;
    F->roster_limit = limit;
    int registered = limit && secnr_fn ? secnr_fn(team) : 0;
    if (!nact || count <= 0 || limit > ACTIVE_MAX || (limit && (!secnr_fn || registered < 0 || registered > ACTIVE_MAX))) {
        snprintf(R->error, sizeof R->error, "액티브 또는 40인 명단을 읽지 못해 추천을 중단했어요."); return false;
    }
    X.slots = limit ? limit - registered : MAXI;
    long long committed[HY] = { 0 };
    // after the regular season, before the rollover: a contract signed now already sits in the current
    // slot and is for the coming season (the game's own expiring list skips these: PLAYER::was_recently_signed)
    static bool (*recent_fn)(void *);
    if (!recent_fn) recent_fn = (void *)sym("__ZN6PLAYER19was_recently_signedEv");
    bool season_over = !pre && ph.games >= ((uint16_t)rd16(lg, LG_GAMES) ?: 162);
    // Reserve the latest submitted offer per player once. Native room remains a
    // separate constraint since the game may already include outstanding bids.
    int n_fresh = 0;
    // His talent is planned with, as his money is: left out, the hole he was offered to fill stays open and the
    // plan fills it again with every offer. A refused offer is no longer pending, and the hole is back.
    for (int i = 0; i < count; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || p[P_DELETED]) continue;
        bool ours = g_mine(p); int offered = 0;   // planned seasons from now to the end of the offer
        if (!ours && !is_free_agent(p)) continue;
        const uint8_t *pending = contract_pending(p, my, league_id);
        if (pending) {
            int years = pending[PC_YEARS];
            if (years > PC_MAX_YEARS) { snprintf(R->error, sizeof R->error, "미결 계약 기간 확인 필요"); return false; }
            int start = ours ? g_contract_years(p) - p[P_SALARY_YEAR] - NX : 0;
            if (start < 0) start = 0;
            for (int j = 0; j < years && start+j < HY; j++) {
                int amount = rd32(pending,PC_SAL+4*j);
                if (amount < 0) { snprintf(R->error, sizeof R->error, "미결 연봉 확인 필요"); return false; }
                F->pending[start+j] += amount;
            }
            int bonus = rd32(pending,PC_BONUS);
            if (bonus > 0) F->pending[0] += bonus;
            F->pending_count++;
            char pending_name[96];
            if (g_player_name(p,pending_name,sizeof pending_name))
                cat(F->bids,sizeof F->bids,"%s%s%s", F->bids[0] ? ", " : "",pending_name,pending[PC_MINOR] ? "(마이너)" : "");
            if (!ours && years && limit && !pending[PC_MINOR]) X.slots--;
            offered = pending[PC_MINOR] ? 1 : start + years;
            if (!ours && offered > 0 && nU < MAXU - 80 && fill_cand(&U[nU], p, HY, step0)) {
                U[nU].mine = true; U[nU].stay = offered < HY ? offered : HY; nU++;
            }
        }
        if (!ours) continue;
        bool fresh = season_over && recent_fn && p[P_HAS_CONTRACT] && recent_fn(p);
        if (fresh) n_fresh++;
        int nx = fresh ? 0 : NX;
        int cur = p[P_SALARY_YEAR], left = p[P_HAS_CONTRACT] ? g_contract_years(p) - cur - nx : 0;   // planned seasons under contract (and a signed extension)
        if (left < 0 || left > 30) left = 0;
        // a team option on the coming season, still to decide (TEAM::execute_option clears it; the
        // game asks at the end of the season before that year): the contract stops there unless I pick it up
        int oslot = -1, obuy = 0, oleft = 0;
        if (nx >= 1 && left >= 1)
            for (int s = 0; s < 2; s++) if (p[P_OPT_TYPE + s] == 2 && p[P_CONTRACT_YEARS] - 2 + s == cur + nx) oslot = s;
        if (oslot >= 0) { obuy = rd32(p, P_BUYOUT + 4 * oslot); if (obuy < 0) obuy = 0; oleft = left; left = 0; committed[0] += obuy; n_opt++; }
        for (int k = 0; k < HY && k < left; k++) { int v = g_contract_salary(p, cur + nx + k); if (v > 0 && v < 2000000000) committed[k] += v; }
        bool active = false; int pid = rd32(p, P_ID);
        for (int j = 0; j < nact; j++) if (active_ids[j] == pid) { active = true; break; }
        // free agent or arbitration case, by the game's own rules: before the season on the service he
        // has; during it, on the service he will have at its end (Super 2 included)
        int s_next = p[P_SERVICE] + svc_add; bool fa_next = false, arb_next = false, sup2 = false;
        if (left == 0 && p[P_HAS_CONTRACT] && oslot < 0) {
            bool wb = wbfa_fn && wbfa_fn(p, 0);
            if (pre) {
                s_next = p[P_SERVICE];
                fa_next = wb || fa_elig_fn(lg, pid);
                arb_next = !fa_next && arb_on && arb_elig_fn(lg, pid);
            } else {
                int season = g_league_season(league_id); if (season <= 0) season = year;
                s_next = svc_poss_fn(p, season);
                fa_next = wb || fa_poss_fn(lg, pid, season);
                arb_next = !fa_next && arb_on && (s_next >= arb_years || (rules.super2 && s_next == arb_years - 1 && super2_fn(lg, pid, 0)));
            }
            sup2 = arb_next && s_next < arb_years;
        }
        int sal = g_salary_now(p);
        int ovr = g_ovr(p, 0), pot = g_pot(p, 0);
        bool prospect = prospect_of(p, ovr, pot);
        // pre-arbitration: renewed near his salary until arbitration / free agency. A prospect still in
        // the minors (Milwaukee's Chourio, eight years before his debut) can be extended too: until then
        // he is not on the major-league payroll, and once up he is paid the minimum.
        bool prearb_ok = false; int prearb_ctl = 0;
        if (left == 0 && p[P_HAS_CONTRACT] && oslot < 0 && !fa_next && !arb_next && (active ? sal >= min_sal : prospect)) {
            int ctl = fa_years > 0 ? fa_years - s_next : HY;
            if (active) for (int k = 0; k < HY && k < ctl; k++) committed[k] += sal;
            else if (sal < min_sal) sal = min_sal;
            prearb_ok = fa_years > 0 && ctl >= rules.early; prearb_ctl = ctl;
        }
        if (pending) {
            int until = offered > left ? offered : left;
            fill_nogrow = fa_next || arb_next;   // judged as his re-signing is
            if (until > 0 && nU < MAXU - 80 && fill_cand(&U[nU],p,HY,step0)) {
                U[nU].mine = true; U[nU].stay = until < HY ? until : HY; nU++;
            }
            fill_nogrow = false;
            continue;
        }
        if (limit && (fa_next || arb_next || oslot >= 0)) {
            for (int j = 0; j < ACTIVE_MAX; j++) if (rd32(team, 0x2dc0 + 4*j) == pid) { X.slots++; break; }
        }
        if (nU >= MAXU - 80) continue;
        if (!active && !fa_next && !arb_next && !worth_of(p, ovr, pot)) continue;
        Cand *c = &U[nU];
        fill_nogrow = fa_next || arb_next || oslot >= 0;
        bool filled = fill_cand(c, p, HY, step0);
        fill_nogrow = false;
        if (!filled) continue;
        c->mine = true;
        if (oslot >= 0) {   // keep him or not is the option's call
            if (ncase < 48) { cases[ncase++] = (Case){ nU, SV_OPT, s_next, false, false, obuy, oleft, 0, sal }; c->stay = 0; nU++; }
            continue;
        }
        if (fa_next || arb_next) {
            // qualifying offer: under a QO system, a player the game marks for compensation (during
            // the season: one worth about the offer), unless he already had his one
            bool qo_ok = fa_next && qo_sys && !(qo_once && p[P_HAD_QO]) &&
                         (p[P_FA_TYPE] == 4 || (!pre && fmax(0, own_war(c, step0)) * dpw >= qo));
            if (ncase < 48 && contract_case(active, p[P_MINOR_DEAL], ovr, repl_of(p))) { cases[ncase++] = (Case){ nU, fa_next ? SV_FA : SV_ARB, s_next, sup2, qo_ok }; c->stay = 0; nU++; }
            continue;   // a minor leaguer's minor contract just ends
        }
        // seasons on my roster: the contract, then team control until free agency
        int ctl = seasons_held(s_next, fa_years, left, HY > left ? HY : left);   // under the reserve clause he stays
        if (ctl < 1) ctl = 1;
        c->stay = ctl > HY ? HY : ctl;
        if (prearb_ok && nprearb < 64) {   // worth extending: what his first free-agent season would cost
            double v = fmax(0, own_war(c, step0 + prearb_ctl)) * dpw;
            if (v > 0) prearb[nprearb++] = (PreArb){ nU, s_next, prearb_ctl, sal, v };
        }
        // opt-out after contract season N: he leaves when the market would pay him more than what is left
        int kc; double P = opt_out_p(c, nx, step0, dpw, optouts, &kc);
        if (P > 0) {
            for (int k = kc < 0 ? 0 : kc; k < HY && k < left; k++) committed[k] -= (long long)(P * fmax(0, g_contract_salary(p, cur + nx + k)));
            if (P > 0.5 && kc < c->stay) c->stay = kc < 0 ? 0 : kc;
            if (P >= 0.2) {
                char nm[64]; if (!g_player_name(p, nm, sizeof nm)) snprintf(nm, sizeof nm, "#%d", pid);
                size_t l = strlen(optnote);
                snprintf(optnote + l, sizeof optnote - l, "%s%s %d시즌 후 %.0f%%", l ? ", " : "", nm, kc + (pre ? 0 : 1), P * 100);
            }
        }
        nU++;
    }
    if (n_fresh) ed_log("stove", "시즌 후 새로 맺은 계약 %d건: 다음 시즌 계약으로 봐요", n_fresh);
    if (n_opt) ed_log("stove", "결정할 팀 옵션 %d건: 행사·거절을 계획에서 비교해요", n_opt);
    // pre-arbitration extensions: the few whose free-agent years are worth most
    for (int i = 1; i < nprearb; i++) { PreArb v = prearb[i]; int j = i - 1; while (j >= 0 && prearb[j].key < v.key) { prearb[j + 1] = prearb[j]; j--; } prearb[j + 1] = v; }
    for (int i = 0; i < nprearb && i < PRE_TOP && ncase < 48; i++)
        cases[ncase++] = (Case){ prearb[i].u, SV_PRE, prearb[i].s_next, false, false, 0, 0, prearb[i].ctl, prearb[i].sal };
    if (!nU) { snprintf(R->error, sizeof R->error, "구단 전력을 읽지 못했어요."); return false; }
    if (ncase == 0) ed_log("stove", "내부 0건: 날짜 %d-%02d-%02d · 경기 %d · 개막전 기준 %d", year, month, day, ph.games, pre);
    // If the game reserves more than the legible bids, keep the residual
    // unavailable in year one. Do not charge a second time for matching bids.
    if (F->native_reserved>F->pending[0]) committed[0]+=F->native_reserved-F->pending[0];
    for (int k = 0; k < HY; k++) committed[k] += F->pending[k];
    memcpy(X.committed, committed, sizeof committed);
    memcpy(F->committed, committed, sizeof committed);
    int core_ids[MAXU],core_n=0;
    for (int u=0;u<nU;u++) if (U[u].stay>0) core_ids[core_n++]=u;
    Lineup core;
    double core_war=assign(U,core_ids,core_n,0,&core);
    double core_wins=X.G/2+(core_war-X.lgwar)*X.G/war_games;
    double race=ncdf((core_wins-X.line)/sqrt(.25*X.G));
    X.field=league_field(league_id,X.G,X.line,dpw,F->budget);
    ClubPolicy policy=club_policy(&X.field,F->budget,fmin(F->room,F->budget-committed[0]),
                                  X.G,X.line,core_wins,race);
    F->reserve=X.reserve=llround(F->budget*policy.reserve_rate);
    F->downside=X.downside=policy.downside;
    for (int k = 0; k < PC_MAX_YEARS; k++) room_now[k] = (double)(F->budget - F->reserve - committed[k < HY ? k : HY - 1]);
    room_min_sal = min_sal;
    inj_setup(league_id, pre ? plan_year - 1 : year - 1, inj_season);
    resign_setup(league_id, g_league_season(league_id), fa_years);
    X.spend0 = F->budget - F->reserve - committed[0];
    X.room0 = F->room;
    F->measured_risk = DF.ok;

    // The KBO: a foreigner's rival is no man of mine but the best foreigner on the market, so each of their places is weighed with these.
    int base_u = nU, npool = 0; static struct { int u, first, n; } pool[4 * FA_TOP]; static Item swaps[4 * FA_TOP * HY]; int nswap = 0;
    bool places = false; for (int ci = 0; ci < ncase; ci++) places |= foreigner_here(U[cases[ci].u].p);
    if (!rules.outside && places && terms_available()) {
        typedef struct { uint8_t *p; double war, surplus; bool pitcher; } Rival; Rival *v = calloc((size_t)count, sizeof *v); int nv = 0; Cand t;
        for (int i = 0; v && i < count; i++) {
            uint8_t *p = g_player_at(i); if (!p || p[P_DELETED] || !foreigner_open(p) || contract_pending(p, my, league_id) || !fill_cand(&t, p, HY, step0)) continue;
            double w = own_war(&t, step0); if (w <= 0) continue;
            Demand d = demand_of(p, my, false); if (!d.years || d.aav <= 0) continue;
            v[nv++] = (Rival){ p, w, w * dpw - d.aav, t.pitcher };
        }
        for (int kind = 0; kind < 4; kind++) for (int k = 0; k < FA_TOP; k++) {   // of the hitters and of the pitchers: the best, and the best for their money
            int at = -1; for (int i = 0; i < nv; i++) if (v[i].p && v[i].pitcher == (kind & 1) && (at < 0 || (kind < 2 ? v[i].war > v[at].war : v[i].surplus > v[at].surplus))) at = i;
            if (at < 0 || nU >= MAXU - 80 || !fill_cand(&U[nU], v[at].p, HY, step0)) continue;
            uint8_t *p = v[at].p; v[at].p = NULL; Demand d = demand_of(p, my, false); Cand *c = &U[nU]; c->stay = 0; c->mine = false; int first = nswap;
            if (R->nwatch < 256) R->watched[R->nwatch++] = rd32(p, P_ID);
            for (int y = 1; y <= HY; y++) {
                Item it = { .u = nU, .type = IT_SIGN, .years = y, .stay = y }; it.aav = aav_for_years(c->p, league_id, d.aav, d.years, y); if (it.aav < 0) continue;
                if (it.aav < min_sal) it.aav = min_sal;
                for (int j = 0; j < y; j++) it.cost[j] = it.aav;
                item_beyond(&it, c, step0); if (game_price(&it, c, my, false, min_sal) > 0 && foreign_terms(p, it.aav, y)) swaps[nswap++] = it;
            }
            if (nswap == first) continue;
            pool[npool].u = nU++; pool[npool].first = first; pool[npool++].n = nswap - first;
        }
        ed_log("stove", "외인 교체 후보: 올 수 있는 외국인 %d명 중 %d명 · 계약안 %d개", nv, npool, nswap); free(v);
    }

    // Items for my own cases.
    int group = 0; uint8_t case_flag[48] = { 0 };
    for (int ci = 0; ci < ncase; ci++) {
        Cand *c = &U[cases[ci].u];
        Demand d = demand_of(c->p, my, true);
        // how long a deal he is worth, and what a year of it may not go under: his own ask for a year
        bool rung = rules.ladder && !foreigner_here(c->p); double above = rung ? above_of(&CB, c) : 0;
        int most = rung ? deal_most(CB.ladder, above) : 10, floor_pay = rung ? (d.aav > min_sal ? d.aav : min_sal) : 0;
        if (rung) ed_log("stove", "계약 길이 %d: 같은 보직 상위 %.0f%% → 최대 %d년", c->id, above * 100, most);
        // Individual decline is already reflected in the projection.
        if (cases[ci].kind == SV_FA) {
            ed_log("stove", "재계약 %d: 올해 %s · 게임 요구 %d년 연 %s", c->id, money_text(c->salary, money_places), d.years, money_text(d.aav, money_places));
            int lo = d.years - 3 < 1 || !foreign_terms(c->p, d.aav, d.years) ? 1 : d.years - 3, hi = d.years + 2; if (hi > 10) hi = 10; int cap = rung ? most : market_most(&CB, c); if (hi > cap) hi = cap > d.years ? cap : d.years;
            for (int y = lo; d.years > 0 && d.aav > 0 && y <= hi && nIT < MAXI; y++) {
                Item *it = &IT[nIT++]; memset(it, 0, sizeof *it);
                it->u = cases[ci].u; it->group = group; it->type = IT_RESIGN; it->years = y; it->aav = aav_for_years(c->p, league_id, d.aav, d.years, y);
                if (it->aav < 0) { nIT--; continue; }   // a length the game's rule could not price
                if (it->aav < min_sal) it->aav = min_sal;
                it->stay = y > HY ? HY : y;
                for (int k = 0; k < HY && k < y; k++) it->cost[k] = it->aav;
                item_beyond(it, c, step0);
                // the same short deal, then signing him again: leaving is not the only way after it.
                // His later ask is the game's ask now against his value now, applied to his value then
                // (so a season that lifts him lifts the price too).
                if (y == 1 && HY > 1 && nIT < MAXI) {
                    double now_v = fmax(0, own_war(c, step0)) * dpw, ratio = now_v > 0 ? d.aav / now_v : 0;
                    if (ratio > 0) {
                        Item *r = &IT[nIT++]; *r = *it; r->later = 1; r->stay = HY;
                        r->beyond_value = r->beyond_cost = 0;
                        for (int k = 1; k < HY; k++) r->cost[k] = (long long)fmax(min_sal, ratio * fmax(0, own_war(c, step0 + k)) * dpw);
                        r->later = (int)r->cost[1];
                    }
                }
                if (y == d.years) structs_add((int)(it - IT), ST_TOPT, c, my, true, step0, min_sal);
            }
            // qualifying offer: one year at the league's QO; he takes it when the market offers him
            // little more, otherwise he walks and I get a compensation pick
            if (cases[ci].qo && d.years > 0 && nIT < MAXI) {
                Item *it = &IT[nIT++]; memset(it, 0, sizeof *it);
                it->u = cases[ci].u; it->group = group; it->type = IT_QO; it->years = 1; it->aav = (int)qo;
                int said = stove_qo_answer(lg, c->p, my, (int)qo);   // the game's own answer; else: the offer pays at least what he asks a year
                bool take = said >= 0 ? said == 1 : d.aav <= qo;
                it->qo = take ? 1 : 2;
                if (take) { it->stay = 1; it->cost[0] = qo; }
                else it->beyond_value = pick_at(qo_comp_round(comp, (double)d.aav * d.years, my_tax_payer(lg)), NULL);
            }
        } else if (cases[ci].kind == SV_ARB) {
            // tender: arbitration raises with every year until free agency
            int idx = cases[ci].s_next - arb_years; if (idx < 0) idx = 0; if (idx > 3) idx = 3;
            const double *pct = arb_pct;
            double market = fmax(0, own_war(c, step0)) * dpw;
            int game_arb = arb_salary_of(lg, c->p, 0);   // the game's own arbitration figure, when it gives one
            int arb = game_arb > 0 ? game_arb : (int)fmax(fmax(c->salary, min_sal), pct[idx] * market), ask = 0; bool won = false;
            if (game_arb > 0 && perf_fn && (ask = arb_salary_of(lg, c->p, 1)) > 0) {   // the hearing: what my best offer gets him
                long long least = (long long)fmax(min_sal, ceil(.8 * c->salary));
                arb = (int)arb_hearing(ask, game_arb, perf_fn(c->p, rd16(lg, LG_YEAR), 0), least, contract_club_arbitration(), &won);
            }
            ed_log("stove", "연봉조정 %d: 올해 %s · 게임 조정액 %s%s · 모델 %s", c->id, money_text(c->salary, money_places),
                   game_arb > 0 ? "" : "없음 → ", money_text(game_arb, money_places), money_text(fmax(fmax(c->salary, min_sal), pct[idx] * market), money_places));
            int ctl = fa_years > 0 ? fa_years - cases[ci].s_next : 1; if (ctl < 1) ctl = 1;
            if (nIT < MAXI) {
                Item *it = &IT[nIT++]; memset(it, 0, sizeof *it);
                it->u = cases[ci].u; it->group = group; it->type = IT_TENDER; it->years = 1; it->aav = arb; it->ask = ask; it->fair = game_arb; it->won = won;
                it->stay = ctl > HY ? HY : ctl;
                for (int k = 0; k < it->stay; k++) {
                    int pi = idx + k > 3 ? 3 : idx + k;
                    double mk = fmax(0, own_war(c, step0 + k)) * dpw;
                    it->cost[k] = k == 0 ? arb : (long long)fmax(fmax(arb, min_sal), pct[pi] * mk);
                }
            }
            // extensions (spec 07): A his arbitration years only, B with one or two free-agent years,
            // C = the longest B with its last year a team option; and the length he asks
            if (d.years >= 1) {
                int lens[16] = { ctl, ctl + 1, ctl + 2, d.years }, nlen = 4, last = -1, at_c = -1, at_d = -1;
                if (rung) { nlen = 0; for (int y = 2; y <= most; y++) lens[nlen++] = y; }
                for (int li = 0; li < nlen; li++) {
                    int y = lens[li]; bool dup = false;
                    for (int lj = 0; lj < li; lj++) dup |= lens[lj] == y;
                    if (dup || y < 2 || y > 10 || nIT >= MAXI) continue;
                    int a = aav_for_years(c->p, league_id, d.aav, d.years, y); if (a < 0) continue;
                    Item *it = &IT[nIT++]; memset(it, 0, sizeof *it);
                    it->u = cases[ci].u; it->group = group; it->type = IT_EXTEND; it->years = y; it->least = floor_pay; it->aav = (int)fmax(a, fmax(min_sal, floor_pay)); it->ctl = ctl;
                    it->stay = y > HY ? HY : y;
                    for (int k = 0; k < HY && k < y; k++) it->cost[k] = it->aav;
                    item_beyond(it, c, step0);
                    last = (int)(it - IT); if (y == (rung ? CB.ladder.usual : ctl + 2)) at_c = last; if (y == (rung ? most : d.years)) at_d = last;
                }
                struct_add(at_c >= 0 ? at_c : last, ST_TOPT, c, my, true, step0, min_sal);
                structs_add(at_d >= 0 ? at_d : last, ST_POPT, c, my, true, step0, min_sal);
            }
        } else if (cases[ci].kind == SV_OPT) {
            // the team option on the coming season: pick it up (its salary; the buyout is owed either way)
            const uint8_t *p = c->p; int yrs = p[P_CONTRACT_YEARS], o0 = yrs - cases[ci].oleft;
            if (nIT < MAXI && o0 >= 0 && o0 < 15) {
                Item *it = &IT[nIT++]; memset(it, 0, sizeof *it);
                it->u = cases[ci].u; it->group = group; it->type = IT_OPTION; it->years = cases[ci].oleft;
                it->aav = rd32(p, P_SALARY + 4 * o0); it->buy = cases[ci].buy;
                it->stay = it->years > HY ? HY : it->years;
                for (int k = 0; k < it->years && o0 + k < 15; k++) {
                    long long v = fmax(0, rd32(p, P_SALARY + 4 * (o0 + k))) - (k == 0 ? it->buy : 0);
                    if (k < HY) it->cost[k] = v;
                    else { it->beyond_value += fmax(0, own_war(c, step0 + k)) * dpw; it->beyond_cost += v; }
                }
            }
            // declined, then signed again as a free agent at his ask (spec 10): only when the league's
            // free agents usually stay (the plan has no half players); the buyout is owed either way
            Demand df = demand_of(c->p, my, false);
            if (df.years && resign_q >= 0.5 && nIT < MAXI) {
                Item *r = &IT[nIT++]; memset(r, 0, sizeof *r);
                r->u = cases[ci].u; r->group = group; r->type = IT_OPTION; r->resign = 1; r->years = df.years;
                r->aav = df.aav < min_sal ? min_sal : df.aav; r->buy = cases[ci].buy; r->stay = r->years > HY ? HY : r->years;
                for (int k = 0; k < r->years; k++) {
                    if (k < HY) r->cost[k] = r->aav;
                    else { r->beyond_value += fmax(0, own_war(c, step0 + k)) * dpw; r->beyond_cost += r->aav; }
                }
            }
        } else if (cases[ci].kind == SV_PRE) {
            // a pre-arbitration extension: he is mine for ctl more seasons anyway; the deal swaps those
            // seasons' costs for its salary and adds the free-agent years after them
            int ctl = cases[ci].ctl, sal = cases[ci].sal;
            if (!d.years) continue;
            double base[16] = { 0 };   // what the seasons he is mine cost without the deal
            for (int k = 0; k < ctl && k < 16; k++) {
                int sv = cases[ci].s_next + k;
                if (arb_years <= 0 || sv < arb_years) base[k] = fmax(sal, min_sal);
                else { int pi = sv - arb_years; if (pi > 3) pi = 3; base[k] = fmax(fmax(sal, min_sal), arb_pct[pi] * fmax(0, own_war(c, step0 + k)) * dpw); }
            }
            int lens[16] = { ctl, ctl + 1, ctl + 2, d.years }, nlen = 4, last = -1, at_c = -1, at_d = -1;
                if (rung) { nlen = 0; for (int y = 2; y <= most; y++) lens[nlen++] = y; }
            for (int li = 0; li < nlen; li++) {
                int y = lens[li]; bool dup = false;
                for (int lj = 0; lj < li; lj++) dup |= lens[lj] == y;
                if (dup || y < 2 || y > 10 || nIT >= MAXI) continue;
                int a = aav_for_years(c->p, league_id, d.aav, d.years, y); if (a < 0) continue;
                Item *it = &IT[nIT++]; memset(it, 0, sizeof *it);
                it->u = cases[ci].u; it->group = group; it->type = IT_EXTEND; it->years = y; it->least = floor_pay; it->aav = (int)fmax(a, fmax(min_sal, floor_pay)); it->ctl = ctl;
                it->from = ctl > HY ? HY : ctl; it->stay = y > HY ? HY : y;
                for (int k = 0; k < y; k++) {
                    double v = it->aav - (k < ctl && k < 16 ? base[k] : 0);
                    if (k < HY) it->cost[k] = (long long)v;
                    else { it->beyond_cost += v; if (k >= ctl) it->beyond_value += fmax(0, own_war(c, step0 + k)) * dpw; }
                }
                last = (int)(it - IT); if (y == (rung ? CB.ladder.usual : ctl + 2)) at_c = last; if (y == (rung ? most : d.years)) at_d = last;
            }
            struct_add(at_c >= 0 ? at_c : last, ST_TOPT, c, my, true, step0, min_sal);
            structs_add(at_d >= 0 ? at_d : last, ST_POPT, c, my, true, step0, min_sal);
            if (last < 0) continue;
        }
        if (npool && foreigner_here(c->p)) for (int q = 0; q < npool; q++) if (U[pool[q].u].pitcher == c->pitcher)
            for (int k = 0; k < pool[q].n && nIT < MAXI; k++) { IT[nIT] = swaps[pool[q].first + k]; IT[nIT++].group = group; }
        // A year at a time is the rule for a man worth his place: letting him go is weighed only for the others. The same is
        // added to each of his deals, so which of them is best does not change: his pay, what the man in his place would get, and a win.
        if (rung && cases[ci].kind == SV_ARB && (worth_of(c->p, c->ovr0, c->pot0) || c->v[c->bslot][0] > repl_of(c->p))) {
            double stays = dpw; for (int i = 0; i < nIT; i++) if (IT[i].group == group && IT[i].type == IT_TENDER) for (int k = 0; k < IT[i].stay; k++) stays += IT[i].cost[k] + min_sal;
            for (int i = 0; i < nIT; i++) if (IT[i].group == group) { IT[i].held = stays; IT[i].beyond_value += stays; }
        }
        StoveInternal *si = &R->in[R->nin++];
        si->position=slot_pos[c->bslot]; si->id = c->id; if (!g_player_name(c->p, si->name, sizeof si->name)) snprintf(si->name, sizeof si->name, "#%d", c->id);
        pos_label(c, si->pos, sizeof si->pos);
        si->age = c->age; si->ovr = c->ovr0; si->pot = c->pot0; si->kind = cases[ci].kind; si->service = cases[ci].s_next;
        si->salary = c->salary; si->dem_years = d.years; si->dem_aav = d.aav;
        case_flag[R->nin - 1] |= (cases[ci].super2 ? 1 : 0) | (cases[ci].qo ? 2 : 0);
        group++;
    }
    int internal_groups = group;
    foreign_limits(X.foreigners); const int *seats = X.foreigners;
    if (seats[0] || seats[1] || seats[2]) for (int u = 0; u < nU; u++) U[u].foreign = U[u].stay > 0 && g_mine(U[u].p) ? foreigner_seated(U[u].p) : foreigner_here(U[u].p);   // on the second team he takes no place
    // Re-signings and extensions at the game's own price: the lowest salary he accepts at that length
    // and structure (CONTRACT_OFFER::compare_contract, as the offer shown later is made), not the
    // model's estimate; a deal no salary buys leaves the plan.
    if (!terms_available()) { snprintf(R->error,sizeof R->error,"계약 제안 가능액을 검증할 수 없어 추천을 중단했어요."); return false; }
    if (terms_available()) {
        int checked = 0, moved = 0, dropped = 0; clock_t tc = clock();
        for (int i = 0; i < nIT; i++) {
            Item *it = &IT[i];
            if (it->type != IT_RESIGN && it->type != IT_EXTEND) continue;
            int old = it->aav, r = game_price(it, &U[it->u], my, true, min_sal);
            if (r > 0 && !foreign_terms(U[it->u].p, it->aav, it->years)) r = 0;   // the league forbids it whatever he says
            checked++;
            if (r <= 0) { it->cost[0] += (long long)1e15; dropped++; }   // never chosen
            else if (it->aav != old) moved++;
        }
        ed_log("stove", "재계약·연장 %d건을 게임 수락 기준으로 다시 매김: 가격 바뀜 %d건 · 어떤 연봉도 안 받는 조건 %d건 (%.2f초)",
               checked, moved, dropped, (double)(clock() - tc) / CLOCKS_PER_SEC);
    }

    // Outside free agents: the best by rating (plus young high-potential players), then the game's
    // asking price for my team.
    {
        typedef struct { uint8_t *p; int key; } FaPick;
        FaPick *fp = calloc(count > 0 ? count : 1, sizeof *fp); int nf = 0;
        if (!fp) { snprintf(R->error, sizeof R->error, "FA 후보 메모리 부족"); return false; }
        int lgid = rd32(lg, LG_ID);
        for (int i = 0; rules.outside && i < count; i++) {
            uint8_t *p = g_player_at(i);
            if (!p || p[0xb8]) continue;
            // only players I can sign now (another club's player about to reach free agency can't be)
            if (!is_free_agent(p) || g_mine(p) || contract_pending(p,my,league_id) || (may_sign_fn && !may_sign_fn(p, lgid))) continue;
            int ovr = g_ovr(p, 0), pot = g_pot(p, 0);
            if (!worth_of(p, ovr, pot)) continue;
            int pos=p[P_POSITION];
            int slot=pos==1 ? (can_start(p) ? SL_SP : SL_RP) : pos-2;
            int need=slot>=0 && slot<SL_N ? (int)fmin(15,fmax(0,lg_slot[slot]-position_grade(&core,slot))) : 0;
            fp[nf++] = (FaPick){ p, need * 2 + valued(p, ovr) * 3 + (prospect_of(p, ovr, pot) ? (pot - ovr) : 0) };
        }
        for (int i = 1; i < nf; i++) { FaPick v = fp[i]; int j = i - 1; while (j >= 0 && fp[j].key < v.key) { fp[j + 1] = fp[j]; j--; } fp[j + 1] = v; }
        int nopt=0;
        int fa_checked = 0, fa_moved = 0, fa_dropped = 0; clock_t fa_t = clock();
        for (int i = 0; i < nf && nopt < 70 && nU < MAXU && nIT + HY <= MAXI; i++) {
            Cand *c = &U[nU];
            if (!fill_cand(c, fp[i].p, HY, step0)) continue;
            if (R->nwatch<256) R->watched[R->nwatch++]=rd32(fp[i].p,P_ID);
            Demand d = demand_of(fp[i].p, my, false);
            {   // compensation: signing a player who turned down a qualifying offer (or a Type A) costs a pick
                int ty = fp[i].p[P_FA_TYPE];
                // what MLB takes: my first-rounder (2012 system, Type A), from 2017 my second-rounder,
                // plus the fifth for a club over the tax line
                bool over_tax = X.tax_rate > 0 && committed[0] > X.tax_line;
                c->pick = (float)((qo_sys && ty == 4 ? (comp == 2 ? pick_value(1, my, league_id, NULL)
                                                      : pick_value(2, my, league_id, NULL) + (over_tax ? pick_value(5, my, league_id, NULL) : 0))
                                 : comp == 1 && ty == 3 ? pick_value(1, my, league_id, NULL) : 0) / dpw);
                if (c->pick > 0) npick_fa++;
            }
            if (c->pitcher) {
                if (fa_pit_logged++ < 40) {
                    int s = c->bslot; WarScale w = ws_slot(s); double v = proj_c(c, s, step0);
                    char nm[96]; if (!g_player_name(c->p, nm, sizeof nm)) snprintf(nm, sizeof nm, "#%d", c->id);
                    ed_log("stove", "FA 투수 %s: %s 레이팅 %.1f(잠재 %.1f, 성적 %+.1f) → 다음 시즌 %.1f · 대체 수준 %.1f · WAR %.2f",
                           nm, s == SL_SP ? "선발" : "불펜", c->o[s], c->pt[s], c->perf, v, w.repl, war_e(w, v, sd_at(&DF, c, step0)));
                }
            }
            if (!d.years || d.aav <= 0 || !terms_available()) continue;
            int first = nIT, lo = 1, hi = HY, most = market_most(&CB, c); if (hi > most) hi = most;   // a long deal is for the best of his kind
            for (int y = lo; y <= hi && nIT < MAXI; y++) {
                Item *it = &IT[nIT]; memset(it, 0, sizeof *it);
                it->u = nU; it->group = group; it->type = IT_SIGN; it->years = y; it->aav = aav_for_years(c->p, league_id, d.aav, d.years, y);
                if (it->aav < 0) continue;   // a length the game's rule could not price
                if (it->aav < min_sal) it->aav = min_sal;
                it->stay = y > HY ? HY : y;
                for (int k = 0; k < HY && k < y; k++) it->cost[k] = it->aav;
                item_beyond(it, c, step0);
                it->beyond_value -= c->pick * dpw;   // the pick I give up
                if (terms_available()) { int old = it->aav, r = game_price(it, c, my, false, min_sal); fa_checked++;
                                if (r <= 0) { fa_dropped++; continue; } if (it->aav != old) fa_moved++; }   // the game's price; none: not a deal
                nIT++;
            }
            if (nIT == first) continue;   // no term accepted by the game
            nopt++;
            c->stay = 0; c->mine = false; group++; nU++;
            // remember the demand on the candidate (salary field is unused for outside players)
            c->salary = d.aav; c->service = d.years;
        }
        if (fa_checked) ed_log("stove", "외부 FA 계약안 %d건을 게임 수락 기준으로 다시 매김: 가격 바뀜 %d건 · 어떤 연봉도 안 받는 조건 %d건 (%.2f초)",
                               fa_checked, fa_moved, fa_dropped, (double)(clock() - fa_t) / CLOCKS_PER_SEC);
        free(fp);
        for (int s=0;s<SL_N;s++) X.need[s]=position_grade(&core,s)<lg_slot[s];
    }

    {
        int n[ST_N] = { 0 }, least = 101, most = 0, thin = 0;
        for (int i = 0; i < nIT; i++) if (option_year(&IT[i])) {
            n[IT[i].st]++;
            if (IT[i].st == ST_TOPT) { if (IT[i].share < least) least = IT[i].share; if (IT[i].share > most) most = IT[i].share; thin += IT[i].buy < terms_buyout(IT[i].aav, 0); }
        }
        ed_log("stove", "옵션을 붙인 계약안: 팀 %d건 (바이아웃 %d~%d%% · 리그 최소 %d%% 미만 %d건) · 선수 %d건 · 베스팅 %d건",
               n[ST_TOPT], n[ST_TOPT] ? least : 0, most, terms_buyout_least(), thin, n[ST_POPT], n[ST_VEST]);
    }
    // ---- search

    RouteWeights route_weights=record_route_weights();
    for (int i=0;i<2;i++) X.market_weight[i]=route_weights.of[i][0];
    X.shortlist=rules.outside;   // foreigners weighed for a place of mine are few already
    X.measured = F->measured_risk;
    if (X.measured) for (int u=0; u<nU; u++) for (int k=0; k<HY; k++) {
        int slot=U[u].bslot;
        double sd=U[u].sd[k]*fabs(war_slope(ws_slot(slot),U[u].v[slot][k]));
        X.risk_sd[u][k]=season_value(sd,X.dpw,X.wk[k],0,k);
    }
    struct {
        uint8_t case_flag[48]; double lg_slot[SL_N];
        char optnote[400]; long long committed[HY];
    } details;
    memcpy(details.case_flag,case_flag,sizeof case_flag);
    memcpy(details.lg_slot,lg_slot,sizeof lg_slot);
    memcpy(details.optnote,optnote,sizeof optnote);
    memcpy(details.committed,committed,sizeof committed);
    *finish=^bool(const PlanJob *job) {
    const uint8_t *best=job->selected;
    const double *wins_best=job->best.wins, *wins_nofa=job->internal.wins;
    const long long *cost_best=job->best.cost;
    double best_score=job->best.score;
    const uint8_t *no_fa=job->no_fa;
    F->slots_left = limit ? X.slots : -1; ndeals = 0;
    for (int i = 0; limit && i < nIT; i++) if (best[i] && IT[i].from == 0 && IT[i].stay > 0 && !U[IT[i].u].stay) F->slots_left--;
    memcpy(F->baseline,job->baseline.wins,sizeof F->baseline);
    memcpy(F->internal,wins_nofa,sizeof F->internal);
    memcpy(F->projected,wins_best,sizeof F->projected);
    F->wins_before = wins_nofa[0]; F->wins_after = wins_best[0];
    for (int i = 0; i < nIT; i++) if (best[i]) {
        if (IT[i].type == IT_SIGN) F->fa_total += IT[i].cost[0];
        else if (IT[i].type == IT_TENDER) F->arb_total += IT[i].cost[0];
        else F->resign_total += IT[i].cost[0];
    }
    F->spendable = X.spend0;

    // ---- explanations
    const Lineup L_best=job->future[0];
    long long room_left = X.room0 - offer_now(best);
    F->offer_room_left = room_left;
    for (int k = 0; k < HY; k++) F->remaining[k] = X.budget - X.reserve - details.committed[k] - cost_best[k];
    R->nsets=0;
    save_contract_set(&job->view,R,best,best,best_score,best_score,cost_best);
    if (memcmp(no_fa,best,MAXI)) {
        save_contract_set(&job->view,R,best,no_fa,best_score,job->internal.score,job->internal.cost);
    }
    // my cases
    for (int g = 0; g < internal_groups; g++) {
        StoveInternal *si = &R->in[g];
        int chosen = -1, swap = -1, middle = -1;   // middle: the option shown when he is let go
        for (int i = 0; i < nIT; i++) if (IT[i].group == g) {
            if (IT[i].type == IT_SIGN) { if (best[i]) swap = i; continue; }
            if (best[i]) chosen = i;
            bool pref = si->kind == SV_ARB ? IT[i].type == IT_TENDER : si->kind == SV_OPT ? IT[i].type == IT_OPTION && !IT[i].resign
                      : IT[i].type == IT_RESIGN && IT[i].years == si->dem_years && IT[i].st == ST_FLAT && !IT[i].later;
            if (middle < 0 || pref) middle = i;
        }
        // the foreigners who could have his place, by what the plan is worth with each
        char rivals[420] = ""; int listed[3], nl = 0;
        for (int r = 0; r < 3; r++) {
            int at = -1; for (int i = 0; i < nIT; i++) if (IT[i].group == g && IT[i].type == IT_SIGN && isfinite(job->terms[i].score)) {
                bool old = false; for (int k = 0; k < nl; k++) old |= listed[k] == IT[i].u;
                if (!old && (at < 0 || job->terms[i].score > job->terms[at].score)) at = i; }
            if (at < 0) break;
            listed[nl++] = IT[at].u; const Cand *c = &U[IT[at].u]; char nm[96]; if (!g_player_name(c->p, nm, sizeof nm)) snprintf(nm, sizeof nm, "#%d", c->id);
            cat(rivals, sizeof rivals, "%s%s (%d세 · 현재 %d · %d년 연 %s · 다음 시즌 %.0f승)", nl > 1 ? ", " : "", nm, c->age, c->ovr0, IT[at].years, money_text(IT[at].aav, money_places), job->terms[at].wins[0]);
        }
        char extra[200] = "";
        const Item *any = middle >= 0 ? &IT[middle] : NULL;
        if (si->kind == SV_ARB) snprintf(extra, sizeof extra, "서비스 %d년 · 연봉조정 대상%s", si->service, details.case_flag[g] & 1 ? " (Super 2)" : "");
        else if (si->kind == SV_OPT) snprintf(extra, sizeof extra, "다음 시즌이 팀 옵션 연도 (시즌이 끝나면 게임이 행사 여부를 물어봐요)");
        else if (si->kind == SV_PRE) snprintf(extra, sizeof extra, "서비스 %d년%s · FA까지 %d시즌", si->service, rules.arbitration ? " · 연봉조정 전" : "", any ? any->ctl : 0);
        else snprintf(extra, sizeof extra, "서비스 %d년 · FA 자격%s", si->service, details.case_flag[g] & 2 ? " · QO 대상" : "");
        if (swap >= 0) {   // his place goes to another foreigner
            const Item *it = &IT[swap], *his = middle >= 0 ? &IT[middle] : NULL; Cand *c = &U[it->u]; double sc = his ? job->terms[middle].score : NAN, wins = isfinite(sc) ? job->terms[middle].wins[0] : NAN;
            char nm[96]; if (!g_player_name(c->p, nm, sizeof nm)) snprintf(nm, sizeof nm, "#%d", c->id);
            int most = job->ceiling[swap], open = it->aav, lo = contract_terms(c->p, my, false, it->years, it->aav, most, min_sal, NULL, si->terms, sizeof si->terms); if (lo > 0) open = lo;
            deal_add((StoveDeal){ .act = DEAL_SIGN, .id = c->id, .years = it->years, .first = open, .most = most, .least = min_sal, .swap = si->id });
            si->keep = false; si->swap = c->id; si->first = open; si->most = most; si->dwins = isfinite(wins) ? wins_best[0] - wins : 0;
            snprintf(si->verdict, sizeof si->verdict, "외인 교체");
            snprintf(si->offer, sizeof si->offer, "%s (%d세 · 현재 %d) %s%d년 연 %s", nm, c->age, c->ovr0, lo > 0 ? "" : "추정 ", it->years, money_text(open, money_places));
            snprintf(si->contract, sizeof si->contract, "%s 영입 %d년 연 %s · 최대 연 %s", nm, it->years, money_text(open, money_places), money_text(most, money_places));
            if (his) snprintf(si->why, sizeof si->why, "%s. 재계약 요구는 %d년 연 %s. ", extra, his->years, money_text(his->aav, money_places)); else snprintf(si->why, sizeof si->why, "%s. 재계약할 수 있는 조건이 없어요. ", extra);
            if (isfinite(sc)) cat(si->why, sizeof si->why, "재계약보다 다음 시즌 %+.1f승, 비용까지 넣은 계획 가치 %s 상당 나아요.", si->dwins, money_move((long long)(best_score - sc), 1));
            else if (his) cat(si->why, sizeof si->why, "재계약은 예산이나 외국인 계약 규정에 맞지 않아요.");
            if (rivals[0]) cat(si->why, sizeof si->why, " 시장 외인 후보: %s.", rivals);
            continue;
        }
        if (chosen >= 0) {
            const Item *it = &IT[chosen];
            uint8_t t[MAXI];
            memcpy(t,job->without[it->group],MAXI);
            const double *wt=job->alternative[it->group].wins; double sc=job->alternative[it->group].score;
            describe_alternative(si->comparison,sizeof si->comparison,best,t,it->u,&L_best,job->replacement[it->group],wt[0],wins_best[0]);
            double marginal = best_score - sc - it->held; si->keep = true; si->dwins = wins_best[0] - wt[0];
            int max_aav = job->ceiling[chosen];
            if (it->held > 0) max_aav = (int)fmax(it->aav, max_aav - it->held / it->years);
            int open = it->aav;
            if (it->type == IT_RESIGN || it->type == IT_EXTEND) {
                Shape sh = item_shape(it, U[it->u].p);
                int lo = contract_terms(U[it->u].p, my, true, it->years, it->aav, max_aav, it->least > min_sal ? it->least : min_sal, it->st ? &sh : NULL, si->terms, sizeof si->terms);
                if (lo > 0) open = lo;
                strlcpy(si->offer, terms_brief(), sizeof si->offer);
                if (!si->offer[0]) snprintf(si->offer, sizeof si->offer, "%d년 연 %s (게임 수락 기준을 읽지 못한 추정)", it->years, money_text(it->aav, money_places));
                if (open > max_aav) snprintf(si->advice, sizeof si->advice, "게임이 받아들이는 최저가 연 %s인데 이 선수 가치로는 연 %s까지가 이득이에요 — 이 조건이면 하지 않는 게 나아요.", money_text(open, money_places), money_text(max_aav, money_places));
                else {
                    int bid=plan_competing_bid(job,chosen,marginal,max_aav);
                    if (bid>open && bid<=max_aav)
                        snprintf(si->advice,sizeof si->advice,"경쟁 시 연 %s까지 우선 인상 · 다른 계약이 그대로일 때 최대 연 %s", money_text(bid, money_places), money_text(max_aav, money_places));
                    else snprintf(si->advice,sizeof si->advice,"다른 계약이 그대로일 때 최대 연 %s", money_text(max_aav, money_places));
                }
            }
            if (it->type == IT_RESIGN || it->type == IT_EXTEND || it->type == IT_TENDER) { si->first = open; si->most = max_aav; }
            else si->first = it->aav;
            {
                StoveDeal deal = { .id = si->id, .years = it->years, .first = open, .most = max_aav, .least = it->least > min_sal ? it->least : min_sal, .ext = true, .shape = item_shape(it, U[it->u].p), .contend = it->type == IT_RESIGN || it->type == IT_EXTEND ? plan_competing_bid(job, chosen, marginal, max_aav) : 0, .why = deal_why(job, it, step0, F->remaining) };
                deal.act = it->type == IT_QO ? DEAL_QO : it->type == IT_TENDER ? DEAL_TENDER : it->type == IT_OPTION ? it->resign ? DEAL_VOID : DEAL_OPTION : DEAL_SIGN;
                if (it->type == IT_TENDER) deal.first = it->won ? it->aav : 0;
                deal_add(deal);
            }
            char optx[260] = "";   // its structure
            struct_note(it, &U[it->u], optx, sizeof optx);
            if (it->type == IT_QO) {
                si->keep = it->qo == 1;
                snprintf(si->verdict, sizeof si->verdict, "퀄리파잉 오퍼");
                if (it->qo == 1) snprintf(si->contract, sizeof si->contract, "1년 %s QO · 수락 예상 (시장 요구 %d년 총 %s)", money_text(it->aav, money_places), si->dem_years, money_text((long long)si->dem_aav * si->dem_years, 1));
                else snprintf(si->contract, sizeof si->contract, "1년 %s QO · 거절 예상 → 보상 지명권 (약 %s 가치)", money_text(it->aav, money_places), money_text((long long)it->beyond_value, 1));
            } else if (it->type == IT_TENDER) {
                if (rules.ladder && it->ask > 0 && max_aav > it->ask) si->most = max_aav = it->ask > it->aav ? it->ask : it->aav;   // the hearing never gives him more than he asks
                snprintf(si->verdict, sizeof si->verdict, "연봉조정 제시");
                snprintf(si->contract, sizeof si->contract, "1년 조정 · 예상 %s (올해 %s) · 조정 전 합의는 %s 이하로", money_text(it->aav, money_places), money_text(si->salary, money_places), money_text(max_aav, money_places));
            } else if (it->type == IT_OPTION && it->resign) {
                snprintf(si->verdict, sizeof si->verdict, "옵션 거절 후 재계약");
                snprintf(si->contract, sizeof si->contract, "바이아웃 %s 지급 → FA가 된 뒤 %d년 연 %s (그의 FA 요구액)에 다시 계약 · 옵션 연봉 %s보다 싸요", money_text(it->buy, money_places), it->years, money_text(it->aav, money_places), money_text(rd32(U[it->u].p, P_SALARY + 4 * (U[it->u].p[P_CONTRACT_YEARS] - 1)), money_places));
            } else if (it->type == IT_OPTION) {
                snprintf(si->verdict, sizeof si->verdict, "팀 옵션 행사");
                snprintf(si->contract, sizeof si->contract, "옵션 연봉 %s · 바이아웃 %s는 거절해도 나가니 실제 추가 부담 %s%s", money_text(it->aav, money_places), money_text(it->buy, money_places), money_text(it->aav - it->buy, money_places), it->years > 1 ? " · 그 뒤 계약도 이어져요" : "");
            } else if (it->type == IT_EXTEND) {
                const char *abc = it->topt ? "C안: 보장 줄이고 FA 연차는 팀 옵션" : it->years <= it->ctl ? (rules.arbitration ? "A안: 연봉조정 연차까지" : "A안: FA 전까지") : rules.arbitration ? "B안: 조정 연차 + FA 연차" : "B안: FA 연차 포함";
                if (it->st && !it->topt) abc = it->years <= it->ctl ? "A안 변형" : "B안 변형";
                snprintf(si->verdict, sizeof si->verdict, "%s", si->kind == SV_PRE && rules.arbitration ? "조정 전 연장" : "연장계약");
                snprintf(si->contract, sizeof si->contract, "%s · %d년 연 %s · 첫 제시 연 %s · 최대 연 %s%s", abc, it->years, money_text(it->aav, money_places), money_text(open, money_places), money_text(max_aav, money_places), optx);
            } else {
                snprintf(si->verdict, sizeof si->verdict, "재계약");
                snprintf(si->contract, sizeof si->contract, "%d년 총 %s (연 %s) · 첫 제시 연 %s · 최대 연 %s%s", it->years, money_text((long long)it->aav * it->years, 1), money_text(it->aav, money_places), money_text(open, money_places), money_text(max_aav, money_places), optx);
                if (it->later) { size_t l = strlen(si->contract);
                    snprintf(si->contract + l, sizeof si->contract - l, " · 그 뒤 해마다 예상 요구액(내년 연 %s 안팎)에 다시 계약하는 경로 기준", money_text(it->later, 1)); }
            }
            if (it->held > 0 && marginal <= 0) snprintf(si->why, sizeof si->why, "%s. 지금은 백업이지만 대체 선수보다 낫거나 더 클 선수라 한 해씩 붙잡아요.", extra);
            else snprintf(si->why, sizeof si->why, "%s. 다음 시즌 팀 %+.1f승, 계획 가치 %s 상당. %s%s",
                     extra, si->dwins, money_move((long long)marginal, 1),
                     si->dem_years ? "" : "게임이 요구액을 주지 않아 추정치로 판단했어요. ",
                     it->type == IT_QO ? (it->qo == 1 ? "시장 요구가 QO와 비슷해 1년 계약으로 붙잡는 쪽이 나아요." : "장기 계약은 부담이고, QO를 거절하면 지명권으로 돌려받아요.") :
                     it->type == IT_EXTEND ? (rules.arbitration ? "연봉조정을 해마다 거치는 것보다 장기 계약이 싸게 먹혀요." : "해마다 갱신하다 FA로 내보내는 것보다 지금 묶는 쪽이 나아요.") :
                     it->type == IT_OPTION ? (it->resign ? "옵션을 행사하는 것보다 거절하고 FA 요구액에 다시 잡는 쪽이 싸요. 리그 FA의 원소속팀 재계약 비율을 보면 남을 가능성이 높아요." : "옵션 연봉에서 바이아웃을 뺀 금액보다 기여가 커요.") :
                     it->type == IT_TENDER ? "조정 연봉이 기여도보다 낮아요." : "요구 조건이 기여도와 예산 안에 들어와요.");
            if (it->type == IT_EXTEND) {   // path by path, against running his years without the deal
                ExtEval e = ext_paths(&U[it->u], it, step0, si->service, arb_years, fa_years, si->salary, min_sal);
                size_t l = strlen(si->why);
                double q = e.n == 4 ? 1 - e.pinj : 1;
                snprintf(si->why + l, sizeof si->why - l, " 대기안(해마다 갱신%s, 그 뒤 시장가) 대비 절감: 성장 성공(%.0f%%) %s · 정상(%.0f%%) %s · 정체(%.0f%%) %s", rules.arbitration ? "·조정" : "",
                         q / 6 * 100, money_move((long long)e.diff[0], 1), q * 2 / 3 * 100, money_move((long long)e.diff[1], 1), q / 6 * 100, money_move((long long)e.diff[2], 1));
                l = strlen(si->why);
                if (e.n == 4) snprintf(si->why + l, sizeof si->why - l, " · 부상(%.0f%%, 첫 시즌 %.0f%% 결장, 복귀 뒤 능력치 평균 -%.1f) %s", e.pinj * 100, e.loss * 100, e.drop, money_move((long long)e.diff[3], 1));
                l = strlen(si->why);
                snprintf(si->why + l, sizeof si->why - l, " · 기대 %s.", money_move((long long)e.ev, 1));
                l = strlen(si->why);
                if (e.diff[2] < 0) snprintf(si->why + l, sizeof si->why - l, " 정체 경로 손실 %s.", money_text((long long)-e.diff[2], 1));
                l = strlen(si->why);
                if (isfinite(e.wait_ev) && e.wait_ev > e.ev && si->offer[0] && open <= max_aav)
                    snprintf(si->advice, sizeof si->advice, "지금 말고 1년 뒤 제안하세요: 성장·부상을 보고 정하는 쪽이 기대 이득이 커요 (%s vs 지금 %s).", money_move((long long)e.wait_ev, 1), money_move((long long)e.ev, 1));
                if (isfinite(e.wait_ev)) snprintf(si->why + l, sizeof si->why - l, " 1년 기다렸다 제안하면 기대 %s (지금 %s) — %s",
                         money_move((long long)e.wait_ev, 1), money_move((long long)e.ev, 1), e.wait_ev > e.ev ? "기다리는 쪽이 나아요: 성장·부상 정보를 보고 정해도 늦지 않아요 (그때 거절할 위험은 계산에 없음)." : "지금 가격을 잠그는 쪽이 나아요.");
                l = strlen(si->why);
                if (isfinite(e.be) && e.be > 0 && e.be < 1 - 2 / 3.0) snprintf(si->why + l, sizeof si->why - l, " 성공 확률이 약 %.1f%% 미만이면 대기안을 다시 보세요.", e.be * 100);
                else if (isfinite(e.be) && e.be <= 0) snprintf(si->why + l, sizeof si->why - l, " 성장하지 않아도 손해가 아니에요.");
                else snprintf(si->why + l, sizeof si->why - l, " 성장 성공에 기대는 계약이에요.");
                if (it->topt) { l = strlen(si->why);
                    snprintf(si->why + l, sizeof si->why - l, " 옵션 행사: 성공 %s · 정상 %s · 정체 %s.", e.exer[0] ? "함" : "안 함", e.exer[1] ? "함" : "안 함", e.exer[2] ? "함" : "안 함"); }
            }
            if (it->type == IT_RESIGN || it->type == IT_EXTEND) {
                char rc[200]; role_check(&U[it->u], it->u, my, true, &L_best, rc, sizeof rc);
                size_t l = strlen(si->why); snprintf(si->why + l, sizeof si->why - l, "%s", rc);
            }
        } else {
            si->keep = false;
            const Item *it = middle >= 0 ? &IT[middle] : NULL;
            snprintf(si->verdict, sizeof si->verdict, "%s", si->kind == SV_ARB ? "논텐더" : si->kind == SV_OPT ? "팀 옵션 거절" : si->kind == SV_PRE ? "연장 보류" : "결별");
            if (!it) { snprintf(si->verdict, sizeof si->verdict, "정보 부족"); snprintf(si->contract, sizeof si->contract, "요구액을 읽지 못했어요"); snprintf(si->why, sizeof si->why, "%s.", extra); continue; }
            if (si->kind == SV_ARB || si->kind == SV_OPT) deal_add((StoveDeal){ .act = si->kind == SV_ARB ? DEAL_CUT : DEAL_VOID, .id = si->id, .ext = true });
            uint8_t t[MAXI]; memcpy(t, best, MAXI);
            for (int i = 0; i < nIT; i++) if (t[i] && IT[i].group == g) t[i] = 0;
            t[middle] = 1;
            const double *wt=job->terms[middle].wins; double sc=job->terms[middle].score;
            si->dwins = isfinite(sc) ? wt[0] - wins_best[0] : 0;
            // who the plan uses instead: an outside signing for the same spot
            char instead[160] = "";
            for (int i = 0; i < nIT && !instead[0]; i++) if (best[i] && IT[i].type == IT_SIGN && U[IT[i].u].bslot == U[it->u].bslot) {
                char nm[96]; if (!g_player_name(U[IT[i].u].p, nm, sizeof nm)) snprintf(nm, sizeof nm, "#%d", U[IT[i].u].id);
                snprintf(instead, sizeof instead, " 그 자리는 계획상 %s (연 %s)가 맡아요.", nm, money_text(IT[i].aav, money_places));
            }
            if (it->type == IT_TENDER && it->ask > 0 && it->won) snprintf(si->contract, sizeof si->contract, "조정 제시 %s 이상이면 청문회 승리 (선수 요구 %s · 게임 기준 %s · 올해 %s)", money_text(it->aav, money_places), money_text(it->ask, money_places), money_text(it->fair, money_places), money_text(si->salary, money_places));
            else if (it->type == IT_TENDER && it->ask > 0) snprintf(si->contract, sizeof si->contract, "청문회는 선수 요구 %s대로 나와요 (제시로는 못 이김 · 게임 기준 %s · 올해 %s)", money_text(it->ask, money_places), money_text(it->fair, money_places), money_text(si->salary, money_places));
            else if (it->type == IT_TENDER) snprintf(si->contract, sizeof si->contract, "예상 조정 연봉 %s (올해 %s)", money_text(it->aav, money_places), money_text(si->salary, money_places));
            else if (it->type == IT_OPTION) snprintf(si->contract, sizeof si->contract, "바이아웃 %s 지급 · 옵션 연봉 %s는 안 냄", money_text(it->buy, money_places), money_text(it->aav, money_places));
            else if (si->kind == SV_PRE) snprintf(si->contract, sizeof si->contract, "지금처럼 해마다 갱신%s (FA까지 %d시즌) · 연장 요구 %d년 연 %s", rules.arbitration ? "·연봉조정" : "", it->ctl, si->dem_years, money_text(si->dem_aav, money_places));
            else snprintf(si->contract, sizeof si->contract, "요구 %d년 연 %s", si->dem_years ? si->dem_years : it->years, money_text(si->dem_aav ? si->dem_aav : it->aav, money_places));
            if (!plan_seats(&job->view, t)) {
                char most[120] = ""; static const char *const kind[3] = { "총", "투수", "타자" };
                for (int j = 0; j < 3; j++) if (seats[j]) cat(most, sizeof most, "%s%s %d명", most[0] ? " · " : "", kind[j], seats[j] < 0 ? 0 : seats[j]);
                snprintf(si->why, sizeof si->why, "%s. 외인 구성(%s) 안에서는 다른 외인을 쓰는 쪽이 나아서 이 자리는 비워요.", extra, most);
            } else if (!isfinite(sc))
                snprintf(si->why, sizeof si->why, "%s. %s · 현재 제안 한도 %s · 첫 시즌 계획 잔액 %s", extra,plan_constraint(&job->view,t), money_text(room_left, money_places), money_text(F->remaining[0], money_places));
            else if (si->kind == SV_PRE) {
                snprintf(si->why, sizeof si->why, "%s. 지금 %d년 연장(%s)을 하면 계획 가치가 %s 상당 줄어요. 더 긴 안과 팀 옵션 안도 계획에서 밀렸어요. FA 전까지는 지금 권리로 운용하는 쪽이 나아요.",
                         extra, it->years, it->years > it->ctl ? "FA 연차 포함" : rules.arbitration ? "연봉조정 연차까지" : "FA 전까지", money_plain((long long)(best_score - sc), 1));
                ExtEval e = ext_paths(&U[it->u], it, step0, si->service, arb_years, fa_years, si->salary, min_sal);
                size_t l = strlen(si->why);
                snprintf(si->why + l, sizeof si->why - l, " %d년 연 %s 기준 경로별 절감: 성공 %s · 정상 %s · 정체 %s",
                         it->years, money_text(it->aav, money_places), money_move((long long)e.diff[0], 1), money_move((long long)e.diff[1], 1), money_move((long long)e.diff[2], 1));
                l = strlen(si->why);
                if (e.n == 4) snprintf(si->why + l, sizeof si->why - l, " · 부상(%.0f%%, 복귀 뒤 능력치 평균 -%.1f) %s", e.pinj * 100, e.drop, money_move((long long)e.diff[3], 1));
                l = strlen(si->why);
                snprintf(si->why + l, sizeof si->why - l, " · 기대 %s.", money_move((long long)e.ev, 1));
                l = strlen(si->why);
                if (isfinite(e.wait_ev)) snprintf(si->why + l, sizeof si->why - l, " 1년 뒤 같은 안을 다시 보면 기대 %s.", money_move((long long)e.wait_ev, 1));
            } else if (it->type == IT_OPTION)
            {
                snprintf(si->why, sizeof si->why, "%s. 행사하면 다음 시즌 팀 %+.1f승이지만, 옵션 연봉에서 바이아웃을 뺀 %s를 쓰면 계획 가치가 %s 상당 줄어요.",
                         extra, si->dwins, money_text(it->aav - it->buy, money_places), money_plain((long long)(best_score - sc), 1));
                size_t l = strlen(si->why);
                if (resign_n) snprintf(si->why + l, sizeof si->why - l, " 거절 뒤 FA 재계약: 리그 FA의 원소속팀 재계약 비율 %.0f%%%s.", resign_q * 100,
                                       resign_q >= 0.5 ? " — 그 길도 계획에서 비교했지만 밀렸어요" : " — 절반이 안 돼 남는다고 보지 않았어요");
                else snprintf(si->why + l, sizeof si->why - l, " 거절 뒤 FA 재계약은 리그 표본이 적어 계산에 넣지 않았어요.");
            }
            else
                snprintf(si->why, sizeof si->why, "%s. 붙잡으면 다음 시즌 팀 %+.1f승이지만 비용을 빼면 계획 가치가 %s 상당 줄어요. %s", extra, si->dwins, money_plain((long long)(best_score - sc), 1),
                         si->dwins < 0.3 ? "대신 뛸 선수가 이미 있어요." : "같은 돈을 다른 곳에 쓰는 쪽이 나아요.");
            if (instead[0] && isfinite(sc)) { size_t l = strlen(si->why); snprintf(si->why + l, sizeof si->why - l, "%s", instead); }
        }
        if (rivals[0]) cat(si->why, sizeof si->why, " 같은 자리를 놓고 비교한 시장 외인: %s.", rivals);
    }
    // outside free agents in the search (chosen first, then by value)
    for (int pass = 0; pass < 2; pass++)
        for (int g = internal_groups; g < group && R->nfa < 40; g++) {
            int chosen = -1, first = -1;
            for (int i = 0; i < nIT; i++) if (IT[i].group == g) { if (first < 0) first = i; if (best[i]) chosen = i; }
            if (first < 0 || (pass == 0) != (chosen >= 0)) continue;
            const Item *it = &IT[chosen >= 0 ? chosen : first];
            Cand *c = &U[it->u];
            StoveFA *fa = &R->fa[R->nfa++];
            fa->position=slot_pos[c->bslot]; fa->id = c->id; if (!g_player_name(c->p, fa->name, sizeof fa->name)) snprintf(fa->name, sizeof fa->name, "#%d", c->id);
            pos_label(c, fa->pos, sizeof fa->pos); fa->age = c->age; fa->ovr = c->ovr0; fa->pot = c->pot0;
            double weight=X.market_weight[c->pitcher];
            if (weight!=1) cat(fa->multi,sizeof fa->multi,"후보 선별 보정 %+.1f%%",100*(weight-1));
            fa->dem_aav = c->salary; fa->dem_years = c->service;
            // Price each alternative with the other signings held fixed.
            for (int j=0; j<nIT; j++) if (IT[j].group==g) {
                uint8_t whatif[MAXI]; memcpy(whatif,best,MAXI);
                if (chosen>=0) whatif[chosen]=0;
                whatif[j]=1;
                double impact=job->terms[j].score-best_score;
                cat(fa->multi,sizeof fa->multi,"%s%d년 연 %s",fa->multi[0] ? " / " : "",IT[j].years, money_text(IT[j].aav, money_places));
                if (j==chosen) cat(fa->multi,sizeof fa->multi," (선택)");
                else if (isfinite(impact)) cat(fa->multi,sizeof fa->multi," (계획 대비 %s)",money_move(impact, 2));
                else cat(fa->multi,sizeof fa->multi," (%s)",plan_constraint(&job->view,whatif));
            }
            if (chosen >= 0) {
                uint8_t t[MAXI];
                memcpy(t,job->without[it->group],MAXI);
                const PlanResult *alt=&job->alternative[it->group];
                const double *wt=alt->wins;
                const long long *costs=alt->cost;
                double sc=alt->score, marginal=best_score-sc;
                save_contract_set(&job->view,R,best,t,best_score,sc,costs);
                describe_alternative(fa->comparison,sizeof fa->comparison,best,t,it->u,&L_best,job->replacement[it->group],wt[0],wins_best[0]);
                fa->chosen = true; fa->dwins = wins_best[0] - wt[0];
                const Lineup L=L_best;
                int slot = c->bslot, pen_rank = -1;
                for (int s = 0; s < 9; s++) if (L.hit[s] == it->u) slot = s;
                for (int j = 0; j < ROT; j++) if (L.sp[j] == it->u) slot = SL_SP;
                for (int j = 0; j < PEN; j++) if (L.rp[j] == it->u) { slot = SL_RP; pen_rank = j; }
                fa->position=slot_pos[slot];
                snprintf(fa->slot, sizeof fa->slot, "%s", slot_kr[slot]);
                int max_aav = job->ceiling[chosen];
                int open = it->aav;
                { Shape sh = item_shape(it, c->p);
                  int lo = contract_terms(c->p, my, false, it->years, it->aav, max_aav, min_sal, it->st ? &sh : NULL, fa->terms, sizeof fa->terms); if (lo > 0) open = lo;
                  strlcpy(fa->offer, terms_brief(), sizeof fa->offer);
                  if (!fa->offer[0]) snprintf(fa->offer, sizeof fa->offer, "%d년 연 %s (게임 수락 기준을 읽지 못한 추정)", it->years, money_text(it->aav, money_places));
                  if (open > max_aav) snprintf(fa->advice, sizeof fa->advice, "게임이 받아들이는 최저가 연 %s인데 이 선수 가치로는 연 %s까지가 이득이에요 — 이 조건이면 하지 않는 게 나아요.", money_text(open, money_places), money_text(max_aav, money_places));
                  else {
                    int bid=plan_competing_bid(job,chosen,marginal,max_aav);
                    if (bid>open && bid<=max_aav)
                        snprintf(fa->advice,sizeof fa->advice,"경쟁 시 연 %s까지 우선 인상 · 다른 계약이 그대로일 때 최대 연 %s", money_text(bid, money_places), money_text(max_aav, money_places));
                    else snprintf(fa->advice,sizeof fa->advice,"다른 계약이 그대로일 때 최대 연 %s", money_text(max_aav, money_places));
                } }
                fa->first = open; fa->most = max_aav; deal_add((StoveDeal){ .act = DEAL_SIGN, .id = fa->id, .years = it->years, .first = open, .most = max_aav, .least = min_sal, .shape = item_shape(it, c->p), .contend = plan_competing_bid(job, chosen, marginal, max_aav), .why = deal_why(job, it, step0, F->remaining) });
                snprintf(fa->verdict, sizeof fa->verdict, "영입 추천");
                snprintf(fa->contract, sizeof fa->contract, "%d년 총 %s (연 %s) · 첫 제시 연 %s · 최대 연 %s",
                         it->years, money_text((long long)it->aav * it->years, 1), money_text(it->aav, money_places), money_text(open, money_places), money_text(max_aav, money_places));
                { char nt[260]; struct_note(it, c, nt, sizeof nt); size_t l = strlen(fa->contract); snprintf(fa->contract + l, sizeof fa->contract - l, "%s", nt); }
                snprintf(fa->why, sizeof fa->why, "%s 자리에 들어가 다음 시즌 팀 %+.1f승 (계획 전체 %.0f승 → %.0f승). 비용을 뺀 계획 가치 %s 상당. "
                         "요구 %d년 연 %s%s.", slot_kr[slot], fa->dwins, F->wins_before, F->wins_after, money_move((long long)marginal, 1),
                         fa->dem_years, money_text(fa->dem_aav, money_places), it->years != fa->dem_years ? " — 기간을 조정하는 쪽이 더 나아요" : "");
                cat(fa->why,sizeof fa->why," 월드시리즈 우승 가능성 추정(차선안 → 추천안) %.1f%% → %.1f%% · 첫해 계획 잔액 %s.",
                    100*plan_title_chance(&X,wt[0]),100*plan_title_chance(&X,job->best.wins[0]), money_text(F->remaining[0], money_places));
                if (c->pick > 0) { size_t l = strlen(fa->why); snprintf(fa->why + l, sizeof fa->why - l, " 보상 지명권을 내줘야 해요 (약 %s 가치, 계산에 포함).", money_text((long long)(c->pick * dpw), 1)); }
                if (pen_rank >= 0) { size_t l = strlen(fa->why); snprintf(fa->why + l, sizeof fa->why - l, " 불펜 %d번째 투수로 들어가요 (리그 팀들의 그 순번 출전 비중 %.2f).", pen_rank + 1, pen_lev[pen_rank]); }
                { char rc[200]; role_check(c, it->u, my, false, &L, rc, sizeof rc); size_t l = strlen(fa->why); snprintf(fa->why + l, sizeof fa->why - l, "%s", rc); }
            } else {
                // best option of this player added to the plan
                double bestg = -INFINITY; int bi = first; bool afford = false;
                for (int i = 0; i < nIT; i++) if (IT[i].group == g) {
                    double sc=job->terms[i].score;
                    if (isfinite(sc)) afford = true;
                    if (sc - best_score > bestg) { bestg = sc - best_score; bi = i; }
                }
                const Item *bt = &IT[bi];
                snprintf(fa->slot, sizeof fa->slot, "%s", slot_kr[c->bslot]);
                snprintf(fa->contract, sizeof fa->contract, "요구 %d년 연 %s", fa->dem_years, money_text(fa->dem_aav, money_places));
                if (!afford) {
                    uint8_t t[MAXI]; memcpy(t, best, MAXI); t[bi] = 1; const double *wt=job->terms[bi].wins;
                    fa->dwins = wt[0] - wins_best[0];
                    snprintf(fa->verdict, sizeof fa->verdict, "%s",plan_constraint(&job->view,t));
                    snprintf(fa->why, sizeof fa->why, "추가 시 %+.1f승 · 필요 %s · 현재 제안 한도 %s · 첫 시즌 계획 잔액 %s",fa->dwins, money_text(bt->aav, money_places), money_text(room_left, money_places), money_text(F->remaining[0], money_places));
                } else {
                    const double *wt=job->terms[bi].wins;
                    fa->dwins = wt[0] - wins_best[0];
                    snprintf(fa->verdict, sizeof fa->verdict, "%s", fa->dwins > 0 ? "후순위" : "비추천");
                    snprintf(fa->why, sizeof fa->why, "%s 기준으로 더하면 다음 시즌 %+.1f승이지만 비용을 빼면 계획 가치가 %s 상당 줄어요. %s",
                             slot_kr[c->bslot], fa->dwins, money_plain((long long)-bestg, 1),
                             fa->dwins < 0.3 ? "지금 로스터보다 크게 낫지 않아요." : "추천 선수들이 같은 돈으로 더 많이 채워요.");
                    cat(fa->why,sizeof fa->why," 월드시리즈 우승 가능성 추정(현재 계획 → 추가 영입) %.1f%% → %.1f%%.",
                        100*plan_title_chance(&X,wins_best[0]),100*plan_title_chance(&X,job->terms[bi].wins[0]));
                    if (c->pick > 0) { size_t l = strlen(fa->why); snprintf(fa->why + l, sizeof fa->why - l, " 영입하면 보상 지명권을 잃어요 (약 %s 가치).", money_text((long long)(c->pick * dpw), 1)); }
                }
                StoveDeal pass = { .act = DEAL_PASS, .id = fa->id, .years = bt->years, .first = bt->aav, .why = { .gain = afford ? bestg : NAN, .room = X.room0 } }; strlcpy(pass.why.note, fa->verdict, sizeof pass.why.note);
                for (int k = 0; k < PLAN_YEARS; k++) { pass.why.wins[k] = (float)(job->terms[bi].wins[k] - job->best.wins[k]); pass.why.war[k] = (float)own_war(c, step0 + k); pass.why.left[k] = F->remaining[k]; }
                deal_add(pass);
            }
        }

    // ---- needs: the plan with my own decisions only, against the league's average team
    {
        const Lineup L=job->own,A=L_best;
        const Lineup *future=job->future;
        for (int s = 0; s < SL_N; s++) {
            StoveNeed *nd = &R->need[R->nneed++];
            nd->position=slot_pos[s];
            snprintf(nd->slot, sizeof nd->slot, "%s", slot_kr[s]);
            double mine, after; int who = -1, who_after = -1;
            if (s < 9) { mine = L.hv[s]; who = L.hit[s]; after = A.hv[s]; who_after = A.hit[s]; }
            else if (s == SL_SP) { mine = after = 0; for (int j = 0; j < ROT; j++) { mine += L.spv[j]; after += A.spv[j]; } mine /= ROT; after /= ROT; }
            else { mine = after = 0; for (int j = 0; j < PEN; j++) { mine += L.rpv[j]; after += A.rpv[j]; } mine /= PEN; after /= PEN; }
            for (int k=0;k<HY;k++) nd->outlook[k]=position_grade(&future[k],s);
            nd->mine = mine; nd->league = details.lg_slot[s]; nd->gap = details.lg_slot[s] - mine; nd->mine_after = after;
            nd->level = nd->gap >= 6 ? 3 : nd->gap >= 3 ? 2 : nd->gap > 0.5 ? 1 : 0;
            if (s >= 9) {
                const int *arr = s == SL_SP ? L.sp : L.rp; int cnt = s == SL_SP ? ROT : PEN, empty = 0;
                for (int j = 0; j < cnt; j++) if (arr[j] < 0) empty++;
                snprintf(nd->who, sizeof nd->who, empty ? "%d명 평균 (빈자리 %d)" : "%d명 평균", cnt, empty);
                // the newcomer in this group, if any
                nd->after[0] = 0;
                const int *aa = s == SL_SP ? A.sp : A.rp;
                for (int j = 0; j < cnt; j++) if (aa[j] >= base_u) {
                    char nm[96]; if (g_player_name(U[aa[j]].p, nm, sizeof nm)) {
                        size_t l = strlen(nd->after); snprintf(nd->after + l, sizeof nd->after - l, "%s%s", l ? ", " : "", nm);
                    }
                }
            } else {
                if (who < 0 || !g_player_name(U[who].p, nd->who, sizeof nd->who)) snprintf(nd->who, sizeof nd->who, "빈자리");
                if (who_after >= base_u && who_after != who) { if (!g_player_name(U[who_after].p, nd->after, sizeof nd->after)) nd->after[0] = 0; }
            }
        }
    }

    F->spendable = X.spend0;
    long long used = cost_best[0];
    snprintf(R->summary, sizeof R->summary,
             "%s. 제안 한도 %s · 추천 제안액 %s. 계약 반영 후 %s %s, 계획 잔액 %s. "
             "예상 승수 %.0f승 → %.0f승 (리그 평균 %.0f승, 포스트시즌 경계 약 %.0f승). 리그 FA 시장 1WAR ≈ %s.",
             F->stance, money_text(X.room0>0 ? X.room0 : 0, 1), money_text(offer_now(best), 1), money_text(llabs(used), 1),
             used<0 ? "절감" : "추가 지출", money_text(X.spend0-used, 1),
             F->wins_before, F->wins_after, F->wins_league, F->playoff_line, money_text((long long)dpw, money_places));
    {   // the spread around the plan's wins: every regular's rating uncertainty plus a season's luck
        int ids[MAXU + MAXI], n = 0;
        for (int u = 0; u < nU; u++) if (U[u].stay > 0) ids[n++] = u;
        for (int i = 0; i < nIT; i++) if (best[i] && IT[i].from == 0 && IT[i].stay > 0) ids[n++] = IT[i].u;
        Lineup A; assign(U, ids, n, 0, &A);
        Lineup future[HY]; future[0]=A;
        for (int k=1;k<HY;k++) {
            n=0;
            for (int u=0;u<nU;u++) if (U[u].stay>k) ids[n++]=u;
            for (int i=0;i<nIT;i++) if (best[i] && IT[i].from<=k && IT[i].stay>k) ids[n++]=IT[i].u;
            assign(U,ids,n,k,&future[k]);
        }
        double var = 0, sc = X.G / war_games;
        for (int s = 0; s < 9; s++) if (A.hit[s] >= 0) var += pow(war_slope(WS_HIT, A.hv[s]) * U[A.hit[s]].sd[0], 2);
        for (int j = 0; j < ROT; j++) if (A.sp[j] >= 0) var += pow(war_slope(WS_SP, A.spv[j]) * U[A.sp[j]].sd[0], 2);
        for (int j = 0; j < PEN; j++) if (A.rp[j] >= 0) var += pow(pen_lev[j] * war_slope(WS_RP, A.rpv[j]) * U[A.rp[j]].sd[0], 2);
        double pw = fmin(fmax(F->wins_after / X.G, 0), 1), sd = sqrt(var * sc * sc + X.G * pw * (1 - pw));   // ratings + a season's chance
        double pp = ncdf((F->wins_after - X.line) / sd);
        int hurt = 0; for (int u = 0; u < nU; u++) if (U[u].mine && U[u].inj > 0 && U[u].avail0 < 0.999) hurt++;
        size_t l = strlen(R->summary);
        l += snprintf(R->summary + l, sizeof R->summary - l, " 예상 승수는 한 값이 아니에요: 80%% 범위 %.0f~%.0f승, 포스트시즌 진출 확률 약 %.0f%%.",
                      F->wins_after - 1.28 * sd, F->wins_after + 1.28 * sd, pp * 100);
        if (hurt && l < sizeof R->summary) l += snprintf(R->summary + l, sizeof R->summary - l, " 개막 뒤까지 부상인 선수 %d명은 빠지는 기간만큼 덜 계산했어요.", hurt);
        if (X.tax_rate > 0 && l < sizeof R->summary)
            l += snprintf(R->summary + l, sizeof R->summary - l, " 사치세 기준 %s (초과분의 %.0f%%) — 추천대로면 %s.", money_text(X.tax_line, 1), X.tax_rate * 100,
                          details.committed[0] + used > X.tax_line ? "기준을 넘어요" : "기준 아래예요");
        if (qo_sys && l < sizeof R->summary)
            l += snprintf(R->summary + l, sizeof R->summary - l, " 퀄리파잉 오퍼 %s%s · 보상 FA %d명은 영입 시 지명권 비용 포함.", money_text(qo, money_places), comp == 2 ? " (1라운드 보상)" : " (2017년 이후 방식)", npick_fa);
        else if (rules.outside && comp == 1 && l < sizeof R->summary)
            l += snprintf(R->summary + l, sizeof R->summary - l, " A/B 보상 방식: A등급 FA %d명은 영입 시 지명권 비용 포함.", npick_fa);
        if (details.optnote[0] && l < sizeof R->summary)
            l += snprintf(R->summary + l, sizeof R->summary - l, " 옵트아웃 가능성: %s (확률만큼 묶인 돈에서 뺐어요).", details.optnote);
        if (PR.ok && l < sizeof R->summary) snprintf(R->summary + l, sizeof R->summary - l, " %d 시즌 성적을 레이팅에 섞었어요.", PR.season);
    }
    if (rules.outside && TO.seasons) {   // bullpen signings against how often clubs here bring relievers in
        int nrp = 0; for (int i = 0; i < nIT; i++) if (best[i] && IT[i].type == IT_SIGN && U[IT[i].u].bslot == SL_RP) nrp++;
        size_t l = strlen(R->summary);
        if (l < sizeof R->summary)
            snprintf(R->summary + l, sizeof R->summary - l, " 불펜 영입: 리그 팀들은 한 시즌에 다른 팀 불펜 투수를 평균 %.1f명(최다 %d명) 데려와요 · 이번 계획 %d명.",
                     TO.rp_mean, TO.rp_max, nrp);
    }
    // Under the reserve clause nobody of mine reaches free agency: what is to decide is whom to keep when his contract ends.
    if (fa_years <= 0 && lg[LG_RESERVE]) {
        typedef struct { Cand c; double now, later; } Held; Held *h = calloc((size_t)count, sizeof *h); int n = 0;
        for (int i = 0; h && i < count; i++) {
            uint8_t *p = g_player_at(i); if (!p || p[P_DELETED] || !p[P_HAS_CONTRACT] || seasons_left(p) > 0 || !g_mine(p) || !fill_cand(&h[n].c, p, HY, step0) || n >= MAXU) continue;
            bool active = false; for (int j = 0; j < nact; j++) active |= active_ids[j] == h[n].c.id;
            h[n].now = own_war(&h[n].c, step0); for (int k = 1; k < HY; k++) h[n].later += own_war(&h[n].c, step0 + k) / (HY - 1);
            if (active || worth_of(p, h[n].c.ovr0, h[n].c.pot0)) n++; else h[n] = (Held){ 0 };
        }
        if (h) qsort_b(h, (size_t)n, sizeof *h, ^int(const void *a, const void *b) { double x = fmax(((const Held *)a)->now, ((const Held *)a)->later), y = fmax(((const Held *)b)->now, ((const Held *)b)->later); return (x < y) - (x > y); });
        for (int i = 0; i < n && R->nin < (int)(sizeof R->in / sizeof *R->in); i++) {
            const Cand *c = &h[i].c; StoveInternal *si = &R->in[R->nin++]; memset(si, 0, sizeof *si);
            si->id = c->id; si->position = slot_pos[c->bslot]; if (!g_player_name(c->p, si->name, sizeof si->name)) snprintf(si->name, sizeof si->name, "#%d", c->id);
            pos_label(c, si->pos, sizeof si->pos); si->age = c->age; si->ovr = c->ovr0; si->pot = c->pot0; si->kind = SV_KEEP; si->service = c->service; si->salary = c->salary;
            double pay = fmax(min_sal, c->salary), worth = h[i].now * dpw, future = h[i].later * dpw; si->dwins = h[i].now; si->first = (int)pay; si->most = (int)fmax(0, worth);
            bool good = worth >= pay, better = future >= pay; si->keep = good || better;
            strlcpy(si->verdict, good && better ? "보류권 유지" : better ? "키우며 보유" : good ? "올해 쓰고 트레이드" : "방출 검토", sizeof si->verdict);
            snprintf(si->contract, sizeof si->contract, "보류 조항이라 계약이 끝나도 우리 선수예요. 올해 연봉 %s", money_text(c->salary, money_places));
            snprintf(si->why, sizeof si->why, "올해 가치는 %s, 그 뒤 %d시즌 평균 가치는 %s이에요. %s", money_text(worth, money_places), HY - 1, money_text(future, money_places),
                     good && better ? "올해도 앞으로도 연봉보다 가치가 커요." : better ? "지금은 연봉만큼 못 해도 앞으로 가치가 커져요." : good ? "올해는 도움이 되지만 곧 연봉만큼 못 할 선수라 가치가 있을 때 보내는 편이 나아요." : "올해도 앞으로도 연봉만큼의 가치가 없어요.");
        }
        free(h);
    }
    // each player's development clock, in his explanation
    for (int i = 0; i < R->nin + R->nfa; i++) {
        int id = i < R->nin ? R->in[i].id : R->fa[i - R->nin].id;
        char *why = i < R->nin ? R->in[i].why : R->fa[i - R->nin].why; size_t cap = sizeof R->in[0].why;
        uint8_t *p = id > 0 ? g_player(id) : NULL; if (!p) continue;
        Cand held; const Cand *c = NULL; for (int u = 0; u < nU; u++) if (U[u].id == id) { c = &U[u]; break; }
        if (!c && fill_cand(&held, p, HY, step0)) c = &held;
        if (c && c->o[c->bslot] >= 0) {
            int s = c->bslot; WarScale w = ws_slot(s);
            double v = proj_c(c, s, step0), sd = sd_at(&DF, c, step0);
            size_t l = strlen(why);
            l += snprintf(why + l, cap - l, " [다음 시즌 예상 %.1f WAR, 80%% 범위 %.1f~%.1f]", war_e(w, v, sd),
                          war_of(w, fmax(w.repl, v - 1.28 * sd)), war_of(w, fmax(w.repl, v + 1.28 * sd)));
            if (fabs(c->glove[s]) >= 0.5 && l < cap) l += snprintf(why + l, cap - l, " [수비: 종합에 덜 담긴 몫 %+.1f]", c->glove[s]);
            if (!c->sample && fabs(c->perf) >= 0.5 && l < cap) l += snprintf(why + l, cap - l, " [신경망: 세부 능력치와 지난 활약으로 레이팅보다 %+.1f 평가]", c->perf);
            if (c->sample && fabs(c->perf) >= 0.5 && l < cap)
                l += snprintf(why + l, cap - l, " [%d–%d 성적 반영 %+.1f (%s %d)]", PR.season - 1, PR.season, c->perf, c->pitcher ? "이닝" : "타석", c->sample);
            if (c->inj > 0 && l < cap) {
                if (c->inj >= 1000) l += snprintf(why + l, cap - l, " [선수 생명이 끝난 부상]");
                else l += snprintf(why + l, cap - l, " [현재 부상 잔여 %d일 → 다음 시즌 %.0f%% 출전]", c->inj, avail_in(c, 0) * 100);
            }
        }
        Dev d = dev_of(p); if (!d.known) continue;
        size_t l = strlen(why); if (l >= cap) continue;
        snprintf(why + l, cap - l, " [성장 수치: %d세까지 성장 · 속도 %.1f배 · %d세부터 노화]", (int)d.dev_age, d.spd, (int)d.aging_age);
    }

    if (pre) {   // the plan is for the season about to start, not the one after
        char lab[24]; snprintf(lab, sizeof lab, "%d 시즌", plan_year);
        relabel(R->summary, lab);
        for (int i = 0; i < R->nin; i++) relabel(R->in[i].why, lab);
        for (int i = 0; i < R->nfa; i++) relabel(R->fa[i].why, lab);
    }
    R->seconds=(clock_gettime_nsec_np(CLOCK_MONOTONIC)-start_ns)/1e9;
    ed_log("stove", "분석 %.2f초 · 선수 %d명 · 선택지 %d개 · 내부 %d건 · FA %d명", R->seconds, nU, nIT, R->nin, R->nfa);
    return true;
    };
    return true;
}

// ---- trades -------------------------------------------------------------------------------

static double TS0;   // aging steps from now to season k=0 (under stove_lock)
// Salary owed in season k (0 = the rest of this one, already scaled by f): the contract, then
// team control (arbitration at a share of his market value, before that his current salary).
static double season_cost(const Cand *c, int k, double f, int arb_years, int svc_add, double dpw, int min_sal) {
    const uint8_t *p = c->p;
    if (k == 0) return c->salary * f;
    int left = seasons_left(p), cur = p[P_SALARY_YEAR];
    if (k <= left) { int v = g_contract_salary(p, cur + k); return v > 0 && v < 2000000000 ? v : c->salary; }
    int s = p[P_SERVICE] + svc_add + (k - 1);   // service in season k (svc_add = 1: k=0 is the current slot)
    int first = arb_years - (c->super2 ? 1 : 0);   // Super 2: arbitration a year early, four times
    if (arb_years > 0 && s >= first) {
        int i = s - first; if (i > 3) i = 3;
        return fmax(fmax(c->salary, min_sal), arb_pct[i] * fmax(0, own_war(c, TS0 + k)) * dpw);
    }
    return fmax(c->salary, min_sal);
}
// Seasons after this one the player is under team control (contract or service time).
static int control_after(const Cand *c, int fa_years, int svc_add) {
    int left = seasons_left(c->p);
    return seasons_held(c->p[P_SERVICE] + svc_add, fa_years, left, 10);
}

// Scratch for one trade evaluation, allocated by stove_trade_eval and freed right after.
enum { TU = 300 };
typedef struct { Cand T[TU]; uint8_t side[TU], keep[TU]; int stay[TU], total[TU]; float vs[TU][SL_N][HY], sds[TU][HY]; } TradeScratch;
static TradeScratch *TSC;
// What I pay a player in season k: the season's cost less what other clubs pay of his contract
// (PLAYER_CONTRACT::reduce_by_retained with the share his old club keeps; earlier deals' retention
// stays with it). Arbitration and pre-arbitration seasons are not retained.
enum { TEAM_SECONDARY = 0x2dc0, LG_SECONDARY_MAX = 0x24c };
static double pay_of(const Cand *c, int k, double f, int arb_years, int svc_add, double dpw, int min_sal, int keep) {
    double v = season_cost(c, k, f, arb_years, svc_add, dpw, min_sal);
    if (!reduce_fn || k > seasons_left(c->p) || v <= 0) return v;
    double sal = k == 0 ? c->salary : v; if (sal <= 0 || sal > 2e9) return v;
    double r = reduce_fn(c->p + PB, (int)sal, (uint8_t)(keep < 0 ? 0 : keep > 100 ? 100 : keep));
    return retain_rule(v, sal, r, option_slot(c->p, k) >= 0);
}
// Without free agency a man is his club's for as long as it wants him: his seasons past the horizon run as far as the draft looks (prospects_locked), at its yearly discount
// and with its bound on the doubt; the club lets him go once no season left is worth its pay.
static bool HELD; enum { HELD_AGE = 40 };
static double late_share(int k) { return HELD && k >= HY ? pow(1.05, HY - 1 - k) : 1; }
static double late_sd(const Cand *c, int k) { double sd = sd_at(&DF, c, TS0 + k), kind = c->pitcher ? PR.psd : PR.hsd; return HELD && PR.ok && kind > 0 ? fmin(sd, kind) : sd; }
static double late_war(const Cand *c, int k) { int s = c->bslot; return HELD ? c->o[s] > 0 ? war_e(ws_slot(s), proj_c(c, s, TS0 + k), late_sd(c, k)) : 0 : own_war(c, TS0 + k); }
static int held_seasons(const Cand *c, double f, int arb_years, int svc_add, double dpw, int min_sal) {
    double worth[PATH_YEARS], pay[PATH_YEARS]; int n = 0, least = 1 + seasons_left(c->p); if (least > PATH_YEARS) least = PATH_YEARS;
    for (; n < PATH_YEARS && c->age + n <= HELD_AGE; n++) { worth[n] = (n < HY ? own_war(c, TS0 + n) : late_war(c, n)) * dpw; pay[n] = pay_of(c, n, f, arb_years, svc_add, dpw, min_sal, 0); }
    return seasons_kept(worth, pay, n, least);
}
// E[(strike - his value)+] in a season `steps` ahead: what a contract costs in the seasons he is worth
// less than his pay, the part a club could get rid of by trading him (no-trade clause: it cannot).
static double put_at(const Cand *c, double steps, double strike, double dpw) {
    int s = c->bslot; if (strike <= 0) return 0;
    if (c->o[s] <= 0) return strike;
    double mu = proj_c(c, s, steps), sd = sd_at(&DF, c, steps);
    WarScale w = ws_slot(s); double e = 0;
    for (int i = -60; i <= 60; i++) { double z = i / 15.0, v = war_of(w, fmax(mu + sd * z, w.repl)) * dpw; e += fmax(0, strike - v) * npdf(z) / 15.0; }
    return e;
}
// Where the other club sits against mine: 1 same division, 2 same sub-league, 0 neither or unknown.
static int rival_of(const uint8_t *lg, int my, int other) {
    int nsub = rd32(lg, LG_NSUBS); uint8_t **subs = rdptr(lg, LG_SUBS);
    for (int si = 0; subs && si < nsub && si < 16; si++) {
        uint8_t *sub = subs[si]; if (!sub) continue;
        int nd = rd32(sub, SUB_NDIVS); uint8_t **divs = rdptr(sub, SUB_DIVS); if (!divs || nd <= 0 || nd > 16) continue;
        int dm = -1, dov = -1;
        for (int d = 0; d < nd; d++) {
            uint8_t *dv = divs[d]; if (!dv) continue;
            const int *b = rdptr(dv, DIV_TEAMS), *e = rdptr(dv, DIV_TEAMS + 8);
            for (const int *t = b; b && e && e - b < 64 && t < e; t++) { if (*t == my) dm = d; if (*t == other) dov = d; }
        }
        if (dm >= 0 && dov >= 0) return dm == dov ? 1 : 2;
        if (dm >= 0 || dov >= 0) return 0;
    }
    return 0;
}
static bool on_secondary(const uint8_t *team, int id) {
    for (int i = 0; team && i < 200; i++) if (rd32(team, TEAM_SECONDARY + i * 4) == id) return true;
    return false;
}
// Scenario draws: xorshift64*, Box-Muller.
static bool trade_eval_locked(const TradeAssets *A, TradeEval *E,TradeProjection *projection) {
    const int *in_ids = A->in_ids, *out_ids = A->out_ids; int nin = A->nin, nout = A->nout;
    uint8_t *db = g_solo_db(); int my = g_my_team(); uint8_t *team = db ? g_team(my) : NULL;
    if (!team) return false;
    int league_id = rd32(team, TEAM_LEAGUE);
    uint8_t *lg = g_league(league_id);
    if (!lg) return false;
    int fa_years = (uint16_t)rd16(lg, LG_FA_YEARS), arb_years = (uint16_t)rd16(lg, LG_ARB_YEARS);
    if (!(arb_years > 0 && (fa_years == 0 || arb_years < fa_years))) arb_years = 0;
    int year, month, day; g_date(&year, &month, &day);
    TradePhilosophy ph; trade_philosophy(&ph);
    if (A->stance >= TP_CONTEND && A->stance <= TP_REBUILD) ph.kind = A->stance;
    E->stance = ph.kind;
    double G = (uint16_t)rd16(lg, LG_GAMES); if (G < 20 || G > 200) G = 162;
    ClubFunds funds=g_club_funds(team);
    if (!funds.valid) return false;
    long long payroll=funds.payroll,budget=funds.budget;
    double remaining = G - ph.games; if (remaining < 0) remaining = 0;
    bool pre = before_season(ph.games, month), in_season = !pre && remaining > 0;
    if (pre) remaining = G;                     // the coming season, whole: last year's record does not count
    double f = pre ? 1 : in_season ? remaining / G : 0;
    // injuries: before the season, days to its opening day; during it, the part of what is left he misses
    inj_season = season_days(lg, year, month, day, pre ? 0 : ph.games, G);
    SeasonPlan sp = plan_now();
    if (pre) { inj_offset = days_to_opening(lg, year, month, day, sp.plan); inj_rest = 0; }
    else { inj_offset = days_to_opening(lg, year, month, day, sp.plan) - 365; inj_rest = (int)fmax(1, f * inj_season); }
    Calib cal; bool cal_ok = calib_today(league_id, fa_years, &cal);
    if (!cal_ok) { inj_rest = 0; return false; }
    double dpw = cal.dpw; E->dpw = dpw; E->season_share = f;
    { int s0 = sp.last_done; if (!INJ.ok || INJ.league != league_id || INJ.s0 != s0) inj_setup(league_id, s0, inj_season); }
    int svc_add = 1;                            // season k=0 is the current contract slot in both cases
    TS0 = pre ? 0.5 : 0;                        // ratings a half year on for the coming season
    double w[HY]; for (int k = 0; k < HY; k++) w[k] = 1;
    const double mw = 1; HELD = fa_years <= 0;
    pick_setup(league_id, fa_years, dpw, cal.min_sal);
    bool over = !pre && !in_season, steered = false; double learned[HY]; if (pre || over) clubs_note(league_id, fa_years, sp.plan, pre, G);   // the season that is over weighs nothing; the ones ahead start with the next
    if (!(A->stance >= TP_CONTEND && A->stance <= TP_REBUILD)) steered = steerlog_weights(league_id, over ? sp.plan : pre ? sp.plan : g_league_season(league_id), my, in_season ? ph.wins : 0, in_season ? ph.games : 0, in_season ? (int)G : 0, learned);
    if (steered && over) { for (int k = HY - 1; k > 0; k--) learned[k] = learned[k - 1]; learned[0] = 0; }
    double picks_in = 0, picks_out = 0, psd[2 * TA_MAXK]; int npk = 0, unknown = 0, assets = 0;
    for (int j = 0; j < A->npin; j++) { double v; picks_in += pick_value(A->pin[j].round, A->pin[j].team, league_id, &v); psd[npk++] = sqrt(v); assets++; unknown += pick_rounds < 1; }
    for (int j = 0; j < A->npout; j++) { double v; picks_out += pick_value(A->pout[j].round, A->pout[j].team, league_id, &v); psd[npk++] = -sqrt(v); assets++; unknown += pick_rounds < 1; }
    long long tax_line; double tax_rate; tax_setup(lg, league_id, &tax_line, &tax_rate);
    bool optouts = lg[LG_OPT_OUTS];

    // my organisation (active roster, useful players, prospects, everyone I would send) + newcomers
    Cand *T = TSC->T; uint8_t *side = TSC->side, *keep = TSC->keep;   // side: 0 stays, 1 leaves, 2 arrives
    int *stay = TSC->stay, *total = TSC->total;
    int nT = 0, active[ACTIVE_MAX], nact = 0;
    for (int i = 0; i < ACTIVE_MAX; i++) { int id = rd32(team, TEAM_ACTIVE + i * 4); if (id > 0) active[nact++] = id; }
    int count = g_player_count();
    bool ok = true;
    for (int i = 0; i < count && nT < TU - TA_MAXP; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || p[0xb8] || !g_mine(p)) continue;
        int id = rd32(p, P_ID); bool act = false; int out = -1;
        for (int j = 0; j < nact; j++) if (active[j] == id) { act = true; break; }
        for (int j = 0; j < nout; j++) if (out_ids[j] == id) { out = j; break; }
        if (!act && out < 0) {
            int o = g_ovr(p, 0), pt = g_pot(p, 0);
            if (!worth_of(p, o, pt)) continue;
        }
        if (!fill_cand(&T[nT], p, HY, TS0)) { if (out >= 0) { ok = false; break; } continue; }
        side[nT] = out >= 0 ? 1 : 0; keep[nT] = out >= 0 ? A->out_keep[out] : 0; nT++;
    }
    for (int j = 0; ok && j < nout; j++) {   // everyone I send must be in my organisation
        bool found = false; for (int i = 0; i < nT; i++) if (side[i] == 1 && T[i].id == out_ids[j]) { found = true; break; }
        if (!found) ok = false;
    }
    for (int j = 0; ok && j < nin && nT < TU; j++) {
        uint8_t *p = in_ids[j] > 0 ? g_player(in_ids[j]) : NULL;
        if (!p || !fill_cand(&T[nT], p, HY, TS0)) { ok = false; break; }
        side[nT] = 2; keep[nT] = A->in_keep[j]; nT++;
    }
    inj_rest = 0;
    if (!ok) return false;
    char notes[500] = ""; size_t nl = 0;
    double qo_val[TU], optp[TU];
    for (int i = 0; i < nT; i++) {
        Cand *c = &T[i];
        c->super2 = arb_years > 0 && super2_fn(lg, c->id, 0);
        int a = HELD ? held_seasons(c, f, arb_years, svc_add, dpw, cal.min_sal) - 1 : control_after(c, fa_years, svc_add); stay[i] = 1 + (a < HY - 1 ? a : HY - 1); total[i] = 1 + a;
        // opt-out: a likely one ends his time with me at that point
        int kc; double P = opt_out_p(c, 0, TS0, dpw, optouts, &kc); optp[i] = P;
        if (P > 0.5 && kc >= 1) { if (stay[i] > kc) stay[i] = kc; if (total[i] > kc) total[i] = kc; }
        // an expiring player who would turn down a qualifying offer brings a pick, if he spends the whole
        // season with the club that holds the right (newcomers in season do not carry it over)
        qo_val[i] = a == 0 && (side[i] != 2 || pre) ? qo_comp_value(lg, c, my, TS0 + 1, dpw) : 0;
        if (side[i] == 0) continue;
        assets++;
        if (side[i] == 1 && c->p[PB + PC_NO_TRADE]) E->ntc_out++;
        if (side[i] == 2 && c->p[PB + PC_NO_TRADE]) E->ntc_in++;
        if (side[i] == 2 && c->inj > 0) E->inj_in++;
        if (sizeof notes - nl < 80) continue;
        char nm[64]; if (!g_player_name(c->p, nm, sizeof nm)) snprintf(nm, sizeof nm, "#%d", c->id);
        if (c->inj > 0) nl += snprintf(notes + nl, sizeof notes - nl, c->inj >= 1000 ? " %s: 선수 생명이 끝난 부상." : " %s: 부상 잔여 %d일.", nm, c->inj);
        if (P >= 0.2 && nl < sizeof notes) nl += snprintf(notes + nl, sizeof notes - nl, " %s: %d시즌 뒤 옵트아웃 확률 %.0f%%.", nm, kc, P * 100);
        if (qo_val[i] > 0 && nl < sizeof notes) nl += snprintf(notes + nl, sizeof notes - nl, " %s: 시즌 뒤 QO 보상 지명권 (약 %s).", nm, money_text(qo_val[i], 1));
        if (c->super2 && nl < sizeof notes) nl += snprintf(notes + nl, sizeof notes - nl, " %s: Super 2 (연봉조정 1년 빠름).", nm);
        if (keep[i] && nl < sizeof notes) nl += snprintf(notes + nl, sizeof notes - nl, " %s: 연봉 %d%% %s.", nm, keep[i], side[i] == 2 ? "상대 구단 보조" : "내가 계속 부담");
    }
    E->coverage = assets ? 1 - (double)unknown / assets : 1;
    // the luxury tax on a season's payroll (season 0: today's payroll changed by the trade's share of it)
    #define TAX(base, k) (tax_rate > 0 ? tax_rate * fmax(0, (base) - tax_line) : 0)
    double sal_in = 0, sal_out = 0;
    for (int i = 0; i < nT; i++) {
        if (side[i] == 2) sal_in += pay_of(&T[i], 0, 1, arb_years, svc_add, dpw, cal.min_sal, keep[i]);
        else if (side[i] == 1) sal_out += T[i].salary - (pay_of(&T[i], 0, 1, arb_years, svc_add, dpw, cal.min_sal, 0) - pay_of(&T[i], 0, 1, arb_years, svc_add, dpw, cal.min_sal, keep[i]));
    }

    // three rosters: before (no newcomers), after (without the players I send), and neither (for each
    // side's value); pass 0 as projected, passes 1 and 2 at the stress paths (the players I get 1.28 sd
    // worse and those I send 1.28 sd better, then the other way), each roster re-optimised
    double tot[3], wins0[3], wins1[3], over_base[HY] = { 0 }, gstress[3] = { 0 }; bool over_after = false;
    double sw[3][HY] = { { 0 } }, rate[3][HY] = { { 0 } }, warw[3][HY] = { { 0 } }, after[3] = { 0 }, mon[3][HY] = { { 0 } };
    for (int pass = 0; pass < 3; pass++) {
        if (pass > 0) for (int i = 0; i < nT; i++) {
            if (side[i] == 0) continue;
            double z = (side[i] == 2) == (pass == 1) ? -1.28 : 1.28;
            for (int k = 0; k < HY; k++) {
                TSC->sds[i][k] = T[i].sd[k];
                for (int s = 0; s < SL_N; s++) { TSC->vs[i][s][k] = T[i].v[s][k]; if (T[i].v[s][k] >= 0) T[i].v[s][k] = (float)fmax(0, T[i].v[s][k] + z * T[i].sd[k]); }
                T[i].sd[k] = 0;
            }
        }
        double ptot[3] = { 0 };
        for (int which = 0; which < (pass ? 2 : 3); which++) {
            double val = 0, money = 0; int ids[TU];
            #define IN_ROSTER(i) (which == 0 ? side[i] != 2 : which == 1 ? side[i] != 1 : side[i] == 0)
            for (int k = 0; k < HY; k++) {
                int n = 0; double c = 0;
                for (int i = 0; i < nT; i++) {
                    if (which == 1 && side[i] == 1 && stay[i] > k)   // salary I keep paying for a player I sent
                        c += pay_of(&T[i], k, f, arb_years, svc_add, dpw, cal.min_sal, 0) - pay_of(&T[i], k, f, arb_years, svc_add, dpw, cal.min_sal, keep[i]);
                    if (!IN_ROSTER(i) || stay[i] <= k) continue;
                    ids[n++] = i; c += pay_of(&T[i], k, f, arb_years, svc_add, dpw, cal.min_sal, which == 1 && side[i] == 2 ? keep[i] : 0);
                }
                double war = assign(T, ids, n, k, NULL), wins, m0 = money;
                if (!pass) { warw[which][k] = war; rate[which][k] = G / 2 + (war - cal.lgwar) * G / war_games; }
                if (k == 0) {
                    wins = (pre ? 0 : ph.wins) + (0.5 + (war - cal.lgwar) / war_games) * remaining;
                    if (f > 0) sw[which][0] = dpw * (war_games / G) * (wins - G / 2);
                    if (!pass) wins0[which] = wins;
                    double base = payroll + (which == 0 ? 0 : which == 1 ? (sal_in - sal_out) * f : -sal_out * f);
                    money += mw * TAX(base, 0);
                } else {
                    wins = G / 2 + (war - cal.lgwar) * G / war_games;
                    sw[which][k] = dpw * (war_games / G) * (wins - G / 2);
                    if (k == 1 && !pass) wins1[which] = wins;
                    money += mw * TAX(c, k);
                    if (!pass && which == 1 && c > budget && c > over_base[k]) over_after = true;   // past the budget there is no money
                }
                money += mw * c;
                if (!pass) { mon[which][k] = money - m0; if (which < 2) E->pay[which][k] = c / (k == 0 && f > 0 ? f : 1); }
                if (!pass && which == 0) over_base[k] = c;
            }
            // seasons after the horizon: each player's own value against his salary; picks for expiring players
            for (int i = 0; i < nT; i++) {
                if (!IN_ROSTER(i)) continue;
                val += qo_val[i];
                for (int k = HY; k < total[i]; k++) {   // past the horizon at face value, as in the plan
                    if (!pass) after[which] += fmax(0, late_war(&T[i], k)) * dpw * late_share(k);
                    money += mw * late_share(k) * pay_of(&T[i], k, f, arb_years, svc_add, dpw, cal.min_sal, which == 1 && side[i] == 2 ? keep[i] : 0);
                }
                if (which == 1 && side[i] == 1)
                    for (int k = HY; k < total[i]; k++)
                        money += mw * late_share(k) * (pay_of(&T[i], k, f, arb_years, svc_add, dpw, cal.min_sal, 0) - pay_of(&T[i], k, f, arb_years, svc_add, dpw, cal.min_sal, keep[i]));
            }
            #undef IN_ROSTER
            if (!pass) tot[which] = val - money;
            else {   // the stance weights of pass 0; past the horizon unchanged by the stress
                ptot[which] = val - money + after[which];
                for (int k = 0; k < HY; k++) ptot[which] += w[k] * sw[which][k];
            }
        }
        if (pass == 0) {
            // the stance's season weights from my roster before the trade: rebuild counts a season by how
            // much of its gap to the playoff line the roster has closed by then (nothing this season);
            // win-now by how much of today's team is still there; balanced every season alike
            double line0 = playoff_line(lg, my, G, !in_season);
            for (int k = 0; k < HY; k++) {
                if (steered) w[k] = learned[k];
                else if (ph.kind == TP_REBUILD)
                    w[k] = k == 0 ? 0 : rate[0][0] >= line0 ? 1 : fmin(1, fmax(0, (rate[0][k] - rate[0][0]) / (line0 - rate[0][0])));
                else if (ph.kind == TP_CONTEND) w[k] = k == 0 || warw[0][0] <= 0 ? 1 : fmin(1, fmax(0, warw[0][k] / warw[0][0]));
                else w[k] = 1;
                E->w[k] = w[k];
            }
            for (int which = 0; which < 3; which++) {
                tot[which] += after[which];
                for (int k = 0; k < HY; k++) tot[which] += w[k] * sw[which][k];
            }
            if (projection) {
                _Static_assert(TU<=TRADE_POOL,"trade projection capacity");
                projection->count=nT;
                projection->model=lineup_model();
                for (int i=0;i<nT;i++) {
                    projection->players[i]=T[i]; projection->players[i].p=NULL;
                    projection->side[i]=side[i]; projection->stay[i]=stay[i];
                }
                for (int k=0;k<HY;k++) {
                    projection->original[k]=warw[1][k]-warw[0][k];
                    projection->price[k]=w[k]*dpw;
                }
            }
            for (int k = 0; k < HY; k++) E->yearly[k] = (w[k] * (sw[1][k] - sw[0][k]) - (mon[1][k] - mon[0][k])) / dpw;
        } else {
            gstress[pass] = ptot[1] - ptot[0];
            for (int i = 0; i < nT; i++) {
                if (side[i] == 0) continue;
                for (int k = 0; k < HY; k++) { T[i].sd[k] = TSC->sds[i][k]; for (int s = 0; s < SL_N; s++) T[i].v[s][k] = TSC->vs[i][s][k]; }
            }
        }
    }
    #undef TAX
    E->wins_now[0] = wins0[0]; E->wins_now[1] = wins0[1]; E->wins_next[0] = wins1[0]; E->wins_next[1] = wins1[1];
    double gain = tot[1] - tot[0] + picks_in - picks_out + mw * (double)(A->cash_in - A->cash_out);
    // re-trade room (spec 06): an incoming no-trade clause keeps me from moving his salary in the
    // seasons he is worth less than it (counted, as for the clause in a contract I offer); a long
    // deal without one only shows the same figure
    for (int i = 0; i < nT; i++) {
        if (side[i] != 2) continue;
        double cst = 0;
        for (int k = 1; k < (HELD ? fmin(total[i], 1 + seasons_left(T[i].p)) : total[i]); k++) cst += put_at(&T[i], TS0 + k, pay_of(&T[i], k, f, arb_years, svc_add, dpw, cal.min_sal, keep[i]), dpw);
        if (T[i].p[PB + PC_NO_TRADE]) E->retrade_cost += cst; else E->retrade_info += cst;
    }
    gain -= E->retrade_cost;
    E->gain = gain; E->gain_war = gain / dpw; E->over_budget = over_after;
    E->value_out = tot[0] - tot[2] + picks_out + mw * (double)A->cash_out;   // what I give up
    E->value_in = tot[1] - tot[2] + picks_in + mw * (double)A->cash_in - E->retrade_cost;   // what I get
    // retained salary each way over the players' years
    for (int i = 0; i < nT; i++) if (side[i] && keep[i]) for (int k = 0; k < total[i]; k++) {
        double r = pay_of(&T[i], k, f, arb_years, svc_add, dpw, cal.min_sal, 0) - pay_of(&T[i], k, f, arb_years, svc_add, dpw, cal.min_sal, keep[i]);
        if (side[i] == 1) E->retained_out += r; else E->retained_in += r;
    }

    // each moved player's own contract surplus, and his path for the scenarios: the seasons he is with
    // me inside the horizon (stance weight) and those past it (face value), his rating spread, and his
    // chance of losing a season (the league's rate, his own record weighted in)
    Path paths[2 * TA_MAXP]; int np = 0; double sep_bad = 0, sep_good = 0;
    for (int i = 0; i < nT && np < 2 * TA_MAXP; i++) {
        if (side[i] == 0) continue;
        const Cand *c = &T[i]; Path *P = &paths[np++]; memset(P, 0, sizeof *P); P->idx = i;
        P->ws = !c->pitcher ? WS_HIT : c->bslot == SL_SP ? WS_SP : WS_RP;
        P->sign = side[i] == 2 ? 1 : -1; P->q = inj_p(c->p); P->drop = P->q > 0 ? inj_drop(c->p) : 0;
        if (P->q > 0 && !c->pitcher && own_slot(c) == c->bslot) { double alt = other_pt(c, c->bslot); if (alt > 0) P->drop += injury_position_cost(inj_lose(c->p), c->pt[c->bslot], alt); }
        double sur = 0;
        for (int k = 0; k < total[i]; k++) {
            double share = k == 0 ? f : 1;
            sur += late_share(k) * (fmax(0, k < HY ? own_war(c, TS0 + k) : late_war(c, k)) * dpw * share - pay_of(c, k, f, arb_years, svc_add, dpw, cal.min_sal, side[i] == 2 ? keep[i] : 0));
            bool inside = k < stay[i] && k < HY;
            if (!(inside || k >= HY) || P->n >= PATH_YEARS || share <= 0) continue;
            double v = inside ? c->v[c->bslot][k] : proj_c(c, c->bslot, TS0 + k);
            if (v < 0) continue;
            P->v[P->n] = v; P->sd[P->n] = inside ? c->sd[k] : late_sd(c, k);
            P->k[P->n] = k; P->inside[P->n] = inside;
            P->wt[P->n] = (inside ? w[k] : late_share(k)) * share * dpw; P->n++;
        }
        if (side[i] == 2) E->surplus_in += sur; else E->surplus_out += sur;
        // the stress paths inside the horizon, per player (no roster interaction)
        double zb = side[i] == 2 ? -1.28 : 1.28;
        sep_bad += path_val(P, zb, NULL, 0, true); sep_good += path_val(P, -zb, NULL, 0, true);
        if (side[i] == 1 && c->age <= 25 && c->pot0 > c->ovr0) E->star_out += -path_val(P, 1.28, NULL, 0, false) / dpw;
    }
    E->gap_bad = (gstress[1] - (tot[1] - tot[0]) - sep_bad) / dpw;
    E->gap_good = (gstress[2] - (tot[1] - tot[0]) - sep_good) / dpw;
    LineupModel model = lineup_model();
    trade_scenarios(&model, A, E, T, side, stay, nT, TSC->vs, paths, np,
                    psd, npk, w, dpw, gain, f, INJ.ok ? INJ.loss : 0);
    // the chance of the postseason in the season that counts (this one in season, else the next)
    double line = playoff_line(lg, my, G, !in_season);
    E->playoff[0] = E->playoff[1] = E->playoff_rival = -1;
    if (line > 0) {
        double left = in_season || pre ? remaining : G;
        for (int x = 0; x < 2; x++) {
            double wv = in_season || pre ? wins0[x] : wins1[x], pr = fmin(0.95, fmax(0.05, wv / G));
            double sd = sqrt(fmax(1, left * pr * (1 - pr)));
            E->playoff[x] = 1 - ncdf((line + 0.5 - wv) / sd);
        }
        // the other club in my race: it gains about what I give up (the same players on its roster)
        int pt = A->partner;
        E->rival = pt > 0 ? rival_of(lg, my, pt) : 0;
        if (E->rival && pt < TEAM_IDS && team_pct[pt] >= 0) {
            bool now = in_season || pre;
            double dw = now ? wins0[0] - wins0[1] : wins1[0] - wins1[1], keep_pct = team_pct[pt];
            team_pct[pt] = (float)fmin(1, fmax(0, keep_pct + dw / fmax(1, left)));
            double line2 = playoff_line(lg, my, G, !in_season);
            team_pct[pt] = (float)keep_pct;
            double wv = now ? wins0[1] : wins1[1], pr = fmin(0.95, fmax(0.05, wv / G)), sd = sqrt(fmax(1, left * pr * (1 - pr)));
            E->playoff_rival = 1 - ncdf((line2 + 0.5 - wv) / sd);
        }
    }
    double *projected=(in_season || pre) ? wins0 : wins1;
    ClubField field=league_field(league_id,G,line,dpw,budget);
    ClubPolicy trade_policy=club_policy(&field,budget,funds.room,G,line,projected[0],E->playoff[0]);
    E->reserve_rate=trade_policy.reserve_rate;
    E->downside=trade_policy.downside;
    E->flexibility=trade_policy.flexibility;
    E->strength=trade_policy.strength;
    E->contention=trade_policy.contention;
    for (int x=0;x<2;x++)
        E->title[x]=fmax(0,E->playoff[x])*october_series(G,line,projected[x]);
    E->title_value=trade_opportunity(trade_policy,E->title[0],E->title[1],E->playoff[0],
        E->playoff_rival>=0 ? E->playoff_rival : E->playoff[1],projected[1]-projected[0]);
    if (in_season && A->nin>0)
        E->title_value+=bridge_credit(G,wins1[0],wins1[1],wins0[1]-wins0[0]);
    // the 40-man roster: mine, less those I send who are on it, plus newcomers on their club's
    if (secnr_fn && parent_lg_fn) {
        uint8_t *plg = parent_lg_fn(db, league_id);
        int lim = plg ? (uint16_t)rd16(plg, LG_SECONDARY_MAX) : 0, now = secnr_fn(team), after40 = now;
        for (int i = 0; i < nT; i++) {
            if (side[i] == 1 && on_secondary(team, T[i].id)) after40--;
            if (side[i] == 2 && on_secondary(g_team(rd32(T[i].p, P_TEAM)), T[i].id)) after40++;
        }
        E->r40[0] = now; E->r40[1] = after40; E->r40[2] = lim;
    }
    // roster, type and rule notes (spec 05, 06, 10): display, not in Δ unless said
    char *n2 = E->notes2; size_t l2 = 0; const size_t c2 = sizeof E->notes2;
    #define N2(...) do { if (l2 < c2) l2 += snprintf(n2 + l2, c2 - l2, __VA_ARGS__); } while (0)
    {   // required positions this season: players at replacement level or better there, before and after
        static const int need[3] = { SL_C, SL_SS, SL_CF }; static const char *const nk[3] = { "포수", "유격수", "중견수" };
        for (int q = 0; q < 3; q++) {
            int sl = need[q];
            for (int x = 0; x < 2; x++) {
                int n = 0;
                for (int i = 0; i < nT; i++) if ((x == 0 ? side[i] != 2 : side[i] != 1) && stay[i] > 0 && T[i].v[sl][0] >= WS_HIT.repl) n++;
                E->depth[q][x] = n;
            }
            if (E->depth[q][1] < E->depth[q][0] && E->depth[q][1] <= 1)
                N2(" %s 가능 선수 %d명 → %d명%s.", nk[q], E->depth[q][0], E->depth[q][1], E->depth[q][1] ? " (백업 없음)" : " (주전도 없음)");
        }
    }
    if (rule5_fn) {   // Rule 5: useful players the game counts eligible today and not on a 40-man roster
        for (int x = 0; x < 2; x++) {
            int n = 0;
            for (int i = 0; i < nT; i++) {
                if (x == 0 ? side[i] == 2 : side[i] == 1) continue;
                const uint8_t *own = side[i] == 2 ? g_team(rd32(T[i].p, P_TEAM)) : team;
                if (rule5_fn(T[i].p) && !on_secondary(own, T[i].id)) n++;
            }
            E->r5[x] = n;
        }
        if (E->r40[2] > 0) { E->r5_room[0] = E->r40[2] - E->r40[0]; E->r5_room[1] = E->r40[2] - E->r40[1]; }
        if (E->r5[1] != E->r5[0] || (E->r40[2] > 0 && E->r5[1] > E->r5_room[1]))
            N2(" Rule 5 보호 대상(게임 판정) %d명 → %d명, 40인 빈자리 %d → %d.", E->r5[0], E->r5[1], E->r5_room[0], E->r5_room[1]);
    }
    if (in_season) {   // postseason roster: the game flags my organisation's players once it is set
        int flagged = 0, act = 0;
        for (int i = 0; i < nT; i++) if (side[i] != 2) { bool a = false; for (int j = 0; j < nact; j++) if (active[j] == T[i].id) { a = true; break; } if (a) { act++; flagged += T[i].p[P_POST_SET] != 0; } }
        E->post_locked = act && flagged * 2 > act;
        if (E->post_locked) {
            for (int i = 0; i < nT; i++) if (side[i] == 2 && !T[i].p[P_POST_OK]) E->post_inelig++;
            N2(" 포스트시즌 명단이 정해진 뒤예요: 받는 선수 중 %d명은 게임 표시상 포스트시즌 출전 불가 (추정).", E->post_inelig);
        }
    }
    {   // prospects of mine an incoming player would keep off his position in the coming seasons
        int shown = 0;
        for (int j = 0; j < nT && shown < 2; j++) {
            if (side[j] != 2) continue;
            int sl = T[j].bslot; WarScale ws = ws_slot(sl);
            for (int i = 0; i < nT && shown < 2; i++) {
                if (side[i] != 0 || T[i].bslot != sl || T[i].age > 25 || T[i].pot0 <= T[i].ovr0) continue;
                int blocked = 0;
                for (int k = 1; k < HY; k++) if (stay[j] > k && T[i].v[sl][k] >= ws.repl && T[j].v[sl][k] > T[i].v[sl][k]) blocked++;
                if (!blocked) continue;
                char a[64], b[64];
                if (!g_player_name(T[j].p, a, sizeof a)) snprintf(a, sizeof a, "#%d", T[j].id);
                if (!g_player_name(T[i].p, b, sizeof b)) snprintf(b, sizeof b, "#%d", T[i].id);
                N2(" %s가 유망주 %s의 자리를 %d시즌 막아요 (그 시즌 %s가 준비됐다는 예상).", a, b, blocked, b); shown++;
            }
        }
    }
    {   // the deal's type (spec 10)
        int pros = 0; double dump = 0, sal_net = 0;
        for (int i = 0; i < nT; i++) {
            if (side[i] == 2 && total[i] == 1 && in_season) E->ttype |= TT_RENTAL;
            if (side[i] == 2 && (optp[i] >= 0.2 || T[i].p[P_OPT_TYPE] || T[i].p[P_OPT_TYPE + 1])) E->ttype |= TT_OPTION;
            if (side[i] == 1 && T[i].age <= 25 && T[i].pot0 > T[i].ovr0) {
                pros++;
                int k = HY - 1; double sd = T[i].sd[k], v = T[i].v[T[i].bslot][k];
                if (sd > 0 && v >= 0) E->star_p = fmax(E->star_p, 1 - ncdf((T[i].pot0 - v) / sd));
            }
            for (int k = 0; k < total[i] && side[i]; k++) sal_net += (side[i] == 1 ? 1 : -1) * pay_of(&T[i], k, f, arb_years, svc_add, dpw, cal.min_sal, side[i] == 2 ? keep[i] : 0);
        }
        if (pros >= 2) E->ttype |= TT_PROSPECTS;
        if (E->surplus_out < 0 && sal_net > 0) { E->ttype |= TT_DUMP; dump = -E->surplus_out; E->dump_saved = dump; }
        if (!E->ttype && nin && nout) E->ttype |= TT_DEPTH;
        if (E->ttype) {
            N2(" 유형:");
            for (int b = 0; b < TT_N; b++) if (E->ttype >> b & 1) N2(" %s", tt_kr[b]);
            N2(".");
        }
        if (E->ttype & TT_RENTAL) N2(" 임대: 시즌 뒤 떠나는 선수라 이번 시즌 몫과 QO 보상만 남아요.");
        if (E->ttype & TT_PROSPECTS) N2(" 유망주 묶음: 보내는 유망주가 잠재력까지 클 확률 최대 %.0f%%.", E->star_p * 100);
        if (E->ttype & TT_DUMP) N2(" 연봉 정리: 보내는 계약이 가치보다 %s 비싸요 (그만큼 덜어냄).", money_text(dump, 1));
        if (E->ttype & TT_OPTION) N2(" 옵션·옵트아웃: 받는 선수의 계약 선택권이 계산에 들어갔어요.");
        if (ph.kind == TP_REBUILD && in_season) {   // a veteran I sell can get hurt while I wait for a better offer
            for (int i = 0; i < nT; i++) if (side[i] == 1 && !(T[i].age <= 25 && T[i].pot0 > T[i].ovr0)) E->rebuild_risk = fmax(E->rebuild_risk, inj_p(T[i].p) * f);
            if (E->rebuild_risk > 0) N2(" 리빌딩: 이 거래를 미루면 남은 시즌 안에 보내는 베테랑이 시즌 절반 이상 다칠 확률 최대 %.0f%%.", E->rebuild_risk * 100);
        }
    }
    if (E->retrade_cost > 0) N2(" 받는 선수 거부권: 부진할 때 연봉을 넘길 수 없는 비용 %s을 이득에서 뺐어요.", money_text(E->retrade_cost, 1));
    if (E->retrade_info > 0) N2(" 받는 계약이 부진 시 넘기기 어려운 몫 %s (거부권 없음, 표시만).", money_text(E->retrade_info, 1));
    {   // option buyouts of retained players: who pays them is not in the trade
        for (int i = 0; i < nT; i++) {
            if (!side[i] || !keep[i]) continue;
            for (int k = 0; k < total[i]; k++) {
                int sl = option_slot(T[i].p, k); if (sl < 0) continue;
                double b = rd32(T[i].p, P_BUYOUT + 4 * sl); if (b <= 0) continue;
                if (side[i] == 2) { E->buyout_lo += b * (100 - keep[i]) / 100.0; E->buyout_hi += b; }
                else E->buyout_hi += b * keep[i] / 100.0;
            }
        }
        if (E->buyout_hi > 0) N2(" 보조 선수 옵션 바이아웃: 누가 내는지 거래에 없어 내 몫 %s~%s (옵션 해는 보조 없이 계산).", money_text(E->buyout_lo, 1), money_text(E->buyout_hi, 1));
    }
    #undef N2
    size_t l = snprintf(E->why, sizeof E->why,
             "%s이번 시즌 %.1f승 → %.1f승, 다음 시즌 %.1f승 → %.1f승. 받는 쪽 가치 %s · 주는 쪽 %s (선수 계약 잉여가치 받는 쪽 %s · 주는 쪽 %s) → 기준 경로 순이득 %+.1f WAR 상당 (%s, 1WAR ≈ %s). "
             "기조 %s: 시즌 가중치 %.2f/%.2f/%.2f/%.2f/%.2f.",
             pre ? "개막 전이라 다가오는 시즌 전체로 계산해요 (첫 승수는 그 시즌). " : in_season ? "" : "정규시즌이 끝나 이번 시즌 몫은 없어요. ",
             E->wins_now[0], E->wins_now[1], E->wins_next[0], E->wins_next[1], money_text(E->value_in, 1), money_text(E->value_out, 1),
             money_text(E->surplus_in, 1), money_text(E->surplus_out, 1), E->gain_war, money_move(gain, 1), money_text(dpw, 1),
             steered ? "구단 운영 신경망" : ph.kind == TP_REBUILD ? "리빌딩" : ph.kind == TP_CONTEND ? "윈나우" : "균형", w[0], w[1], w[2], w[3], w[4]);
    if (picks_in + picks_out > 0 && l < sizeof E->why) l += snprintf(E->why + l, sizeof E->why - l, " 지명권 받는 쪽 %s · 주는 쪽 %s (리그 최근 드래프트 성과 기준).", money_text(picks_in, 1), money_text(picks_out, 1));
    if (pick_rounds < 1 && npk && l < sizeof E->why) l += snprintf(E->why + l, sizeof E->why - l, " 리그 드래프트 기록이 없어 지명권 가치를 모름.");
    if (over_after && l < sizeof E->why) l += snprintf(E->why + l, sizeof E->why - l, " 이후 시즌 페이롤이 구단 예산을 넘어요.");
    if (tax_rate > 0 && l < sizeof E->why) l += snprintf(E->why + l, sizeof E->why - l, " 사치세 기준 %s 반영 (현재 페이롤 %s).", money_text(tax_line, 1), money_text(payroll, 1));
    if (notes[0] && l < sizeof E->why) snprintf(E->why + l, sizeof E->why - l, "%s", notes);
    return true;
}
bool stove_trade_eval(const TradeAssets *a, TradeEval *e) {
    return stove_trade_projection(a,e,NULL);
}
bool stove_trade_projection(const TradeAssets *a, TradeEval *e,TradeProjection *projection) {
    memset(e, 0, sizeof *e);
    if (!feature_state(F_STOVE)->ok || !a || a->nin > TA_MAXP || a->nout > TA_MAXP || a->npin > TA_MAXK || a->npout > TA_MAXK) return false;
    pthread_mutex_lock(&stove_lock); calibration_epoch++;
    TSC = calloc(1, sizeof *TSC);
    Dice dice; dice_hold(&dice, (uint32_t)g_my_team());
    bool ok = TSC && trade_eval_locked(a, e,projection);
    dice_give(&dice);
    free(TSC); TSC = NULL;
    pthread_mutex_unlock(&stove_lock);
    return ok;
}

// ---- the coming season with the roster I have now (off-season stance) ----------------------
static bool calib_today(int league_id, int fa_years, Calib *out) {
    rules_tick();   // the texts that follow write money as this league pays it
    static Calib cal; static int cal_key = -1;
    int key = dev_day();
    static int last_league,last_fa; static const void *last_db;
    // Invalidate within a game day on changes to the active pool, ratings,
    // salary or service. The calibration also supplies all other roster tools.
    uint8_t *db=g_solo_db();
    uint8_t *league=db ? g_league(league_id) : NULL;
    if (!league) return false;
    uint64_t leagueKey=1469598103934665603ULL;
    static uint64_t lastLeagueKey;
    int games=(uint16_t)rd16(league,LG_GAMES);
    if (games<20 || games>200) games=162;
    leagueKey=(leagueKey^games)*1099511628211ULL;
    leagueKey=(leagueKey^g_league_season(league_id))*1099511628211ULL;
    int teams=rd32(db,DB_TEAM_COUNT);
    for (int t=1;t<=teams;t++) {
        uint8_t *club=g_team(t);
        if (!club || rd32(club,TEAM_LEAGUE)!=league_id) continue;
        leagueKey=(leagueKey^t)*1099511628211ULL;
        for (int j=0;j<ACTIVE_MAX;j++) {
            int id=rd32(club,TEAM_ACTIVE+j*4);
            if (id<=0) continue;
            uint8_t *p=g_player(id);
            if (!p) return false;
            leagueKey=(leagueKey^id)*1099511628211ULL;
            leagueKey=(leagueKey^rd16(p,P_AGE))*1099511628211ULL;
            if (inj_left_fn) leagueKey=(leagueKey^inj_left_fn(p,NULL))*1099511628211ULL;
            leagueKey=(leagueKey^g_salary_now(p))*1099511628211ULL;
            leagueKey=(leagueKey^rd32(p,P_SERVICE))*1099511628211ULL;
            leagueKey=(leagueKey^p[P_POSITION]^((uint64_t)p[P_ROLE]<<8)^((uint64_t)p[P_STAMINA]<<16))*1099511628211ULL;
            for (int k=0;k<57;k++) {
                int rating=rating_defs[k].wide ? rd16(p,rating_defs[k].off) : p[rating_defs[k].off];
                leagueKey=(leagueKey^rating)*1099511628211ULL;
            }
        }
    }
    // The league benchmark uses today's availability over one full season.
    // Caller-specific horizons and offer budgets only affect the club's plan.
    if (lastLeagueKey!=leagueKey || key!=cal_key || last_league!=league_id || last_db!=db || last_fa!=fa_years) {
        int offset=inj_offset,rest=inj_rest;
        double length=inj_season;
        inj_offset=inj_rest=0;
        inj_season=186.0*games/162;
        cal_key=-1;
        PR.key=-1;
        bool calibrated=calibrate(league_id,fa_years,&cal);
        inj_offset=offset; inj_rest=rest; inj_season=length;
        if (!calibrated) return false;
        lastLeagueKey=leagueKey; cal_key=key; last_league=league_id; last_db=db; last_fa=fa_years;
    }
    *out = cal; return true;
}
static bool projected_locked(double *wins, double *games) {
    double c_wins,c_games;
    uint8_t *db = g_solo_db(); int my = g_my_team(); uint8_t *team = db ? g_team(my) : NULL;
    if (!team) return false;
    int league_id = rd32(team, TEAM_LEAGUE);
    uint8_t *lg = g_league(league_id);
    if (!lg) return false;
    int fa_years = (uint16_t)rd16(lg, LG_FA_YEARS);
    double G = (uint16_t)rd16(lg, LG_GAMES); if (G < 20 || G > 200) G = 162;
    int yy, mm, dd; g_date(&yy, &mm, &dd);
    inj_offset = days_to_opening(lg, yy, mm, dd, plan_now().plan); inj_rest = 0;   // the coming season
    Calib cal; if (!calib_today(league_id, fa_years, &cal)) return false;
    bool pre = before_season(1, mm);           // contract slots already on the coming season?
    enum { PU = 300 };
    Cand *P = calloc(PU, sizeof *P); if (!P) return false;
    int ids[PU], n = 0, count = g_player_count();
    for (int i = 0; i < count && n < PU; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || p[0xb8] || !p[P_HAS_CONTRACT] || !g_mine(p)) continue;   // signed for the coming season
        if (!pre && seasons_left(p) == 0 && wbfa_fn && wbfa_fn(p, 0)) continue;   // before the rollover: leaving as a free agent
        int o = g_ovr(p, 0);
        if (!ok_rating(o) || o < 40) continue;
        if (!fill_cand(&P[n], p, 1, 0.5)) continue;
        ids[n] = n; n++;
    }
    double war = n >= 15 ? assign(P, ids, n, 0, NULL) : 0;
    free(P);
    if (n < 15) return false;
    double w = G / 2 + (war - cal.lgwar) * G / war_games;
    c_wins = w < 0 ? 0 : w > G ? G : w; c_games = G;
    ed_log("stove", "현재 로스터 예상: %.1f승 / %.0f경기 (선수 %d명)", c_wins, G, n);
    *wins = c_wins; *games = c_games; return true;
}
bool stove_additions(const int *ids, int n, const int *targets, int count, double *gain, double *price) {
    if (!feature_state(F_STOVE)->ok || !g_solo_db() || !g_owner_thread() || n<1 || n>ACTIVE_MAX) return false;
    uint8_t *team = g_team(g_my_team()); if (!team) return false;
    int league = rd32(team, TEAM_LEAGUE);
    uint8_t *lg = g_league(league); if (!lg) return false;
    Cand *players = calloc(n+1,sizeof *players); if (!players) return false;
    int order[ACTIVE_MAX+1], used=0;
    pthread_mutex_lock(&stove_lock); calibration_epoch++;
    Calib cal;
    bool ok = calib_today(league,rd16(lg,LG_FA_YEARS),&cal);
    if (ok) {
        inj_offset=inj_rest=0;
        for (int i=0; i<n; i++) {
            uint8_t *p = g_player(ids[i]);
            if (!p || !fill_cand(&players[used],p,1,0)) continue;
            order[used]=used; used++;
        }
        double base = assign(players,order,used,0,NULL);
        order[used]=used;
        *price = cal.dpw;
        for (int i=0; i<count; i++) {
            uint8_t *p=g_player(targets[i]);
            gain[i]=p && fill_cand(&players[used],p,1,0) ? assign(players,order,used+1,0,NULL)-base : NAN;
        }
    }
    pthread_mutex_unlock(&stove_lock);
    free(players);
    return ok && used>0;
}

static int slot_values_locked(const int *ids, int n, StoveSlot *out, StoveScale *sc) {
    uint8_t *db = g_solo_db(); uint8_t *team = db ? g_team(g_my_team()) : NULL;
    if (!team) return 0;
    int league_id = rd32(team, TEAM_LEAGUE);
    uint8_t *lg = g_league(league_id); if (!lg) return 0;
    Calib cal; if (!calib_today(league_id, (uint16_t)rd16(lg, LG_FA_YEARS), &cal)) return 0;
    inj_offset = 0; inj_rest = 0;
    int got = 0; Cand c;
    for (int i = 0; i < n; i++) {
        StoveSlot *o = &out[i]; o->id = ids[i]; o->inj = 0;
        for (int s = 0; s < 13; s++) o->now[s] = o->war[s] = -1;
        uint8_t *p = g_player(ids[i]);
        if (!p) continue;
        if (!fill_cand(&c, p, 1, 0)) continue;
        bool any = false;
        for (int s = 0; s < SL_N; s++) if (c.o[s] > 0) {
            o->now[slot_pos[s]] = c.o[s] - c.perf - c.glove[s]; o->war[slot_pos[s]] = (float)war_of(ws_slot(s), c.o[s]); any = true;
        }
        o->inj = c.inj; got += any;
    }
    for (int j = 0; j < PEN && j < 8; j++) sc->pen_lev[j] = pen_lev[j];
    sc->stats = PR.ok; sc->k_bat = PR.ok ? PR.k_bat : INFINITY; sc->k_pit = PR.ok ? PR.k_pit : INFINITY;
    return got;
}
int stove_slot_values(const int *ids, int n, StoveSlot *out, StoveScale *sc) {
    if (!feature_state(F_STOVE)->ok || !g_owner_thread()) return 0;
    pthread_mutex_lock(&stove_lock); calibration_epoch++;
    int got = slot_values_locked(ids, n, out, sc);
    pthread_mutex_unlock(&stove_lock);
    return got;
}
// Draft prospects, valued like the league's draft picks (pick_setup): his projected WAR at the
// market price less the minimum salary, each season he is worth a roster spot, over the team
// control he would have - fa_years of seasons from the first one he is worth a spot - with the
// uncertainty of his projection (the save's own development spread) in each season's expectation.
static int prospects_locked(uint8_t *const *players, int n, double *value) {
    uint8_t *db = g_solo_db(); uint8_t *team = db ? g_team(g_my_team()) : NULL;
    if (!team) return 0;
    int league_id = rd32(team, TEAM_LEAGUE);
    uint8_t *lg = g_league(league_id); if (!lg) return 0;
    int fa_years = (uint16_t)rd16(lg, LG_FA_YEARS), held = fa_years > 15 ? 6 : seasons_held(0, fa_years, 0, 25);   // no free agency: his club keeps him for good
    if (fa_years <= 0 || fa_years > 15) fa_years = 6;
    Calib cal; if (!calib_today(league_id, fa_years, &cal)) return 0;
    int got = 0; Cand c;
    for (int i = 0; i < n; i++) {
        value[i] = -1;
        if (!players[i] || !fill_cand(&c, players[i], 1, 0)) continue;
        // the overall rating and potential, the scale the save's development curves are measured on
        // (his best slot's own figures can sit far from them for an amateur)
        int s = c.bslot; double pot = fmax(c.pot0, c.ovr0);
        if (DF.ok && DF.ent_ok && rd32(players[i], P_ORG) <= 0) {   // an amateur's first year as a pro: the potential amateurs' reports lose (or gain)
            int ai = c.age < 0 ? 0 : c.age > DA_HI ? DA_HI : c.age;
            pot = fmax(c.ovr0, pot + DF.ent[ai][0] + DF.ent[ai][1] * (pot - c.ovr0));
        }
        if (c.pitcher && !can_start(c.p)) {
            c.ovr0 = (int)lround(c.o[SL_RP]); pot = fmax(c.ovr0,c.pt[SL_RP]);
        }
        double glove = rd32(players[i], P_ORG) > 0 ? glove_at(c.p, c.pos) : 0;   // professionals only: an amateur's tools are still those of a boy
        c.o[s] = (float)(c.ovr0 + glove); c.pt[s] = (float)(pot + glove); c.pot0 = (int)lround(pot);
        double v = 0; int start = -1;
        for (int k = 0; k < 25 && (start < 0 || k < start + held); k++) {
            if (c.age + k > 40) break;
            // kept for good, his far seasons count too, and the doubt about them grows every year: no man strays further from what is expected than men of his kind do from each other
            double sd = sd_at(&DF, &c, k), kind = c.pitcher ? PR.psd : PR.hsd; if (held > fa_years && PR.ok && kind > 0) sd = fmin(sd, kind);
            double w = (c.o[s] > 0 ? war_e(ws_slot(s), proj_c(&c, s, k), sd) : 0) * cal.dpw - cal.min_sal;
            if (start < 0 && w > 0) start = k;
            if (start >= 0) v += fmax(0, w) / pow(1.05,k);
        }
        value[i] = v; got++;
    }
    return got;
}
int stove_prospect_values(uint8_t *const *players, int n, double *value) {
    if (!feature_state(F_STOVE)->ok) return 0;
    pthread_mutex_lock(&stove_lock); calibration_epoch++;
    int got = prospects_locked(players, n, value);
    pthread_mutex_unlock(&stove_lock);
    return got;
}
// Ratings some seasons from now, on the save's own development curves and each man's own clock.
static void forecast_locked(uint8_t *const *players, int n, const double *steps, int years, StoveForecast *o) {
    uint8_t *team = g_solo_db() ? g_team(g_my_team()) : NULL, *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL; Calib cal;
    for (int i = 0; i < n; i++) { o->spot[i] = 0; for (int j = i * years; j < (i + 1) * years; j++) { o->at[j] = -1; if (o->sd) o->sd[j] = 0; if (o->war) o->war[j] = 0; } }
    memset(o->level, 0, sizeof o->level); if (!lg) return;
    int fa_years = (uint16_t)rd16(lg, LG_FA_YEARS); if (fa_years <= 0 || fa_years > 15) fa_years = 6;
    if (!calib_today(rd32(team, TEAM_LEAGUE), fa_years, &cal)) return;
    for (int s = 0; s < SL_N; s++) { o->level[0][slot_pos[s]] = (float)ws_slot(s).reg; o->level[1][slot_pos[s]] = (float)ws_slot(s).repl; }
    o->learned = DF.ok; o->price = cal.dpw; o->minimum = cal.min_sal;
    Cand c;
    for (int i = 0; i < n; i++) {
        if (!players[i] || !fill_cand(&c, players[i], 0, 0)) continue;
        int s = c.pitcher ? c.bslot : own_slot(&c); if (s < 0) s = c.bslot;
        if (c.o[s] <= 0) continue;
        o->spot[i] = slot_pos[s]; WarScale w = ws_slot(s);
        for (int k = 0; k < years; k++) {
            int j = i * years + k; double v = proj_c(&c, s, steps[k]); o->at[j] = (float)v;
            if (o->sd) o->sd[j] = (float)sd_at(&DF, &c, steps[k]);
            if (o->war) o->war[j] = (float)war_of(w, fmax(v, w.repl));
        }
    }
}
bool stove_forecast(uint8_t *const *players, int n, const double *steps, int years, StoveForecast *o) {
    if (!feature_state(F_STOVE)->ok || !g_owner_thread()) return false;
    pthread_mutex_lock(&stove_lock); calibration_epoch++; Dice dice; dice_hold(&dice, (uint32_t)g_my_team());
    forecast_locked(players, n, steps, years, o); dice_give(&dice); pthread_mutex_unlock(&stove_lock); return o->level[0][2] > 0;
}
bool stove_ask(uint8_t *p, int *years, int *salary) {
    if (!feature_state(F_STOVE)->ok || !g_owner_thread() || !g_solo_db() || !p) return false;
    int my = g_my_team(); Dice dice; dice_hold(&dice, (uint32_t)rd32(p, P_ID)); Demand d = demand_of(p, my, false); int view = d.years ? terms_view_demand(p, my) : 0; dice_give(&dice);
    if (!d.years) return false;
    *years = d.years; *salary = view > d.aav ? view : d.aav; return true;
}
SeasonSpan stove_season(void) {
    uint8_t *team = g_solo_db() ? g_team(g_my_team()) : NULL, *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL; TradePhilosophy ph = { 0 }; if (!lg || !trade_philosophy(&ph)) return (SeasonSpan){ 0 };
    int y, m, d; g_date(&y, &m, &d); double G = (uint16_t)rd16(lg, LG_GAMES); if (G < 20 || G > 200) G = 162;
    SeasonPlan p = plan_now(); bool on = !p.pre && ph.games < G; double whole = season_days(lg, y, m, d, on ? ph.games : 0, G);
    return on ? (SeasonSpan){ 0, (int)lround(whole * (G - ph.games) / G), (int)lround(whole) } : (SeasonSpan){ days_to_opening(lg, y, m, d, p.plan), (int)lround(whole), (int)lround(whole) };
}
// ---- development lab -------------------------------------------------------------------------
// The programs whose target the game measures (DEVELOPMENT_LAB::player_has_room_for_improvement:
// potential above current + 5), with the rating each works on. Ratings sit in an overall block and
// two split blocks the game derives from it (PLAYER::turn_overall_into_splits); a program moves all
// three, so the test move does too. Other programs (defense, running, velocity, stamina, pitches,
// new position) have no potential to measure how far they could go and aren't valued.
static const struct { int plan; bool pit; int off; const char *name, *stat; } CAMP[] = {
    { 22, false, 2, "Generate Batspeed", "파워" },       { 10, false, 4, "Gap Power", "갭 파워" },
    { 9, false, 6, "Plate Discipline", "선구안" },        { 21, false, 8, "Two-strike Approach", "삼진 회피" },
    { 20, false, 0xa, "Quality of Contact", "컨택(BABIP)" },
    { 11, true, 2, "Improve Control", "제구" },           { 12, true, 4, "Increase Pitch Movement", "무브먼트" },
};
enum { CAMP_N = sizeof CAMP / sizeof CAMP[0], BAT_BLK = 0xa84, BAT_POT = 0xabc, PIT_BLK = 0xb1a, PIT_POT = 0xb4a,
       P_LAB_BLOCK = 0x16cc };
#include "evaluation/outcomes.h"
// Seasons after his contract count for as much as the club can expect to keep him: the share of the
// league's players who, when their contract ran out, stayed (last transaction an extension, type 9)
// rather than left as a free agent (type 8) - LEAGUE::add_transaction's codes at PLAYER+0x1088.

enum { P_LAST_TX_C = 0x1088, TX_EXTENSION = 9, TX_LEFT_FA = 8 };
static double camp_keep_share(int league, int *sample) {
    int ext = 0, left = 0, n = g_player_count();
    for (int i = 0; i < n; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_DELETED] || !org_in_league(p, league)) continue;
        int t = rd16(p, P_LAST_TX_C); ext += t == TX_EXTENSION; left += t == TX_LEFT_FA;
    }
    *sample = ext + left;
    return camp_retention(ext,left);
}
static double camp_war(const Cand *c, int contract, double keep) {
    double v = 0; for (int k = 0; k < HY; k++) v += own_war(c, k) * (k < contract ? 1 : keep); return v;
}
// The lab's daily roll (DEVELOP_PERSON::update_development_program): what drives him, from his character, age, morale and coaches.
static int lab_drive(uint8_t *p, int plan) {
    enum { WORLD_CHARACTER = 0x42e, WORK = 0xab, SMART = 0xad, OTHER = 0xac, NO_MORALE = 0x41, PLAIN = 150, AGE_STEP = 100, AGE_MOST = 600,
           D_AGE = 0x20, D_STAFF = 0x2c, D_BODY = 0x30, D_FIELD = 0x34, D_RUN = 0x38, D_BAT = 0x3c, D_PITCH = 0x40 };
    static const uint8_t coach[26] = { [1] = D_RUN, D_RUN, 0, D_FIELD, D_BAT, 0, D_PITCH, D_RUN, D_BAT, D_BAT, D_PITCH, D_PITCH, 0, D_BODY, D_FIELD, D_FIELD, D_FIELD, D_PITCH, D_PITCH, D_BAT, D_BAT, D_BAT, D_BODY, 0, D_PITCH };
    static _Alignas(16) uint8_t dev[0x4000];   // under stove_lock
    memset(dev, 0, sizeof dev); dp_ctor(dev, p, 0);
    const uint8_t *world = rdptr(g_db(), DB_WORLD); int over = rd16(p, P_AGE) - rd32(dev, D_AGE), at = plan > 0 && plan < 26 ? coach[plan] : 0;
    int w = world && world[WORLD_CHARACTER] ? p[WORK] + p[SMART] / 2 + p[OTHER] / 2 : PLAIN;
    if (over > 0) w -= over * AGE_STEP < AGE_MOST ? over * AGE_STEP : AGE_MOST;
    if (!p[NO_MORALE]) w += (int16_t)lab_morale(p);
    w += rd32(dev, D_STAFF) / 2 + (!at ? 50 : rd32(dev, at) / (at == D_BODY ? 2 : 3));
    dp_dtor(dev); return w;
}
enum { LAB_DAYS = 48 };   // DEVELOP_PERSON draws the age he starts to fade at anew each time, as the game does every day: take the average
static bool lab_read(uint8_t *program, LabOdds *odds, int goal[3]) {   // a program as it stands
    uint8_t *p = g_player(rd32(program, 0)); int plan = program[0xc], days = (int16_t)rd16(program, 0xe);
    if (!p || !dp_ctor || !dp_dtor || !lab_morale || days < 0 || !lab_goals(program, goal)) return false;
    Dice d; dice_hold(&d, (uint32_t)rd32(p, P_ID)); double push = 0; for (int i = 0; i < LAB_DAYS; i++) push += lab_push(lab_drive(p, plan)) / LAB_DAYS; dice_give(&d); if (!g_db()[0x2d48] && rd32(p, P_LAB_BLOCK) > 0) days /= 2;   // hurt: half of every day counts
    *odds = lab_odds(rd32(program, 8), days, goal[0], goal[1], goal[2], push);
    if (lab_forced() && g_mine(p)) *odds = (LabOdds){ .great = 1 };   // the editor's own switch settles it
    return true;
}
static void lab_new(uint8_t *p, CampOpt *o) {   // as DEVELOPMENT_LAB::add_player_to_lab would start it
    _Alignas(16) uint8_t program[0x80] = { 0 }; int goal[3]; if (!lab_length) return;
    wr32(program, 0, rd32(p, P_ID)); wr32(program, 4, g_my_team()); program[0xc] = (uint8_t)o->plan;
    int days = lab_length(program); if (days <= 0 || days > 400) return;
    wr16(program, 0xe, (uint16_t)days); wr32(program, 0x10, days); if (lab_read(program, &o->odds, goal)) o->days = days;
}
static double camp_worth(const CampOpt *o) { return o->gain * (o->days ? lab_reach(o->odds) : 1); }
int stove_lab(LabMan *out, int cap, int *slots) {
    enum { LAB_BEGIN = 0x3bd8, LAB_END = 0x3be0, PROGRAM = 64, WORLD_SLOTS = 0x488 };
    uint8_t *team = g_solo_db() ? g_team(g_my_team()) : NULL, *world = team ? rdptr(g_db(), DB_WORLD) : NULL; int n = 0, goal[3]; *slots = world ? rd32(world, WORLD_SLOTS) : 0;
    if (!team || !feature_state(F_STOVE)->ok || !pthread_main_np()) return 0;
    uint8_t *at = rdptr(team, LAB_BEGIN), *end = rdptr(team, LAB_END); if (!at || end < at || end - at > 200 * PROGRAM) return 0;
    pthread_mutex_lock(&stove_lock);
    for (; at + PROGRAM <= end && n < cap; at += PROGRAM) {
        uint8_t *p = g_player(rd32(at, 0)), program[PROGRAM * 2] = { 0 }; if (!p || !at[0xc]) continue;
        memcpy(program, at, PROGRAM); LabMan *m = &out[n++]; *m = (LabMan){ .id = rd32(at, 0), .plan = at[0xc], .days = (int16_t)rd16(at, 0xe), .length = rd32(at, 0x10), .progress = rd32(at, 8) };
        if (lab_read(program, &m->odds, goal)) m->goal = goal[1];
        if (!g_player_name(p, m->name, sizeof m->name)) snprintf(m->name, sizeof m->name, "#%d", m->id);
    }
    pthread_mutex_unlock(&stove_lock); return n;
}
static int camp_locked(CampRec *out, int cap) {
    uint8_t *db = g_solo_db(); uint8_t *team = db ? g_team(g_my_team()) : NULL;
    if (!team) return 0;
    int league_id = rd32(team, TEAM_LEAGUE);
    uint8_t *lg = g_league(league_id); if (!lg) return 0;
    Calib cal; if (!calib_today(league_id, (uint16_t)rd16(lg, LG_FA_YEARS), &cal)) return 0;
    inj_offset = 0; inj_rest = 0;
    double cb[5] = { 0 }, cp[3] = { 0 };
    int nb = camp_fit(league_id, false, 0, cb), np = camp_fit(league_id, true, 0, cp);
    ed_log("camp", "레이팅 1점당 종합 레이팅: 타자(%d명) 파워 %.3f 갭 %.3f 선구안 %.3f 삼진회피 %.3f 컨택 %.3f / 투수(%d명) 구위 %.3f 제구 %.3f 무브 %.3f",
           nb, cb[0], cb[1], cb[2], cb[3], cb[4], np, cp[0], cp[1], cp[2]);
    int keep_n = 0; double keep = camp_keep_share(league_id, &keep_n);
    ed_log("camp", "계약 끝난 뒤 시즌의 반영 비율 %.0f%% (리그의 연장·FA 이탈 기록 %d건에 양쪽 1건씩 추가)", keep * 100, keep_n);
    int n = 0, seen = 0, blocked = 0, noroom = 0, nogain = 0;
    for (int a = 0; a < 200 && n < cap; a++) {
        int id = rd32(team, 0x2aa0 + a * 4); uint8_t *p = id > 0 ? g_player(id) : NULL;
        if (!p) continue;
        seen++;
        if (!db[0x2d48] && rd32(p, P_LAB_BLOCK) > 0) { blocked++; continue; }   // the game won't take him (DEVELOPMENT_STRUCT::is_plan_allowed)
        bool pit = p[P_POSITION] == 1;
        if (pit ? !np : !nb) continue;
        Cand c; if (!fill_cand(&c, p, HY, 0)) continue;
        CampRec *r = &out[n]; memset(r, 0, sizeof *r); r->id = id; r->age = rd16(p, P_AGE);
        int yrs = p[P_HAS_CONTRACT] ? g_contract_years(p) - p[P_SALARY_YEAR] : 0;   // this season counts
        if (yrs < 0 || yrs > 30) yrs = 0;
        r->years = yrs;
        r->keep=keep; r->keep_sample=keep_n;
        r->base = camp_war(&c, yrs, keep);
        int s = c.bslot;
        for (int k = 0; k < CAMP_N; k++) {
            if (CAMP[k].pit != pit) continue;
            int cur = rd16(p, (pit ? PIT_BLK : BAT_BLK) + CAMP[k].off), pot = rd16(p, (pit ? PIT_POT : BAT_POT) + CAMP[k].off);
            if (cur <= 0 || pot > 1000 || pot <= cur + 5) { noroom++; continue; }
            int ki = pit ? CAMP[k].off / 2 : CAMP[k].off / 2 - 1;   // index into the fitted ratings
            double d = (pit ? cp[ki] : cb[ki]) * (pot - cur);
            if (d <= 0) { nogain++; continue; }
            Cand c2 = c; c2.o[s] += d; if (c2.pt[s] < c2.o[s]) c2.pt[s] = c2.o[s];
            double g = camp_war(&c2, yrs, keep) - r->base;
            if (g <= 0) { nogain++; continue; }
            CampOpt *o = &r->opt[r->nopt++]; o->plan = CAMP[k].plan; o->gain = g; lab_new(p, o);
            snprintf(o->name, sizeof o->name, "%s", CAMP[k].name); snprintf(o->stat, sizeof o->stat, "%s", CAMP[k].stat);
        }
        if (!r->nopt) continue;
        for (int i = 1; i < r->nopt; i++) { CampOpt x = r->opt[i]; int j = i - 1; while (j >= 0 && camp_worth(&r->opt[j]) < camp_worth(&x)) { r->opt[j + 1] = r->opt[j]; j--; } r->opt[j + 1] = x; }
        if (!g_player_name(p, r->name, sizeof r->name)) snprintf(r->name, sizeof r->name, "#%d", id);
        pos_label(&c, r->pos, sizeof r->pos);
        n++;
    }
    for (int i = 1; i < n; i++) { CampRec x = out[i]; int j = i - 1; while (j >= 0 && camp_worth(&out[j].opt[0]) < camp_worth(&x.opt[0])) { out[j + 1] = out[j]; j--; } out[j + 1] = x; }
    ed_log("camp", "육성캠프 분석: 로스터 %d명 · 육성센터 불가 %d · 여유 없는 능력치 %d · 효과 없음 %d → 후보 %d명", seen, blocked, noroom, nogain, n);
    return n;
}
int stove_camp(CampRec *out, int cap) {
    if (!feature_state(F_STOVE)->ok || !pthread_main_np()) return 0;
    pthread_mutex_lock(&stove_lock); calibration_epoch++;
    int n = camp_locked(out, cap);
    pthread_mutex_unlock(&stove_lock);
    return n;
}

// ---- short-term gaps -------------------------------------------------------------------------
// The spot each healthy active player holds today: fielders and DH matched one to one by WAR
// (the best pairs first), the rotation's last arm (rotation size from TEAM+0x18ac, the game's own
// staff setting) and the weakest reliever. A candidate fills the spot where he gains the most.
enum { P_ON_WAIVERS = 0x882, P_WAIVER_OPEN = 0x886, LG_WAIVERS = 0x256, TM_ROT_SIZE = 0x18ac };
static uint8_t (*rule5_fn)(const void *p);
static int stopgap_locked(StopRec *out, int cap, int *gaps,const TradeEval *base) {
    uint8_t *db = g_solo_db(); int my = g_my_team(); uint8_t *team = db ? g_team(my) : NULL;
    if (!team) return 0;
    int league_id = rd32(team, TEAM_LEAGUE);
    uint8_t *lg = g_league(league_id); if (!lg) return 0;
    Calib cal; if (!calib_today(league_id, (uint16_t)rd16(lg, LG_FA_YEARS), &cal)) return 0;
    inj_offset = 0; inj_rest = 0;
    if (!rule5_fn) rule5_fn = (void *)sym("__ZNK6PLAYER15rule_5_eligibleEv");
    ClubFunds cash=g_club_funds(team);
    ClubPolicy policy={.strength=base->strength,.flexibility=base->flexibility,.contention=base->contention};
    double fraction=base->season_share>0 ? base->season_share : 1;
    double available=late_room(cash.room,cash.budget,base->reserve_rate,fraction);
    bool space=base->r40[2]<=0 || base->r40[1]<base->r40[2];
    // my healthy active players
    typedef struct { uint8_t *p; float war[SL_N]; } Mine;
    Mine *M = calloc(ACTIVE_MAX, sizeof *M); int nm = 0;
    if (!M) return 0;
    Cand c;
    for (int a = 0; a < ACTIVE_MAX; a++) {
        int id = rd32(team, TEAM_ACTIVE + a * 4); uint8_t *p = id > 0 ? g_player(id) : NULL;
        if (!p || !fill_cand(&c, p, 1, 0) || c.inj > 0) continue;
        Mine *m = &M[nm++]; m->p = p;
        for (int s = 0; s < SL_N; s++) m->war[s] = c.o[s] > 0 ? (float)war_of(ws_slot(s), c.o[s]) : -1e9f;

    }
    if (!nm) { free(M); return 0; }
    // fielders + DH: greedy one-to-one by WAR
    double hold[SL_N]; uint8_t *holder[SL_N] = { 0 }; bool used[ACTIVE_MAX] = { 0 };
    for (int s = 0; s < SL_N; s++) hold[s] = 0;   // nobody: the spot is at replacement level
    for (int round = 0; round < SL_DH + 1; round++) {
        int bi = -1, bs = -1; double bw = -1e9;
        for (int i = 0; i < nm; i++) if (!used[i] && M[i].p[P_POSITION] != 1)
            for (int s = SL_C; s <= SL_DH; s++) if (!holder[s] && M[i].war[s] > bw) { bw = M[i].war[s]; bi = i; bs = s; }
        if (bi < 0 || bw < -1e8) break;
        used[bi] = true; holder[bs] = M[bi].p; hold[bs] = bw;
    }
    // pitchers: the rotation's last arm, the weakest reliever
    int rot = team[TM_ROT_SIZE]; if (rot <= 0 || rot > 6) rot = 5;
    float sp[ACTIVE_MAX], rp[ACTIVE_MAX]; int nsp = 0, nrp = 0;
    for (int i = 0; i < nm; i++) if (M[i].p[P_POSITION] == 1) { if (M[i].war[SL_SP] > -1e8) sp[nsp++] = M[i].war[SL_SP]; }
    qsort(sp, nsp, sizeof(float), cmp_desc_f);
    for (int i = 0; i < nm; i++) if (M[i].p[P_POSITION] == 1) {
        bool starter = false; for (int k = 0; k < rot && k < nsp; k++) if (M[i].war[SL_SP] == sp[k]) { starter = true; break; }
        if (!starter && M[i].war[SL_RP] > -1e8) rp[nrp++] = M[i].war[SL_RP];
    }
    qsort(rp, nrp, sizeof(float), cmp_desc_f);
    hold[SL_SP] = nsp >= rot ? sp[rot - 1] : 0;
    hold[SL_RP] = nrp ? rp[nrp - 1] : 0;
    int ngap = 0; for (int s = 0; s < SL_N; s++) if (s <= SL_DH ? !holder[s] : (s == SL_SP ? nsp < rot : !nrp)) ngap++;
    if (gaps) *gaps = ngap;
    // candidates
    bool waivers = lg[LG_WAIVERS] != 0;
    int n = 0, count = g_player_count(), lgid = rd32(lg, LG_ID);
    for (int i = 0; i < count; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || p[P_DELETED]) continue;
        int src = -1; bool clubless = rd32(p,P_TEAM) <= 0;
        if (!clubless && g_mine(p)) {
            if (rd32(p,P_TEAM)==my || !on_secondary(team,rd32(p,P_ID)) ||
                p[0x863] || rd16(p,0x8b2)>0 || p[P_ON_WAIVERS]) continue;
            src=SG_INTERNAL;
        } else if (waivers && p[P_ON_WAIVERS] && p[P_WAIVER_OPEN] && org_in_league(p, league_id)) src = SG_WAIVER;
        else if (is_free_agent(p) && (!may_sign_fn || may_sign_fn(p, lgid))) src = SG_MINOR_FA;
        else if (rule5_fn && org_in_league(p, league_id) && rule5_fn(p)) src = SG_RULE5;
        if (src < 0 || !ok_rating(g_ovr(p,0)) || (clubless && g_mine(p))) continue;
        double cost = src == SG_INTERNAL ? fmax(0,cal.min_sal-g_salary_now(p)) : cal.min_sal;
        if (src == SG_WAIVER) { int s = g_salary_now(p); if (s > cost) cost = s; }
        if (!fill_cand(&c, p, 1, 0) || c.inj > 0) continue;
        int best = -1; double bg = 0, bwar = 0;
        bool pit = p[P_POSITION] == 1;
        for (int s = 0; s < SL_N; s++) {
            if (c.o[s] <= 0 || pit != (s >= SL_SP)) continue;
            double w = war_of(ws_slot(s), c.o[s]), g = w - hold[s];
            if (g > bg) { bg = g; best = s; bwar = w; }
        }
        if (best < 0) continue;
        // Quote only after confirming an actual upgrade. A multi-year demand
        // must be repriced by the game as a single season.
        if (src==SG_MINOR_FA) {
            if (gap_limit(policy,bg,cal.dpw,fraction)<=cal.min_sal*fraction) continue;
            if (!space || !cash.valid || available<cal.min_sal || !terms_available() ||
                contract_pending(p,my,league_id)) continue;
            Demand d=demand_of(p,my,false);
            if (d.years<=0 || d.aav<=0) continue;
            int quote=aav_for_years(p,league_id,d.aav,d.years,1);
            if (quote<=0) continue;
            Item deal={.type=IT_SIGN,.years=1,.stay=1,.aav=quote<cal.min_sal ? cal.min_sal : quote};
            deal.cost[0]=deal.aav;
            if (game_price(&deal,&c,my,false,cal.min_sal)<=0 || deal.aav>available) continue;
            cost=deal.aav;
        }
        double adjusted=src==SG_INTERNAL ? succession_gain(bg,g_ovr(p,0),g_pot(p,0),rd16(p,P_AGE)) : bg;
        double value=gap_value(policy,adjusted,cal.dpw,src==SG_RULE5 ? 1 : fraction,cost);
        double limit=gap_limit(policy,bg,cal.dpw,fraction);
        bool conditional=src==SG_MINOR_FA && value<=0;
        if (conditional && !(limit>cost*fraction)) continue;
        // Rank conditional offers by surplus at the displayed condition.
        if (conditional) value=limit-cost*fraction;
        int at=n;
        if (n==cap) {
            at=0;
            for (int j=1;j<n;j++) if (out[j].value<out[at].value) at=j;
            if (value<=out[at].value) continue;
        } else n++;
        StopRec *r=&out[at]; memset(r,0,sizeof *r);
        r->value=value; r->conditional=conditional; r->limit=limit;
        r->id = rd32(p, P_ID); r->src = src; r->age = rd16(p, P_AGE); r->slot = slot_pos[best];
        r->war = bwar; r->over_war = hold[best]; r->gain = bg; r->cost = cost;
        if (!g_player_name(p, r->name, sizeof r->name)) snprintf(r->name, sizeof r->name, "#%d", r->id);
        pos_label(&c, r->pos, sizeof r->pos);
        uint8_t *h = best <= SL_DH ? holder[best] : NULL;
        if (h) { if (!g_player_name(h, r->over, sizeof r->over)) snprintf(r->over, sizeof r->over, "#%d", rd32(h, P_ID)); }
        else snprintf(r->over, sizeof r->over, "%s", best == SL_SP ? "선발 마지막 자리" : best == SL_RP ? "가장 약한 불펜" : "빈 자리");
    }
    free(M);
    for (int i = 1; i < n; i++) { StopRec x = out[i]; int j = i - 1; while (j >= 0 && out[j].value < x.value) { out[j + 1] = out[j]; j--; } out[j + 1] = x; }
    ed_log("stopgap", "단기 보강: 건강한 1군 %d명 · 빈 자리 %d곳 · 후보 %d명 (웨이버 %s)", nm, ngap, n, waivers ? "있음" : "없는 리그");
    return n;
}
int stove_stopgap(StopRec *out, int cap, int *gaps) {
    if (!feature_state(F_STOVE)->ok || !pthread_main_np()) return 0;
    if (!out || cap<=0) return 0;
    TradeAssets empty={.stance=-1,.reopt_s=-1};
    TradeEval base;
    if (!stove_trade_eval(&empty,&base)) return -1;
    pthread_mutex_lock(&stove_lock); calibration_epoch++;
    int n = stopgap_locked(out,cap,gaps,&base);
    pthread_mutex_unlock(&stove_lock);
    return n;
}
int stove_next_age(const uint8_t *p) {
    int y, m, d; g_date(&y, &m, &d);
    TradePhilosophy ph; trade_philosophy(&ph);
    return rd16(p, P_AGE) + (before_season(ph.games, m) ? 0 : 1);
}
int stove_aging_age(uint8_t *p) {
    pthread_mutex_lock(&stove_lock); calibration_epoch++; Dev d = dev_of(p); pthread_mutex_unlock(&stove_lock);
    return (int)lround(d.aging_age);
}
int stove_dev_age(uint8_t *p) {
    pthread_mutex_lock(&stove_lock); calibration_epoch++; Dev d = dev_of(p); pthread_mutex_unlock(&stove_lock);
    return (int)lround(d.dev_age);
}
int stove_rentals(int *ids, int cap) { return stove_team_rentals(g_my_team(), ids, cap); }

int stove_team_rentals(int my, int *ids, int cap) {
    if (!feature_state(F_STOVE)->ok) return 0;
    uint8_t *team = g_solo_db() ? g_team(my) : NULL;
    if (!team) return 0;
    int league_id = rd32(team, TEAM_LEAGUE); uint8_t *lg = g_league(league_id);
    if (!lg || !fa_poss_fn) return 0;
    int y, m, d; g_date(&y, &m, &d);
    int season = g_league_season(league_id); if (season <= 0) season = y;
    pthread_mutex_lock(&stove_lock); calibration_epoch++;
    int n = 0;
    for (int a = 0; a < ACTIVE_MAX && n < cap; a++) {
        int id = rd32(team, TEAM_ACTIVE + a * 4); uint8_t *p = id > 0 ? g_player(id) : NULL;
        if (!p || !p[P_HAS_CONTRACT]) continue;
        if (g_contract_years(p) - p[P_SALARY_YEAR] - 1 != 0) continue;   // more seasons under contract (or a signed extension)
        if ((wbfa_fn && wbfa_fn(p, 0)) || fa_poss_fn(lg, id, season)) ids[n++] = id;
    }
    pthread_mutex_unlock(&stove_lock);
    return n;
}
// For the season's records (clublog.c): what the clubs and their men were good for on a day of the season.
static bool today_scale(int *league, int *fa_years, Calib *cal) {
    uint8_t *team = g_solo_db() ? g_team(g_my_team()) : NULL, *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL; if (!lg || !feature_state(F_STOVE)->ok) return false;
    *league = rd32(team, TEAM_LEAGUE); *fa_years = (uint16_t)rd16(lg, LG_FA_YEARS); inj_offset = inj_rest = 0; return calib_today(*league, *fa_years, cal);
}
int stove_clubs(ClubForecast *out, int cap) {
    int league, fa, n = 0; Calib cal; double sum = 0; pthread_mutex_lock(&stove_lock); calibration_epoch++;
    if (today_scale(&league, &fa, &cal)) {
        double G = (uint16_t)rd16(g_league(league), LG_GAMES), farm; if (G < 20 || G > 200) G = 162;
        bool nogrow = fill_nogrow; fill_nogrow = false;
        for (int t = 1, all = rd32(g_db(), DB_TEAM_COUNT); t <= all && n < cap; t++) {
            uint8_t *tm = g_club_in(league, t); ClubYear y; if (!tm || !club_state(tm, t, fa, 0, 0, 0, 0, G, &y, &farm)) continue;
            ClubForecast *c = &out[n++]; c->club = t; c->war = (float)(y.strong[0] * G); c->age = y.age; c->budget = y.money; memcpy(c->owed, y.owed, sizeof c->owed); sum += c->war;
        }
        fill_nogrow = nogrow; for (int i = 0; i < n; i++) out[i].wins = (float)(G / 2 + (out[i].war - sum / n) * G / war_games);
    }
    pthread_mutex_unlock(&stove_lock); return n;
}
int stove_rates(ManRate *out, int cap) {
    int league, fa, n = 0; Calib cal; pthread_mutex_lock(&stove_lock); calibration_epoch++;
    if (today_scale(&league, &fa, &cal)) for (int i = 0, all = g_player_count(); i < all && n < cap; i++) {
        uint8_t *p = g_player_at(i); Cand c; if (!p || p[P_DELETED]) continue; int o = g_ovr(p, 0); if (!ok_rating(o) || !fill_cand(&c, p, 1, 0)) continue;
        int kind = c.bslot < SL_SP ? 0 : c.bslot == SL_SP ? 1 : 2; if (!(war_time[kind] > 0)) continue;
        out[n++] = (ManRate){ c.id, kind, (float)(war_base(ws_slot(c.bslot), c.o[c.bslot]) / war_time[kind]) };
    }
    pthread_mutex_unlock(&stove_lock); return n;
}
bool stove_projected_wins(double *wins, double *games) {
    if (!feature_state(F_STOVE)->ok) return false;
    pthread_mutex_lock(&stove_lock); calibration_epoch++;
    bool ok = projected_locked(wins, games);
    pthread_mutex_unlock(&stove_lock);
    return ok;
}

static bool iafa_prices(int league,int years,IafaPrices *out) {
    Calib cal;
    if (!calib_today(league,years,&cal)) return false;
    *out=(IafaPrices){cal.dpw,cal.min_sal};
    return true;
}
bool stove_iafa(IafaReport *R) {
    if (!pthread_main_np()) { memset(R, 0, sizeof *R); snprintf(R->error, sizeof R->error, "메인 스레드에서만 분석할 수 있어요"); return false; }
    pthread_mutex_lock(&stove_lock); calibration_epoch++;
    IafaModel model={iafa_prices,fill_cand,control_after,ws_slot,own_war,pos_label};
    Dice dice; dice_hold(&dice, (uint32_t)g_my_team());
    bool ok = iafa_analyze(R,&model);
    dice_give(&dice);
    pthread_mutex_unlock(&stove_lock);
    return ok;
}

// Copy only values. The worker never owns game objects or the stove lock.
bool stove_addition_roster(AdditionRoster *r,Addition *a,int n) {
    if (!pthread_main_np() || !r || !a || n<0 || n>JOINT_CANDIDATES) return false;
    ClubSnapshot club;
    if (!club_read(&club) || club.active_count>JOINT_ACTIVE) return false;
    uint8_t *lg=g_league(club.league);
    if (!lg) return false;
    pthread_mutex_lock(&stove_lock);
    calibration_epoch++;
    Calib cal;
    bool ok=calib_today(club.league,rd16(lg,LG_FA_YEARS),&cal);
    if (ok) {
        inj_offset=inj_rest=0;
        r->model=lineup_model();
        r->count=n;
        r->active=0;
        for (int i=0;i<club.active_count;i++) {
            uint8_t *p=g_player(club.active[i]);
            if (!p || !fill_cand(&r->players[r->active],p,1,0)) continue;
            r->players[r->active++].p=NULL;
        }
        for (int i=0;i<n;i++) {
            if (a[i].id<=0) continue;
            Cand *c=&r->players[r->active+i];
            uint8_t *p=g_player(a[i].id);
            if (!p || !fill_cand(c,p,1,0)) a[i].id=0;
            c->p=NULL;
        }
    }
    pthread_mutex_unlock(&stove_lock);
    return ok && r->active>0;
}
