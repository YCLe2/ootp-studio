// Game side of asks.h. Layout (27.6.89, from TRADE::get_reaction, is_valid and MAKE_WORK_HELPER::execute, which builds its trades the same way):
//   TRADE: vtable, +0x8/+0xc clubs of side 0/1, players int[10] at +0x10 + side*0x28, deadline CALENDAR_DATE at +0xb8 (date +0xc0, seven bytes as
//   WORLD+0x228), +0xcc the first verdict, -10 for none yet. get_reaction(side, log, rate, player): that side's verdict, -8 ... 5; with a log it
//   writes its sums there, last the ratio it judges by (1: no change for the club). rate: values the men first, as the club sees them,
//   into PLAYER+0xd30...0xdb0 and +0x104e, which takes seconds: done once a club here (TRADE::rate_players), as the game's own trade helper does, and
//   put back afterwards, the game's own pages read them.
//   The club says yes above 1.002; for a man it calls untouchable (PLAYER+0x888 = 1) above 1.01.
#include "asks.h"
#include "core.h"
#include "dice.h"
#include "features.h"
#include "game.h"
#include "store.h"
#include "stove.h"
#include "trade.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum { TRADE_SIZE = 0x100, T_CLUB = 8, T_MEN = 0x10, T_SIDE = 0x28, T_DATE = 0xb8, T_DAY = 0xc0, T_VERDICT = 0xcc, TODAY_AT = 0x228, TODAY_SIZE = 7,
       P_STAND = 0x888, UNTOUCHABLE = 1, P_VALUE = 0xd30, VALUE_SIZE = 0x80, P_VALUE2 = 0x104e, P_SORT = 0x1018, P_NO_TRADE = 0x8d1, P_ROLE = 0xcb1, TEAM_ACTIVE = 0x2aa0, ACTIVE_MAX = 200, TEAM_COACH = 0x3a60,
       YES = 1, ODD = -5, CALLS = 600, MEN_MAX = 600 };
static const double ratio_yes = 1.0021, ratio_untouchable = 1.0101;
typedef struct { const void *vt; char *text; int size, least; } GameText;   // PISD_STRING
static int (*reaction_fn)(uint8_t *trade, int side, GameText *log, uint8_t rate, void *player);   // returns a char
typedef struct { uint8_t **men; int16_t step; int count, room, start; } GameList;   // OARRAY<PLAYER>
static void (*rate_fn)(uint8_t *trade, int side, GameList *men);
static void (*rate_one)(void *team, int coach, uint8_t *player, uint8_t best_place), (*set_values)(uint8_t *player, void *league, void *team);   // TEAM::rate_player, TRADE::set_temp_values
static uint8_t (*valid_fn)(uint8_t *trade, uint8_t strict, uint8_t whole);
static int16_t (*tradeable_fn)(void *db, int player); static uint8_t (*signed_fn)(void *player), (*late_fn)(void *trade), (*afford_fn)(const void *trade, int side, int *short_by); static int (*blocker_fn)(void *trade), (*injury_fn)(void *player, void *one);   // what is_valid asks, one by one
static void (*text_clear)(GameText *t);
static uintptr_t vt_trade, vt_date, vt_text; static const int *text_least;

