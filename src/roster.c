#include "evaluation/outcomes.h"
// Game side of the 로스터 관리 tab (roster.h). Layout (27.6.88):
//   TEAM +0x2aa0 int[200] active roster, +0x2dc0 int[200] 40-man roster.
//   PLAYER +0x86c service years (byte), +0x870 career service days, +0x876 service days credited
//   this season (16-bit; both updated by LEAGUE::adjust_service_days), +0x892 option years used,
//   +0x863 on the IL,
//   +0x882 / +0x8ae waiver states, +0x8d0 has contract, +0x93c contract years, +0x93d current year,
//   +0xcb0 position, +0xcb1 pitcher role (11 SP, 12 RP, 13 CL).
//   LEAGUE +0x23d options on, +0x24c 40-man size, +0x254 service days in a year, +0x25a FA years,
//   +0x25c arbitration years, +0x3ad option years (PLAYER::out_of_option_years), +0x122/+0x123 opening day/month (game.h)
//   +0x4640 phase, +0x4e80 ID used for the league's calendar events.
#include "roster.h"
#include "stove.h"
#include "core.h"
#include "game.h"
#include "core/membership.h"
#include "core/snapshot.h"
#include "store.h"
#include "trade.h"
#include "asks.h"
#include "roles.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { T_ACTIVE = 0x2aa0, T_FORTY = 0x2dc0, LIST_MAX = 200, T_ROTATION = 0x1894, ROTATION_MAX = 6 };
enum { P_SERVICE = 0x86c, P_SVC_DAYS = 0x870, P_SVC_SEASON = 0x876, P_OPT_USED = 0x892, P_ON_IL = 0x863, P_DESIGNATED = 0x883, P_WAIVER = 0x882, P_WAIVER2 = 0x8ae,
       P_HAS_CONTRACT = 0x8d0, P_CONTRACT_YEARS = 0x93c, P_ROLE = 0xcb1, P_REHAB = 0x8b2 };
enum { LG_OPTIONS = 0x23d, LG_FORTY = 0x24c, LG_YEAR_DAYS = 0x254, LG_FA_YEARS = 0x25a, LG_ARB_YEARS = 0x25c,
       LG_OPT_YEARS = 0x3ad, LG_PHASE = 0x4640, LG_EVENT_ID = 0x4e80 };
enum { PHASE_SEASON = 2, PHASE_PLAYOFFS = 3, PHASE_OFFSEASON = 4 };
enum { EVENT_SEASON_END = 13, EVENT_DATE = 0x10, ROLE_SP = 11, ROLE_RP = 12, ROLE_CL = 13, POS_P = 1 };

static uint8_t (*rule5_fn)(const void *p);
static uint8_t (*super2_fn)(const void *lg, int pid, uint8_t x);
static uint8_t (*out_of_options_fn)(const void *p);
static uint8_t (*refuses_fn)(void *p, int kind);
static uint8_t (*fa_poss_fn)(const void *lg, int pid, int season);
static const uint8_t *(*world_event_fn)(const void *world, int kind, int league, uint8_t flag);
static uint8_t (*tired_fn)(const void *p, int role, uint8_t strict);
static uint8_t (*put_forty_fn)(void *team, void *p, uint8_t flag);
static uint8_t (*active_full_fn)(void *team);
static int (*inj_left_fn)(void *p, void *injury);
static bool ready;
static int (*games_on_date)(void *,int,const void *);
static void (*add_days)(void *,int);
static int (*date_diff)(const void *,const void *);

static bool week_schedule(int team,int games[7]) {
    uint8_t *db=g_solo_db(), *world=db ? rdptr(db,DB_WORLD) : NULL;
    if (!world || !games_on_date || !add_days || !date_diff) return false;
    // CALENDAR_DATE begins eight bytes before the year. Advance a local
    // copy only. Reject an incompatible calendar or an implausible count.
    const uint8_t *today=world+WORLD_YEAR-8;
    _Alignas(16) uint8_t date[64];
    memcpy(date,today,sizeof date);
    for (int i=0;i<7;i++) {
        if (i) add_days(date,1);
        if (date_diff(date,today)!=i) return false;
        int count=games_on_date(world,team,date);
        if (count<0 || count>2) return false;
        games[i]=count;
    }
    return true;
}

