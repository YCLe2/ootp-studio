// Growth rules, development curve overrides, injury protection and growth history.
#include <math.h>
#include "features.h"
#include "core.h"
#include "game.h"
#include "store.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { R_COUNT = RATING_COUNT, VELO = 40, VELO_POT = 41 };
_Static_assert(R_COUNT == 57, "rating table");

static const struct { unsigned char cur, pot; } pairs[] = {
    {0,5},{1,6},{2,7},{3,8},{4,9},{10,13},{11,14},{12,15},
    {16,28},{17,29},{18,30},{19,31},{20,32},{21,33},{22,34},{23,35},{24,36},{25,37},{26,38},{27,39},
};
enum { PAIR_COUNT = sizeof pairs / sizeof pairs[0] };

typedef struct { int16_t v[R_COUNT]; } Snapshot;

static int rd_rating(const uint8_t *p, int i) { return rating_defs[i].wide ? rd16(p, rating_defs[i].off) : p[rating_defs[i].off]; }
static void wr_rating(uint8_t *p, int i, int v) { if (rating_defs[i].wide) wr16(p, rating_defs[i].off, v); else p[rating_defs[i].off] = (uint8_t)v; }
static Snapshot snapshot(const uint8_t *p) { Snapshot s; for (int i = 0; i < R_COUNT; i++) s.v[i] = (int16_t)rd_rating(p, i); return s; }

static bool rule_active(const GrowthRule *r, int age) { return r->enabled && age >= r->start_age && age <= r->end_age; }
static bool is_potential(int i) {
    int g = rating_defs[i].group;
    return g == RG_BAT_POT || g == RG_PIT_POT || g == RG_PITCH_POT || i == VELO_POT;
}

// What is left of a drop of d points after the rule takes away its share (drop_cut %, rounded to the
// nearest point; 100 or unset: nothing left).
static int drop_left(int d, const GrowthRule *r) {
    int cut = r->drop_cut > 0 && r->drop_cut <= 100 ? r->drop_cut : 100;
    return (int)lround(d * (100 - cut) / 100.0);
}

// Apply one rule to the ratings the game just produced. Returns number of fields changed.
static int rule_apply(uint8_t *p, const Snapshot *before, const GrowthRule *r, bool hitter, bool pitcher) {
    int changes = 0;
    for (int k = 0; k < PAIR_COUNT; k++) {
        int ci = pairs[k].cur, ti = pairs[k].pot, g = rating_defs[ci].group;
        if ((g == RG_BAT && !hitter) || (g != RG_BAT && !pitcher)) continue;
        int c = rd_rating(p, ci), t = rd_rating(p, ti), b = before->v[ci], bt = before->v[ti];
        int oc = c, ot = t;
        if (c < 0 || c > 1000 || t < 0 || t > 1000 || b < 0 || b > 1000 || bt < 0 || bt > 1000) continue; // special values
        if (r->no_pot_drop && t < bt) t = bt;
        if (r->no_drop && c < b) c = b - drop_left(b - c, r);
        // Never create a pitch or grow an absent skill; 600 is a conservative ceiling.
        if (r->min_gain && b > 0 && b < 600) {
            int target = b + r->min_gain; if (target > 600) target = 600;
            if (r->raise_pot && t < target) t = target;
            if (target > t) target = t;
            if (c < target) c = target;
        }
        if (c != oc) { wr_rating(p, ci, c); changes++; }
        if (t != ot) { wr_rating(p, ti, t); changes++; }
    }
    for (int i = VELO; i < R_COUNT; i++) {
        int g = rating_defs[i].group;
        if (g == RG_PMISC && !pitcher) continue;
        bool cur_drop = !(g == RG_DEF || g == RG_RUN || is_potential(i));   // under no_drop: reduced, not blocked
        bool protect = g == RG_DEF ? r->protect_def : g == RG_RUN ? r->protect_run : is_potential(i) ? r->no_pot_drop : r->no_drop;
        int limit = (i == VELO || i == VELO_POT) ? 20 : 250;
        int old = before->v[i], now = rd_rating(p, i);
        if (protect && old <= limit && now <= limit && now < old) {
            int v = cur_drop ? old - drop_left(old - now, r) : old;
            if (v != now) { wr_rating(p, i, v); changes++; }
        }
    }
    return changes;
}

