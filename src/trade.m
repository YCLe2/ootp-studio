// Automatic answers to trade proposals other teams send to my team (trade automation spec v1.0).
//
// Game layout (27.6.89):
//   LEAGUE::check_trades walks the league's open trades (DATABASE +0x158, count +0x164), and for one
//   a human club receives calls mm_trade_proposal(TEAM *from, TEAM *to, TRADE *t), which writes the
//   "Trade Proposal" mail, then sets TRADE +0xcf/+0xd0 (proposed, waiting for an answer). The trade
//   stays open until its deadline (+0xb8 CALENDAR_DATE: year +8, day +0xa, month +0xb), the mail's
//   accept button (TRADE::make_trade) or its reject button (update_trade_reputation(5), +0xd8 done).
//   TRADE: +0x8/+0xc team ids of side 0/1; players int[10] at +0x10 + side*0x28; the share of each
//   player's salary his club keeps paying, a byte at +0x60 + side*10 + k (PLAYER_CONTRACT::
//   reduce_by_retained); draft picks 5 bytes at +0x74 + side*5 and their clubs int at +0x80 +
//   side*0x14; cash at +0xa8 + side*4; international bonus pool money at +0xb0 + side*4; trade id +0xd4.
//   TEAM::get_stats(0): games +0x880, wins +0x882, losses +0x884 (u16). TEAM+0x280: team mode
//   (0 neutral, 1 win now, 2 rebuilding, 3 dynasty; get_team_mode_string). League +0x3dc:
//   games per season.
//
// Flow: during check_trades the proposals to my team are collected instead of mailed; when it
// returns, each one is read, checked (spec 03), valued in both worlds with the same scenarios (05-08),
// decided by the policy (09), weighed against the others that came in together (11), and accepted or
// rejected in the game. Offers already waiting in the mail (made before the automation was on) are
// answered with them. Every step goes to the decision log and the execution journal (14).
#import <Foundation/Foundation.h>
#include "finance/dollars.h"
#include "trade.h"
#include "planning/club_policy.h"
#import "planning/trade_report.h"
#include "record.h"
#include "rules.h"
#include "tradepolicy.h"
#include "features.h"
#include "core.h"
#include "game.h"
#include "core/membership.h"
#include "store.h"
#include "stove.h"
#include "asks.h"
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>

enum { T_PLAYERS = 0x10, T_SIDE = 0x28, T_KEEP = 0x60, T_PICKS = 0x74, T_PICK_TEAM = 0x80,
       T_CASH = 0xa8, T_IAFA = 0xb0, T_DEADLINE = 0xb8, T_SUBMITTED = 0xc8, T_WAIVERS = 0xce, T_PROPOSED = 0xd0, T_ID = 0xd4, T_DONE = 0xd8,
       DB_TRADES = 0x158, DB_NTRADES = 0x164,
       TEAM_MODE = 0x280, TS_GAMES = 0x880, TS_WINS = 0x882, TS_LOSSES = 0x884, LG_GAMES = 0x3dc,
       P_ROLE_PITCH = 0xcb1, TEAM_LINEUPS = 0x13e4, TEAM_ROTATION = 0x1894, TEAM_ACTIVE = 0x2aa0, ACTIVE_MAX = 200, TEAM_SECONDARY = 0x2dc0,
       P_CONTRACT_YEARS = 0x93c, PB_NO_TRADE = 0x8c8 + 0x09,
       REP_REJECTED = 5 };

static void (*orig_proposal)(void *from, void *to, uint8_t *trade);
static void (*orig_check)(void *league);
static uint8_t (*make_trade_fn)(uint8_t *trade, uint8_t a, uint8_t b);
static void (*reputation_fn)(uint8_t *trade, int status);
static uint8_t (*still_valid_fn)(const uint8_t *trade);
static uint8_t (*afford_fn)(const uint8_t *trade, int side, int *reason);   // TRADE::can_afford_trade
static void *(*stats_fn)(const void *team, int kind);
static int (*cash_fn)(const void *team);               // TEAM::get_available_cash_trades
// TEAM::trade_mode(buyer&, seller&, 0): the game's own call on whether a club buys or sells now
// (its team mode, the season's progress, its record and the wildcard race; the AI uses it to put
// players on the block and to pick trade partners).
static void (*trade_mode_fn)(void *team, uint8_t *buyer, uint8_t *seller, uint8_t x);
// LEAGUE::close_to_deadline: the game's own deadline week (LEAGUE+0x23c the league has a trade
// deadline, +0x710 its date, +0x760 days left as LEAGUE::check_trades counts them; close when the
// deadline has not passed and fewer than 8 days are left).
static uint8_t (*close_deadline_fn)(void *league);
enum { LG_HAS_DEADLINE = 0x23c, LG_DAYS_TO_DEADLINE = 0x760 };
static uintptr_t check_start, check_end;

// ---- the policy the editor runs with -------------------------------------------------------
// Fixed (my protection list and the pause are kept): every offer is answered, accepted when the
// conservative bound of its risk-adjusted value is above zero, otherwise rejected.
//   - no accept margin: the bound already takes off the model gap and two standard errors;
//   - price downside by current club finances, roster and contention;
//   - no data-share floor: unknown pick values count as nothing, and a deal sending such a pick is
//     rejected (evaluate); no gap ceiling: the gap is already in the bound;
//   - no cash, guarantee, prospect, pick or salary limits: money and players are all in the value,
//     the club's budget is checked (over it: rejected);
//   - stance: the game's own call, fixed per month; pause after two failed executions in a row;
void trade_fixed_policy(SaveOptions *o) {
    TradePolicy *t = &o->trade;
    t->auto_accept = t->auto_reject = 1; t->no_hold = 1;
    t->accept_margin_c = 0; t->reject_margin_c = 0; t->loss_limit_c = 100000; t->lambda_pct = 40; // Fallback only. Each evaluated roster supplies its own downside weight.
    t->min_coverage_pct = 0; t->max_gap_c = 100000;
    t->cash_out_k = t->cash_season_k = t->guarantee_k = TPOL_NONE;
    t->prospects_out = t->picks_out = t->same_team_season = TPOL_NONE;
    t->protect_pot = 0; t->over_limit_reject = 1; t->auto_types = 31; t->stop_fails = 2;
    for (int i = 0; i < t->nprotect; i++) t->protect[i].level = TPROT_NEVER;   // no review left: protected is protected
    o->trade_salary_k = 200000; o->trade_max_season = 99;
}
static SaveOptions opts_of(const char *save) { SaveOptions o = store_options(save); trade_fixed_policy(&o); return o; }

// ---- my team's stance (spec 08: a reference date, not a flip every day) -------------------
static pthread_mutex_t stance_lock = PTHREAD_MUTEX_INITIALIZER;
static struct { char save[256]; int year, month, kind, team; char why[120]; } stance_ref;
static int raw_stance(const uint8_t *team, char *why, size_t cap, int mode, int wins, int losses) {
    static const char *const mode_kr[] = { "중립", "윈나우", "리빌딩", "왕조 건설" };
    // The club's policy as the game decides it: buyer or seller right now; when the game makes no
    // call (or both), the team mode set for the club.
    uint8_t buy = 0, sell = 0;
    if (trade_mode_fn) trade_mode_fn((void *)team, &buy, &sell, 0);
    int kind = buy && !sell ? TP_CONTEND : sell && !buy ? TP_REBUILD
             : mode == 1 || mode == 3 ? TP_CONTEND : mode == 2 ? TP_REBUILD : TP_BALANCED;
    snprintf(why, cap, "게임 판단 %s · 구단 운영 방침 %s · %d승 %d패",
             buy && !sell ? "사는 쪽" : sell && !buy ? "파는 쪽" : "중립", mode_kr[mode], wins, losses);
    return kind;
}
bool trade_team_mode(const void *team, bool *buyer, bool *seller) {
    uint8_t buy = 0, sell = 0;
    if (!trade_mode_fn || !team) return false;
    trade_mode_fn((void *)team, &buy, &sell, 0);
    *buyer = buy && !sell; *seller = sell && !buy;
    return true;
}
bool trade_philosophy(TradePhilosophy *o) {
    memset(o, 0, sizeof *o); o->kind = TP_BALANCED;
    uint8_t *db = g_solo_db(), *team = db ? g_team(g_my_team()) : NULL;
    if (!team || !stats_fn) return false;
    const uint8_t *s = stats_fn(team, 0);
    if (s) { o->games = (uint16_t)rd16(s, TS_GAMES); o->wins = (uint16_t)rd16(s, TS_WINS); o->losses = (uint16_t)rd16(s, TS_LOSSES); }
    const uint8_t *lg = g_league(rd32(team, TEAM_LEAGUE));
    o->season_games = lg ? (uint16_t)rd16(lg, LG_GAMES) : 0;
    o->mode = team[TEAM_MODE] <= 3 ? team[TEAM_MODE] : 0;
    const char *save = g_save_raw();
    TradePolicy pol = save ? opts_of(save).trade : store_trade_policy_default();
    static const char *const kind_kr[] = { "윈나우", "균형", "리빌딩" };
    if (pol.stance >= 1 && pol.stance <= 3) {   // set by me
        o->kind = pol.stance - 1;
        snprintf(o->why, sizeof o->why, "사용자 지정 %s · %d승 %d패", kind_kr[o->kind], o->wins, o->losses);
        return true;
    }
    // the game's call, fixed for the calendar month on its first reading (the reference date)
    int y, m, d; g_date(&y, &m, &d);
    pthread_mutex_lock(&stance_lock);
    if (!save || stance_ref.team != g_my_team() || strcmp(stance_ref.save, save) || stance_ref.year != y || stance_ref.month != m) {
        char why[120]; int kind = raw_stance(team, why, sizeof why, o->mode, o->wins, o->losses);
        bool changed = stance_ref.save[0] && save && !strcmp(stance_ref.save, save) && stance_ref.kind != kind;
        strlcpy(stance_ref.save, save ? save : "", sizeof stance_ref.save);
        stance_ref.team = g_my_team(); stance_ref.year = y; stance_ref.month = m; stance_ref.kind = kind; strlcpy(stance_ref.why, why, sizeof stance_ref.why);
        ed_log("trade", "팀 기조 기준일 %04d-%02d-%02d: %s (%s)%s", y, m, d, kind_kr[kind], why, changed ? " — 지난달과 바뀜" : "");
    }
    o->kind = stance_ref.kind;
    snprintf(o->why, sizeof o->why, "%s (기준일 %04d-%02d, 지금 %d승 %d패)", stance_ref.why, stance_ref.year, stance_ref.month, o->wins, o->losses);
    pthread_mutex_unlock(&stance_lock);
    return true;
}