static void (*designate_fn)(void *team, void *p, uint8_t quiet); static uint8_t (*put_active_fn)(void *team, void *p);
bool roster_install(void) {
    games_on_date=(void *)sym("__ZN5WORLD42get_number_games_scheduled_by_team_on_dateEiRK13CALENDAR_DATE");
    add_days=(void *)sym("__ZN13CALENDAR_DATEpLEi");
    date_diff=(void *)sym("__ZNK13CALENDAR_DATEmiERKS_");
    rule5_fn = (void *)sym("__ZNK6PLAYER15rule_5_eligibleEv");
    super2_fn = (void *)sym("__ZNK6LEAGUE9is_super2Eih");
    out_of_options_fn = (void *)sym("__ZNK6PLAYER19out_of_option_yearsEv");
    refuses_fn = (void *)sym("__ZN6PLAYER16refuses_demotionEi");
    fa_poss_fn = (void *)sym("__ZNK6LEAGUE23is_possibly_fa_eligibleEii");
    world_event_fn = (void *)sym("__ZN5WORLD9get_eventEiih");
    tired_fn = (void *)sym("__ZNK6PLAYER8is_tiredEih");
    put_forty_fn = (void *)sym("__ZN4TEAM23put_on_secondary_rosterEP6PLAYERh");
    designate_fn = (void *)sym("__ZN4TEAM10dfa_playerEP6PLAYERh"); put_active_fn = (void *)sym("__ZN4TEAM20put_on_active_rosterEP6PLAYER");   // missing: only roster_seat goes without
    active_full_fn = (void *)sym("__ZN4TEAM14is_active_fullEv");
    inj_left_fn = (void *)sym("__ZN6PLAYER15get_injury_leftEP13PLAYER_INJURY");
    void *need[] = { rule5_fn, super2_fn, out_of_options_fn, refuses_fn, fa_poss_fn, world_event_fn, tired_fn, put_forty_fn, active_full_fn,
                     inj_left_fn };
    for (unsigned i = 0; i < sizeof need / sizeof *need; i++)
        if (!need[i]) { ed_log("roster", "로스터 관리 함수를 찾지 못했어요 (%u번)", i); return ready = false; }
    return ready = true;
}

// ---- helpers ------------------------------------------------------------------------------
static bool in_list(const uint8_t *team, int off, int id) { return list_has(team + off, id); }
static int list_ids(const uint8_t *team, int off, int *out) { return list_members(team + off, out); }
static uint8_t *my_club(uint8_t **lg) {
    if (!ready || !g_solo_db() || g_league_editor() != LEAGUE_EDITOR_MLB) return NULL;
    uint8_t *team = g_team(g_my_team());
    if (!team || rd32(team, TEAM_PARENT)) return NULL;
    *lg = g_league(rd32(team, TEAM_LEAGUE));
    return *lg ? team : NULL;
}
static void name_of(uint8_t *p, char *out, size_t cap) { if (!g_player_name(p, out, cap)) snprintf(out, cap, "선수 %d", rd32(p, P_ID)); }
static int contract_left(const uint8_t *p) {
    if (!p[P_HAS_CONTRACT]) return 0;
    int left = g_contract_years(p) - p[P_SALARY_YEAR] - 1;   // a signed extension included
    return left < 0 || left > 30 ? 0 : left;
}
static bool pitcher(const uint8_t *p) { return p[P_POSITION] == POS_P; }
static int value_of(const uint8_t *p) { return g_ovr(p, pitcher(p) ? (p[P_ROLE] == ROLE_SP ? ROLE_SP : ROLE_RP) : 0); }
#include "core/calendar.h"
// The game projects service up to, but excluding, the regular-season end event.
static int season_days_left(const uint8_t *lg, int *days_until_opening) {
    if (lg[LG_PHASE] >= PHASE_PLAYOFFS) return 0;
    const void *world = rdptr(g_solo_db(), DB_WORLD);
    const uint8_t *end = world ? world_event_fn(world, EVENT_SEASON_END, rd32(lg, LG_EVENT_ID), 1) : NULL;
    if (!end) return 0;
    const uint8_t *last = end + EVENT_DATE;
    int ly = rd16(last, 8), ld = last[0xa], lm = last[0xb];
    if (ly <= 0 || lm < 1 || lm > 12 || ld < 1) return 0;
    int y, m, d; g_date(&y, &m, &d);
    long today = days_from_civil(y, m, d);
    long first = today;
    int om, od;
    if (lg[LG_PHASE] < PHASE_SEASON && g_league_opening(lg, &om, &od)) {
        int opening_year = ly - (om > lm || (om == lm && od > ld));
        long opening = days_from_civil(opening_year, om, od);
        if (opening > first) first = opening;
    }
    long left = days_from_civil(ly, lm, ld) - first;
    if (left <= 0) return 0;
    *days_until_opening = (int)(first - today);
    return (int)left;
}

