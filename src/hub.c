#include "hub.h"
#include "league_now.h"
#include "advstats.h"
#include "core.h"
#include "decision.h"
#include "evaluation/farm.h"
#include "evaluation/staff.h"
#include "fa.h"
#include "game.h"
#include "core/membership.h"
#include "roles.h"
#include "rosterplan.h"
#include "stove.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { T_ACTIVE = 0x2aa0, T_FORTY = 0x2dc0, T_ROTATION = 0x1894, LIST_MAX = 200, P_BATS = 0x7e, P_THROWS = 0x7f, P_ROLE = 0xcb1, P_POS_EXP = 0xc20, EXPERIENCED = 150, EXPERIENCE_ALL = 200, ROLE_SP = 11, ROLE_RP = 12,
       P_YEARS_DRAFT = 0x86e, P_YEARS_EXTRA = 0x87a, P_PROTECTED = 0x87e, P_OPT_USED = 0x892,   // PLAYER::rule_5_eligible: +0x86e (one more when +0x87a is above 0) reaches +0x87e
       STAMINA = 0xbff, PITCHES = 0xb86, NPITCH = 12 };
static bool in_list(const uint8_t *t, int off, int id) { return list_has(t + off, id); }
static uint8_t *mine(void) { return g_solo_db() ? g_team(g_my_team()) : NULL; }
static uint8_t *club(int team) { return g_solo_db() ? g_team(team ? team : g_my_team()) : NULL; }
static bool belongs(const uint8_t *p, const uint8_t *club) { int id = rd32(club, TEAM_ID); return id == g_my_team() ? g_mine(p) : rd32(p, P_ORG) == id || rd32(p, P_TEAM) == id; }
static int traits_of(const uint8_t *p, int *low) { int hi = 0; *low = 0; for (int i = 0; i < PF_PERSONA; i++) { int s = persona_step(profile_trait(p, i)); if (s >= 3) hi |= 1 << i; else if (s <= 1) *low |= 1 << i; } return hi; }
static void level_of(const uint8_t *p, char *out, size_t cap, int *rung) { uint8_t *t = rd32(p, P_TEAM) > 0 ? g_team(rd32(p, P_TEAM)) : NULL; *rung = t ? g_league_rung(rd32(t, TEAM_LEAGUE), out, cap) : 10; if (!t) snprintf(out, cap, "-"); }
static double runs_at(const uint8_t *p, int pos, int season, int league) {   // this season, else the last one, at that position
    for (int y = season; y >= season - 1; y--) {
        AdvFldLine f; GameZr z; if (adv_fld_season(p, y, league, pos, 0, &f) && g_season_zr(p, y, league, 0, pos, &z)) return z.zr + (pos == 2 ? f.framing : 0) + (pos >= 7 ? f.arm : 0);
    }
    return NAN;
}
int hub_bats(int team, HubBat *out, int cap, bool farm) {
    uint8_t *t = club(team); int n = 0, league = t ? rd32(t, TEAM_LEAGUE) : 0, season = t ? club_season() : 0, low; if (!t) return 0;
    LeagueRuns L; league_now(&L); bool own = rd32(t, TEAM_ID) == g_my_team();
    for (int i = 0, count = g_player_count(); i < count && n < cap; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_POSITION] == 1 || rd32(p, P_TEAM) <= 0 || !belongs(p, t)) continue;
        int id = rd32(p, P_ID), rung; bool active = in_list(t, T_ACTIVE, id); HubBat b = { .id = id };
        level_of(p, b.lvl, sizeof b.lvl, &rung); if (!active && !(farm && (rung == 2 || in_list(t, T_FORTY, id)))) continue;
        b.pos = p[P_POSITION]; b.hand = p[P_BATS]; b.ovr = g_ovr(p, 0); b.farm = !active; b.hurt = p[0x863] != 0; b.traits = traits_of(p, &low); g_player_name(p, b.name, sizeof b.name);
        if (b.hurt || (own && active && !roles_can_start(id))) continue;
        if (own && active) { b.lock = roles_lock_get(id); b.spot = roles_spot_get(id); }
        for (int k = 0; k < 2; k++) b.known[k] = g_expected_line(p, k, &b.obp[k], &b.slg[k], &b.woba[k]);
        ProfileBars g; profile_bars(p, &g); b.con = g.cur[0]; b.pow = g.cur[1]; b.eye = g.cur[2]; b.spd = g.cur[3];
        for (int s = 2; s <= 10; s++) { b.at[s] = g_ovr(p, s); b.glove[s] = s < 10 ? profile_glove(p, s) : 0; b.field[s] = s < 10 ? profile_field(p, s) : 0; b.raa[s] = s < 10 ? runs_at(p, s, season, league) : NAN; b.can[s] = s == 10 || s == b.pos || p[P_POS_EXP + s] >= EXPERIENCED; b.xp[s] = s == 10 ? 1 : fminf(1, p[P_POS_EXP + s] / (float)EXPERIENCE_ALL); }   // the game's own position rating looks no further than 200
        out[n++] = b;
    }
    return n;
}
static int by_arm(const void *a, const void *b) { const HubArm *x = a, *y = b; int i = x->slot ? x->slot : 99, j = y->slot ? y->slot : 99; return i != j ? i - j : x->active != y->active ? y->active - x->active : y->sp - x->sp; }
int hub_arms(int team, HubArm *out, int cap) {
    static const char *const code[NPITCH] = { "FB", "SL", "CB", "SC", "FO", "CH", "SI", "SP", "KN", "CT", "CC", "KC" };
    uint8_t *t = club(team); int n = 0, level = t ? g_team_level(rd32(t, TEAM_ID)) : 0, season = t ? club_season() : 0, league = t ? rd32(t, TEAM_LEAGUE) : 0; if (!t) return 0;
    StaminaScale scale = g_stamina_scale(league);
    for (int i = 0, count = g_player_count(); i < count && n < cap; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_POSITION] != 1 || rd32(p, P_TEAM) <= 0 || !belongs(p, t)) continue;
        int id = rd32(p, P_ID), rung; HubArm a = { .id = id, .era = NAN, .fip = NAN }; level_of(p, a.lvl, sizeof a.lvl, &rung);
        a.active = in_list(t, T_ACTIVE, id); a.hurt = p[0x863] != 0; if (!a.active && rung > 2) continue;
        for (int k = 0; k < 6; k++) if (a.active && rd32(t, T_ROTATION + 4 * k) == id) a.slot = k + 1;
        a.age = rd16(p, P_AGE); a.hand = p[P_THROWS]; a.role = p[P_ROLE]; a.sp = g_ovr(p, ROLE_SP); a.spp = g_pot(p, ROLE_SP); a.rp = g_ovr(p, ROLE_RP); a.rpp = g_pot(p, ROLE_RP); a.salary = g_salary_now(p); a.traits = traits_of(p, &a.low);
        a.stuff = profile_arm(p, PF_STUFF); a.control = profile_arm(p, PF_CONTROL); a.movement = profile_arm(p, PF_MOVEMENT); a.homers = profile_arm(p, PF_HOMERS); a.babip = profile_arm(p, PF_BABIP); a.stamina = g_stamina(p, scale);
        g_player_name(p, a.name, sizeof a.name); g_arm_slot(p, a.arm, sizeof a.arm); size_t l = 0; bool used[NPITCH] = { false };
        for (;;) { int b = -1; for (int k = 0; k < NPITCH; k++) if (!used[k] && rd16(p, PITCHES + 2 * k) > 0 && (b < 0 || rd16(p, PITCHES + 2 * k) > rd16(p, PITCHES + 2 * b))) b = k; if (b < 0) break; used[b] = true; a.kinds++; if (l < sizeof a.pitches) l += (size_t)snprintf(a.pitches + l, sizeof a.pitches - l, "%s%s", l ? "·" : "", code[b]); }
        ProfileSeason s; int lv = a.active || rung == 1 ? level : g_team_level(rd32(p, P_TEAM)), lg = lv == level ? league : rd32(g_team(rd32(p, P_TEAM)), TEAM_LEAGUE); season_total(p, season, lv, 1, true, &s); a.outs = s.pit.outs; GameAdv v;
        if (s.pit.outs) { a.era = pit_rate(&s.pit).era; if (g_season_adv(p, true, season, lg, 0, lv, &v)) a.fip = v.fip; }
        out[n++] = a;
    }
    qsort(out, (size_t)n, sizeof *out, by_arm); return n;
}
static uint8_t (*rules_fn)(const void *league, int player, int team, uint8_t count_foreigners, uint8_t any_age);
static void (*promote_fn)(void *team, void *player, int to), (*demote_fn)(void *team, void *player, int to, uint8_t silent); static uint8_t (*may_update_fn)(const void *team, int what, uint8_t flag);
static void hire_init(void);
void hub_init(void) { rules_fn = (void *)sym("__ZNK6LEAGUE13matches_rulesEiihh"); promote_fn = (void *)sym("__ZN4TEAM10promote_toEP6PLAYERi"); demote_fn = (void *)sym("__ZN4TEAM9demote_toEP6PLAYERih"); may_update_fn = (void *)sym("__ZNK4TEAM10may_updateEih"); hire_init(); }
enum { P_REHAB = 0x8b2, P_ON_IL = 0x863, LG_ACTIVE = 0x24a, LG_EXPANDED = 0x24e, LG_IS_EXPANDED = 0x20f, LG_SERVICE = 0x26e, LG_AGE_MAX = 0x306, LG_AGE_MIN = 0x307 };   // TEAM::check_for_roster_violations
static int carried(const uint8_t *t) {
    int n = 0; for (int i = 0; i < LIST_MAX; i++) { int id = rd32(t, T_ACTIVE + 4 * (size_t)i); const uint8_t *p = id > 0 ? g_player(id) : NULL; n += p && rd16(p, P_REHAB) <= 0; } return n;
}
int hub_farm_clubs(HubClub *out, int cap) {
    uint8_t *db = g_solo_db(); int my = g_my_team(), n = 0; if (!db) return 0; if (cap > FARM_CLUBS) cap = FARM_CLUBS;
    for (int rung = 2; rung <= 10; rung++) for (int t = 1, teams = rd32(db, DB_TEAM_COUNT); t <= teams && n < cap; t++) {
        uint8_t *tm = g_team(t); char lvl[12]; if (!tm || t == my || rd32(tm, TEAM_PARENT) != my) continue;
        int league = rd32(tm, TEAM_LEAGUE); const uint8_t *lg = g_league(league); if (!lg || g_league_rung(league, lvl, sizeof lvl) != rung) continue;
        HubClub *c = &out[n++]; *c = (HubClub){ .team = t, .rung = rung, .limit = (uint16_t)rd16(lg, lg[LG_IS_EXPANDED] && rd16(lg, LG_EXPANDED) > 0 ? LG_EXPANDED : LG_ACTIVE), .active = carried(tm), .age_min = lg[LG_AGE_MIN], .age_max = lg[LG_AGE_MAX], .service = rd16(lg, LG_SERVICE) };
        strlcpy(c->lvl, lvl, sizeof c->lvl); g_team_name(t, c->name, sizeof c->name); c->size = c->limit;
        if (!c->size) { int all = 0, clubs = 0; for (int k = 1; k <= teams; k++) { uint8_t *o = g_team(k); if (o && rd32(o, TEAM_LEAGUE) == league && rd32(o, TEAM_PARENT) != my) { all += carried(o); clubs++; } } c->size = clubs ? (all + clubs / 2) / clubs : 0; }
    }
    return n;
}
static int best_two(const int *v) { int lo = v[0] < v[1] ? v[0] : v[1]; if (v[2] < lo) lo = v[2]; return v[0] + v[1] + v[2] - lo; }
// Would he play in the first team? One regular at a position, as many starters as the rotation holds, every reliever; a foreigner needs a foreigner's place too.
static void find_room(const uint8_t *t, HubFarm *f, uint8_t *p) {
    int men[LIST_MAX], id[LIST_MAX], n = 0, places = 0, over, most[3], all = 0, same = 0; bool pit = f->r.pos == 1, starts = pit && f->r.role == ROLE_SP;
    for (int k = 0; k < 6; k++) places += starts && rd32(t, T_ROTATION + 4 * k) > 0;
    for (int i = 0; i < LIST_MAX; i++) {
        int who = rd32(t, T_ACTIVE + 4 * (size_t)i); uint8_t *q = who > 0 ? g_player(who) : NULL; if (!q || q[P_POSITION] != f->r.pos || (pit && (q[P_ROLE] == ROLE_SP) != starts)) continue;
        men[n] = g_ovr(q, 0); id[n++] = who;
    }
    if (pit && !starts) places = n;
    if (places < 1) places = 1;
    f->room = farm_room(f->r.ovr, men, n, places, &over);
    if (f->room && over >= 0) { f->over_id = id[over]; g_player_name(g_player(id[over]), f->over, sizeof f->over); }
    if (!f->room || !foreigner_here(p) || foreigner_seated(p)) return;
    foreigners_seated(pit, &all, &same);
    foreign_limits(most); f->room = foreign_room(all, most[0], same, most[pit ? 1 : 2]) != 0;
}
int hub_farm(HubFarm *out, int cap) {
    static ListRow rows[HUB_FARM]; int all, n = g_solo_db() ? club_list(LIST_FARM, rows, cap < HUB_FARM ? cap : HUB_FARM, &all) : 0, league[11] = { 0 };
    uint8_t *t = mine(); if (!t) return 0;
    static HubClub clubs[FARM_CLUBS]; int nclubs = hub_farm_clubs(clubs, FARM_CLUBS);
    league[1] = rd32(t, TEAM_LEAGUE); for (int i = 0; i < n; i++) if (rows[i].rung > 1 && rows[i].rung < 11 && g_team(rows[i].team)) league[rows[i].rung] = rd32(g_team(rows[i].team), TEAM_LEAGUE);
    for (int i = 0; i < n; i++) {
        HubFarm *f = &out[i]; *f = (HubFarm){ .r = rows[i] }; const uint8_t *p = g_player(rows[i].id); ProfileBars b; bool pit = rows[i].pos == 1; int up = rows[i].rung - 1; while (up > 1 && !league[up]) up--;
        const uint8_t *his = g_team(rows[i].team); int lg = his ? rd32(his, TEAM_LEAGUE) : 0; f->top = up <= 1; f->room = !f->top;   // on a farm club there is always playing time
        if (p && lg) {   // bars: contact, power, eye or stuff, control, movement
            profile_bars_in(p, lg, &b); f->tool[0] = b.cur[0]; f->tool[1] = b.cur[pit ? 2 : 1]; f->tool[2] = b.cur[pit ? 1 : 2]; f->now2 = best_two(f->tool);
            f->own = g_ovr_in(p, lg); if (f->top && f->own >= FARM_GROWN) find_room(t, f, g_player(rows[i].id));
        }
        if (p && his) {
            f->seated = in_list(his, T_ACTIVE, rows[i].id); f->hurt = p[P_ON_IL] != 0; f->rehab = rd16(p, P_REHAB) > 0;
            for (int k = 0; k < nclubs; k++) {
                int lk = rd32(g_team(clubs[k].team), TEAM_LEAGUE); if (!rules_fn || rules_fn(g_league(lk), rows[i].id, clubs[k].team, clubs[k].team != rows[i].team, 0)) f->takes |= 1u << k;
                profile_bars_in(p, lk, &b); int tool[3] = { b.cur[0], b.cur[pit ? 2 : 1], b.cur[pit ? 1 : 2] }; f->own_at[k] = (unsigned char)g_ovr_in(p, lk); f->now2_at[k] = (unsigned char)best_two(tool);
            }
        }
        g_team_name(rows[i].team, f->team, sizeof f->team);
    }
    return n;
}
// ---- the whole farm at once: TEAM::promote_to and demote_to, as the game's own menu moves a man between two affiliates. Neither looks at limits or rules. ----
enum { UPDATE_FARM = 6 };   // TEAM::update_roster asks this before auto_manage_minor_rosters
bool hub_farm_ai(void) { const uint8_t *t = mine(); return t && may_update_fn && may_update_fn(t, UPDATE_FARM, 0); }
static int club_at(const HubClub *c, int n, int team) { for (int k = 0; k < n; k++) if (c[k].team == team) return k; return -1; }
static bool settled(const FarmGo *g) { const uint8_t *p = g_player(g->id); return p && rd32(p, P_TEAM) == g->to && in_list(g_team(g->to), T_ACTIVE, g->id); }
int hub_farm_apply(const FarmGo *go, int n, char *msg, int cap) {
    HubClub c[FARM_CLUBS]; int nc = hub_farm_clubs(c, FARM_CLUBS), after[FARM_CLUBS], left = n, moved = 0; uint8_t *me = mine(); bool done[HUB_FARM] = { false };
    if (!me || !promote_fn || !demote_fn || !rules_fn) { snprintf(msg, (size_t)cap, "이 게임에서는 산하 선수를 옮길 수 없어요."); return -1; }
    if (n < 0 || n > HUB_FARM) { snprintf(msg, (size_t)cap, "한 번에 옮길 수 있는 인원을 넘었어요."); return -1; }
    for (int k = 0; k < nc; k++) after[k] = c[k].active;
    for (int i = 0; i < n; i++) {
        const uint8_t *p = g_player(go[i].id); int a = club_at(c, nc, go[i].from), b = club_at(c, nc, go[i].to); bool twice = false; for (int j = 0; j < i; j++) twice |= go[j].id == go[i].id;
        if (!p || a < 0 || b < 0 || twice || rd32(p, P_TEAM) != go[i].from || p[P_ON_IL] || rd16(p, P_REHAB) > 0) { snprintf(msg, (size_t)cap, "그사이 산하 선수단이 바뀌었어요. 새로고침한 뒤 다시 눌러 주세요. 아무도 옮기지 않았어요."); return -1; }
        if (!rules_fn(g_league(rd32(g_team(go[i].to), TEAM_LEAGUE)), go[i].id, go[i].to, a != b, 0)) { char nm[96]; g_player_name(g_player(go[i].id), nm, sizeof nm); snprintf(msg, (size_t)cap, "%s 선수가 %s 리그 규정에 맞지 않아요. 아무도 옮기지 않았어요.", nm, c[b].lvl); return -1; }
        after[a] -= in_list(g_team(go[i].from), T_ACTIVE, go[i].id); after[b]++;
    }
    for (int k = 0; k < nc; k++) if (c[k].limit && after[k] > c[k].limit && after[k] > c[k].active) { snprintf(msg, (size_t)cap, "%s 정원(%d명)을 넘게 돼요. 아무도 옮기지 않았어요.", c[k].name, c[k].limit); return -1; }
    while (left > 0) {   // where there is a place first; in a ring of full clubs one goes ahead and the others follow
        int at = -1; for (int i = 0; i < n; i++) { if (done[i]) continue; const HubClub *to = &c[club_at(c, nc, go[i].to)]; if (at < 0) at = i; if (!to->limit || carried(g_team(to->team)) < to->limit) { at = i; break; } }
        const FarmGo *g = &go[at]; uint8_t *from = g_team(g->from), *p = g_player(g->id); done[at] = true; left--;
        if (g->from == g->to) demote_fn(from, p, g->to, 1); else if (c[club_at(c, nc, g->to)].rung < c[club_at(c, nc, g->from)].rung) promote_fn(from, p, g->to); else demote_fn(from, p, g->to, 0);
        char nm[96]; g_player_name(p, nm, sizeof nm); bool good = settled(g); moved += good; if (g->from == g->to) ed_log("farm", "%s: %s 액티브 등록%s", nm, c[club_at(c, nc, g->to)].name, good ? "" : " 실패"); else ed_log("farm", "%s: %s → %s%s", nm, c[club_at(c, nc, g->from)].name, c[club_at(c, nc, g->to)].name, good ? "" : " 실패");
    }
    if (moved == n) snprintf(msg, (size_t)cap, "산하 선수 %d명을 옮겼어요.", moved); else snprintf(msg, (size_t)cap, "%d명 중 %d명만 옮겼어요. 나머지는 게임이 받지 않았어요 (로그 참고).", n, moved);
    return moved;
}
int hub_guard(HubGuard *out, int cap, int *forty, int *limit) {
    uint8_t *t = mine(); int n = 0; *forty = 0; *limit = 0; if (!t) return 0;
    for (int i = 0; i < LIST_MAX; i++) *forty += rd32(t, T_FORTY + 4 * (size_t)i) > 0;
    for (int i = 0, count = g_player_count(); i < count && n < cap; i++) {
        uint8_t *p = g_player_at(i); if (!p || rd32(p, P_TEAM) <= 0 || !g_mine(p)) continue;
        HubGuard g = { .id = rd32(p, P_ID), .pos = p[P_POSITION], .role = p[P_ROLE], .age = rd16(p, P_AGE) }; int rung;
        g.forty = in_list(t, T_FORTY, g.id); g.active = in_list(t, T_ACTIVE, g.id); g.hurt = p[0x863] != 0; g.used = rd16(p, P_OPT_USED);
        int left = rd16(p, P_PROTECTED) - p[P_YEARS_DRAFT] - (rd16(p, P_YEARS_EXTRA) > 0); g.years = left > 0 ? left : 0; if (!g.forty && g.years > 1) continue;
        g.ovr = g_ovr(p, g.pos == 1 ? (g.role == ROLE_SP ? ROLE_SP : ROLE_RP) : 0); g.pot = g_pot(p, 0); level_of(p, g.lvl, sizeof g.lvl, &rung); g_player_name(p, g.name, sizeof g.name);
        out[n++] = g;
    }
    return n;
}
// TEAM::get_coach_of_job keeps a coach's number per job; the coach himself (a PERSON) sits in the database by that number.
enum { DB_COACHES = 0xa8, DB_COACH_COUNT = 0xb4, DB_FREE_PEOPLE = 0xc8, DB_FREE_COUNT = 0xd4,
       C_RETIRED = 0x40, C_FREE = 0x41, C_DELETED = 0xb8, C_ID = 0xb4, C_SALARY = 0x104, C_YEARS = 0x108, C_EXT_SALARY = 0x10c, C_EXT_YEARS = 0x110, C_CAN_MANAGE = 0x118, C_SELF = 0x119, C_LIKES = 0x135, C_DISLIKES = 0x136, C_TRADE = 0x1d0, C_VALUES = 0x167,
       TRADE_TRAINER = 8, TRADE_OWNER = 9, W_SCOUTING = 0x3e0, W_COACHING = 0x3e1, W_FIT = 0x3e4, LG_NO_FOREIGN = 0x274, LG_MONEY = 0x239, LG_GAMES = 0x3dc, STATS_GAMES = 0x880 };