#import "planning/journal.h"
// ---- reading an offer (spec 02) --------------------------------------------------------------
static bool is_starter(const uint8_t *team, int id) {
    for (int l = 0; l < 4; l++) for (int k = 0; k < 9; k++) if (rd32(team, TEAM_LINEUPS + l * 0x48 + k * 8) == id) return true;
    for (int k = 0; k < 6; k++) if (rd32(team, TEAM_ROTATION + k * 4) == id) return true;
    return false;
}
static long long future_of(const uint8_t *p) {   // contract money after this season
    int y = p[P_SALARY_YEAR], years = g_contract_years(p); long long sum = 0;   // a signed extension included
    if (y > 14 || years > 30) return 0;
    for (int k = y + 1; k < years; k++) { int v = g_contract_salary(p, k); if (v > 0 && v < 200000000) sum += v; }
    return sum;
}
static bool in_list(const uint8_t *team, int off, int id) { return team && list_has(team + off, id); }
// false: something in the trade does not look like what this code understands (the reason in *why).
static bool read_side(const uint8_t *t, int side, int owner, const uint8_t *my_team, Side *o, char *why, size_t cap) {
    memset(o, 0, sizeof *o);
    o->cash = rd32(t, T_CASH + side * 4); if (o->cash < 0 || o->cash > 500000000) { snprintf(why, cap, "현금 값 %d", o->cash); return false; }
    o->iafa = rd32(t, T_IAFA + side * 4); if (o->iafa < 0 || o->iafa > 500000000) { snprintf(why, cap, "국제 보너스 한도 값 %d", o->iafa); return false; }
    for (int k = 0; k < 5; k++) {
        int r = (int8_t)t[T_PICKS + side * 5 + k]; if (r < 0) { snprintf(why, cap, "지명권 값 %d", r); return false; }
        if (r) o->pk[o->npk++] = (TradePick){ r, rd32(t, T_PICK_TEAM + side * 0x14 + k * 4) };
    }
    const uint8_t *own = g_team(owner);
    for (int k = 0; k < T_MAXP; k++) {
        int id = rd32(t, T_PLAYERS + side * T_SIDE + k * 4);
        if (id == 0) continue;
        uint8_t *p = id > 0 ? g_player(id) : NULL;
        if (!p || (rd32(p, P_TEAM) != owner && rd32(p, P_ORG) != owner && !g_in_org(owner, id))) { snprintf(why, cap, "선수 #%d의 소속이 제안과 달라요", id); return false; }
        int ovr = g_ovr(p, 0), pot = g_pot(p, 0), age = rd16(p, P_AGE), keep = t[T_KEEP + side * 10 + k];
        if (ovr <= 0 || ovr > 100 || pot > 100) { snprintf(why, cap, "선수 #%d 레이팅을 읽지 못함", id); return false; }
        if (keep > 100) { snprintf(why, cap, "선수 #%d 연봉 보조 %d%%", id, keep); return false; }
        PInfo *q = &o->p[o->n++];
        q->reliever = p[P_POSITION] == 1 && p[P_ROLE_PITCH] != 11;   // a pitcher who is not a starter on his club
        q->id = id; q->pos = p[P_POSITION]; q->age = age; q->ovr = ovr; q->pot = pot; q->keep = keep;
        q->salary = g_salary_now(p); q->later = future_of(p);
        int left = g_contract_years(p) - p[P_SALARY_YEAR]; q->years_left = left < 0 || left > 30 ? 0 : left;
        q->active = in_list(own, TEAM_ACTIVE, id); q->on40 = in_list(own, TEAM_SECONDARY, id);
        q->starter = my_team && is_starter(my_team, id); q->ntc = p[PB_NO_TRADE] != 0;
        if (!g_player_name(p, q->name, sizeof q->name)) snprintf(q->name, sizeof q->name, "#%d", id);
        o->active += q->active; o->salary += q->salary; o->later += q->later;
        // what the club taking him pays: the part the sending club does not keep
        o->pay_now += (long long)llround(q->salary * (100 - keep) / 100.0); o->pay_later += (long long)llround(q->later * (100 - keep) / 100.0);
    }
    return true;
}
// Order-free key of the offer's terms: reordered assets are the same offer, changed ones a new revision.
static uint64_t fnv(uint64_t h, long long v) { for (int i = 0; i < 8; i++) { h ^= (uint8_t)(v >> (8 * i)); h *= 1099511628211ULL; } return h; }
static int cmp_ll(const void *a, const void *b) { long long x = *(const long long *)a, y = *(const long long *)b; return x < y ? -1 : x > y; }
static uint64_t terms_hash(int other, const Side *give, const Side *get) {
    uint64_t h = fnv(1469598103934665603ULL, other);
    const Side *s2[2] = { give, get };
    for (int s = 0; s < 2; s++) {
        long long v[T_MAXP + 5]; int n = 0;
        for (int i = 0; i < s2[s]->n; i++) v[n++] = (long long)s2[s]->p[i].id * 1000 + s2[s]->p[i].keep;
        for (int i = 0; i < s2[s]->npk; i++) v[n++] = -((long long)s2[s]->pk[i].team * 100 + s2[s]->pk[i].round);
        qsort(v, n, sizeof *v, cmp_ll);
        h = fnv(h, 0x5eed0000 + s);
        for (int i = 0; i < n; i++) h = fnv(h, v[i]);
        h = fnv(h, s2[s]->cash); h = fnv(h, s2[s]->iafa);
    }
    return h;
}

// ---- one offer through the pipeline ---------------------------------------------------------
static TPolicy policy_of(const TradePolicy *t) {
    return (TPolicy){ .accept_margin = t->accept_margin_c / 100.0, .reject_margin = t->reject_margin_c / 100.0, .loss_limit = t->loss_limit_c / 100.0,
                      .lambda = t->lambda_pct / 100.0, .min_coverage = t->min_coverage_pct / 100.0, .max_gap = t->max_gap_c / 100.0, .tail_share = 0.10 };
}
uint32_t trade_policy_version(const TradePolicy *t) {
    uint64_t h = 1469598103934665603ULL;
    const int v[] = { 2, t->auto_accept, t->auto_reject, t->accept_margin_c, t->reject_margin_c, t->loss_limit_c, t->lambda_pct, t->min_coverage_pct,
                      t->max_gap_c, t->cash_out_k, t->cash_season_k, t->guarantee_k, t->prospects_out, t->picks_out, t->same_team_season,
                      t->protect_pot, t->over_limit_reject, t->stance, t->auto_types, t->stop_fails, t->no_hold };
    for (size_t i = 0; i < sizeof v / sizeof *v; i++) h = fnv(h, v[i]);
    for (int i = 0; i < t->nprotect; i++) { h = fnv(h, t->protect[i].id); h = fnv(h, t->protect[i].level); }
    return (uint32_t)(h ^ h >> 32);
}
static void assets_of(const Work *w, TradeAssets *A) {
    memset(A, 0, sizeof *A); A->stance = -1; A->seed = (unsigned)(w->hash ^ w->hash >> 32);
    for (int i = 0; i < w->get.n; i++) { A->in_ids[A->nin] = w->get.p[i].id; A->in_keep[A->nin++] = (unsigned char)w->get.p[i].keep; }
    for (int i = 0; i < w->give.n; i++) { A->out_ids[A->nout] = w->give.p[i].id; A->out_keep[A->nout++] = (unsigned char)w->give.p[i].keep; }
    for (int i = 0; i < w->get.npk; i++) A->pin[A->npin++] = w->get.pk[i];
    for (int i = 0; i < w->give.npk; i++) A->pout[A->npout++] = w->give.pk[i];
    A->cash_in = w->get.cash; A->cash_out = w->give.cash; A->partner = w->other;
}
// The gap between the per-player scenario model and the re-optimised rosters: the mean residual over
// the fully re-optimised scenarios; without them the stress paths.
static double model_gap(const TradeEval *e) { return e->nfull ? fabs(e->resid_mean) : fmax(fabs(e->gap_bad), fabs(e->gap_good)); }
static TStats stats_of(const TradeEval *e, double shift, const TPolicy *P) {
    double d[TA_SC]; for (int s = 0; s < e->nsc; s++) d[s] = e->sc[s] + shift;
    TPolicy adjusted=*P;
    if (e->downside>0) adjusted.lambda=e->downside;
    TStats result=tp_stats(d,NULL,e->nsc,model_gap(e),&adjusted);
    // Keep the scenario distribution and actual downside intact.
    if (result.n>0) {
        result.score+=e->title_value;
        result.lo+=e->title_value;
        result.hi+=e->title_value;
    }
    return result;
}
int trade_decide_eval(const TradeEval *e, double shift, const TPolicy *P, bool in_best, unsigned *codes, TStats *out) {
    TStats s = stats_of(e, shift, P); if (out) *out = s;
    return tp_decide(&s, P, e->coverage, model_gap(e), in_best, codes);
}
// Smallest extra (in wins, spread over every scenario alike) that makes the deal an accept; < 0 none up to `top`.
double trade_shift_to_accept(const TradeEval *e, const TPolicy *P, double top) {
    if (trade_decide_eval(e, 0, P, true, NULL, NULL) == TD_ACCEPT) return 0;
    if (trade_decide_eval(e, top, P, true, NULL, NULL) != TD_ACCEPT) return -1;
    double lo = 0, hi = top;
    for (int i = 0; i < 40; i++) { double m = (lo + hi) / 2; if (trade_decide_eval(e, m, P, true, NULL, NULL) == TD_ACCEPT) hi = m; else lo = m; }
    return hi;
}