// ---- control years --------------------------------------------------------------------------
bool roster_status(ClubStatus *out) {
    uint8_t *lg,*team=my_club(&lg);
    if (!team || !out) return false;
    ClubSnapshot club;
    if (!club_read(&club)) return false;
    const int *ids=club.active;
    *out=(ClubStatus){.limit=club.limit,.forty=club.forty_count,.active=club.active_count};
    out->schedule_known=week_schedule(club.team,out->games);
    StaminaScale scale=g_stamina_scale(rd32(team,TEAM_LEAGUE));
    for (int i=0;i<out->active;i++) {
        uint8_t *p=g_player(ids[i]);
        if (!p || !pitcher(p) || p[P_ON_IL]) continue;
        if (p[P_ROLE]==ROLE_RP && tired_fn(p,ROLE_RP,0)) out->tired++;
        if (!starter_ready(g_stamina(p,scale),g_ovr(p,ROLE_SP))) continue;
        for (int j=0;j<6;j++) if (rd32(team,0x1894+j*4)==ids[i]) { out->rotation++; break; }
    }
    return true;
}

// Compare each call-up independently against the same active team used by
// deadline targets. Only service-credit days, not offseason days, cost wins.
static void callup_outlook(uint8_t *team,CtlRow *rows,int n,const CtlSummary *sum,int pre) {
    if (sum->days_left<=0 || !n) return;
    TradePhilosophy ph={0};
    if (!trade_philosophy(&ph) || ph.season_games<=0) return;
    int games=pre>0 ? ph.season_games : ph.season_games-ph.games;
    if (games<=0 || games>ph.season_games) return;
    int ids[LIST_MAX],na=list_ids(team,T_ACTIVE,ids);
    int *targets=calloc(n,sizeof *targets);
    double *gains=calloc(n,sizeof *gains);
    if (targets && gains) {
        int count=0;
        for (int i=0;i<n;i++) {
            CtlRow *r=&rows[i];
            if (r->active) continue;
            r->needs_space=!r->forty && sum->forty_max>0 && sum->forty>=sum->forty_max;
            uint8_t *p=g_player(r->id);
            if (p && !p[P_ON_IL] && !p[P_WAIVER] && !p[P_WAIVER2] && !rd16(p,P_REHAB) &&
                inj_left_fn(p,NULL)<=0) targets[count++]=r->id;
        }
        double price=0;
        if (count && stove_additions(ids,na,targets,count,gains,&price)) {
            for (int i=0,j=0;i<n && j<count;i++) {
                CtlRow *r=&rows[i];
                if (targets[j]!=r->id) continue;
                double gain=gains[j++];
                if (!isfinite(gain)) continue;
                r->evaluated=true;
                r->fraction=(double)games/ph.season_games;
                r->callup_gain=gain*r->fraction;
                if (r->callup_full) r->wait_cost=r->callup_gain*(r->callup_wait-pre)/sum->days_left;
            }
        }
    }
    free(gains); free(targets);
}