void asks_init(void) {
    reaction_fn = (void *)sym("__ZN5TRADE12get_reactionEiP11PISD_STRINGhP6PLAYER"); valid_fn = (void *)sym("__ZN5TRADE8is_validEhh");
    rate_fn = (void *)sym("__ZN5TRADE12rate_playersEiR6OARRAYI6PLAYERE");
    rate_one = (void *)sym("__ZN4TEAM11rate_playerEiP6PLAYERh"); set_values = (void *)sym("__ZN5TRADE15set_temp_valuesEP6PLAYERP6LEAGUEP4TEAM");
    text_clear = (void *)sym("__ZN11PISD_STRING5clearEv"); text_least = (void *)sym("__ZN11PISD_STRING18default_min_str_szE");
    tradeable_fn = (void *)sym("__ZN8DATABASE26is_player_tradeable_reasonEi"); signed_fn = (void *)sym("__ZN6PLAYER19was_recently_signedEv"); late_fn = (void *)sym("__ZN5TRADE15deadline_passedEv");
    afford_fn = (void *)sym("__ZNK5TRADE16can_afford_tradeEiRi"); blocker_fn = (void *)sym("__ZN5TRADE19get_player_blockingEv"); injury_fn = (void *)sym("__ZN6PLAYER15get_injury_leftEP13PLAYER_INJURY");
    vt_trade = sym("__ZTV5TRADE"); vt_date = sym("__ZTV13CALENDAR_DATE"); vt_text = sym("__ZTV11PISD_STRING");
}
static bool ready(void) { return reaction_fn && rate_fn && rate_one && set_values && valid_fn && text_clear && text_least && vt_trade && vt_date && vt_text; }
// The number after the heading the game itself writes over it.
static double ratio_in(const char *log) {
    const char *at = log ? strstr(log, "Result (") : NULL, *line = at ? strchr(at, '\n') : NULL; char *end = NULL;
    double v = line ? strtod(line + 1, &end) : NAN; return line && end != line + 1 && v > 0 && v < 10 ? v : NAN;
}
const char *asks_self_test(void) {
    if (!ready()) return "트레이드 평가 함수를 이 게임 빌드에서 찾지 못했어요";
    if (fabs(ratio_in("Value weights:\nAdjust Factor: 1.00\nResult ( if > 1.001 then trade accepted) :\n0.9873\n") - .9873) > 1e-9 || !isnan(ratio_in("Result\n"))) return "트레이드 평가 값을 읽는 방식이 달라요";
    return NULL;
}

typedef struct { uint8_t trade[TRADE_SIZE] __attribute__((aligned(16))); const int *men; int target[SWAP_IN]; } Table;   // target: whom I get, 0 none
static void sit(Table *t, int club) {   // an empty trade between my club and another
    const uint8_t *world = rdptr(g_db(), DB_WORLD); memset(t, 0, sizeof *t);
    *(uintptr_t *)t->trade = vt_trade + 16; *(uintptr_t *)(t->trade + T_DATE) = vt_date + 16; memcpy(t->trade + T_DAY, world + TODAY_AT, TODAY_SIZE);
    wr32(t->trade, T_CLUB, g_my_team()); wr32(t->trade, T_CLUB + 4, club); t->trade[T_VERDICT] = (uint8_t)-10;
}
static int verdict(Table *t, double *ratio) {   // the other club's, with the men already rated
    GameText log = { (void *)(vt_text + 16), NULL, 0, *text_least };
    int v = (int8_t)reaction_fn(t->trade, 1, &log, 0, NULL); *ratio = ratio_in(log.text); text_clear(&log); return v;
}
static void lay(Table *t, const int *pick, int n) {
    memset(t->trade + T_MEN, 0, 2 * T_SIDE); for (int i = 0; i < n; i++) wr32(t->trade, T_MEN + 4 * i, t->men[pick[i]]);
    for (int i = 0; i < SWAP_IN; i++) wr32(t->trade, T_MEN + T_SIDE + 4 * i, t->target[i]);
}
static bool club_says(void *ctx, const int *pick, int n, double *ratio) {
    Table *t = ctx; lay(t, pick, n); *ratio = NAN;
    if (!valid_fn(t->trade, 0, 1)) return false;
    int v = verdict(t, ratio); if (v < ODD && v != -7) *ratio = NAN;   // -6 far overpaid, -8 about to leave as a free agent; -7 only: not enough for this one
    return v >= YES;
}

typedef struct { uint8_t *p, a[VALUE_SIZE], b; int sort; } Kept;
static Kept *keep(int club, int *n) {
    int total = g_player_count(), me = g_my_team(); Kept *k = malloc((size_t)(total > 0 ? total : 1) * sizeof *k); *n = 0;
    for (int i = 0; k && i < total; i++) { uint8_t *p = g_player_at(i); if (!p) continue; int org = rd32(p, P_ORG), team = rd32(p, P_TEAM);
        if (org != me && org != club && team != me && team != club) continue;
        Kept *x = &k[(*n)++]; x->p = p; memcpy(x->a, p + P_VALUE, VALUE_SIZE); x->b = p[P_VALUE2]; x->sort = rd32(p, P_SORT); }
    return k;
}
// Its own men by their place, mine by the place that suits them best: what get_reaction does when it rates them itself for the answer that counts.
static void rate(Table *t, int club, const Kept *k, int n) {   // one at a time: for a longer list the game starts its workers and waits on its progress window, for ever on this thread
    uint8_t *team = g_team(club); void *lg = g_league(rd32(team, TEAM_LEAGUE)); int coach = rd32(team, TEAM_COACH);
    for (int i = 0; i < n; i++) {
        uint8_t *one[1] = { k[i].p }; GameList l = { one, 1, 1, 1, 1 };
        if (g_mine(k[i].p)) { rate_one(team, coach, k[i].p, 1); set_values(k[i].p, lg, team); } else rate_fn(t->trade, 1, &l);
    }
}
static void give_back(Kept *k, int n) { for (int i = 0; k && i < n; i++) { memcpy(k[i].p + P_VALUE, k[i].a, VALUE_SIZE); k[i].p[P_VALUE2] = k[i].b; wr32(k[i].p, P_SORT, k[i].sort); } free(k); }