// Season tallies from the log: deals accepted this year, with one club, cash sent.
typedef struct { int accepted, same_team; long long cash_out; } Tally;
static Tally tally_of(const char *save, int year, NSString *team) {
    Tally t = { 0 };
    for (NSDictionary *r in trade_read_lines(trade_save_file(save, ".jsonl"))) {
        if (![r[@"exec"] isEqual:@"verified"] || ![r[@"result"] isEqual:@"수락"] || [r[@"date"] intValue] != year) continue;
        t.accepted++; if ([r[@"team"] isEqual:team]) t.same_team++;
        t.cash_out += [r[@"cash_out"] longLongValue];
    }
    return t;
}
static int last_revision(const char *save, int trade_id, int other, uint64_t hash, bool *same) {
    int rev = 0; *same = false; NSString *hx = [NSString stringWithFormat:@"%016llx", (unsigned long long)hash];
    for (NSDictionary *r in trade_read_lines(trade_save_file(save, ".jsonl"))) {
        NSDictionary *o = r[@"offer"]; if (![o isKindOfClass:NSDictionary.class]) continue;
        if ([o[@"id"] intValue] != trade_id || [o[@"team_id"] intValue] != other) continue;
        rev = [o[@"rev"] intValue]; *same = [o[@"hash"] isEqual:hx];
    }
    return rev;
}

// Eligibility and my rules (spec 03, 09 steps 1-3).
static void check_rules(Work *w, const SaveOptions *opt, int year) {
    const TradePolicy *tp = &opt->trade; const char *save = g_save_raw();
    uint8_t *my_team = g_team(w->mine == 0 ? rd32(w->t, T_TEAM0) : rd32(w->t, T_TEAM0 + 4));
    if (!w->readable) { w->codes |= TC_MISSING_MATERIAL_DATA; w->force_hold = true; return; }
    if (w->get.iafa || w->give.iafa) { w->codes |= TC_UNSUPPORTED_ASSET; w->force_hold = true; }
    for (int i = 0; i < w->give.n; i++) if (w->give.p[i].ntc) { w->codes |= TC_NEEDS_CONSENT; w->force_hold = true; }
    // Price any live offer. Legality remains the game's decision.
    if (!my_team || !afford_fn || !still_valid_fn) {
        w->codes |= TC_MISSING_MATERIAL_DATA; w->force_hold=true;
    }
    int reason = 0;
    if (afford_fn && !afford_fn(w->t, w->mine, &reason)) { w->codes |= TC_BLOCKED_RULE; w->force_hold = true; }
    // protected players and prospects
    for (int i = 0; i < w->give.n; i++) {
        const PInfo *q = &w->give.p[i];
        for (int j = 0; j < tp->nprotect; j++) if (tp->protect[j].id == q->id) {
            if (tp->protect[j].level == TPROT_NEVER) { w->codes |= TC_NEVER_TRADE; if (tp->auto_reject) w->force_reject = true; else w->force_hold = true; }
            else if (tp->protect[j].level == TPROT_MANUAL) { w->codes |= TC_POLICY_REVIEW; w->force_hold = true; }
        }
        bool prospect = !q->active && q->age <= 25;
        w->prospects_out += prospect;
        if (prospect && tp->protect_pot > 0 && q->pot >= tp->protect_pot) { w->codes |= TC_POLICY_REVIEW; w->force_hold = true; }
    }
    // limits I set (spec 03): past one, my call unless I made it a reason to reject
    w->delta = w->get.pay_now - w->give.pay_now - w->get.cash + w->give.cash;
    w->guar = w->get.pay_later;
    NSString *tn = [NSString stringWithUTF8String:w->tname] ?: @"";
    Tally ty = save ? tally_of(save, year, tn) : (Tally){ 0 };
    bool over = false;
    if (w->delta > (long long)opt->trade_salary_k * 1000) over = true;
    if (my_team && w->delta > 0 && g_room(my_team) - w->delta < 0) over = true;
    if (ty.accepted >= opt->trade_max_season) over = true;
    if (tp->cash_out_k >= 0 && w->give.cash > (long long)tp->cash_out_k * 1000) over = true;
    if (tp->cash_season_k >= 0 && ty.cash_out + w->give.cash > (long long)tp->cash_season_k * 1000) over = true;
    if (tp->guarantee_k >= 0 && w->guar > (long long)tp->guarantee_k * 1000) over = true;
    if (tp->prospects_out >= 0 && w->prospects_out > tp->prospects_out) over = true;
    if (tp->picks_out >= 0 && w->give.npk > tp->picks_out) over = true;
    if (tp->same_team_season >= 0 && ty.same_team >= tp->same_team_season) over = true;
    if (over) { w->codes |= TC_OVER_LIMIT; if (tp->over_limit_reject && tp->auto_reject) w->force_reject = true; else w->force_hold = true; }
    // roster room: newcomers off their club's active roster need a spot on mine; a full 40-man needs a move
    if (w->get.active > w->give.active + 1) { w->codes |= TC_ROSTER_MOVE; w->force_hold = true; }
    if (tp->paused) { w->codes |= TC_PAUSED; }
}

static void evaluate(Work *w, const TPolicy *P) {
    clock_t t0 = clock();
    assets_of(w, &w->A);
    w->evaluated = stove_trade_eval(&w->A, &w->ev);
    w->secs = (double)(clock() - t0) / CLOCKS_PER_SEC;
    if (!w->evaluated) { w->codes |= TC_MISSING_MATERIAL_DATA; w->force_hold = true; return; }
    if (w->ev.r40[2] > 0 && w->ev.r40[1] > w->ev.r40[2]) { w->codes |= TC_ROSTER_MOVE; w->force_hold = true; }
    if (w->ev.over_budget) { w->codes |= TC_OVER_LIMIT; w->force_reject = true; }
    // a pick I send whose value the league's drafts cannot tell: not given away blind
    if (w->ev.coverage < 1 && w->give.npk) { w->codes |= TC_LOW_COVERAGE; w->force_reject = true; }
    w->gap = model_gap(&w->ev);
    w->st = stats_of(&w->ev, 0, P);
}
// The deal's drivers (spec 15): each asset's own effect, the deal re-valued without it (each roster
// re-optimised again). The same runs give the counter-terms of one change (spec 13).
static void drivers(Work *w, const TPolicy *P) {
    w->nd = 0;
    TradeEval *e = calloc(1, sizeof *e); if (!e) return;
    for (int kind = 0; kind < 5 && w->nd < MAXD; kind++) {
        int n = kind == 0 ? w->get.n : kind == 1 ? w->give.n : kind == 2 ? w->get.npk : kind == 3 ? w->give.npk : (w->get.cash || w->give.cash);
        for (int i = 0; i < n && w->nd < MAXD; i++) {
            TradeAssets A = w->A; A.reopt_s = 0.15f;   // a smaller re-optimisation budget for each of these runs
            Driver *d = &w->drv[w->nd]; memset(d, 0, sizeof *d); d->kind = kind; d->idx = i;
            if (kind == 0) { for (int j = i; j < A.nin - 1; j++) { A.in_ids[j] = A.in_ids[j + 1]; A.in_keep[j] = A.in_keep[j + 1]; } A.nin--; snprintf(d->name, sizeof d->name, "%s (받음)", w->get.p[i].name); }
            if (kind == 1) { for (int j = i; j < A.nout - 1; j++) { A.out_ids[j] = A.out_ids[j + 1]; A.out_keep[j] = A.out_keep[j + 1]; } A.nout--; snprintf(d->name, sizeof d->name, "%s (보냄)", w->give.p[i].name); }
            if (kind == 2) { for (int j = i; j < A.npin - 1; j++) A.pin[j] = A.pin[j + 1]; A.npin--; snprintf(d->name, sizeof d->name, "%dR 지명권 (받음)", w->get.pk[i].round); }
            if (kind == 3) { for (int j = i; j < A.npout - 1; j++) A.pout[j] = A.pout[j + 1]; A.npout--; snprintf(d->name, sizeof d->name, "%dR 지명권 (보냄)", w->give.pk[i].round); }
            if (kind == 4) { A.cash_in = A.cash_out = 0; snprintf(d->name, sizeof d->name, "현금 (%s)", money_move((w->get.cash - w->give.cash), 1)); }
            if (A.nin + A.nout + A.npin + A.npout == 0 && !(A.cash_in || A.cash_out)) continue;
            if (!stove_trade_eval(&A, e)) continue;
            d->ok = true; d->st = stats_of(e, 0, P); d->war = w->st.mean - d->st.mean;
            d->dec = trade_decide_eval(e, 0, P, true, NULL, NULL);
            d->cash_accept = e->dpw > 0 ? trade_shift_to_accept(e, P, 200e6 / e->dpw) * e->dpw : -1;
            w->nd++;
        }
    }
    free(e);
}