int roster_control(CtlRow *out, int cap, CtlSummary *sum) {
    uint8_t *lg, *team = my_club(&lg);
    memset(sum, 0, sizeof *sum);
    if (!team) return -1;
    int my = rd32(team, TEAM_ID), ids[LIST_MAX];
    sum->forty = list_ids(team, T_FORTY, ids);
    sum->forty_max = rd16(lg, LG_FORTY);
    sum->per_year = rd16(lg, LG_YEAR_DAYS);
    sum->arb_at = rd16(lg, LG_ARB_YEARS); sum->fa_at = rd16(lg, LG_FA_YEARS);
    int days_until_opening = 0;
    sum->days_left = season_days_left(lg, &days_until_opening);
    int n = 0, total = g_player_count();
    for (int i = 0; i < total && n < cap; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || rd32(p, P_TEAM) <= 0 || !g_mine(p)) continue;
        CtlRow *r = &out[n++];
        memset(r, 0, sizeof *r);
        int pid = rd32(p, P_ID);
        name_of(p, r->name, sizeof r->name);
        if (!g_team_name(rd32(p, P_TEAM), r->where, sizeof r->where)) snprintf(r->where, sizeof r->where, "%d", rd32(p, P_TEAM));
        r->id = pid; r->pos = p[P_POSITION]; r->role = p[P_ROLE]; r->age = p[P_AGE];
        r->ovr = value_of(p); r->pot = g_pot(p, 0);
        r->active = in_list(team, T_ACTIVE, pid); r->forty = in_list(team, T_FORTY, pid);
        r->rule5 = !r->forty && rule5_fn(p);
        r->svc_years = p[P_SERVICE];
        r->svc_days = service_days_remainder((uint16_t)rd16(p, P_SVC_DAYS), sum->per_year);
        r->super2 = sum->arb_at > 0 && r->svc_years == sum->arb_at - 1 && super2_fn(lg, pid, 0);
        r->ctl = control_years(r->svc_years, sum->arb_at, sum->fa_at, r->super2);
        r->out_of_options = lg[LG_OPTIONS] && out_of_options_fn(p);
        r->options_left = !lg[LG_OPTIONS] ? -1 : r->out_of_options ? 0 : lg[LG_OPT_YEARS] - rd16(p, P_OPT_USED);
        if (r->options_left < -1) r->options_left = 0;
        r->contract_left = contract_left(p);
        if (!r->active) {
            int earned = lg[LG_PHASE] == PHASE_SEASON ? (uint16_t)rd16(p, P_SVC_SEASON) : 0;
            int eligible = callup_wait(sum->days_left, r->svc_days, earned, sum->per_year);
            r->callup_full = eligible > 0;
            if (eligible > 0) r->callup_wait = days_until_opening + eligible;
            if (r->out_of_options && rd32(p, P_TEAM) != my) sum->out_of_options_down++;
        }
    }
    callup_outlook(team,out,n,sum,days_until_opening);
    return n;
}

// ---- next free-agent class ------------------------------------------------------------------
static char fa_save[600];
static const void *fa_db;
static int fa_team, fa_season, fa_seen[400], fa_nseen;
int roster_fa_preview(FaRow *out, int cap) {
    uint8_t *lg, *team = my_club(&lg);
    if (!team) return -1;
    int season = g_league_season(rd32(team, TEAM_LEAGUE));
    if (season <= 0) { int y, m, d; g_date(&y, &m, &d); season = y; }
    const char *save = g_save_raw();
    const void *db = g_solo_db();
    int team_id = rd32(team, TEAM_ID);
    if (!save || strcmp(save, fa_save) || db != fa_db || team_id != fa_team || season != fa_season) {
        strlcpy(fa_save, save ? save : "", sizeof fa_save);
        fa_db = db;
        fa_team = team_id;
        fa_season = season;
        fa_nseen = 0;
    }
    int n = 0, total = g_player_count(), seen[400], nseen = 0;
    for (int i = 0; i < total && n < cap; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || g_mine(p)) continue;
        int t = rd32(p, P_TEAM), pid = rd32(p, P_ID);
        if (t <= 0 || g_team_level(t) != LEVEL_MAJOR) continue;
        bool fa = p[P_HAS_CONTRACT] && contract_left(p) == 0 && fa_poss_fn(lg, pid, season);
        bool was = false;
        for (int k = 0; k < fa_nseen; k++) if (fa_seen[k] == pid) { was = true; break; }
        if (!fa && !(was && contract_left(p) > 0)) continue;   // a past entry now signed past this season: extended
        FaRow *r = &out[n++];
        memset(r, 0, sizeof *r);
        name_of(p, r->name, sizeof r->name);
        g_team_name(t, r->team, sizeof r->team);
        r->id = pid; r->pos = p[P_POSITION]; r->role = p[P_ROLE]; r->age = p[P_AGE];
        r->ovr = value_of(p); r->pot = g_pot(p, 0); r->salary = g_salary_now(p);
        r->extended = !fa;
        if (fa && nseen < 400) seen[nseen++] = pid;
    }
    // remember this class, keeping earlier entries so an extension shows on later refreshes too
    for (int k = 0; k < nseen && fa_nseen < 400; k++) {
        bool dup = false;
        for (int j = 0; j < fa_nseen; j++) if (fa_seen[j] == seen[k]) { dup = true; break; }
        if (!dup) fa_seen[fa_nseen++] = seen[k];
    }
    return n;
}