// A team rule covers the team and every affiliate in its organization.
static bool team_rule_covers(int team, const uint8_t *p) {
    return rd32(p, P_TEAM) == team || g_in_org(team, rd32(p, P_ID));
}

// The save's enabled team rules, per thread, reread only when the settings change: development runs
// for every player.
typedef struct { uint64_t gen; char save[512]; TeamSetting teams[64]; int n; } TeamRuleCache;
static _Thread_local TeamRuleCache team_rule_cache;
static const TeamRuleCache *team_rules(const char *save) {
    TeamRuleCache *c = &team_rule_cache;
    uint64_t gen = store_generation();
    if (c->gen != gen || strcmp(c->save, save)) {
        TeamSetting all[64]; int n = store_team_rules(save, all, 64);
        c->n = 0;
        for (int i = 0; i < n; i++) if (all[i].rule.enabled) c->teams[c->n++] = all[i];
        c->gen = gen; strlcpy(c->save, save, sizeof c->save);
    }
    return c;
}

// Player rule wins; otherwise the first team rule that covers the player.
static bool effective_rule(const char *save, const uint8_t *player, int age, GrowthRule *out, PlayerSetting *ps, bool *has_ps) {
    int id = rd32(player, P_ID);
    *has_ps = store_player(save, id, rd32(player, P_BIRTH), ps);
    if (*has_ps && ps->rule.enabled) {
        if (!rule_active(&ps->rule,age)) return false;
        *out = ps->rule; return true;
    }
    const TeamRuleCache *c = team_rules(save);
    for (int i = 0; i < c->n; i++)
        if (rule_active(&c->teams[i].rule, age) && team_rule_covers(c->teams[i].team, player)) { *out = c->teams[i].rule; return true; }
    return false;
}

// ---- develop_player hook ----------------------------------------------------
static void (*orig_develop)(void *);
static bool history_on;

static void hook_develop(uint8_t *dev) {
    uint8_t *db = g_solo_db();
    uint8_t *p = db ? rdptr(dev, DEV_PLAYER) : NULL;
    const char *save = db ? g_save_raw() : NULL;
    if (!p || !save) { orig_develop(dev); return; }
    int age = rd16(p, P_AGE);
    GrowthRule rule; PlayerSetting ps; bool has_ps;
    bool active = effective_rule(save, p, age, &rule, &ps, &has_ps);
    bool record = history_on && (has_ps || g_mine(p));
    if (!active && !record) { orig_develop(dev); return; }

    Snapshot before = snapshot(p);
    orig_develop(dev);
    if (g_solo_db() != db || rdptr(dev, DEV_PLAYER) != p) return;
    Snapshot game = snapshot(p);
    int changed = active ? rule_apply(p, &before, &rule, dev[DEV_HITTER], dev[DEV_PITCHER]) : 0;
    if (changed) g_refresh_player(p);
    if (record) {
        GrowthChange ch[R_COUNT]; int n = 0;
        for (int i = 0; i < R_COUNT; i++) {
            int after = rd_rating(p, i);
            if (before.v[i] != game.v[i] || game.v[i] != after)
                ch[n++] = (GrowthChange){ (uint8_t)i, before.v[i], game.v[i], (int16_t)after };
        }
        if (n) { int y, m, d; g_date(&y, &m, &d); store_history_append(save, rd32(p, P_ID), age, y, m, d, ch, n); }
    }
}

// ---- development curve overrides ------------------------------------------
static int (*orig_dev_age)(void *), (*orig_dev_speed)(void *);
static int (*orig_aging)(void *, uint8_t);

