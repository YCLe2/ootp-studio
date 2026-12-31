#import <Foundation/Foundation.h>
#include "store.h"
#include "core.h"
#include "evaluation/orders.h"
#include <pthread.h>
#include <stdatomic.h>
#include <sys/stat.h>

// In-memory model, guarded by `lock`. Saves are keyed by the game's raw save name.
typedef struct {
    char save[512];
    PlayerSetting *players; int player_count, player_cap; // sorted by id
    TeamSetting teams[64]; int team_count;
    SaveOptions options;
} SaveData;

static pthread_rwlock_t lock = PTHREAD_RWLOCK_INITIALIZER;
static SaveData *saves; static int save_count, save_cap;
static GlobalOptions global = { .challenge_unlock = true };
static char dir[1024];
static _Atomic uint64_t generation = 1;

const char *store_directory(void) { return dir; }
uint64_t store_generation(void) { return atomic_load(&generation); }

enum { TRADE_SALARY_DEFAULT = 5000 }; // $5M
// The spec's worked-example thresholds (page 13) as the starting point, every limit off.
TradePolicy store_trade_policy_default(void) {
    return (TradePolicy){ .auto_accept = 1, .auto_reject = 1, .accept_margin_c = 25, .reject_margin_c = 25, .loss_limit_c = 100,
                          .lambda_pct = 25, .min_coverage_pct = 80, .max_gap_c = 50,
                          .cash_out_k = TPOL_NONE, .cash_season_k = TPOL_NONE, .guarantee_k = TPOL_NONE,
                          .prospects_out = TPOL_NONE, .picks_out = TPOL_NONE, .same_team_season = TPOL_NONE,
                          .auto_types = 31, .stop_fails = 2, .no_hold = 1 };
}
static NSDictionary *policy_json(const TradePolicy *t) {
    NSMutableArray *prot = [NSMutableArray array];
    for (int i = 0; i < t->nprotect && i < TRADE_PROTECT_MAX; i++)
        [prot addObject:@{ @"id": @(t->protect[i].id), @"level": @(t->protect[i].level), @"name": [NSString stringWithUTF8String:t->protect[i].name] ?: @"" }];
    return @{ @"auto_accept": @(t->auto_accept), @"auto_reject": @(t->auto_reject), @"accept_margin_c": @(t->accept_margin_c),
              @"reject_margin_c": @(t->reject_margin_c), @"loss_limit_c": @(t->loss_limit_c), @"lambda_pct": @(t->lambda_pct),
              @"min_coverage_pct": @(t->min_coverage_pct), @"max_gap_c": @(t->max_gap_c), @"cash_out_k": @(t->cash_out_k),
              @"cash_season_k": @(t->cash_season_k), @"guarantee_k": @(t->guarantee_k), @"prospects_out": @(t->prospects_out),
              @"picks_out": @(t->picks_out), @"same_team_season": @(t->same_team_season), @"protect_pot": @(t->protect_pot),
              @"over_limit_reject": @(t->over_limit_reject), @"stance": @(t->stance), @"paused": @(t->paused),
              @"auto_types": @(t->auto_types), @"stop_fails": @(t->stop_fails), @"no_hold": @(t->no_hold), @"protect": prot };
}
static SaveData *find_save(const char *save, bool create) {
    if (!save || !*save) return NULL;
    for (int i = 0; i < save_count; i++) if (!strcmp(saves[i].save, save)) return &saves[i];
    if (!create) return NULL;
    if (save_count == save_cap) {
        int cap = save_cap ? save_cap * 2 : 8;
        SaveData *n = realloc(saves, cap * sizeof *n); if (!n) return NULL;
        saves = n; save_cap = cap;
    }
    SaveData *s = &saves[save_count++]; memset(s, 0, sizeof *s);
    strlcpy(s->save, save, sizeof s->save);
    s->options.trade_salary_k = TRADE_SALARY_DEFAULT; s->options.trade_max_season = 3;
    s->options.trade = store_trade_policy_default();
    return s;
}