// ---- answering ------------------------------------------------------------------------------
static bool mine_now(int my, int id) { uint8_t *p = g_player(id); return p && (rd32(p, P_TEAM) == my || rd32(p, P_ORG) == my || g_in_org(my, id)); }
// After an accepted trade, what actually changed (spec 14): every player where the deal puts him, my
// payroll against the expected change.
static bool reconcile(Work *w, long long payroll_before, long long cash_before, char *out, size_t cap) {
    int my = w->mine == 0 ? rd32(w->t, T_TEAM0) : rd32(w->t, T_TEAM0 + 4);
    int bad = 0; size_t l = 0; out[0] = 0;
    for (int i = 0; i < w->get.n; i++) if (!mine_now(my, w->get.p[i].id)) { bad++; l += snprintf(out + l, cap - l, "%s 소속 불일치. ", w->get.p[i].name); if (l >= cap) l = cap - 1; }
    for (int i = 0; i < w->give.n; i++) if (mine_now(my, w->give.p[i].id)) { bad++; l += snprintf(out + l, cap - l, "%s 소속 불일치. ", w->give.p[i].name); if (l >= cap) l = cap - 1; }
    uint8_t *team = g_team(my);
    if (team && l < cap) {
        long long now = g_payroll(team), exp = payroll_before + w->delta + w->get.cash - w->give.cash;
        l += snprintf(out + l, cap - l, "페이롤 %s → %s (예상 %s%s). ", money_text(payroll_before, 2), money_text(now, 2), money_text(exp, 2),
                      llabs(now - exp) > 100000 ? ", 차이 있음 — 연봉 보조 반영 방식 확인 필요" : "");
        if (cash_fn && cash_before >= 0 && l < cap) {   // the cash the club can still use in trades
            long long c1 = cash_fn(team), dc = c1 - cash_before, ec = (long long)w->get.cash - w->give.cash;
            l += snprintf(out + l, cap - l, "트레이드 가용 현금 %s → %s (거래 현금 %s%s). ", money_text(cash_before, 2), money_text(c1, 2), money_move(ec, 2),
                          ec && llabs(dc - ec) > 100000 ? ", 변화가 달라요 — 표시만" : "");
        }
        if ((w->get.npk || w->give.npk) && l < cap) l += snprintf(out + l, cap - l, "지명권 소유 위치를 게임에서 찾지 못해 지명권 이동은 대조하지 못해요.");
    }
    if (!bad && l == 0) snprintf(out, cap, "일치");
    return bad == 0;
}

// Whose the players of the deal are now, one bit each.
static uint32_t holdings(const Work *w, int my) {
    uint32_t h = 0;
    for (int i = 0; i < w->get.n; i++) h |= (uint32_t)mine_now(my, w->get.p[i].id) << i;
    for (int i = 0; i < w->give.n; i++) h |= (uint32_t)mine_now(my, w->give.p[i].id) << (T_MAXP + i);
    return h;
}
static void do_reject(Work *w, const char *save, NSString *key) {
    int my = w->mine == 0 ? rd32(w->t, T_TEAM0) : rd32(w->t, T_TEAM0 + 4);
    uint32_t before = holdings(w, my);
    trade_journal(save, key, @"intent", @{ @"decision": @"reject" });
    trade_journal(save, key, @"sent", nil);
    reputation_fn(w->t, REP_REJECTED);   // what the mail's reject button does
    w->t[T_DONE] = 1;
    trade_journal(save, key, @"observed", @{ @"done": @(w->t[T_DONE]) });
    bool ok = holdings(w, my) == before;   // nobody moved (one may have left earlier, in another deal)
    strlcpy(w->reconcile, ok ? "일치" : "거절했는데 선수 소속이 바뀌었어요", sizeof w->reconcile);
    trade_journal(save, key, ok ? @"verified" : @"mismatch", @{ @"reconcile": [NSString stringWithUTF8String:w->reconcile] ?: @"" });
    strlcpy(w->exec, ok ? "verified" : "failed", sizeof w->exec); strlcpy(w->action, "거절함", sizeof w->action);
}
// true: the trade went through and matched.
static bool do_accept(Work *w, const char *save, NSString *key) {
    int my = w->mine == 0 ? rd32(w->t, T_TEAM0) : rd32(w->t, T_TEAM0 + 4);
    long long before = g_team(my) ? g_payroll(g_team(my)) : 0, cash0 = g_team(my) && cash_fn ? cash_fn(g_team(my)) : -1;
    trade_journal(save, key, @"intent", @{ @"decision": @"accept" });
    strlcpy(w->exec, "applying", sizeof w->exec);
    trade_journal(save, key, @"sent", nil);
    uint8_t done = make_trade_fn(w->t, 0, 0);
    trade_journal(save, key, @"observed", @{ @"game_result": @(done) });
    w->executed = done;
    if (!done) {
        trade_journal(save, key, @"failed", nil);
        strlcpy(w->exec, "failed", sizeof w->exec);
        return false;
    }
    bool ok = reconcile(w, before, cash0, w->reconcile, sizeof w->reconcile);
    trade_journal(save, key, ok ? @"verified" : @"mismatch", @{ @"reconcile": [NSString stringWithUTF8String:w->reconcile] ?: @"" });
    strlcpy(w->exec, ok ? "verified" : "uncertain", sizeof w->exec); strlcpy(w->action, "수락함", sizeof w->action);
    if (!ok) {   // the ledger does not match: stop answering by myself until I look
        SaveOptions o = store_options(save); o.trade.paused = 1; store_set_options(save, o);
        ed_log("trade", "트레이드 후 대조 불일치: 자동 처리를 멈춰요 (%s)", w->reconcile);
    }
    return ok;
}

// Stop rule (spec 16): executions that failed or did not match, in a row since the last verified one
// or since I resumed; at the policy's count the editor stops answering by itself.
static int failures_in_row(const char *save) {
    int n = 0;
    for (NSDictionary *r in trade_read_lines(trade_save_file(save, "-journal.jsonl"))) {
        NSString *st = r[@"stage"];
        if ([st isEqual:@"verified"] || [st isEqual:@"resumed"]) n = 0;
        else if ([st isEqual:@"failed"] || [st isEqual:@"mismatch"]) n++;
    }
    return n;
}
static void stop_check(const char *save, SaveOptions *opt) {
    if (opt->trade.paused || opt->trade.stop_fails <= 0) return;
    int n = failures_in_row(save);
    if (n < opt->trade.stop_fails) return;
    SaveOptions o = store_options(save); o.trade.paused = 1; store_set_options(save, o); opt->trade.paused = 1;
    ed_log("trade", "실행 실패·불일치가 %d번 이어져 자동 처리를 멈춰요 (설정: %d번)", n, opt->trade.stop_fails);
}
void trade_resume(void) {
    const char *save = g_solo_db() ? g_save_raw() : NULL; if (!save) return;
    @autoreleasepool { trade_journal(save, @"resume", @"resumed", nil); }
    SaveOptions o = store_options(save); o.trade.paused = 0; store_set_options(save, o);
    ed_log("trade", "자동 처리 재개");
}
// No hold: an offer that is not clearly worth taking is turned down, the reasons kept on the record.
static int no_hold_dec(int dec, const SaveOptions *opt) { return dec == TD_HOLD && opt->trade.no_hold ? TD_REJECT : dec; }