// My men who could go: not protected in the trade settings, and worth something I can put a number on; without active, not on the active roster.
static int my_men(int *ids, double *worth, bool active) {
    const uint8_t *team = g_team(g_my_team()); SaveOptions o = store_options(g_save_raw()); int n = 0, total = g_player_count(); static uint8_t *who[MEN_MAX];
    for (int i = 0; i < total && n < MEN_MAX; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_DELETED] || rd32(p, P_TEAM) <= 0 || !g_mine(p)) continue;
        int id = rd32(p, P_ID); bool no = false;
        for (int a = 0; a < ACTIVE_MAX && !no && !active; a++) no = rd32(team, TEAM_ACTIVE + 4 * a) == id;
        for (int j = 0; j < o.trade.nprotect && !no; j++) no = o.trade.protect[j].id == id && o.trade.protect[j].level != TPROT_FREE;
        if (no || (o.trade.protect_pot > 0 && g_pot(p, 0) >= o.trade.protect_pot)) continue;
        if (active && p[P_NO_TRADE]) continue;
        who[n] = p; ids[n++] = id;
    }
    if (n <= 0 || stove_prospect_values(who, n, worth) <= 0) return 0;
    int kept = 0; for (int i = 0; i < n; i++) if (worth[i] >= 0) { ids[kept] = ids[i]; worth[kept++] = worth[i]; }
    return kept;
}
static struct { uint64_t when; TradeAsk a; } known[512];   // answers hold until the clubs, the day or the save change
static uint64_t moment(void) { uint64_t h = stove_revision(); if (!h) return 0; SaveOptions o = store_options(g_save_raw()); return (h ^ trade_policy_version(&o.trade)) * 1099511628211ULL + (uint64_t)o.trade.nprotect; }
static double now_s(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
int trade_asks(TradeAsk *asks, int n, double seconds) {
    if (!ready() || !g_solo_db() || !g_owner_thread() || !rdptr(g_db(), DB_WORLD) || !g_team(g_my_team()) || n <= 0) return 0;
    uint64_t when = moment(); int left = 0;
    for (int i = 0; i < n; i++) { typeof(known[0]) *c = &known[(unsigned)asks[i].id % 512]; if (when && c->when == when && c->a.id == asks[i].id) asks[i] = c->a; else asks[i].state = ASK_UNKNOWN, asks[i].n = 0, left++; }
    if (!left) return n;
    double t0 = now_s(); static int men[MEN_MAX]; static double worth[MEN_MAX]; static AskChip chip[MEN_MAX]; int nm = my_men(men, worth, false), done = n - left, calls = 0, seen = 0; double rated = 0;
    if (!nm) return done;
    for (int i = 0; i < n; i++) {
        uint8_t *p = g_player(asks[i].id); int club = p ? rd32(p, P_ORG) : 0; if (club <= 0) club = p ? rd32(p, P_TEAM) : 0;
        bool before = asks[i].state != ASK_UNKNOWN; for (int j = 0; j < i && !before; j++) { uint8_t *q = g_player(asks[j].id); before = q && p && asks[j].state == ASK_UNKNOWN && (rd32(q, P_ORG) == club || rd32(q, P_TEAM) == club); }
        if (!p || club <= 0 || club == g_my_team() || !g_team(club) || before || now_s() - t0 > seconds) continue;
        int nk = 0; Kept *k = keep(club, &nk); if (!k) break;
        Dice dice; dice_hold(&dice, (uint32_t)club);   // the clubs' opinions of men roll dice too
        Table t; sit(&t, club); t.men = men; double at = now_s(); rate(&t, club, k, nk); rated += now_s() - at; seen += nk;
        for (int m = 0; m < nm; m++) { double r; t.target[0] = 0; lay(&t, &m, 1); verdict(&t, &r); calls++; chip[m] = (AskChip){ worth[m], isnan(r) ? 0 : r - 1 }; }   // what each of my men alone is to this club
        for (int j = i; j < n; j++) {   // everyone asked about at this club
            uint8_t *q = asks[j].state == ASK_UNKNOWN ? g_player(asks[j].id) : NULL; if (!q || (rd32(q, P_ORG) != club && rd32(q, P_TEAM) != club)) continue;
            if (j > i && now_s() - t0 > seconds) break;
            TradeAsk *a = &asks[j]; double start; t.target[0] = a->id; lay(&t, NULL, 0); int open = verdict(&t, &start); calls++; (void)open;
            if (isnan(start)) { a->state = ASK_CLOSED; done++; known[(unsigned)a->id % 512] = (typeof(known[0])){ when, *a }; continue; }
            Asking s = ask_search(chip, nm, start, q[P_STAND] == UNTOUCHABLE ? ratio_untouchable : ratio_yes, club_says, &t, CALLS); calls += s.calls;
            a->n = s.n; a->value = s.value; a->state = s.n ? ASK_FOUND : ASK_NONE; done++; size_t l = 0; a->names[0] = 0;
            if (!s.n) { int any = 0; for (int m = 0; m < nm && !any && m < CALLS; m++) { lay(&t, &m, 1); any = valid_fn(t.trade, 0, 1); } if (!any) a->state = ASK_CLOSED; }
            for (int m = 0; m < s.n; m++) { char nm2[96]; a->men[m] = men[s.pick[m]]; uint8_t *w = g_player(a->men[m]);
                if (!w || !g_player_name(w, nm2, sizeof nm2)) snprintf(nm2, sizeof nm2, "#%d", a->men[m]);
                if (l < sizeof a->names) l += (size_t)snprintf(a->names + l, sizeof a->names - l, "%s%s", m ? ", " : "", nm2); }
            known[(unsigned)a->id % 512] = (typeof(known[0])){ when, *a };
        }
        dice_give(&dice); give_back(k, nk);
    }
    ed_log("trade", "거래 대가: 선수 %d명 중 %d명 확인 · 내줄 수 있는 선수 %d명 · 구단 눈으로 본 선수 %d명 %.2f초 · 게임 평가 %d번 · 모두 %.2f초", n, done, nm, seen, rated, calls, now_s() - t0); return done;
}
bool trade_ask(int player, TradeAsk *out) { *out = (TradeAsk){ .id = player }; return trade_asks(out, 1, 5) == 1; }

// Why TRADE::is_valid turned it down, in its own order of asking. DATABASE::is_player_tradeable_reason: 4 leaves as a free agent after the season, 5 on waivers or designated, 8 a foreigner the
// league bars from trades, 9 drafted or signed too recently, 10 hurt, 11 with his national team.
static void why_not(uint8_t *trade, char *out, size_t cap) {
    static const char *const word[12] = { [4] = "계약이 끝나 곧 자유계약이 돼요", [5] = "지명할당·웨이버 중이에요", [8] = "외국인 선수는 트레이드할 수 없는 리그예요", [9] = "드래프트된 지 얼마 안 됐어요", [10] = "부상 중이에요", [11] = "국가대표로 나가 있어요" };
    enum { LONG_INJURY = 30 }; size_t l = 0; out[0] = 0; if (!tradeable_fn || !signed_fn || !late_fn || !afford_fn || !blocker_fn || !injury_fn) return;
    #define SAY(...) do { if (l < cap) l += (size_t)snprintf(out + l, cap - l, __VA_ARGS__); } while (0)
    for (int i = 0; i < 2 * DEAL_MEN; i++) {
        int id = rd32(trade, T_MEN + 4 * (size_t)i); uint8_t *p = id > 0 ? g_player(id) : NULL; if (!p) continue;
        int r = tradeable_fn(g_db(), id); const char *w = r > 0 && r < 12 && word[r] ? word[r] : r ? "게임이 거래를 막아요" : signed_fn(p) ? "계약한 지 얼마 안 됐어요" : injury_fn(p, NULL) > LONG_INJURY ? word[10] : NULL;
        char name[96]; if (w && g_player_name(p, name, sizeof name)) SAY("%s%s: %s", l ? " · " : "", name, w);
    }
    for (int s = 0; s < 2 && !l; s++) { int by = 0; if (!afford_fn(trade, s, &by)) SAY("%s 구단이 늘어나는 연봉을 감당하지 못해요", s ? "상대" : "우리"); }
    if (!l) { int id = blocker_fn(trade); uint8_t *p = id > 0 ? g_player(id) : NULL; char name[96]; if (p && g_player_name(p, name, sizeof name)) SAY("%s: 트레이드 거부권을 써요", name); }
    if (!l && late_fn(trade)) SAY("트레이드 마감일이 지났어요");
    #undef SAY
}
bool trade_deal(const Deal *d, DealAnswer *o) {
    *o = (DealAnswer){ .ratio = NAN, .need = ratio_yes };
    if (!ready() || !g_solo_db() || !g_owner_thread() || !rdptr(g_db(), DB_WORLD) || !g_team(g_my_team()) || !g_team(d->club) || d->club == g_my_team() || d->nin < 0 || d->nout < 0 || d->nin > DEAL_MEN || d->nout > DEAL_MEN || d->nin + d->nout == 0) return false;
    for (int i = 0; i < d->nout; i++) { uint8_t *p = g_player(d->out[i]); if (!p || !g_mine(p)) return false; }
    for (int i = 0; i < d->nin; i++) { uint8_t *p = g_player(d->in[i]); if (!p || (rd32(p, P_ORG) != d->club && rd32(p, P_TEAM) != d->club)) return false; if (p[P_STAND] == UNTOUCHABLE) o->need = ratio_untouchable; }
    int nk = 0; Kept *k = keep(d->club, &nk); if (!k) return false;
    Dice dice; dice_hold(&dice, (uint32_t)d->club); Table t; sit(&t, d->club); rate(&t, d->club, k, nk);
    for (int i = 0; i < d->nout; i++) wr32(t.trade, T_MEN + 4 * i, d->out[i]);
    for (int i = 0; i < d->nin; i++) wr32(t.trade, T_MEN + T_SIDE + 4 * i, d->in[i]);
    if ((o->allowed = valid_fn(t.trade, 0, 1) != 0)) { o->yes = verdict(&t, &o->ratio) >= YES; o->asked = true; }
    else why_not(t.trade, o->stop, sizeof o->stop);
    dice_give(&dice); give_back(k, nk);
    TradeAssets a = { .nin = d->nin, .nout = d->nout, .stance = -1, .partner = d->club }; static TradeEval e;
    memcpy(a.in_ids, d->in, sizeof d->in); memcpy(a.out_ids, d->out, sizeof d->out);
    if ((o->weighed = stove_trade_eval(&a, &e))) {
        o->gain = e.gain; o->gain_war = e.gain_war; o->chance = e.p_gain; o->over = e.over_budget; o->value_in = e.value_in; o->value_out = e.value_out;
        memcpy(o->wins_now, e.wins_now, sizeof o->wins_now); memcpy(o->wins_next, e.wins_next, sizeof o->wins_next); memcpy(o->pay, e.pay, sizeof o->pay);
        strlcpy(o->why, e.why, sizeof o->why); strlcpy(o->notes, e.notes2, sizeof o->notes);
    }
    return true;
}

// ---- the trades worth proposing ------------------------------------------------------------------
enum { PLANS = 200, IDEA_CALLS = 600, HIS_MAX = 60 };   // deals looked into at a club, packages put to it for each, men of its weighed
static double alone(int id, bool mine, int club) {   // what he is worth to my club by himself: with him against without
    TradeAssets a = { .stance = -1, .partner = club, .reopt_s = -1 }; static TradeEval e;
    if (mine) a.out_ids[a.nout++] = id; else a.in_ids[a.nin++] = id;
    return stove_trade_eval(&a, &e) ? mine ? -e.gain : e.gain : NAN;
}
static bool on_active(const uint8_t *team, int id) { for (int a = 0; a < ACTIVE_MAX; a++) if (rd32(team, TEAM_ACTIVE + 4 * a) == id) return true; return false; }
static struct { uint64_t when; int n, id[MEN_MAX]; double worth[MEN_MAX]; } chips;   // mine, until the clubs, the day or the settings change
static void my_chips(void) {
    uint64_t when = moment(); if (when && chips.when == when) return;
    const uint8_t *team = g_team(g_my_team()); chips.when = when; chips.n = my_men(chips.id, chips.worth, true); int kept = 0;
    for (int i = 0; i < chips.n; i++) {   // a man off the active roster with no future is worth nothing here; everyone else by what the club loses without him
        double w = chips.worth[i] > 0 || on_active(team, chips.id[i]) ? alone(chips.id[i], true, 0) : 0; if (isnan(w)) continue;
        chips.id[kept] = chips.id[i]; chips.worth[kept++] = w;
    }
    chips.n = kept;
}
static int his_men(int club, int *ids) {   // the club's men on its active roster and its best others
    static uint8_t *who[MEN_MAX]; static double v[MEN_MAX]; int n = 0, total = g_player_count(); const uint8_t *team = g_team(club);
    for (int i = 0; i < total && n < MEN_MAX; i++) { uint8_t *p = g_player_at(i); if (p && !p[P_DELETED] && rd32(p, P_TEAM) > 0 && (rd32(p, P_ORG) == club || rd32(p, P_TEAM) == club)) who[n++] = p; }
    if (n <= 0 || stove_prospect_values(who, n, v) <= 0) return 0;
    int k = 0; bool used[MEN_MAX] = { false };
    while (k < HIS_MAX) { int top = -1; for (int i = 0; i < n; i++) if (!used[i] && (v[i] > 0 || on_active(team, rd32(who[i], P_ID))) && (top < 0 || v[i] > v[top])) top = i; if (top < 0) break; used[top] = true; ids[k++] = rd32(who[top], P_ID); }
    return k;
}
static void about(IdeaMan *o, int id) {
    uint8_t *p = g_player(id); *o = (IdeaMan){ .id = id }; if (!p) return;
    o->pos = p[P_POSITION]; o->role = p[P_ROLE]; o->age = rd16(p, P_AGE); o->ovr = g_ovr(p, 0); o->pot = g_pot(p, 0); o->salary = g_salary_now(p); if (!g_player_name(p, o->name, sizeof o->name)) snprintf(o->name, sizeof o->name, "#%d", id);
}
static int by_gain(const void *a, const void *b) { double x = ((const TradeIdea *)a)->gain, y = ((const TradeIdea *)b)->gain; return (x < y) - (x > y); }
int trade_ideas(int club, TradeIdea *out, int cap, IdeaInfo *info) {
    *info = (IdeaInfo){ 0 }; int me = g_my_team();
    if (!ready() || !g_solo_db() || !g_owner_thread() || !rdptr(g_db(), DB_WORLD) || !g_team(me) || !g_team(club) || club == me || cap <= 0) return 0;
    double t0 = now_s(); my_chips(); info->mine = chips.n;
    int id[HIS_MAX], m = 0, all = his_men(club, id); static double worth[HIS_MAX]; for (int i = 0; i < all; i++) { double w = alone(id[i], false, club); if (w > 0) { id[m] = id[i]; worth[m++] = w; } }
    info->theirs = m; if (!chips.n || !m) return 0;
    static AskChip chip[MEN_MAX]; static SwapMan his[HIS_MAX]; Swap plan[PLANS]; Deal deal[PLANS]; int nd = 0;
    int nk = 0; Kept *k = keep(club, &nk); if (!k) return 0;
    Dice dice; dice_hold(&dice, (uint32_t)club); Table t; sit(&t, club); t.men = chips.id; rate(&t, club, k, nk); info->closed = late_fn && late_fn(t.trade);
    if (!info->closed) {
        double r; for (int i = 0; i < chips.n; i++) { lay(&t, &i, 1); verdict(&t, &r); chip[i] = (AskChip){ fmax(0, chips.worth[i]), isnan(r) ? 0 : r - 1 }; }
        for (int i = 0; i < m; i++) { t.target[0] = id[i]; lay(&t, NULL, 0); verdict(&t, &r); uint8_t *p = g_player(id[i]); his[i] = (SwapMan){ worth[i], isnan(r) ? 9 : 1 - r + (p[P_STAND] == UNTOUCHABLE ? ratio_untouchable - ratio_yes : 0) }; }
        int most[ASK_MEN], nt = 0; double alone3 = 0;   // the three it likes best, put to it for each of its men: next to a loss they may count for more than alone
        for (; nt < ASK_MEN && nt < chips.n; nt++) { int top = -1; for (int i = 0; i < chips.n; i++) { bool in = false; for (int j = 0; j < nt; j++) in |= most[j] == i; if (!in && (top < 0 || chip[i].pull > chip[top].pull)) top = i; } most[nt] = top; alone3 += chip[top].pull; }
        for (int i = 0; i < m && alone3 > 0; i++) { t.target[0] = id[i]; lay(&t, most, nt); verdict(&t, &r); if (!isnan(r)) his[i].lift = fmax(1, (r - 1 + his[i].push) / alone3); }
        int np = swap_plan(chip, chips.n, his, m, ratio_yes - 1, plan, PLANS);
        for (int i = 0; i < np; i++) {
            Deal d = { .club = club, .nin = plan[i].n }; bool never = false; memset(t.target, 0, sizeof t.target);
            for (int j = 0; j < plan[i].n; j++) { d.in[j] = t.target[j] = id[plan[i].in[j]]; never |= g_player(d.in[j])[P_STAND] == UNTOUCHABLE; }
            lay(&t, NULL, 0); verdict(&t, &r); if (isnan(r)) continue;
            Asking s = ask_search(chip, chips.n, r, never ? ratio_untouchable : ratio_yes, club_says, &t, IDEA_CALLS); info->tried += s.calls; if (!s.n) continue;
            d.nout = s.n; for (int j = 0; j < s.n; j++) d.out[j] = chips.id[s.pick[j]]; deal[nd++] = d;
        }
    }
    dice_give(&dice); give_back(k, nk);
    static TradeIdea got[PLANS]; int n = 0, given = 0;
    for (int i = 0; i < nd; i++) {   // the whole deal, with both clubs' own arithmetic
        static DealAnswer a; if (!trade_deal(&deal[i], &a) || !a.allowed || !a.yes || !a.weighed || !(a.gain > 0)) continue;
        TradeIdea *o = &got[n++]; *o = (TradeIdea){ .deal = deal[i], .gain = a.gain, .gain_war = a.gain_war, .chance = a.chance, .value_in = a.value_in, .value_out = a.value_out, .pay = { a.pay[0][0], a.pay[1][0] }, .over = a.over };
        memcpy(o->wins_now, a.wins_now, sizeof o->wins_now); memcpy(o->wins_next, a.wins_next, sizeof o->wins_next);
    }
    qsort(got, (size_t)n, sizeof *got, by_gain);
    for (int i = 0; i < n && given < cap; i++) {   // one deal for each man worth going for
        bool same = false; for (int j = 0; j < given && !same; j++) same = out[j].deal.in[0] == got[i].deal.in[0]; if (same) continue;
        TradeIdea *o = &out[given++]; *o = got[i]; for (int j = 0; j < o->deal.nout; j++) about(&o->out[j], o->deal.out[j]); for (int j = 0; j < o->deal.nin; j++) about(&o->in[j], o->deal.in[j]);
    }
    info->seconds = now_s() - t0; ed_log("trade", "트레이드 찾기: 구단 #%d · 우리 %d명, 상대 %d명 · 제안 %d번 시험 · 이득인 거래 %d건 · %.2f초", club, info->mine, info->theirs, info->tried, n, info->seconds); return given;
}
uint8_t *trade_lay(const Deal *d) {
    if (!ready() || !g_team(d->club)) return NULL; uint8_t *trade = aligned_alloc(16, TRADE_SIZE); Table t; if (!trade) return NULL; sit(&t, d->club);
    for (int i = 0; i < d->nout; i++) wr32(t.trade, T_MEN + 4 * i, d->out[i]); for (int i = 0; i < d->nin; i++) wr32(t.trade, T_MEN + T_SIDE + 4 * i, d->in[i]);
    memcpy(trade, t.trade, TRADE_SIZE); return trade;
}