static int player_index(const SaveData *s, int id) {
    int lo = 0, hi = s->player_count - 1;
    while (lo <= hi) { int m = (lo + hi) / 2; int v = s->players[m].id; if (v == id) return m; if (v < id) lo = m + 1; else hi = m - 1; }
    return -(lo + 1);
}

static void put_player(SaveData *s, const PlayerSetting *p) {
    int i = player_index(s, p->id);
    if (i >= 0) { s->players[i] = *p; return; }
    i = -i - 1;
    if (s->player_count == s->player_cap) {
        int cap = s->player_cap ? s->player_cap * 2 : 32;
        PlayerSetting *n = realloc(s->players, cap * sizeof *n); if (!n) return;
        s->players = n; s->player_cap = cap;
    }
    memmove(&s->players[i + 1], &s->players[i], (s->player_count - i) * sizeof *p);
    s->players[i] = *p; s->player_count++;
}

// ---- JSON ---------------------------------------------------------------
static NSArray *rule_json(GrowthRule r) {
    return @[@(r.enabled), @(r.start_age), @(r.end_age), @(r.no_drop), @(r.no_pot_drop), @(r.protect_def),
             @(r.protect_run), @(r.min_gain), @(r.raise_pot), @(r.no_injury), @(r.drop_cut)];
}
static int clampi(id v, int lo, int hi, int dflt) {
    if (![v isKindOfClass:NSNumber.class]) return dflt;
    int n = [v intValue]; return n < lo ? lo : n > hi ? hi : n;
}
// old_cut: the reduction a rule saved before the setting existed gets (player rules kept blocking every
// drop; team rules were changed on request to halve them).
static GrowthRule rule_from(NSArray *a, int old_cut) {
    GrowthRule r = { 0, 14, 50 }; r.drop_cut = 100;
    if (![a isKindOfClass:NSArray.class]) return r;
    id v[11] = { 0 }; for (NSUInteger i = 0; i < a.count && i < 11; i++) v[i] = a[i];
    r.enabled = clampi(v[0], 0, 1, 0); r.start_age = clampi(v[1], 14, 50, 14); r.end_age = clampi(v[2], 14, 50, 50);
    if (r.end_age < r.start_age) r.end_age = r.start_age;
    r.no_drop = clampi(v[3], 0, 1, 0); r.no_pot_drop = clampi(v[4], 0, 1, 0); r.protect_def = clampi(v[5], 0, 1, 0);
    r.protect_run = clampi(v[6], 0, 1, 0); r.min_gain = clampi(v[7], 0, 5, 0); r.raise_pot = clampi(v[8], 0, 1, 0);
    r.no_injury = clampi(v[9], 0, 1, 0);
    r.drop_cut = clampi(v[10], 1, 100, old_cut);
    return r;
}

static NSString *settings_path(void) { return [NSString stringWithFormat:@"%@/settings.json", @(dir)]; }

// Caller holds the write lock.
static void save_locked(void) {
    @autoreleasepool {
        NSMutableDictionary *root = [NSMutableDictionary dictionary];
        root[@"version"] = @1;
        root[@"global"] = @{ @"challenge_unlock": @(global.challenge_unlock) };
        NSMutableDictionary *all = [NSMutableDictionary dictionary];
        for (int i = 0; i < save_count; i++) {
            SaveData *s = &saves[i];
            NSMutableDictionary *players = [NSMutableDictionary dictionary], *teams = [NSMutableDictionary dictionary];
            for (int k = 0; k < s->player_count; k++) {
                PlayerSetting *p = &s->players[k];
                players[[NSString stringWithFormat:@"%d", p->id]] = @{
                    @"birth": @(p->birth), @"rule": rule_json(p->rule), @"dev_age": @(p->dev_age),
                    @"dev_speed": @(p->dev_speed), @"aging_age": @(p->aging_age),
                    @"name": [NSString stringWithUTF8String:p->name] ?: @"" };
            }
            for (int k = 0; k < s->team_count; k++)
                teams[[NSString stringWithFormat:@"%d", s->teams[k].team]] = rule_json(s->teams[k].rule);
            SaveOptions o = s->options;
            NSString *key = [NSString stringWithUTF8String:s->save];
            if (!key) continue;
            all[key] = @{ @"players": players, @"teams": teams,
                          @"options": @{ @"fa_accept": @(o.fa_accept), @"arbitration_club": @(o.arbitration_club),
                                         @"no_demotion_refusal": @(o.no_demotion_refusal), @"lab_critical": @(o.lab_critical),
                                         @"no_waiver_claims": @(o.no_waiver_claims),
                                         @"trade_auto": @(o.trade_auto), @"trade_salary_k": @(o.trade_salary_k), @"trade_max_season": @(o.trade_max_season), @"draft_auto": @(o.draft_auto), @"iafa_accept": @(o.iafa_accept), @"il_auto": @(o.il_auto), @"focus_auto": @(o.focus_auto), @"focus_day": @(o.focus_day), @"order_preset": @(o.order_preset), @"stopper_plan": @(o.stopper_plan),
                                         @"trade_policy": policy_json(&o.trade) } };
        }
        root[@"saves"] = all;
        NSData *data = [NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:NULL];
        if (!data || ![data writeToFile:settings_path() atomically:YES]) ed_log("store", "설정 저장 실패: %s", settings_path().UTF8String);
    }
    atomic_fetch_add(&generation, 1);
}