// Joint value of several offers made together (spec 11): one evaluation of all their assets.
typedef struct { Work *W; int *idx; int n; const TPolicy *P; const SaveOptions *opt; double cache[1 << 6]; bool have[1 << 6]; } Combo;
static double combo_value(unsigned mask, void *ctx) {
    Combo *c = ctx;
    if (c->have[mask]) return c->cache[mask];
    double v = -1e9; int members = 0, last = -1;
    for (int i = 0; i < c->n; i++) if (mask >> i & 1) { members++; last = i; }
    if (members == 1) v = c->W[c->idx[last]].st.score;
    else {
        TradeAssets *A = calloc(1, sizeof *A); TradeEval *e = calloc(1, sizeof *e);
        bool fits = A && e; long long delta = 0, cash = 0, guar = 0; int act_in = 0, act_out = 0;
        if (fits) { A->stance = -1; A->reopt_s = 0.3f; }
        for (int i = 0; fits && i < c->n; i++) if (mask >> i & 1) {
            const Work *w = &c->W[c->idx[i]]; const TradeAssets *a = &w->A;
            if (A->nin + a->nin > TA_MAXP || A->nout + a->nout > TA_MAXP || A->npin + a->npin > TA_MAXK || A->npout + a->npout > TA_MAXK) { fits = false; break; }
            memcpy(A->in_ids + A->nin, a->in_ids, a->nin * sizeof(int)); memcpy(A->in_keep + A->nin, a->in_keep, a->nin); A->nin += a->nin;
            memcpy(A->out_ids + A->nout, a->out_ids, a->nout * sizeof(int)); memcpy(A->out_keep + A->nout, a->out_keep, a->nout); A->nout += a->nout;
            memcpy(A->pin + A->npin, a->pin, a->npin * sizeof(TradePick)); A->npin += a->npin;
            memcpy(A->pout + A->npout, a->pout, a->npout * sizeof(TradePick)); A->npout += a->npout;
            A->cash_in += a->cash_in; A->cash_out += a->cash_out; A->seed ^= a->seed;
            delta += w->delta; cash += w->give.cash; guar += w->guar; act_in += w->get.active; act_out += w->give.active;
        }
        // limits and roster room hold for the set as a whole
        if (fits && delta>0) {
            uint8_t *team=g_team(g_my_team());
            if (!team || delta>g_room(team) || delta>(long long)c->opt->trade_salary_k*1000) fits=false;
        }
        if (fits && c->opt->trade.cash_out_k >= 0 && cash > (long long)c->opt->trade.cash_out_k * 1000 * members) fits = false;
        if (fits && c->opt->trade.guarantee_k >= 0 && guar > (long long)c->opt->trade.guarantee_k * 1000) fits = false;
        if (fits && act_in > act_out + 1) fits = false;
        if (fits && stove_trade_eval(A, e) && !e->over_budget && !(e->r40[2] > 0 && e->r40[1] > e->r40[2])) v = stats_of(e, 0, c->P).score;
        free(A); free(e);
    }
    c->cache[mask] = v; c->have[mask] = true;
    return v;
}
static unsigned conflicts(const Work *a, const Work *b) {
    for (int i = 0; i < a->give.n; i++) for (int j = 0; j < b->give.n; j++) if (a->give.p[i].id == b->give.p[j].id) return 1;
    for (int i = 0; i < a->give.npk; i++) for (int j = 0; j < b->give.npk; j++)
        if (a->give.pk[i].round == b->give.pk[j].round && a->give.pk[i].team == b->give.pk[j].team) return 1;
    return 0;
}

// The offers to answer when check_trades returns: the ones it just made, and those waiting in the mail.
typedef struct { void *from, *to; uint8_t *t; bool mailed; } Offer;
static Offer *Q; static int nq, capq; static bool collecting;
static bool enqueue(Offer o) {
    if (nq == capq) {   // deadline day brings dozens at once
        int cap = capq ? capq * 2 : 16; Offer *q = realloc(Q, cap * sizeof *q);
        if (!q) return false;
        Q = q; capq = cap;
    }
    Q[nq++] = o; return true;
}
// Offers other clubs made to me that are still open in the mail, as the game lists them
// (DATABASE::get_submitted_trades_to_team): submitted, to my club, not closed; one I
// took that waits for its players to clear waivers (make_trade sets 0xce) is no longer an offer. My own offers to others
// have my club on the first side and are left alone.
static void enqueue_mailed(void) {
    uint8_t *db = g_db(), **list = db ? rdptr(db, DB_TRADES) : NULL;
    int my = g_my_team(), count = list ? rd32(db, DB_NTRADES) : 0, made = nq;
    for (int i = 0; i < count; i++) {
        uint8_t *t = list[i]; bool known = false;
        if (!t || t[T_DONE] || !t[T_SUBMITTED] || !t[T_PROPOSED] || t[T_WAIVERS] || rd32(t, T_TEAM0 + 4) != my) continue;
        for (int k = 0; k < made && !known; k++) known = Q[k].t == t;
        if (!known) enqueue((Offer){ g_team(rd32(t, T_TEAM0)), g_team(my), t, true });
    }
}

int trade_decline_all(void) {
    if (!g_solo_db() || !reputation_fn) return 0;
    int had = nq, said = 0; enqueue_mailed();
    for (int i = had; i < nq; i++) { uint8_t *t = Q[i].t; char club[96] = "?"; g_team_name(rd32(t, T_TEAM0), club, sizeof club); reputation_fn(t, REP_REJECTED); t[T_DONE] = 1; said++; ed_log("trade", "%s의 트레이드 제안을 거절했어요", club); }
    nq = had; return said;
}

static void read_work(Work *w, int my) {
    uint8_t *t = w->t;
    w->mine = rd32(t, T_TEAM0 + 4) == my ? 1 : 0;
    w->other = rd32(t, T_TEAM0 + 4 * (1 - w->mine)); w->id = rd32(t, T_ID);
    if (!g_team_name(w->other, w->tname, sizeof w->tname)) snprintf(w->tname, sizeof w->tname, "팀 #%d", w->other);
    uint8_t *my_team = g_team(my);
    w->readable = read_side(t, w->mine, my, my_team, &w->give, w->problem, sizeof w->problem) &&
                  read_side(t, 1 - w->mine, w->other, NULL, &w->get, w->problem, sizeof w->problem);
    int y = (uint16_t)rd16(t, T_DEADLINE + 8), dd = t[T_DEADLINE + 0xa], mm = t[T_DEADLINE + 0xb];
    if (y > 1800 && y < 3000 && mm >= 1 && mm <= 12 && dd >= 1 && dd <= 31) { w->dy = y; w->dm = mm; w->dd = dd; }
    if (w->readable) w->hash = terms_hash(w->other, &w->give, &w->get);
}
static int cmp_deadline(const void *a, const void *b) {
    const Work *x = *(Work *const *)a, *y = *(Work *const *)b;
    int kx = x->dy ? x->dy * 400 + x->dm * 32 + x->dd : 1 << 30, ky = y->dy ? y->dy * 400 + y->dm * 32 + y->dd : 1 << 30;
    return kx < ky ? -1 : kx > ky;
}

