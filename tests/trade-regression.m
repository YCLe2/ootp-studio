// Offers made to my club are all answered by the editor, on a synthetic league: more of them in one day than any
// fixed queue, ones that already sit in the mail, and several asking for the same player. Runs src/trade.m through
// the hooks the game calls (check_trades, mm_trade_proposal) with the game's side faked.
#include "../src/trade.m"
#undef NDEBUG
#include <assert.h>

enum { ME = 1, N_TEAMS = 31, N_PLAYERS = 400, N_TRADES = 64 };
static uint8_t teams[N_TEAMS + 1][0x4600], players[N_PLAYERS + 1][0x2000], db[0x400], trades[N_TRADES][0x100];
static uint8_t *list[N_TRADES]; static int ntrades, arriving, mails, penalties, made; static char dir[] = "/tmp/trade-test.XXXXXX";
static double worth;   // what every offer is worth to my club, wins
static SaveOptions kept;
static void w32(void *p, size_t o, int32_t v) { memcpy((char *)p + o, &v, 4); }
static void wptr(void *p, size_t o, const void *v) { memcpy((char *)p + o, &v, 8); }

// ---- the rest of the editor, as src/trade.m asks it
uint8_t *g_db(void) { return db; }
uint8_t *g_solo_db(void) { return db; }
const char *g_save_raw(void) { return "test.lg"; }
int g_my_team(void) { return ME; }
LeagueEditor g_league_editor(void) { return LEAGUE_EDITOR_MLB; }
uint8_t *g_team(int id) { return id > 0 && id <= N_TEAMS ? teams[id] : NULL; }
uint8_t *g_player(int id) { return id > 0 && id <= N_PLAYERS ? players[id] : NULL; }
uint8_t *g_league(int id) { return NULL; }
bool g_in_org(int team, int id) { return rd32(players[id], P_TEAM) == team; }
bool g_mine(const uint8_t *p) { return rd32(p, P_TEAM) == ME; }
void g_date(int *y, int *m, int *d) { *y = 2026; *m = 8; *d = 3; }
bool g_econ_ok(void) { return true; }
long long g_payroll(const void *t) { return 0; }
long long g_room(const void *t) { return 100000000; }
int g_salary_now(const uint8_t *p) { return 800000; }
int g_ovr(const void *p, int x) { return 50; }
int g_pot(const void *p, int x) { return 50; }
bool g_team_name(int id, char *out, size_t cap) { snprintf(out, cap, "Club %d", id); return true; }
bool g_player_name(uint8_t *p, char *out, size_t cap) { snprintf(out, cap, "P%d", rd32(p, P_ID)); return true; }

bool g_ext_layout;
const char *const tt_kr[TT_N] = { "", "", "", "", "" };
void core_uuid(char out[37]) { out[0] = 0; }
const char *store_directory(void) { return dir; }
TradePolicy store_trade_policy_default(void) { return (TradePolicy){ 0 }; }
SaveOptions store_options(const char *s) { return kept; }
void store_set_options(const char *s, SaveOptions o) { kept = o; }
SaveFlags store_flags(const char *s) { return (SaveFlags){ .trade_auto = true }; }
void record_tick(void) {}
void rules_tick(void) {}
void ed_log(const char *tag, const char *f, ...) {}
void feature_fail(FeatureId f, const char *why, ...) {}
void feature_ok(FeatureId f) {}
uintptr_t sym(const char *n) { return 0; }
bool sym_range(const char *n, uintptr_t *a, uintptr_t *b) { return false; }
bool hook_function(uintptr_t f, void *r, void **o) { return false; }
int stove_rentals(int *ids, int cap) { return 0; }
bool stove_trade_eval(const TradeAssets *a, TradeEval *e) {
    memset(e, 0, sizeof *e);
    e->nsc = TA_SC; e->coverage = 1; e->dpw = 8e6;
    for (int i = 0; i < TA_SC; i++) e->sc[i] = worth;
    return true;
}