// ---- Rule 5 protection -------------------------------------------------------------------------
static int r5_collect(uint8_t *team, uint8_t *lg, R5Row *cand, int cap, R5Row *weak, int wcap, int *nweak, int *open) {
    int ids[LIST_MAX], nf = list_ids(team, T_FORTY, ids), nc = 0;
    *open = rd16(lg, LG_FORTY) - nf; if (*open < 0) *open = 0;
    *nweak = 0;
    int total = g_player_count();
    for (int i = 0; i < total && nc < cap; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || rd32(p, P_TEAM) <= 0 || !g_mine(p) || in_list(team, T_FORTY, rd32(p, P_ID)) || !rule5_fn(p)) continue;
        R5Row *r = &cand[nc++];
        memset(r, 0, sizeof *r);
        name_of(p, r->name, sizeof r->name);
        r->id = rd32(p, P_ID); r->pos = p[P_POSITION]; r->age = p[P_AGE]; r->ovr = value_of(p); r->pot = g_pot(p, 0);
    }
    for (int i = 0; i < nf && *nweak < wcap; i++) {
        uint8_t *p = g_player(ids[i]);
        if (!p || in_list(team, T_ACTIVE, ids[i]) || p[P_ON_IL]) continue;
        R5Row *r = &weak[(*nweak)++];
        memset(r, 0, sizeof *r);
        name_of(p, r->name, sizeof r->name);
        r->id = ids[i]; r->pos = p[P_POSITION]; r->age = p[P_AGE]; r->ovr = value_of(p); r->pot = g_pot(p, 0);
    }
    Valued cv[LIST_MAX * 2] = {0}, wv[LIST_MAX] = {0};
    int nc2 = nc < LIST_MAX * 2 ? nc : LIST_MAX * 2;
    // A remaining 40-man slot has value. Rank by immediate MLB readiness and
    // remaining upside relative to the current active roster's replacement option.
    StaminaScale scale = g_stamina_scale(rd32(team,TEAM_LEAGUE));
    int floor[13] = {0}, active[LIST_MAX], na = list_ids(team,T_ACTIVE,active);
    for (int i=0; i<na; i++) {
        uint8_t *p = g_player(active[i]); if (!p) continue;
        bool pit=pitcher(p);
        bool sp=pit && rotation_role(p[P_ROLE]==ROLE_SP,g_stamina(p,scale));
        for (int pos=2; pos<=12; pos++) {
            if ((pos >= 11) != pit || (pit && pos!=(sp ? 11 : 12))) continue;
            // Do not compare a specialist with an unrelated emergency defender.
            if (pos<10 && p[P_POSITION]!=pos) continue;
            int v = g_ovr(p,pos);
            if (v>0 && (!floor[pos] || v<floor[pos])) floor[pos]=v;
        }
    }
    for (int j=0; j<2; j++) for (int i=0; i<(j ? *nweak : nc2); i++) {
        R5Row *r = j ? &weak[i] : &cand[i];
        uint8_t *p = g_player(r->id);
        if (!p) continue;
        int slot = r->pos == 1 ? (rotation_role(p[P_ROLE]==ROLE_SP,g_stamina(p,scale)) ? 11 : 12) : r->pos;
        if (slot < 2 || slot > 12) slot=10;
        int now = g_ovr(p,slot), ceiling = g_pot(p,slot);
        r->priority = now > 0 && floor[slot] ? now - floor[slot] + .35 * fmax(0,ceiling-now) : 0;
        (j ? wv : cv)[i] = (Valued){r->id, r->priority};
    }
    int prot[LIST_MAX * 2], drops[LIST_MAX], nd = 0;
    int np = rule5_protect(cv, nc2, wv, *nweak, *open, prot, drops, &nd);
    for (int i = 0; i < nc; i++) for (int k = 0; k < np; k++) if (cand[i].id == prot[k]) cand[i].pick = true;
    for (int i = 0; i < *nweak; i++) for (int k = 0; k < nd; k++) if (weak[i].id == drops[k]) weak[i].pick = true;
    return nc;
}
int roster_rule5(R5Row *cand, int cap, R5Row *weak, int wcap, int *nweak, int *open) {
    uint8_t *lg, *team = my_club(&lg);
    *nweak = 0; *open = 0;
    if (!team) return -1;
    if (!rd16(lg, LG_FORTY)) return 0;
    int count=r5_collect(team, lg, cand, cap, weak, wcap, nweak, open);
    int ids[LIST_MAX*2],n=0;
    for (int i=0;i<count && n<LIST_MAX*2;i++) ids[n++]=cand[i].id;
    observe_unprotected(ids,n);
    return count;
}
static int by_priority(const void *a, const void *b) {
    const R5Row *x=a, *y=b;
    return x->priority == y->priority ? x->id - y->id : x->priority > y->priority ? -1 : 1;
}
int roster_rule5_apply(char *msg, int cap) {
    uint8_t *lg, *team = my_club(&lg);
    if (!team) { snprintf(msg, cap, "MLB 세이브의 1군 구단일 때 쓸 수 있어요."); return -1; }
    static R5Row cand[LIST_MAX * 2], weak[LIST_MAX];
    int nweak, open, nc = r5_collect(team, lg, cand, LIST_MAX * 2, weak, LIST_MAX, &nweak, &open), added = 0, failed = 0;
    // highest priority first, only into open spots: nobody leaves the 40-man here
    qsort(cand, (size_t)nc, sizeof *cand, by_priority);
    char nm[64];
    for (int i = 0; i < nc && added < open; i++) {
        if (!cand[i].pick) continue;
        uint8_t *p = g_player(cand[i].id);
        if (!p) continue;
        put_forty_fn(team, p, 0);
        name_of(p, nm, sizeof nm);
        if (in_list(team, T_FORTY, cand[i].id)) { added++; ed_log("roster", "%s: Rule 5 보호 — 40인 로스터 등록", nm); }
        else { failed++; ed_log("roster", "%s: 40인 등록 실패", nm); }
    }
    snprintf(msg, cap, "40인 로스터에 %d명 등록했어요%s.", added, failed ? " (일부 실패, 로그 참고)" : "");
    return added;
}