static bool curve_setting(uint8_t *dev, PlayerSetting *ps) {
    uint8_t *db = g_solo_db(), *p = db ? rdptr(dev, DEV_PLAYER) : NULL;
    const char *save = db ? g_save_raw() : NULL;
    return p && save && store_player(save, rd32(p, P_ID), rd32(p, P_BIRTH), ps);
}
static int hook_dev_age(uint8_t *dev) { PlayerSetting ps; return curve_setting(dev, &ps) && ps.dev_age ? ps.dev_age : orig_dev_age(dev); }
static int hook_dev_speed(uint8_t *dev) { PlayerSetting ps; return curve_setting(dev, &ps) && ps.dev_speed ? ps.dev_speed : orig_dev_speed(dev); }
static int hook_aging(uint8_t *dev, uint8_t flag) { PlayerSetting ps; return curve_setting(dev, &ps) && ps.aging_age ? ps.aging_age : orig_aging(dev, flag); }

// ---- injury protection --------------------------------------------------------
static uint8_t (*orig_is_injured)(void *, int, void *);
static void *(*orig_get_injury)(void *, int, int, uint8_t, void *);
static uintptr_t (*orig_daily)(void *);
static _Thread_local uint8_t *daily_player;

// Injury checks run for every player every day: keep, per thread, which teams and whether any
// player have "no injury" for this save, rebuilt only when the settings change.
typedef struct { uint64_t gen; char save[512]; int teams[64], team_count; bool players; } InjuryCache;
static _Thread_local InjuryCache injury_cache;

bool injury_protected(const uint8_t *p) {
    uint8_t *db = g_solo_db();
    const char *save = db ? g_save_raw() : NULL;
    if (!p || !save) return false;
    InjuryCache *c = &injury_cache;
    uint64_t gen = store_generation();
    if (c->gen != gen || strcmp(c->save, save)) {
        c->gen = gen; strlcpy(c->save, save, sizeof c->save);
        TeamSetting teams[64]; int n = store_team_rules(save, teams, 64);
        c->team_count = 0;
        for (int i = 0; i < n; i++) if (teams[i].rule.enabled && teams[i].rule.no_injury) c->teams[c->team_count++] = teams[i].team;
        c->players = store_any_player_no_injury(save);
    }
    if (!c->players && !c->team_count) return false;
    int id = rd32(p, P_ID);
    PlayerSetting ps;
    if (c->players && store_player(save, id, rd32(p, P_BIRTH), &ps) && ps.rule.enabled && ps.rule.no_injury) return true;
    for (int i = 0; i < c->team_count; i++) if (team_rule_covers(c->teams[i], p)) return true;
    return false;
}
static uint8_t hook_is_injured(void *game, int type, uint8_t *p) {
    return injury_protected(p) ? 0 : orig_is_injured(game, type, p);
}
static uintptr_t hook_daily(uint8_t *p) {
    uint8_t *prev = daily_player; daily_player = p;
    uintptr_t r = orig_daily(p);
    daily_player = prev; return r;
}
static void *hook_get_injury(void *db, int type, int length, uint8_t flag, uint8_t *p) {
    // The daily path passes NULL; the player being updated on this thread is the subject.
    uint8_t *subject = p ? p : daily_player;
    if (db == g_solo_db() && injury_protected(subject)) return NULL;
    return orig_get_injury(db, type, length, flag, p);
}

// ---- install --------------------------------------------------------------------
static bool hook(const char *name, void *repl, void *orig) {
    uintptr_t fn = sym(name);
    if (!fn) { ed_log("growth", "심볼 없음: %s", name); return false; }
    if (!hook_function(fn, repl, (void **)orig)) { ed_log("growth", "훅 실패: %s", name); return false; }
    return true;
}