static const struct { int job, at; } seats[] = { { SEAT_MANAGER, 0x3a5c }, { SEAT_BENCH, 0x3a6c }, { SEAT_HITTING, 0x3a68 }, { SEAT_PITCHING, 0x3a64 }, { SEAT_FIRST, 0x3a78 }, { SEAT_THIRD, 0x3a7c }, { SEAT_TRAINER, 0x3a74 }, { SEAT_SCOUT, 0x3a44 } };
enum { SEATS = sizeof seats / sizeof *seats };
static int seat_at(int job) { for (int i = 0; i < SEATS; i++) if (seats[i].job == job) return seats[i].at; return job == SEAT_GM ? 0x3a60 : 0x3a70; }
static uint8_t *coach_by(int id) { uint8_t *db = g_solo_db(), **all = db ? rdptr(db, DB_COACHES) : NULL; return all && id > 0 && id <= rd32(db, DB_COACH_COUNT) ? all[id - 1] : NULL; }
static uint8_t *sitting(const uint8_t *team, int job) { return coach_by(rd32(team, (size_t)seat_at(job))); }
static HubCoach coach_facts(uint8_t *c, int job) {
    HubCoach x = { .id = rd32(c, C_ID), .job = job, .age = rd16(c, P_AGE), .hit = c[0x121], .pitch = c[0x122], .run = c[0x123], .old = c[0x124], .young = c[0x125], .people = c[0x126],
        .catching = c[0x128], .infield = c[0x129], .outfield = c[0x12a], .heal = (c[0x12c] + c[0x12d] + c[0x12e]) / 3, .prevent = (c[0x131] + c[0x132] + c[0x133] + c[0x134]) / 4, .scout = c[C_VALUES + 3] };
    if (!g_player_name(c, x.name, sizeof x.name)) snprintf(x.name, sizeof x.name, "코치 %d", x.id);
    return x;
}
int hub_coaches(HubCoach *out, int cap) {
    int my = g_my_team(), n = 0; uint8_t *db = g_solo_db(); if (!db) return 0;
    for (int rung = 1; rung <= 10; rung++) for (int t = 1, teams = rd32(db, DB_TEAM_COUNT); t <= teams; t++) {
        uint8_t *tm = g_team(t); char lvl[12]; if (!tm || (t != my && rd32(tm, TEAM_PARENT) != my) || g_league_rung(rd32(tm, TEAM_LEAGUE), lvl, sizeof lvl) != rung) continue;
        for (int i = 0; i < SEATS && n < cap; i++) {
            uint8_t *c = seats[i].job == SEAT_SCOUT ? NULL : sitting(tm, seats[i].job); if (!c) continue;
            HubCoach *x = &out[n++]; *x = coach_facts(c, seats[i].job); x->rung = rung; x->team = t; strlcpy(x->lvl, lvl, sizeof x->lvl); g_team_name(t, x->club, sizeof x->club);
        }
    }
    return n;
}
// ---- who on the market is better than my staff ----
static struct {
    uint8_t (*would)(const void *coach, int team, int job, uint8_t *why), (*can)(const void *coach, int team), (*foreigner)(const void *person, int league, int team), (*plays)(const void *human);
    uint64_t (*demand)(void *coach, int team, int job, uint8_t again, uint8_t now); int (*usual)(const void *team, int job), (*bond)(void *player, const void *coach, uint8_t a, uint8_t b); int16_t (*scale)(int16_t v, int kind);
    void *(*human)(const void *team), *(*stats)(const void *team, int split);
} hire;
static void hire_init(void) {
    hire.would = (void *)sym("__ZNK5COACH20would_sign_with_teamEiiRh"); hire.can = (void *)sym("__ZNK5COACH9can_offerEi"); hire.foreigner = (void *)sym("__ZNK6PERSON12is_foreignerEii"); hire.plays = (void *)sym("__ZNK13HUMAN_MANAGER13plays_managerEv");
    hire.demand = (void *)sym("__ZN5COACH19get_contract_demandEiihh"); hire.usual = (void *)sym("__ZNK4TEAM19get_av_coach_salaryEi"); hire.bond = (void *)sym("__ZN6PLAYER16get_relationshipEPK5COACHhh"); hire.scale = (void *)sym("__ZN17UTILITY_FUNCTIONS16get_rating_valueEs17RATING_SCALE_TYPE");
    hire.human = (void *)sym("__ZNK4TEAM9get_humanEv"); hire.stats = (void *)sym("__ZNK4TEAM9get_statsEi");
    if (!hire.would || !hire.can || !hire.demand || !hire.usual || !hire.bond || !hire.scale) ed_log("staff", "직원 시장 함수를 찾지 못했어요");
}
static StaffMan staff_man(const uint8_t *c) {
    const uint8_t *v = c + C_VALUES; return (StaffMan){ .overall = v[0], .pitching = v[1], .hitting = v[2], .scouting = v[3], .healing = v[4], .bench = v[5], .teach = { c[0x128], c[0x129], c[0x12a], c[0x123] }, .self = (int8_t)c[C_SELF], .likes = (int8_t)c[C_LIKES], .dislikes = (int8_t)c[C_DISLIKES] };
}
static int bond_with(const uint8_t *team, const void *coach) {   // COACH::get_avg_relationship over the active list, without its marks on the players
    int sum = 0, n = 0; for (int i = 0; i < LIST_MAX; i++) { int id = rd32(team, T_ACTIVE + 4 * (size_t)i); uint8_t *p = id > 0 ? g_player(id) : NULL; if (p) { sum += hire.bond(p, coach, 0, 1); n++; } }
    if (!n) return 1; int mean = sum / n; return hire.scale((int16_t)(mean < 1 ? 1 : mean > 200 ? 200 : mean), 1);
}
static bool filled_here(int league, int job) {   // do the clubs of this league keep such a man?
    int with = 0, clubs = 0; for (int t = 1, n = rd32(g_solo_db(), DB_TEAM_COUNT); t <= n; t++) { uint8_t *tm = g_team(t); if (tm && rd32(tm, TEAM_LEAGUE) == league) { clubs++; with += sitting(tm, job) != NULL; } } return with * 2 > clubs;
}
static int letting_go(const uint8_t *c, const uint8_t *top, const uint8_t *lg) {   // TEAM::release_coach
    if (!lg[LG_MONEY] || !c[C_YEARS]) return 0; int games = (uint16_t)rd16(lg, LG_GAMES), salary = rd32(c, C_SALARY); const uint8_t *st = hire.stats ? hire.stats(top, 0) : NULL; double left = games > 0 && st ? fmax(0, games - (uint16_t)rd16(st, STATS_GAMES)) / games : 1;
    return (int)lround(left * salary) + (c[C_YEARS] - 1) * salary + (c[C_EXT_YEARS] > 1 ? (c[C_EXT_YEARS] - 1) * rd32(c, C_EXT_SALARY) : 0);
}
int hub_staff(HubSeat *out, int cap, int *market) {
    uint8_t *db = g_solo_db(), *world = db ? rdptr(db, DB_WORLD) : NULL, *top = mine(); int my = g_my_team(), n = 0; *market = 0;
    if (!world || !top || !hire.would || !hire.can || !hire.demand || !hire.usual || !hire.bond || !hire.scale) return 0;
    bool coaching = world[W_COACHING], scouting = world[W_SCOUTING]; if (!coaching && !scouting) return -1;
    uint8_t *lg = g_league(rd32(top, TEAM_LEAGUE)), **people = rdptr(db, DB_FREE_PEOPLE); int all = people ? rd32(db, DB_FREE_COUNT) : 0, league = rd32(top, TEAM_LEAGUE); if (!lg) return 0;
    void *human = hire.human ? hire.human(top) : NULL; bool dugout = human && hire.plays && hire.plays(human);   // the user is the manager
    uint8_t **men = malloc((size_t)(all + 1) * sizeof *men); int nmen = 0;
    for (int i = 0; i < all; i++) { uint8_t *c = people[i]; if (c && !c[C_RETIRED] && !c[C_DELETED] && c[C_FREE] && c[C_TRADE] != TRADE_OWNER && (rd16(lg, LG_NO_FOREIGN) != -1 || !hire.foreigner || !hire.foreigner(c, league, my))) men[nmen++] = c; }
    *market = nmen;
    for (int rung = 1; rung <= 10; rung++) for (int t = 1, teams = rd32(db, DB_TEAM_COUNT); t <= teams; t++) {
        uint8_t *tm = g_team(t); char lvl[12]; if (!tm || (t != my && rd32(tm, TEAM_PARENT) != my) || g_league_rung(rd32(tm, TEAM_LEAGUE), lvl, sizeof lvl) != rung) continue;
        for (int i = 0; i < SEATS && n < cap; i++) {
            int job = seats[i].job; if ((job == SEAT_SCOUT ? !scouting : !coaching) || (job == SEAT_MANAGER && t == my && dugout)) continue;
            if (!sitting(tm, job) && !filled_here(rd32(tm, TEAM_LEAGUE), job)) continue;
            HubSeat *s = &out[n++]; memset(s, 0, sizeof *s); s->team = t; s->rung = rung; s->job = job; strlcpy(s->lvl, lvl, sizeof s->lvl); g_team_name(t, s->club, sizeof s->club);
        }
    }
    // each seat keeps its best n men: enough, since the other seats can take n - 1 of them
    typedef struct { int man, score, pay, years; double gain; } Try; Try *best = calloc((size_t)(n * n) + 1, sizeof *best); int *have = calloc((size_t)n + 1, sizeof *have), lastTeam = -1; int16_t *bond = malloc((size_t)(nmen + 1) * sizeof *bond);
    int warmest = 0; for (int v = 1; v <= 200; v++) { int b = hire.scale((int16_t)v, 1); if (b > warmest) warmest = b; }
    for (int i = 0; i < n; i++) {
        HubSeat *s = &out[i]; uint8_t *tm = g_team(s->team), *now = sitting(tm, s->job); if (s->team != lastTeam) { for (int k = 0; k < nmen; k++) bond[k] = -1; lastTeam = s->team; }
        StaffMan others[10]; const StaffMan *with[10]; StaffSeat view = { .job = s->job, .fit = (int8_t)world[W_FIT] > 0 ? (int8_t)world[W_FIT] : 0, .with = with }; int bench = 0;
        static const int staff[] = { SEAT_GM, SEAT_MANAGER, SEAT_BENCH, SEAT_PITCHING, SEAT_HITTING, SEAT_ASSISTANT, SEAT_FIRST, SEAT_THIRD };
        for (size_t k = 0; k < sizeof staff / sizeof *staff; k++) { uint8_t *o = staff[k] == s->job ? NULL : sitting(tm, staff[k]); if (!o) continue; others[view.nwith] = staff_man(o); with[view.nwith] = &others[view.nwith]; if ((staff[k] == SEAT_BENCH || staff[k] == SEAT_FIRST || staff[k] == SEAT_THIRD) && bench < 2) view.bench[bench++] = with[view.nwith]; view.nwith++; }
        bool felt = s->job != SEAT_SCOUT && s->job != SEAT_TRAINER; s->usual = hire.usual(tm, s->job);
        if (now) { StaffMan m = staff_man(now); s->now = coach_facts(now, s->job); s->score = staff_score(&view, &m, felt ? bond_with(tm, now) : 0); s->salary = rd32(now, C_SALARY); s->years = now[C_YEARS]; s->fire = letting_go(now, top, lg); }
        double kept = now ? staff_worth(s->score, s->salary, s->usual) : 0;
        for (int k = 0; k < nmen; k++) {
            uint8_t *c = men[k], why = 0; if (s->job == SEAT_TRAINER ? c[C_TRADE] != TRADE_TRAINER : c[C_TRADE] == TRADE_TRAINER || (s->job == SEAT_MANAGER && !c[C_CAN_MANAGE])) continue;
            if (!hire.can(c, s->team) || !hire.would(c, s->team, s->job, &why)) continue;
            s->willing++; StaffMan m = staff_man(c); if (staff_score(&view, &m, felt ? warmest : 0) <= s->score) continue;   // not even if the players loved him: asking all of them is the slow part
            if (felt && bond[k] < 0) bond[k] = (int16_t)bond_with(tm, c);
            int score = staff_score(&view, &m, felt ? bond[k] : 0); if (score <= s->score) continue;
            uint64_t ask = hire.demand(c, s->team, s->job, 0, 0); int pay = (int)(uint32_t)ask, years = (int)(ask >> 32 & 0xff); if (s->usual > 0 && pay > s->usual * (s->team == my ? 4 : 2)) continue;   // beyond it no club of the game signs
            Try x = { k, score, pay, years, (staff_worth(score, pay, s->usual) - kept) * (s->team == my ? 1 : .5) }; if (x.gain <= 0) continue;   // an affiliate's coach counts half
            Try *row = best + i * n; int at = have[i] < n ? have[i]++ : n; while (at > 0 && row[at - 1].gain < x.gain) { if (at < n) row[at] = row[at - 1]; at--; } if (at < n) row[at] = x;
        }
    }
    int noffer = 0; for (int i = 0; i < n; i++) noffer += have[i]; StaffOffer *offer = calloc((size_t)noffer + 1, sizeof *offer); int q = 0; for (int i = 0; i < n; i++) for (int k = 0; k < have[i]; k++) offer[q++] = (StaffOffer){ .seat = i, .man = best[i * n + k].man, .gain = best[i * n + k].gain };
    staff_choose(offer, noffer); q = 0;
    for (int i = 0; i < n; i++) for (int k = 0; k < have[i]; k++) if (offer[q++].take) { const Try *x = &best[i * n + k]; out[i].next = coach_facts(men[x->man], out[i].job); out[i].next_score = x->score; out[i].demand = x->pay; out[i].demand_years = x->years; out[i].gain = x->gain; }
    free(offer); free(bond); free(have); free(best); free(men); return n;
}
bool scout_look(int id, ScoutLook *o) {
    *o = (ScoutLook){ .rung = 10 }; uint8_t *p = g_solo_db() ? g_player(id) : NULL; if (!p) return false;
    level_of(p, o->level, sizeof o->level, &o->rung); g_arm_slot(p, o->arm, sizeof o->arm);
    double steps[SR_YEARS]; for (int i = 0; i < SR_YEARS; i++) steps[i] = i;
    StoveForecast f = { .spot = &o->spot, .at = o->rating, .sd = o->spread }; bool ok = stove_forecast(&p, 1, steps, SR_YEARS, &f);
    if (ok && o->spot >= 2 && o->spot <= 12 && o->rating[0] > 0) { o->regular = f.level[0][o->spot]; o->spare = f.level[1][o->spot]; o->seen = o->regular > 0; }
    return true;
}
bool hub_rookie(int id, int season) {
    const uint8_t *p = g_player(id); int level = g_team_level(g_my_team()), ab = 0, outs = 0; if (!p) return false;
    for (int y = season - 1; y > season - 12; y--) { ProfileSeason b, q; if (season_total(p, y, level, 1, false, &b)) ab += b.bat.ab; if (season_total(p, y, level, 1, true, &q)) outs += q.pit.outs; }
    return rookie_line(ab, outs);
}
// ---- career milestones ----
static const struct { int mark; bool pitching; } miles[MS_KINDS] = {   // the league's setting (LEAGUE::set_milestone_defaults); runs and walks share one
    [MS_HITS] = { 0xce6, false }, [MS_HOMERS] = { 0xcd4, false }, [MS_RUNS] = { 0xce0, false }, [MS_RBI] = { 0xcdc, false }, [MS_STEALS] = { 0xcea, false }, [MS_WALKS] = { 0xce0, false },
    [MS_WINS] = { 0xcd8, true }, [MS_SAVES] = { 0xce2, true }, [MS_STRIKEOUTS] = { 0xce4, true } };