static bool seat_forty(uint8_t *team, uint8_t *lg, uint8_t *p, bool must, void (*tell)(const char *)) {   // the 40-man; when it is full the least of those who are not on the active roster makes way, if he is the lesser man or it has to be
    static R5Row cand[LIST_MAX * 2], weak[LIST_MAX]; int nweak, open, max = rd16(lg, LG_FORTY), id = rd32(p, P_ID); char nm[64], say[240]; name_of(p, nm, sizeof nm);
    if (max <= 0 || in_list(team, T_FORTY, id)) return true;
    r5_collect(team, lg, cand, LIST_MAX * 2, weak, LIST_MAX, &nweak, &open);
    if (!open) {
        int k = -1, his = value_of(p) + g_pot(p, 0); for (int j = 0; j < nweak; j++) if (k < 0 || weak[j].priority < weak[k].priority) k = j;   // nobody on the active roster is among them
        uint8_t *q = k >= 0 ? g_player(weak[k].id) : NULL; int least = q ? weak[k].ovr + weak[k].pot : 0;
        if (!q) {   // in winter all 40 may be on the active roster: the least of them who can be sent down
            int forty[LIST_MAX], n = list_ids(team, T_FORTY, forty);
            for (int i = 0; i < n; i++) { uint8_t *o = g_player(forty[i]); if (!o || o[P_ON_IL] || o[P_DESIGNATED] || refuses_fn(o, 0)) continue; int v = value_of(o) + g_pot(o, 0); if (!q || v < least) q = o, least = v; }
        }
        if (!q || (!must && least >= his)) return false;   // the 40 are all better: he goes down when his time is up
        char gone[64]; name_of(q, gone, sizeof gone); designate_fn(team, q, 0); snprintf(say, sizeof say, "%s: 40인 로스터 자리를 내주려고 지명할당했어요 (%s 등록)", gone, nm); tell(say); ed_log("roster", "%s", say);
    }
    put_forty_fn(team, p, 0); if (in_list(team, T_FORTY, id)) return true;
    ed_log("roster", "%s: 40인 등록 실패", nm); return false;
}
bool roster_forty(uint8_t *p, void (*tell)(const char *)) { uint8_t *lg, *team = my_club(&lg); return team && designate_fn && seat_forty(team, lg, p, true, tell); }
int roster_seat(void (*tell)(const char *)) {   // winters only: the active roster has no limit then
    uint8_t *lg, *team = my_club(&lg); int seated = 0; if (!team || !designate_fn || !put_active_fn) return 0;
    for (int i = 0, n = g_player_count(); i < n; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[0xb8] || rd32(p, P_TEAM) != rd32(team, TEAM_ID) || !p[P_DESIGNATED] || p[P_WAIVER]) continue;
        char nm[64]; name_of(p, nm, sizeof nm); if (!seat_forty(team, lg, p, false, tell)) continue;
        if (put_active_fn(team, p) && !p[P_DESIGNATED]) { seated++; ed_log("roster", "%s: 로스터에 등록했어요", nm); } else ed_log("roster", "%s: 로스터 등록 실패", nm);
    }
    return seated;
}