// Hands today's offers back to the game, which mails them; those in the mail already stay there.
static void give_back(int n) { for (int i = 0; i < n; i++) if (!Q[i].mailed) orig_proposal(Q[i].from, Q[i].to, Q[i].t); }
// Every open offer to my club, answered together.
static void process_batch(void) {
    const char *save = g_solo_db() ? g_save_raw() : NULL;
    int my = g_my_team(), n = nq; nq = 0;
    if (!save || my <= 0) { give_back(n); return; }
    SaveOptions opt = opts_of(save);
    stop_check(save, &opt);
    TPolicy P = policy_of(&opt.trade);
    TradePhilosophy ph; trade_philosophy(&ph);
    int year, month, day; g_date(&year, &month, &day);
    Work *W = calloc(n, sizeof *W);
    if (!W) { give_back(n); return; }
    @autoreleasepool {
        // 1-3: read, close what is closed, rules
        for (int i = 0; i < n; i++) {
            Work *w = &W[i]; w->from = Q[i].from; w->to = Q[i].to; w->t = Q[i].t; w->mailed = Q[i].mailed; w->dec = TD_HOLD;
            read_work(w, my);
            bool same = false;
            if (w->readable) { int last = last_revision(save, w->id, w->other, w->hash, &same); w->rev = same ? last : last + 1; }
            if (still_valid_fn && !still_valid_fn(w->t)) w->codes |= TC_STALE;
            check_rules(w, &opt, year);
            if (w->readable && !(w->codes & TC_STALE)) evaluate(w, &P);
        }
        // 4: the best set of offers that can go together, among those worth taking alone
        int cand[6], nc = 0;
        for (int i = 0; i < n; i++) {
            Work *w = &W[i]; if (!w->evaluated || w->force_hold || w->force_reject || (w->codes & TC_STALE)) continue;
            w->econ = tp_decide(&w->st, &P, w->ev.coverage, w->gap, true, NULL);
            if (w->econ == TD_ACCEPT && nc < 6) cand[nc++] = i;
        }
        unsigned best = 0;
        if (nc > 1) {
            unsigned conf[6] = { 0 };
            for (int a = 0; a < nc; a++) for (int b = 0; b < nc; b++) if (a != b && conflicts(&W[cand[a]], &W[cand[b]])) conf[a] |= 1u << b;
            Combo *C = calloc(1, sizeof *C);
            if (C) { C->W = W; C->idx = cand; C->n = nc; C->P = &P; C->opt = &opt; double v; best = tp_best_set(nc, conf, combo_value, C, &v); free(C); }
        } else if (nc == 1) best = 1;
        for (int a = 0; a < nc; a++) W[cand[a]].in_best = best >> a & 1;
        // 5: the recommendation of each
        for (int i = 0; i < n; i++) {
            Work *w = &W[i];
            if (w->codes & TC_STALE) { w->dec = TD_HOLD; continue; }
            // nothing goes to the mail: what the editor cannot take as it is (consent, roster moves,
            // data it could not read, my protections and limits) is turned down, the reasons kept
            if (w->force_reject || !w->evaluated || w->force_hold) { w->dec = TD_REJECT; if (w->evaluated) drivers(w, &P); continue; }
            bool in_best = true; for (int a = 0; a < nc; a++) if (cand[a] == i) in_best = W[i].in_best;
            w->dec = no_hold_dec(trade_decide_eval(&w->ev, 0, &P, in_best, &w->codes, &w->st), &opt);
            if (w->dec != TD_ACCEPT) drivers(w, &P);   // counter-terms for what is not taken as it is
            else if (n == 1) drivers(w, &P);
        }
        // conflicts with the other offers
        NSMutableArray<NSMutableArray *> *conf_txt = [NSMutableArray array];
        for (int i = 0; i < n; i++) {
            [conf_txt addObject:[NSMutableArray array]];
            for (int j = 0; j < n; j++) if (i != j && W[i].readable && W[j].readable && conflicts(&W[i], &W[j]))
                [conf_txt[i] addObject:[NSString stringWithFormat:@"%@ 제안과 같은 선수·지명권을 요구해요", [NSString stringWithUTF8String:W[j].tname] ?: @"?"]];
        }
        // answer: accepts in deadline order, re-checking the state after each; then the rest
        Work *order[n]; for (int i = 0; i < n; i++) order[i] = &W[i];
        qsort(order, n, sizeof *order, cmp_deadline);
        bool moved = false;
        for (int k = 0; k < n; k++) {
            Work *w = order[k];
            if (moved && still_valid_fn && !still_valid_fn(w->t)) { w->codes |= TC_STALE; w->dec = TD_REJECT; }   // an earlier deal took a player of this one
            // execution key: save + trade id + revision + decision (the save's branch is the save itself here)
            NSString *key = [NSString stringWithFormat:@"%@|%d|%d|%d|%@", trade_save_file(save, "").lastPathComponent, w->id, w->other, w->rev,
                             w->dec == TD_ACCEPT ? @"accept" : w->dec == TD_REJECT ? @"reject" : @"hold"];
            if (w->codes & TC_STALE) {   // closed or no longer possible: no action, as the game would drop it
                strlcpy(w->exec, "stale", sizeof w->exec); strlcpy(w->action, "이미 성립할 수 없어 닫음", sizeof w->action);
                w->t[T_DONE] = 1;
            } else {
                char why_not[80] = "";
                if (w->dec == TD_ACCEPT) {
                    NSString *prev = trade_journal_last(save, key);
                    bool can = !opt.trade.paused && !prev;
                    if (opt.trade.paused) strlcpy(why_not, "자동 처리 정지 중", sizeof why_not);
                    if (prev && ![prev isEqual:@"verified"]) w->codes |= TC_EXEC_UNCERTAIN;
                    if (prev) { w->codes |= TC_DUPLICATE; strlcpy(why_not, "같은 제안을 이미 처리함", sizeof why_not); }
                    if (can && moved) {   // an earlier deal changed my roster: value this one again before answering
                        Work again = *w; again.codes = 0; again.force_hold = false;
                        read_work(&again, my);
                        if (!again.readable || again.hash != w->hash || (still_valid_fn && !still_valid_fn(w->t))) { w->codes |= TC_STALE; can = false; strlcpy(why_not, "앞 거래 뒤 성립 불가", sizeof why_not); }
                        else {
                            again.prospects_out=0;
                            check_rules(&again,&opt,year);
                            evaluate(&again, &P);
                            unsigned c2 = 0;
                            if (!again.evaluated || again.force_reject || again.force_hold || trade_decide_eval(&again.ev, 0, &P, true, &c2, NULL) != TD_ACCEPT) { w->codes |= c2; can = false; strlcpy(why_not, "앞 거래 뒤 다시 따져 보니 기준 미달", sizeof why_not); }
                            else { w->ev = again.ev; w->st = again.st; }
                        }
                    }
                    if (can && still_valid_fn && !still_valid_fn(w->t)) { w->codes |= TC_STALE; can = false; strlcpy(why_not, "제안이 더는 유효하지 않음", sizeof why_not); }
                    if (can) {
                        strlcpy(w->exec, "eligible", sizeof w->exec);
                        moved |= do_accept(w, save, key); stop_check(save, &opt);
                        if (!w->executed) strlcpy(why_not, "게임이 트레이드를 완료하지 못함", sizeof why_not);
                    }
                }
                if (!(w->dec == TD_ACCEPT && w->executed)) {   // every other answer is a rejection
                    bool was_accept = w->dec == TD_ACCEPT;
                    w->dec = TD_REJECT;
                    NSString *rkey = [NSString stringWithFormat:@"%@|%d|%d|%d|reject", trade_save_file(save, "").lastPathComponent, w->id, w->other, w->rev];
                    strlcpy(w->exec, "eligible", sizeof w->exec);
                    do_reject(w, save, rkey); stop_check(save, &opt);
                    if (was_accept) snprintf(w->action, sizeof w->action, "거절함 (수락 기준은 넘었지만 %s)", why_not[0] ? why_not : "실행할 수 없음");
                }
            }
            NSMutableDictionary *rec = trade_record_of(w, &P, &opt, &ph);
            rec[@"exec"] = @(w->exec); rec[@"action"] = @(w->action);
            rec[@"codes"] = trade_codes_json(w->codes, false); rec[@"reasons"] = trade_codes_json(w->codes, true);
            if (w->reconcile[0]) rec[@"reconcile"] = [NSString stringWithUTF8String:w->reconcile] ?: @"";
            NSInteger wi = w - W;
            if ([conf_txt[wi] count]) rec[@"conflicts"] = conf_txt[wi];
            if (nc > 1) {
                NSMutableArray *names = [NSMutableArray array];
                for (int a = 0; a < nc; a++) if (best >> a & 1) [names addObject:[NSString stringWithUTF8String:W[cand[a]].tname] ?: @"?"];
                rec[@"best_set"] = names;
            }
            rec[@"key"] = key;
            trade_log_append(save, rec);
            ed_log("trade", "%s 제안: %s · %s (%s)", w->tname, td_kr[w->dec], w->action, w->exec);
        }
    }
    free(W);
}

// A trade of mine: asked again now, then made the way the game's own trade page does (TRADE::make_trade on a trade the league never held), journaled, matched and logged like an answer.
bool trade_send(const Deal *d, TradeSent *o) {
    *o = (TradeSent){ 0 }; const char *save = g_solo_db() ? g_save_raw() : NULL; int my = g_my_team(); static DealAnswer a;
    if (!save || my <= 0 || !g_owner_thread() || !make_trade_fn || !still_valid_fn || !trade_deal(d, &a)) { strlcpy(o->said, "지금은 거래할 수 없어요. 새로고침한 뒤 다시 시도해 주세요.", sizeof o->said); return false; }
    if (!a.allowed) { snprintf(o->said, sizeof o->said, "게임 규칙이 이 거래를 막아요. %s", a.stop); return false; }
    if (!a.yes) { strlcpy(o->said, "상대 구단이 이제는 받지 않아요. 다시 찾아 주세요.", sizeof o->said); return false; }
    uint8_t *t = trade_lay(d); Work *w = calloc(1, sizeof *w); if (!t || !w) { free(t); free(w); return false; }   // t is kept for good once the game has seen it
    w->t = t; w->from = g_team(my); w->to = g_team(d->club); w->dec = TD_ACCEPT; read_work(w, my);
    if (!w->readable || !still_valid_fn(t)) { strlcpy(o->said, "선수의 소속이나 상태가 바뀌었어요. 다시 찾아 주세요.", sizeof o->said); free(t); free(w); return false; }
    @autoreleasepool {
        SaveOptions opt = opts_of(save); TPolicy P = policy_of(&opt.trade); TradePhilosophy ph; trade_philosophy(&ph); int y, m, day; g_date(&y, &m, &day);
        w->delta = w->get.pay_now - w->give.pay_now; w->guar = w->get.pay_later; evaluate(w, &P);
        NSString *key = [NSString stringWithFormat:@"%@|mine|%d|%016llx|%04d%02d%02d|accept", trade_save_file(save, "").lastPathComponent, w->other, (unsigned long long)w->hash, y, m, day];
        do_accept(w, save, key); o->done = w->executed;
        if (w->executed) strlcpy(w->action, "우리가 제안해 성사됨", sizeof w->action);
        snprintf(o->said, sizeof o->said, "%s", !w->executed ? "게임이 거래를 완료하지 못했어요." : !strcmp(w->exec, "verified") ? "거래가 성사됐고 선수 이동까지 확인했어요." : "거래는 됐지만 확인한 내용이 예상과 달라요. 게임의 로스터를 확인해 주세요.");
        NSMutableDictionary *rec = trade_record_of(w, &P, &opt, &ph), *offer = [rec[@"offer"] mutableCopy]; offer[@"source"] = @"우리가 먼저 한 제안"; rec[@"offer"] = offer; rec[@"key"] = key;
        if (w->reconcile[0]) rec[@"reconcile"] = [NSString stringWithUTF8String:w->reconcile] ?: @"";
        trade_log_append(save, rec); ed_log("trade", "%s에 우리가 제안: %s (%s)", w->tname, o->said, w->exec);
    }
    free(w); return o->done;
}