static void load_locked(void) {
    @autoreleasepool {
        NSData *data = [NSData dataWithContentsOfFile:settings_path()];
        NSDictionary *root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        if (![root isKindOfClass:NSDictionary.class]) return;
        NSDictionary *g = root[@"global"];
        if ([g isKindOfClass:NSDictionary.class]) {
            if ([g[@"challenge_unlock"] isKindOfClass:NSNumber.class]) global.challenge_unlock = [g[@"challenge_unlock"] boolValue];
        }
        NSDictionary *all = root[@"saves"];
        if (![all isKindOfClass:NSDictionary.class]) return;
        for (NSString *key in all) {
            NSDictionary *v = all[key];
            if (![v isKindOfClass:NSDictionary.class]) continue;
            SaveData *s = find_save(key.UTF8String, true);
            if (!s) continue;
            NSDictionary *players = v[@"players"];
            if ([players isKindOfClass:NSDictionary.class]) for (NSString *pid in players) {
                NSDictionary *pv = players[pid];
                if (![pv isKindOfClass:NSDictionary.class] || pid.intValue <= 0) continue;
                PlayerSetting p = { .id = pid.intValue };
                p.birth = [pv[@"birth"] isKindOfClass:NSNumber.class] ? [pv[@"birth"] intValue] : 0;
                p.rule = rule_from(pv[@"rule"], 100);
                p.dev_age = clampi(pv[@"dev_age"], 0, 35, 0); if (p.dev_age && p.dev_age < 18) p.dev_age = 0;
                p.dev_speed = clampi(pv[@"dev_speed"], 0, 15, 0);
                p.aging_age = clampi(pv[@"aging_age"], 0, 39, 0); if (p.aging_age && p.aging_age < 22) p.aging_age = 0;
                NSString *name = [pv[@"name"] isKindOfClass:NSString.class] ? pv[@"name"] : @"";
                strlcpy(p.name, name.UTF8String ?: "", sizeof p.name);
                put_player(s, &p);
            }
            NSDictionary *teams = v[@"teams"];
            if ([teams isKindOfClass:NSDictionary.class]) for (NSString *tid in teams) {
                if (s->team_count >= 64 || tid.intValue <= 0) continue;
                s->teams[s->team_count++] = (TeamSetting){ tid.intValue, rule_from(teams[tid], 50) };
            }
            NSDictionary *o = v[@"options"];
            if ([o isKindOfClass:NSDictionary.class]) {
                s->options.fa_accept = clampi(o[@"fa_accept"], 0, 1, 0);
                s->options.arbitration_club = clampi(o[@"arbitration_club"], 0, 1, 0);
                s->options.no_demotion_refusal = clampi(o[@"no_demotion_refusal"], 0, 1, 0);
                s->options.lab_critical = clampi(o[@"lab_critical"], 0, 1, 0);
                s->options.no_waiver_claims = clampi(o[@"no_waiver_claims"], 0, 1, 0);
                s->options.trade_auto = clampi(o[@"trade_auto"], 0, 1, 0);
                s->options.trade_salary_k = clampi(o[@"trade_salary_k"], 0, 200000, TRADE_SALARY_DEFAULT);
                s->options.trade_max_season = clampi(o[@"trade_max_season"], 1, 99, 3);
                s->options.draft_auto = clampi(o[@"draft_auto"], 0, 1, 0);
                s->options.iafa_accept = clampi(o[@"iafa_accept"], 0, 1, 0);
                s->options.il_auto = clampi(o[@"il_auto"], 0, 1, 0);
                s->options.focus_auto = clampi(o[@"focus_auto"], 0, 1, 0); s->options.focus_day = clampi(o[@"focus_day"], 0, 99991231, 0);
                s->options.order_preset = clampi(o[@"order_preset"], 0, ORDER_COUNT - 1, ORDER_SABER); s->options.stopper_plan = clampi(o[@"stopper_plan"], 0, 1, 0);
                NSDictionary *t = o[@"trade_policy"];
                TradePolicy d = store_trade_policy_default(), *x = &s->options.trade;
                *x = d;
                if ([t isKindOfClass:NSDictionary.class]) {
                    x->auto_accept = clampi(t[@"auto_accept"], 0, 1, d.auto_accept); x->auto_reject = clampi(t[@"auto_reject"], 0, 1, d.auto_reject);
                    x->accept_margin_c = clampi(t[@"accept_margin_c"], 0, 1000, d.accept_margin_c);
                    x->reject_margin_c = clampi(t[@"reject_margin_c"], 0, 1000, d.reject_margin_c);
                    x->loss_limit_c = clampi(t[@"loss_limit_c"], 0, 2000, d.loss_limit_c);
                    x->lambda_pct = clampi(t[@"lambda_pct"], 0, 200, d.lambda_pct);
                    x->min_coverage_pct = clampi(t[@"min_coverage_pct"], 0, 100, d.min_coverage_pct);
                    x->max_gap_c = clampi(t[@"max_gap_c"], 0, 2000, d.max_gap_c);
                    x->cash_out_k = clampi(t[@"cash_out_k"], -1, 500000, d.cash_out_k);
                    x->cash_season_k = clampi(t[@"cash_season_k"], -1, 500000, d.cash_season_k);
                    x->guarantee_k = clampi(t[@"guarantee_k"], -1, 2000000, d.guarantee_k);
                    x->prospects_out = clampi(t[@"prospects_out"], -1, 20, d.prospects_out);
                    x->picks_out = clampi(t[@"picks_out"], -1, 10, d.picks_out);
                    x->same_team_season = clampi(t[@"same_team_season"], -1, 20, d.same_team_season);
                    x->protect_pot = clampi(t[@"protect_pot"], 0, 80, 0);
                    x->over_limit_reject = clampi(t[@"over_limit_reject"], 0, 1, 0);
                    x->stance = clampi(t[@"stance"], 0, 3, 0);
                    x->paused = clampi(t[@"paused"], 0, 1, 0);
                    x->auto_types = clampi(t[@"auto_types"], 0, 31, d.auto_types);
                    x->stop_fails = clampi(t[@"stop_fails"], 0, 20, d.stop_fails);
                    x->no_hold = clampi(t[@"no_hold"], 0, 1, d.no_hold);
                    NSArray *prot = t[@"protect"];
                    for (NSDictionary *e in [prot isKindOfClass:NSArray.class] ? prot : @[]) {
                        if (![e isKindOfClass:NSDictionary.class] || x->nprotect >= TRADE_PROTECT_MAX) continue;
                        TradeProtect *q = &x->protect[x->nprotect];
                        q->id = clampi(e[@"id"], 0, 0x7fffffff, 0); q->level = clampi(e[@"level"], 0, 2, 0);
                        NSString *nm = [e[@"name"] isKindOfClass:NSString.class] ? e[@"name"] : @"";
                        strlcpy(q->name, nm.UTF8String ?: "", sizeof q->name);
                        if (q->id > 0 && q->level > 0) x->nprotect++;
                    }
                }   // older settings had no policy: automatic answers both ways, as before
            }
        }
    }
}