// ---- deadline buy targets ----------------------------------------------------------------------
static int buy_order(const void *a, const void *b) { double x = ((const BuyRow *)a)->net, y = ((const BuyRow *)b)->net; return (x < y) - (x > y); }
int roster_buy(BuyRow *out, int cap, char *why, int wcap) {
    uint8_t *lg, *team = my_club(&lg);
    if (!team) return -1;
    TradePhilosophy ph = {0};
    if (trade_philosophy(&ph)) snprintf(why, (size_t)wcap, "%s%s", ph.kind == TP_CONTEND ? "사는 쪽(윈나우) · " : "지금은 사는 쪽이 아니에요 · ", ph.why);
    else snprintf(why, (size_t)wcap, "팀 기조를 읽지 못했어요");
    // my bar at each spot: the best at a fielding position; for pitchers the weakest of my rotation as the
    // game's depth chart has it (TEAM+0x1894, up to six starters) and the weakest of the other active pitchers
    int ids[LIST_MAX], na = list_ids(team, T_ACTIVE, ids), bar[10] = { 0 }, bar_sp = 0, bar_rp = 0;
    StaminaScale scale = g_stamina_scale(rd32(team, TEAM_LEAGUE));
    bool any_sp = false, any_rp = false;
    for (int i = 0; i < na; i++) {
        uint8_t *p = g_player(ids[i]);
        if (!p) continue;
        if (pitcher(p)) {
            bool rot = false;
            for (int k = 0; k < ROTATION_MAX; k++) rot |= rd32(team, T_ROTATION + 4 * k) == ids[i];
            rot = rot && starter_eligible(g_stamina(p, scale));
            int v = g_ovr(p, rot ? ROLE_SP : ROLE_RP);
            if (rot) { if (!any_sp || v < bar_sp) bar_sp = v; any_sp = true; }
            else { if (!any_rp || v < bar_rp) bar_rp = v; any_rp = true; }
            continue;
        }
        for (int pos = 2; pos <= 9; pos++) { int v = g_ovr(p, pos); if (v > bar[pos]) bar[pos] = v; }
    }
    static signed char seller[8192];   // per team id: 0 unknown, 1 seller, -1 not
    memset(seller, 0, sizeof seller);
    int n = 0, total = g_player_count();
    for (int i = 0; i < total && n < cap; i++) {
        uint8_t *p = g_player_at(i);
        if (!p || g_mine(p) || p[P_ON_IL]) continue;
        int t = rd32(p, P_TEAM);
        if (t <= 0 || t >= (int)sizeof seller || g_team_level(t) != LEVEL_MAJOR) continue;
        if (!seller[t]) { bool b = false, s = false; uint8_t *tt = g_team(t); seller[t] = tt && trade_team_mode(tt, &b, &s) && s ? 1 : -1; }
        if (seller[t] < 0) continue;
        int pos = p[P_POSITION], ovr, mine;
        if (pos == POS_P) { bool st = p[P_ROLE] == ROLE_SP && starter_eligible(g_stamina(p, scale)); ovr = g_ovr(p, st ? ROLE_SP : ROLE_RP); mine = st ? bar_sp : bar_rp; }
        else if (pos >= 2 && pos <= 9) { ovr = g_ovr(p, pos); mine = bar[pos]; }
        else continue;
        if (ovr <= mine) continue;
        BuyRow *r = &out[n++];
        memset(r, 0, sizeof *r);
        name_of(p, r->name, sizeof r->name);
        g_team_name(t, r->team, sizeof r->team);
        r->id = rd32(p, P_ID); r->pos = pos; r->role = pos == POS_P && !starter_eligible(g_stamina(p, scale)) ? ROLE_RP : p[P_ROLE]; r->age = p[P_AGE]; r->ovr = ovr; r->mine = mine;
        r->salary = g_salary_now(p); r->contract_left = contract_left(p);
        for (int k=p[P_SALARY_YEAR]+1;k<g_contract_years(p) && k<30;k++) {
            int pay=g_contract_salary(p,k);
            if (pay>0) r->future_salary+=pay;
            int year=k-p[P_SALARY_YEAR]-1;
            if (year<5) r->pay[year]=pay;
        }
    }
    // Estimate a seller's remaining contribution by reassigning the whole roster.
    int remaining = ph.season_games - ph.games;
    if (remaining <= 0 || ph.season_games <= 0 || !n) return 0;
    int *targets = calloc(n,sizeof *targets);
    double *gain = calloc(n,sizeof *gain);
    if (!targets || !gain) { free(targets); free(gain); return 0; }
    for (int i=0;i<n;i++) targets[i] = out[i].id;
    double price = 0, fraction = fmin(1.0, (double)remaining/ph.season_games);
    bool ok = stove_additions(ids, na, targets, n, gain, &price);
    int selected = 0;
    for (int i=0;ok && i<n;i++) {
        if (!(gain[i]>0)) continue;
        out[i].fraction=fraction;
        out[i].gain = fraction * gain[i];
        out[i].due = (long long)ceil(fraction*out[i].salary);
        out[i].net = out[i].gain * price - fraction*out[i].salary;
        out[selected++] = out[i];
    }
    free(targets); free(gain);
    // what their clubs would take, the best of them first; those past the time allowed are asked the next time
    enum { ASKED = 40 }; static TradeAsk asks[ASKED];
    qsort(out, (size_t)selected, sizeof *out, buy_order); int asked = selected < ASKED ? selected : ASKED;
    for (int i = 0; i < asked; i++) asks[i] = (TradeAsk){ .id = out[i].id };
    trade_asks(asks, asked, 2.5);
    for (int i = 0; i < asked; i++) {
        out[i].ask = asks[i].state; if (asks[i].state != ASK_FOUND) continue;
        out[i].ask_value = asks[i].value; out[i].net -= asks[i].value; snprintf(out[i].ask_names, sizeof out[i].ask_names, "%s", asks[i].names);
    }
    return selected;
}

static bool healthy(uint8_t *p) { int d = inj_left_fn(p, NULL); return d <= 0 && !p[P_ON_IL]; }
bool roster_option_snapshot(AdditionRoster *r) {
    uint8_t *lg,*team=my_club(&lg);
    if (!team || !r || r->active<1 || r->active>JOINT_ACTIVE) return false;
    int ids[LIST_MAX];
    if (list_ids(team,T_ACTIVE,ids)!=r->active) return false;
    r->enforce_active=true;
    r->vacancies=active_full_fn(team) ? 0 : 1;
    for (int i=0;i<r->active;i++) {
        int id=r->players[i].id;
        uint8_t *p=g_player(id);
        if (!p || !in_list(team,T_ACTIVE,id)) return false;
        name_of(p,r->names[i],sizeof r->names[i]);
        r->can_option[i]=g_mine(p) && rd32(p,P_TEAM)==rd32(team,TEAM_ID) &&
            !p[P_WAIVER] && !p[P_WAIVER2] && !rd16(p,P_REHAB) && healthy(p) &&
            !(lg[LG_OPTIONS] && out_of_options_fn(p)) && !refuses_fn(p,0);
    }
    return true;
}