// Backtest (spec 16) over this save's log: how often the baselines (ratings alone, contract surplus
// alone) agree with the model's answer, how often my own answers in the mail agree with the model's
// recommendation, and how the players of the trades that happened have moved in rating since.
char *trade_backtest_text(void) {
    const char *save = g_solo_db() ? g_save_raw() : NULL; if (!save) return NULL;
    @autoreleasepool {
        NSArray *L = trade_read_lines(trade_save_file(save, ".jsonl"));
        int n = 0, ag_op = 0, n_sp = 0, ag_sp = 0, man = 0, man_ag = 0, done = 0; double d_in = 0, d_out = 0; int c_in = 0, c_out = 0;
        NSMutableDictionary *last = [NSMutableDictionary dictionary];
        for (NSDictionary *r in L) {
            NSDictionary *o = r[@"offer"]; NSString *k = [o isKindOfClass:NSDictionary.class] ? [NSString stringWithFormat:@"%@|%@", o[@"id"], o[@"team_id"]] : nil;
            NSString *res = r[@"result"]; NSDictionary *src = nil;   // src: a trade that happened, as it was valued
            if ([res isEqual:@"종료"]) {
                if ([r[@"manual"] isKindOfClass:NSString.class] && ![r[@"recommended"] isEqual:@"?"]) {
                    man++;
                    bool acc = [r[@"manual"] isEqual:@"수락"];
                    if ((acc && [r[@"recommended"] isEqual:@"수락"]) || (!acc && [r[@"recommended"] isEqual:@"거절"])) man_ag++;
                }
                if ([r[@"manual"] isEqual:@"수락"] && k) src = last[k];
            } else {
                if (k) last[k] = r;
                if ([res isEqual:@"수락"] || [res isEqual:@"거절"]) {
                    NSDictionary *b = r[@"baseline"];
                    if ([b isKindOfClass:NSDictionary.class]) {
                        n++; if ([b[@"ovr_pot_result"] isEqual:res]) ag_op++;
                        if (b[@"surplus_result"]) { n_sp++; if ([b[@"surplus_result"] isEqual:res]) ag_sp++; }
                    }
                }
                if ([res isEqual:@"수락"] && [r[@"exec"] isEqual:@"verified"]) src = r;
            }
            if (!src) continue;
            done++;
            for (int side = 0; side < 2; side++) for (NSDictionary *pl in src[side ? @"out" : @"in"]) {
                uint8_t *p = g_player([pl[@"id"] intValue]); if (!p) continue;
                int now = g_ovr(p, 0); if (now <= 0 || now > 100) continue;
                double dd = now - [pl[@"ovr"] intValue];
                if (side) { d_out += dd; c_out++; } else { d_in += dd; c_in++; }
            }
        }
        NSMutableString *t = [NSMutableString string];
        if (n) [t appendFormat:@"기준선 일치: 레이팅만 %d/%d (%.0f%%)", ag_op, n, 100.0 * ag_op / n];
        if (n_sp) [t appendFormat:@" · 계약 잉여만 %d/%d (%.0f%%)", ag_sp, n_sp, 100.0 * ag_sp / n_sp];
        if (man) [t appendFormat:@"%@내 메일 답과 권고 일치 %d/%d", t.length ? @" · " : @"", man_ag, man];
        if (done) [t appendFormat:@"%@성사된 %d건: 받은 선수 레이팅 %+.1f (%d명) · 보낸 선수 %+.1f (%d명)", t.length ? @" · " : @"", done,
                   c_in ? d_in / c_in : 0, c_in, c_out ? d_out / c_out : 0, c_out];
        if (!t.length) [t appendString:@"백테스트할 기록이 아직 없어요"];
        [t appendString:@" (이 세이브 기록 기준)"];
        return strdup(t.UTF8String);
    }
}

static void hook_proposal(void *from, void *to, uint8_t *t) {
    if (!collecting) { orig_proposal(from, to, t); return; }
    uintptr_t ret = (uintptr_t)__builtin_return_address(0);
    int my = g_my_team();
    const char *save = g_solo_db() ? g_save_raw() : NULL;
    if (!t || !save || !store_flags(save).trade_auto || my <= 0 || ret < check_start || ret >= check_end || t[T_DONE]) { orig_proposal(from, to, t); return; }
    if (rd32(t, T_TEAM0 + 4) != my && rd32(t, T_TEAM0) != my) { orig_proposal(from, to, t); return; }
    if (!enqueue((Offer){ from, to, t, false })) orig_proposal(from, to, t);   // answered when check_trades returns
}
// Manage only listings placed by this editor during deadline week.
enum { P_BLOCK = 0x888, BLOCK_ON = 2 };
static NSString *block_path(const char *save) {
    uint32_t h = 2166136261u; for (const char *c = save; *c; c++) h = (h ^ (uint8_t)*c) * 16777619u;
    NSString *dir = [@(store_directory()) stringByAppendingPathComponent:@"block"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%08x.json", h]];
}
static int rental_candidates(const SaveOptions *options,int *ids,int cap,double *playoff) {
    if (options->trade.paused) return 0;
    int n=stove_rentals(ids,cap),kept=0;
    TradeEval *e=calloc(1,sizeof *e);
    if (!e) return 0;
    for (int i=0;i<n;i++) {
        int id=ids[i];
        bool protected=false;
        for (int j=0;j<options->trade.nprotect;j++)
            if (options->trade.protect[j].id==id) protected=true;
        uint8_t *player=g_player(id);
        if (protected || !player || player[PB_NO_TRADE] || !g_mine(player)) continue;
        TradeAssets a={.out_ids={id},.nout=1,.stance=-1,.reopt_s=-1};
        if (!stove_trade_eval(&a,e) || e->season_share<=0) continue;
        *playoff=e->playoff[0];
        ClubPolicy c={.flexibility=e->flexibility,.strength=e->strength,.contention=e->contention};
        if (list_rental(c,*playoff,e->playoff[1],e->wins_now[0]-e->wins_now[1],
                        g_salary_now(player)*e->season_share,e->dpw)) ids[kept++]=id;
    }
    free(e);
    return kept;
}
static void deadline_block(void *league) {
    const char *save = g_solo_db() ? g_save_raw() : NULL; int my = g_my_team();
    if (!save || my <= 0) return;
    bool on = store_flags(save).trade_auto;   // off: only take back what the editor put there
    uint8_t *team = g_team(my), *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL;
    if (!lg || lg != league) return;   // check_trades runs per league: mine only
    int y, m, d; g_date(&y, &m, &d); int day = y * 400 + m * 32 + d;
    static int last_day,last_team; static bool last_on; static char last_save[600];
    if (day==last_day && my==last_team && on==last_on && !strcmp(last_save,save)) return;
    last_day=day; last_team=my; last_on=on; strlcpy(last_save,save,sizeof last_save);
    @autoreleasepool {
        NSString *path = block_path(save);
        NSMutableArray *mine = [([NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] ?: NSData.data options:0 error:NULL] ?: @[]) mutableCopy];
        if (![mine isKindOfClass:NSMutableArray.class]) mine = [NSMutableArray array];
        bool week = close_deadline_fn && lg[LG_HAS_DEADLINE] && close_deadline_fn(lg);
        double p=-1;
        int want[64],nw=0,put=0,off=0;
        if (on && week) {
            SaveOptions options=opts_of(save);
            nw=rental_candidates(&options,want,64,&p);
        }
        // off the block: what I put there that should no longer be
        for (NSNumber *k in [mine copy]) {
            bool keep = false; for (int i = 0; i < nw; i++) keep |= want[i] == k.intValue;
            if (keep) continue;
            uint8_t *pl = g_player(k.intValue);
            if (pl && pl[P_BLOCK] == BLOCK_ON && rd32(pl, P_TEAM) == my) { pl[P_BLOCK] = 0; off++; }   // gone to another club: his block is theirs
            [mine removeObject:k];
        }
        // on the block: the rentals not there yet (a player already marked by me in the game stays mine to manage)
        for (int i = 0; i < nw; i++) {
            uint8_t *pl = g_player(want[i]);
            if (!pl || pl[P_BLOCK] != 0) continue;
            pl[P_BLOCK] = BLOCK_ON; [mine addObject:@(want[i])]; put++;
        }
        [[NSJSONSerialization dataWithJSONObject:mine options:0 error:NULL] writeToFile:path atomically:YES];
        if (on && week) ed_log("trade", "마감 주간 %04d-%02d-%02d: 포스트시즌 확률 %s → %s · 트레이드 블록에 올림 %d명 · 내림 %d명",
                         y, m, d, p >= 0 ? [NSString stringWithFormat:@"%.0f%%", p * 100].UTF8String : "모름",
                         nw ? "대체 전력과 잔여 연봉을 반영한 만료 후보" : "매각 안 함", put, off);
        else if (off) ed_log("trade", "마감 주간이 아니어서 트레이드 블록에서 %d명을 내렸어요", off);
    }
}

// The mail's and the trade page's buttons complete a trade without asking whether it was closed meanwhile: one left
// open on the screen while the editor answered must not do the deal a second time.
static uint8_t hook_make(uint8_t *t, uint8_t a, uint8_t b) { return t[T_DONE] ? 0 : make_trade_fn(t, a, b); }