void store_init(const char *directory) {
    strlcpy(dir, directory, sizeof dir);
    mkdir(dir, 0755);
    char hist[1100]; snprintf(hist, sizeof hist, "%s/history", dir); mkdir(hist, 0755);
    pthread_rwlock_wrlock(&lock);
    load_locked();
    pthread_rwlock_unlock(&lock);
}

// ---- hot path -----------------------------------------------------------
bool store_player(const char *save, int id, int32_t birth, PlayerSetting *out) {
    bool found = false;
    pthread_rwlock_rdlock(&lock);
    SaveData *s = find_save(save, false);
    if (s) {
        int i = player_index(s, id);
        if (i >= 0 && (!s->players[i].birth || !birth || s->players[i].birth == birth)) { *out = s->players[i]; found = true; }
    }
    pthread_rwlock_unlock(&lock);
    return found;
}

bool store_any_player_no_injury(const char *save) {
    bool any = false;
    pthread_rwlock_rdlock(&lock);
    SaveData *s = find_save(save, false);
    for (int i = 0; s && i < s->player_count && !any; i++) any = s->players[i].rule.enabled && s->players[i].rule.no_injury;
    pthread_rwlock_unlock(&lock);
    return any;
}

int store_team_rules(const char *save, TeamSetting *out, int max) {
    int n = 0;
    pthread_rwlock_rdlock(&lock);
    SaveData *s = find_save(save, false);
    if (s) for (int i = 0; i < s->team_count && n < max; i++) out[n++] = s->teams[i];
    pthread_rwlock_unlock(&lock);
    return n;
}