static bool says_yes;   // what a club answers to a deal of mine
bool g_owner_thread(void) { return true; }
bool trade_deal(const Deal *d, DealAnswer *o) { *o = (DealAnswer){ .asked = true, .allowed = true, .yes = says_yes }; return true; }
uint8_t *trade_lay(const Deal *d) {
    uint8_t *t = calloc(1, 0x100); w32(t, T_TEAM0, ME); w32(t, T_TEAM0 + 4, d->club);
    for (int i = 0; i < d->nout; i++) w32(t, T_PLAYERS + 4 * i, d->out[i]);
    for (int i = 0; i < d->nin; i++) w32(t, T_PLAYERS + T_SIDE + 4 * i, d->in[i]);
    return t;
}

// ---- the game's side
static uint8_t valid(const uint8_t *t) {
    for (int s = 0; s < 2; s++) for (int k = 0; k < T_MAXP; k++) {
        int id = rd32(t, T_PLAYERS + s * T_SIDE + k * 4);
        if (id && rd32(players[id], P_TEAM) != rd32(t, T_TEAM0 + 4 * s)) return 0;
    }
    return 1;
}
static uint8_t afford(const uint8_t *t, int side, int *why) { return 1; }
static uint8_t make(uint8_t *t, uint8_t a, uint8_t b) {
    assert(!t[T_DONE] && valid(t));
    for (int s = 0; s < 2; s++) for (int k = 0; k < T_MAXP; k++) {
        int id = rd32(t, T_PLAYERS + s * T_SIDE + k * 4);
        if (id) w32(players[id], P_TEAM, rd32(t, T_TEAM0 + 4 * (1 - s)));
    }
    made++; return t[T_DONE] = 1;
}
static void reputation(uint8_t *t, int status) { assert(status == REP_REJECTED); penalties++; }
static void mail(void *from, void *to, uint8_t *t) { mails++; }
static void check(void *league) {   // proposes today's offers, then marks each as waiting for an answer
    for (int i = ntrades - arriving; i < ntrades; i++) {
        hook_proposal(teams[rd32(trades[i], T_TEAM0)], teams[ME], trades[i]);
        trades[i][T_PROPOSED] = 1;
    }
}
// Club `from` offers its player for `to`'s player `asked`; submitted, not yet proposed.
static uint8_t *offer(int from, int to, int given, int asked) {
    uint8_t *t = trades[ntrades]; list[ntrades++] = t;
    w32(t, T_TEAM0, from); w32(t, T_TEAM0 + 4, to); w32(t, T_PLAYERS, given); w32(t, T_PLAYERS + T_SIDE, asked);
    w32(t, T_ID, ntrades); t[0xc8] = 1;
    w32(db, DB_NTRADES, ntrades);
    return t;
}
static void fresh(double w) {
    memset(trades, 0, sizeof trades); ntrades = arriving = mails = penalties = made = 0; worth = w; kept = (SaveOptions){ 0 };
    for (int i = 1; i <= N_PLAYERS; i++) { w32(players[i], P_ID, i); w32(players[i], P_TEAM, 1 + i % N_TEAMS); players[i][P_AGE] = 28; }
    for (int i = 1; i <= N_TEAMS; i++) for (int k = 0, n = 0; k < N_PLAYERS; k++) if (1 + k % N_TEAMS == i && k) w32(teams[i], TEAM_ACTIVE + 4 * n++, k);
    [NSFileManager.defaultManager removeItemAtPath:[@(dir) stringByAppendingPathComponent:@"trades"] error:NULL];
}
static int player_of(int team, int k) { return team - 1 + N_TEAMS * (k + 1); }
static NSArray *logged(void) { return trade_read_lines(trade_save_file("test.lg", ".jsonl")); }