static int mile_count(const ProfileSeason *s, int kind) {
    switch (kind) {
        case MS_HITS: return s->bat.h; case MS_HOMERS: return s->bat.hr; case MS_RUNS: return s->r; case MS_RBI: return s->rbi; case MS_STEALS: return s->sb; case MS_WALKS: return s->bat.bb;
        case MS_WINS: return s->w; case MS_SAVES: return s->s; default: return s->pit.k;
    }
}
static int cmp_mile(const void *a, const void *b) {
    const HubMile *x = a, *y = b; if (x->when != y->when) return x->when ? -1 : 1;
    int d = x->season != y->season ? x->season - y->season : x->game != y->game ? x->game - y->game : x->next.left - y->next.left; return d ? d : x->id - y->id;
}
int hub_milestones(HubMile *out, int cap) {
    enum { P_RETIRED = 0x40, LG_PHASE = 0x4640, LG_GAMES = 0x3dc, BEFORE = 1, SEASON = 2, YEARS = 3 };
    uint8_t *t = mine(); int league = t ? rd32(t, TEAM_LEAGUE) : 0; uint8_t *lg = league ? g_league(league) : NULL; if (!lg) return 0;
    int level = g_team_level(g_my_team()), full = rd16(lg, LG_GAMES), year = g_league_season(league), phase = lg[LG_PHASE], last = phase <= BEFORE ? year - 1 : year, n = 0; if (full <= 0 || year <= 0) return 0;
    static ClubLine club[CLUB_MAX]; int clubs = club_lines(club, CLUB_MAX);
    for (int i = 0, count = g_player_count(); i < count; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_RETIRED]) continue;
        int at = 0, team = rd32(p, P_TEAM); while (at < clubs && club[at].id != team) at++; if (at == clubs) continue;
        int left = phase <= BEFORE ? full : phase == SEASON ? full - club[at].g : 0, played = 0; if (left < 0) left = 0;
        for (int pit = 0; pit < 2; pit++) {
            ProfileSeason all, in[YEARS]; if (!season_total(p, -1, level, 1, pit, &all)) continue;
            played = 0; for (int y = 0; y < YEARS; y++) if (season_total(p, last - y, level, 1, pit, &in[y])) played += y || phase != SEASON ? full : club[at].g;
            for (int k = 0; k < MS_KINDS; k++) {
                if (miles[k].pitching != pit) continue;
                HubMile m = { .id = rd32(p, P_ID), .pos = p[P_POSITION], .role = p[P_ROLE], .age = rd16(p, P_AGE), .kind = k, .career = mile_count(&all, k), .now = mile_count(&in[0], k), .mark = rd16(lg, miles[k].mark), .mine = club[at].mine };
                if (!milestone_next((MilestoneKind)k, m.mark, m.career, &m.next)) continue;
                int sum = 0, on = 0; for (int y = 0; y < YEARS; y++) sum += mile_count(&in[y], k);
                double pace = played > 0 ? (double)sum / played : 0; m.pace = pace * full; m.when = milestone_when(m.next.left, pace, left, full, &on, &m.game); if (m.when) { m.season = year + on; if (!on && phase == SEASON) m.game += club[at].g; }
                m.soon = m.when && on <= (left > 0 ? 0 : 1);
                if (!m.next.near && !m.soon && !(m.next.big && m.when && on <= YEARS)) continue;   // further off than the seasons the pace rests on says nothing
                if (n == cap) return n;
                strlcpy(m.abbr, club[at].abbr, sizeof m.abbr); if (!g_player_name(p, m.name, sizeof m.name)) snprintf(m.name, sizeof m.name, "선수 %d", m.id); out[n++] = m;
            }
        }
    }
    qsort(out, (size_t)n, sizeof *out, cmp_mile); return n;
}