SaveOptions store_options(const char *save) {
    SaveOptions o = { .trade_salary_k = TRADE_SALARY_DEFAULT, .trade_max_season = 3, .trade = store_trade_policy_default() };
    pthread_rwlock_rdlock(&lock);
    SaveData *s = find_save(save, false);
    if (s) o = s->options;
    pthread_rwlock_unlock(&lock);
    return o;
}

static SaveFlags saved_flags(const char *save) {
    static _Thread_local struct { uint64_t gen; char save[512]; SaveFlags f; } c;
    if (!save || !*save) return (SaveFlags){ 0 };
    uint64_t gen = atomic_load(&generation);
    if (c.gen == gen && !strcmp(c.save, save)) return c.f;
    SaveFlags f = { 0 };
    pthread_rwlock_rdlock(&lock);
    SaveData *s = find_save(save, false);
    if (s) {
        const SaveOptions *o = &s->options;
        f = (SaveFlags){ o->fa_accept, o->arbitration_club, o->no_demotion_refusal, o->lab_critical, o->no_waiver_claims,
                         o->trade_auto, o->draft_auto, o->iafa_accept, o->il_auto, o->focus_auto };
    }
    gen = atomic_load(&generation);   // read under the lock: a later change bumps it again
    pthread_rwlock_unlock(&lock);
    c.gen = gen; strlcpy(c.save, save, sizeof c.save); c.f = f;
    return f;
}

static atomic_bool season;
void store_season(bool on) { atomic_store(&season, on); }
SaveFlags store_flags(const char *save) {
    SaveFlags f = saved_flags(save);
    if (save && *save && atomic_load_explicit(&season, memory_order_relaxed)) f.trade_auto = f.draft_auto = f.il_auto = f.focus_auto = 1;
    return f;
}

GlobalOptions store_global(void) {
    pthread_rwlock_rdlock(&lock); GlobalOptions g = global; pthread_rwlock_unlock(&lock); return g;
}

// ---- mutations ------------------------------------------------------------
void store_set_player(const char *save, const PlayerSetting *p) {
    pthread_rwlock_wrlock(&lock);
    SaveData *s = find_save(save, true);
    if (s && p->id > 0) { put_player(s, p); save_locked(); }
    pthread_rwlock_unlock(&lock);
}

void store_remove_player(const char *save, int id) {
    pthread_rwlock_wrlock(&lock);
    SaveData *s = find_save(save, false);
    int i = s ? player_index(s, id) : -1;
    if (i >= 0) {
        memmove(&s->players[i], &s->players[i + 1], (s->player_count - i - 1) * sizeof *s->players);
        s->player_count--; save_locked();
    }
    pthread_rwlock_unlock(&lock);
}