int main(void) { @autoreleasepool {
    assert(mkdtemp(dir));
    wptr(db, DB_TRADES, list);
    orig_proposal = mail; orig_check = check; still_valid_fn = valid; afford_fn = afford; make_trade_fn = make; reputation_fn = reputation;
    check_start = 0; check_end = UINTPTR_MAX;

    // deadline day: thirty offers at once, every one of them answered, none left to the mail
    fresh(-5);
    for (int c = 2; c <= N_TEAMS; c++) offer(c, ME, player_of(c, 0), player_of(ME, c % 8));
    arriving = ntrades; hook_check(NULL);
    assert(mails == 0);
    for (int i = 0; i < ntrades; i++) assert(trades[i][T_DONE]);
    assert(penalties == 30 && made == 0 && logged().count == 30);

    // one that already waits in the mail (it came before the automation was on) is answered at the next check;
    // one I took that waits for waivers, my own offer to another club, and an offer between two others, are not mine to turn down
    fresh(-5);
    uint8_t *waiting = offer(5, ME, player_of(5, 0), player_of(ME, 0)), *sent = offer(ME, 6, player_of(ME, 1), player_of(6, 0)),
            *others = offer(7, 8, player_of(7, 0), player_of(8, 0)), *draft = offer(9, ME, player_of(9, 0), player_of(ME, 2)),
            *waivers = offer(10, ME, player_of(10, 0), player_of(ME, 3));
    waiting[T_PROPOSED] = sent[T_PROPOSED] = others[T_PROPOSED] = 1; draft[T_PROPOSED] = waivers[T_PROPOSED] = waivers[0xce] = 1; draft[0xc8] = 0;
    hook_check(NULL);
    assert(waiting[T_DONE] && !sent[T_DONE] && !others[T_DONE] && !draft[T_DONE] && !waivers[T_DONE]);
    assert(penalties == 1 && logged().count == 1 && [logged()[0][@"exec"] isEqual:@"verified"]);
    hook_check(NULL);
    assert(penalties == 1 && logged().count == 1);   // answered once

    // three clubs ask for the same player: one gets him, the others fall away with it. That is not a failure, so the
    // automation is not paused and the next good offer is taken
    fresh(5);
    for (int c = 2; c <= 4; c++) offer(c, ME, player_of(c, 0), player_of(ME, 0));
    arriving = 3; hook_check(NULL);
    assert(made == 1 && !kept.trade.paused);
    for (int i = 0; i < 3; i++) assert(trades[i][T_DONE]);
    for (NSDictionary *r in logged()) assert(![r[@"exec"] isEqual:@"failed"]);
    offer(5, ME, player_of(5, 0), player_of(ME, 1)); arriving = 1; hook_check(NULL);
    assert(made == 2);
    assert(!hook_make(trades[3], 0, 0) && made == 2);   // a button still on the screen cannot do a closed deal again

    // a good offer that asks for a 집중 육성 man is turned down for him

    // a trade of mine: not made when the club says no, made once when it says yes, written down as mine, and not made again once the men have moved
    fresh(5); Deal mine = { .club = 6, .nout = 1, .nin = 1, .out = { player_of(ME, 1) }, .in = { player_of(6, 0) } }; TradeSent sent_now;
    says_yes = false; assert(!trade_send(&mine, &sent_now) && made == 0 && sent_now.said[0] && logged().count == 0);
    says_yes = true; assert(trade_send(&mine, &sent_now) && made == 1);
    assert(rd32(players[mine.out[0]], P_TEAM) == 6 && rd32(players[mine.in[0]], P_TEAM) == ME);
    assert(logged().count == 1 && [logged()[0][@"offer"][@"source"] isEqual:@"우리가 먼저 한 제안"]);
    assert(!trade_send(&mine, &sent_now) && made == 1);
    [NSFileManager.defaultManager removeItemAtPath:@(dir) error:NULL];
    // the log is read on from where it stopped; a file put in its place, or cut short, is read anew
    NSString *log = trade_save_file("log.lg", ".jsonl"); assert(trade_read_lines(log).count == 0);
    trade_log_append("log.lg", @{ @"n": @1 }); NSArray *one = trade_read_lines(log); assert(one.count == 1);
    trade_log_append("log.lg", @{ @"n": @2 }); assert(trade_read_lines(log).count == 2 && one.count == 1 && [trade_read_lines(log)[1][@"n"] isEqual:@2]);
    [@"{\"n\":7}\nbroken\n\n{\"n\":8}\n{\"n\":9}\n" writeToFile:log atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    assert(trade_read_lines(log).count == 3 && [trade_read_lines(log)[0][@"n"] isEqual:@7]);
    [NSFileManager.defaultManager removeItemAtPath:log error:NULL]; assert(trade_read_lines(log).count == 0);

    puts("trade: ok");
} return 0; }