void growth_install(void) {
    if (hook("__ZN14DEVELOP_PERSON14develop_playerEv", hook_develop, &orig_develop)) {
        feature_ok(F_GROWTH); feature_ok(F_HISTORY); history_on = true;
    } else { feature_fail(F_GROWTH, "develop_player를 찾지 못했어요"); feature_fail(F_HISTORY, "develop_player를 찾지 못했어요"); }

    if (hook("__ZN14DEVELOP_PERSON25get_player_developing_ageEv", hook_dev_age, &orig_dev_age) &&
        hook("__ZN14DEVELOP_PERSON27get_player_developing_speedEv", hook_dev_speed, &orig_dev_speed) &&
        hook("__ZNK14DEVELOP_PERSON20get_player_aging_ageEh", hook_aging, &orig_aging)) feature_ok(F_DEV_CURVE);
    else feature_fail(F_DEV_CURVE, "성장 곡선 함수를 찾지 못했어요");

    if (hook("__ZN4GAME10is_injuredEiP6PLAYER", hook_is_injured, &orig_is_injured) &&
        hook("__ZN6PLAYER12daily_updateEv", hook_daily, &orig_daily) &&
        hook("__ZN8DATABASE17get_player_injuryEiihP6PLAYER", hook_get_injury, &orig_get_injury)) feature_ok(F_INJURY);
    else feature_fail(F_INJURY, "부상 판정 함수를 찾지 못했어요");
}

// ---- self test ----------------------------------------------------------------------
const char *growth_self_test(void) {
    static uint8_t p[0x2000]; memset(p, 0, sizeof p);
    GrowthRule r = { .enabled = 1, .start_age = 18, .end_age = 25, .no_drop = 1, .no_pot_drop = 1, .min_gain = 3, .raise_pot = 0, .drop_cut = 100 };
    if (rule_active(&r, 17) || !rule_active(&r, 18) || !rule_active(&r, 25) || rule_active(&r, 26)) return "나이 범위";
    wr16(p, 0xa86, 300); wr16(p, 0xabe, 302);   // power 300/302
    wr16(p, 0xb86, 0); wr16(p, 0xbb6, 0);       // absent pitch
    wr16(p, 0xb1c, 400); wr16(p, 0xb4c, 500);
    p[0xbfe] = 12; p[0xc03] = 14; p[0xc01] = 80; p[0xc16] = 120; p[0xc2e] = 90; p[0xc30] = 77;
    Snapshot b = snapshot(p);
    wr16(p, 0xa86, 290); wr16(p, 0xabe, 295);   // game dropped both
    wr16(p, 0xb1c, 398);
    p[0xbfe] = 11; p[0xc03] = 13; p[0xc01] = 70; p[0xc16] = 110; p[0xc2e] = 80; p[0xc30] = 10;
    rule_apply(p, &b, &r, true, true);
    if (rd16(p, 0xabe) != 302) return "잠재 하락 방지";
    if (rd16(p, 0xa86) != 302) return "최소 성장(잠재 상한)";
    if (rd16(p, 0xb86) != 0 || rd16(p, 0xbb6) != 0) return "없는 구종 생성";
    if (rd16(p, 0xb1c) != 403) return "최소 성장";
    if (p[0xbfe] != 12 || p[0xc03] != 14 || p[0xc01] != 80) return "투수 보조 능력치 보호";
    if (p[0xc16] != 110 || p[0xc2e] != 80) return "수비·주루는 옵션이 꺼져 있으면 그대로";
    r.protect_def = r.protect_run = 1; r.min_gain = 0;
    rule_apply(p, &b, &r, true, false);
    if (p[0xc16] != 120 || p[0xc2e] != 90) return "수비·주루 보호";
    if (p[0xc30] != 10) return "주루 공격성은 건드리지 않음";
    wr16(p, 0xa86, 590); wr16(p, 0xabe, 590); b = snapshot(p);
    r.min_gain = 5; r.raise_pot = 1; rule_apply(p, &b, &r, true, false);
    if (rd16(p, 0xa86) != 595 || rd16(p, 0xabe) != 595) return "잠재 상향";
    wr16(p, 0xa86, 598); wr16(p, 0xabe, 598); b = snapshot(p); rule_apply(p, &b, &r, true, false);
    if (rd16(p, 0xa86) != 600) return "600 상한";
    wr16(p, 0xb1c, 100); b = snapshot(p); rule_apply(p, &b, &r, true, false);
    if (rd16(p, 0xb1c) != 100) return "역할 분리(타자 규칙이 투수 능력치를 건드림)";
    return NULL;
}