static void hook_check(void *league) {
    bool mlb = g_league_editor() == LEAGUE_EDITOR_MLB;
    if (mlb) deadline_block(league);
    collecting = mlb; nq = 0;
    orig_check(league);
    collecting = false;
    if (mlb && g_solo_db() && g_save_raw() && store_flags(g_save_raw()).trade_auto) enqueue_mailed();
    if (nq) process_batch();
    record_tick(); rules_tick();
}

// ---- install ------------------------------------------------------------------------------
static bool fn_has(const char *name, const uint8_t *imm, size_t n, int span) {
    const uint8_t *f = (const uint8_t *)sym(name);
    for (int i = 0; f && i < span; i++) if (!memcmp(f + i, imm, n)) return true;
    return false;
}
bool trade_install(void) {
    uintptr_t prop = sym("__Z17mm_trade_proposalP4TEAMS0_P5TRADE"), check = sym("__ZN6LEAGUE12check_tradesEv");
    uintptr_t make = sym("__ZN5TRADE10make_tradeEhh");
    reputation_fn = (void *)sym("__ZN5TRADE23update_trade_reputationE23TRADE_REPUTATION_STATUS");
    still_valid_fn = (void *)sym("__ZNK5TRADE14is_still_validEv");
    afford_fn = (void *)sym("__ZNK5TRADE16can_afford_tradeEiRi");
    stats_fn = (void *)sym("__ZNK4TEAM9get_statsEi");
    cash_fn = (void *)sym("__ZNK4TEAM25get_available_cash_tradesEv");
    trade_mode_fn = (void *)sym("__ZN4TEAM10trade_modeERhS0_h");
    close_deadline_fn = (void *)sym("__ZN6LEAGUE17close_to_deadlineEv");
    if (!trade_mode_fn) ed_log("trade", "게임의 사는 쪽/파는 쪽 판단 함수를 찾지 못해 구단 운영 방침만 따라요");
    if (!sym_range("__ZN6LEAGUE12check_tradesEv", &check_start, &check_end)) check_start = check_end = 0;
    // Offsets this code relies on, checked against the code that uses them.
    static const uint8_t games[] = { 0x80, 0x08, 0x00, 0x00 }, mode[] = { 0x80, 0x02, 0x00, 0x00 },
                         done[] = { 0xd8, 0x00, 0x00, 0x00 }, picks[] = { 0x48, 0x83, 0xc2, 0x74 }, // addq $0x74, %rdx
                         keep[] = { 0x48, 0x8d, 0x46, 0x60 },   // leaq 0x60(%rsi), %rax in TRADE::get_text
                         iafa[] = { 0x83, 0xbf, 0xb0, 0x00, 0x00, 0x00, 0x00 },   // cmpl $0, 0xb0(%rdi) in is_valid_iafa_cap
                         list[] = { 0x48, 0x63, 0x83, 0x64, 0x01, 0x00, 0x00 },   // movslq 0x164(%rbx): count of open trades
                         proposed[] = { 0x66, 0x41, 0xc7, 0x86, 0xcf, 0x00, 0x00, 0x00, 0x01, 0x01 };   // movw $0x101, 0xcf(%r14) after the mail
    bool layout = fn_has("__ZNK4TEAM23get_season_complete_pctEv", games, 4, 0x60) &&
                  fn_has("__ZN4TEAM10check_modeEh", mode, 4, 0x400) &&
                  fn_has("__ZN5TRADE10make_tradeEhh", done, 4, 0x80) &&
                  fn_has("__ZNK5TRADE21is_something_includedEi", picks, 4, 0x40) &&
                  fn_has("__ZNK5TRADE17is_valid_iafa_capEv", iafa, 7, 0x40) &&
                  fn_has("__ZN6LEAGUE12check_tradesEv", list, 7, 0x600) &&
                  fn_has("__ZN6LEAGUE12check_tradesEv", proposed, 10, 0x1800);
    bool keep_ok = fn_has("__ZN5TRADE8get_textEihhhh", keep, 4, 0x100);
    if (!prop || !check || !make || !reputation_fn || !g_econ_ok() || !stats_fn || !check_end) {
        feature_fail(F_TRADE, "트레이드 제안·처리 함수를 이 게임 빌드에서 찾지 못했어요"); return false;
    }
    if (!layout || !keep_ok) { feature_fail(F_TRADE, "트레이드·팀 성적 데이터 위치가 이 게임 빌드와 달라요"); return false; }
    if (!hook_function(make, hook_make, (void **)&make_trade_fn)) { feature_fail(F_TRADE, "트레이드 완료 함수를 고치지 못했어요"); return false; }
    if (!hook_function(prop, hook_proposal, (void **)&orig_proposal)) { feature_fail(F_TRADE, "트레이드 제안 함수를 고치지 못했어요"); return false; }
    if (!hook_function(check, hook_check, (void **)&orig_check)) { feature_fail(F_TRADE, "트레이드 처리 함수를 고치지 못했어요"); return false; }
    feature_ok(F_TRADE);
    return true;
}

// Read only. A package cannot be priced as several separate acquisitions.
#include "planning/packages.h"
#import "evaluation/offer_history.h"
uint64_t trade_snapshot_prices(Addition *a,int n,Packages *packages) {
    _Static_assert(T_MAXP<=10,"package name capacity");
    uint8_t *db=g_solo_db() ? g_db() : NULL;
    int my=g_my_team(),y,m,d;
    if (!db || my<=0 || !a || n<=0) return 0;
    uint64_t revision=1469598103934665603ULL;
    g_date(&y,&m,&d);
    uint8_t **list=rdptr(db,DB_TRADES);
    int count=rd32(db,DB_NTRADES);
    Work *w=calloc(1,sizeof *w);
    if (!w) return 0;
    for (int i=0;list && i<count && i<4000;i++) {
        uint8_t *t=list[i];
        if (!t || t[T_DONE] || !t[T_PROPOSED] ||
            (rd32(t,T_TEAM0)!=my && rd32(t,T_TEAM0+4)!=my)) continue;
        memset(w,0,sizeof *w);
        w->t=t;
        read_work(w,my);
        if (!w->readable || (still_valid_fn && !still_valid_fn(t)) || (w->dy && w->dy*400+w->dm*32+w->dd<y*400+m*32+d)) continue;
        revision=(revision^w->hash)*1099511628211ULL;
        revision=(revision^(uint32_t)w->id)*1099511628211ULL;
        revision=(revision^(uint32_t)(w->dy*400+w->dm*32+w->dd))*1099511628211ULL;
        if (!packages) continue;
        bool simple=w->get.n==1 && !w->give.n && !w->get.cash && !w->get.npk &&
            !w->give.npk && !w->get.iafa && !w->give.iafa && !w->get.p[0].keep && w->give.cash>0;
        bool matched=false;
        for (int j=0;j<w->get.n;j++) for (int k=0;k<n;k++)
            if (a[k].id>0 && a[k].id==w->get.p[j].id) {
                matched=true;
                addition_quote(&a[k],simple ? w->give.cash : -1);
            }
        if (!matched || simple) continue;
        if (packages->count>=PACKAGE_LIMIT) { packages->skipped++; continue; }
        Package *p=&packages->items[packages->count++];
        p->id=w->id; p->terms=w->hash;
        p->international=w->get.iafa || w->give.iafa;
        for (int k=0;k<w->get.n;k++) if (!w->get.p[k].on40) p->need_registration++;
        assets_of(w,&p->assets);
        p->assets.reopt_s=-1;
        strlcpy(p->team,w->tname,sizeof p->team);
        for (int k=0;k<w->get.n;k++) strlcpy(p->incoming[k],w->get.p[k].name,sizeof p->incoming[k]);
        for (int k=0;k<w->give.n;k++) strlcpy(p->outgoing[k],w->give.p[k].name,sizeof p->outgoing[k]);
    }
    free(w);
    return revision;
}

OfferState trade_offer_lookup(int id,int partner,uint64_t terms,NSArray *incoming,NSArray *outgoing) {
    uint8_t *db=g_solo_db() ? g_db() : NULL;
    int my=g_my_team();
    if (!db || my<=0 || partner<=0 || !incoming.count) return OFFER_UNKNOWN;
    uint8_t **list=rdptr(db,DB_TRADES);
    int count=rd32(db,DB_NTRADES);
    if (count<0 || count>4000 || (count && !list)) return OFFER_UNKNOWN;
    for (int i=0;i<count;i++) {
        uint8_t *t=list[i];
        if (!t || rd32(t,T_ID)!=id || t[T_DONE] || !t[T_PROPOSED]) continue;
        if (rd32(t,T_TEAM0)!=my && rd32(t,T_TEAM0+4)!=my) continue;
        Work *w=calloc(1,sizeof *w);
        if (!w) return OFFER_UNKNOWN;
        w->t=t; read_work(w,my);
        OfferState state=!w->readable ? OFFER_UNKNOWN :
            w->other==partner && w->hash==terms ? OFFER_OPEN : OFFER_CHANGED;
        free(w);
        return state;
    }
    for (NSArray *side in @[incoming,outgoing]) for (NSArray *identity in side) {
        int player=[identity[0] intValue];
        uint8_t *p=g_player(player);
        if (!p || p[P_DELETED] || rd32(p,P_BIRTH)!=[identity[1] intValue]) return OFFER_UNKNOWN;
        if (!mine_now(side==incoming ? my : partner,player)) return OFFER_CLOSED;
    }
    return OFFER_MOVED;
}