int store_players(const char *save, PlayerSetting *out, int max) {
    int n = 0;
    pthread_rwlock_rdlock(&lock);
    SaveData *s = find_save(save, false);
    if (s) for (int i = 0; i < s->player_count && n < max; i++) out[n++] = s->players[i];
    pthread_rwlock_unlock(&lock);
    return n;
}

void store_set_team(const char *save, const TeamSetting *t) {
    pthread_rwlock_wrlock(&lock);
    SaveData *s = find_save(save, true);
    if (s && t->team > 0) {
        int i = 0; while (i < s->team_count && s->teams[i].team != t->team) i++;
        if (i < 64) { s->teams[i] = *t; if (i == s->team_count) s->team_count++; save_locked(); }
    }
    pthread_rwlock_unlock(&lock);
}

void store_remove_team(const char *save, int team) {
    pthread_rwlock_wrlock(&lock);
    SaveData *s = find_save(save, false);
    if (s) for (int i = 0; i < s->team_count; i++) if (s->teams[i].team == team) {
        s->teams[i] = s->teams[--s->team_count]; save_locked(); break;
    }
    pthread_rwlock_unlock(&lock);
}

void store_set_options(const char *save, SaveOptions o) {
    pthread_rwlock_wrlock(&lock);
    SaveData *s = find_save(save, true);
    if (s) { s->options = o; save_locked(); }
    pthread_rwlock_unlock(&lock);
}

void store_set_global(GlobalOptions g) {
    pthread_rwlock_wrlock(&lock); global = g; save_locked(); pthread_rwlock_unlock(&lock);
}

// ---- growth history -----------------------------------------------------
static pthread_mutex_t history_lock = PTHREAD_MUTEX_INITIALIZER;

static void history_path(const char *save, char *out, size_t cap) {
    // File names come from a hash so any save name (Unicode, slashes) maps to a safe path.
    uint64_t h = 1469598103934665603ULL;
    for (const unsigned char *p = (const unsigned char *)save; *p; p++) { h ^= *p; h *= 1099511628211ULL; }
    snprintf(out, cap, "%s/history/%016llx.jsonl", dir, (unsigned long long)h);
}

void store_history_append(const char *save, int id, int age, int year, int month, int day,
                          const GrowthChange *ch, int n) {
    if (!save || !n) return;
    char path[1200], line[4096]; history_path(save, path, sizeof path);
    int k = snprintf(line, sizeof line, "{\"y\":%d,\"m\":%d,\"d\":%d,\"id\":%d,\"age\":%d,\"c\":[", year, month, day, id, age);
    for (int i = 0; i < n && k < (int)sizeof line - 40; i++)
        k += snprintf(line + k, sizeof line - k, "%s[%d,%d,%d,%d]", i ? "," : "", ch[i].rating, ch[i].before, ch[i].game, ch[i].after);
    snprintf(line + k, sizeof line - k, "]}\n");
    pthread_mutex_lock(&history_lock);
    FILE *f = fopen(path, "a");
    if (f) { fputs(line, f); fclose(f); }
    pthread_mutex_unlock(&history_lock);
}

char *store_history_json(const char *save, int id) {
    char path[1200]; history_path(save, path, sizeof path);
    pthread_mutex_lock(&history_lock);
    FILE *f = fopen(path, "r");
    size_t cap = 1 << 16, n = 0; char *out = malloc(cap); out[n++] = '[';
    char line[4096]; bool first = true; char needle[32]; snprintf(needle, sizeof needle, "\"id\":%d,", id);
    while (f && fgets(line, sizeof line, f)) {
        if (id && !strstr(line, needle)) continue;
        size_t len = strcspn(line, "\n");
        if (n + len + 4 > cap) { cap = (cap + len) * 2; out = realloc(out, cap); }
        if (!first) out[n++] = ',';
        memcpy(out + n, line, len); n += len; first = false;
    }
    if (f) fclose(f);
    pthread_mutex_unlock(&history_lock);
    out[n++] = ']'; out[n] = 0;
    return out;
}
