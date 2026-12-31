// Club, schedule and list data (club.h). Layout checked against 27.6.90 and a running save:
//   TEAM abbreviation +0x30, park id +0x11c, sub league +0x124, division +0x128, active roster +0x2aa0, 40-man +0x2dc0, rotation +0x1894.
//   TEAM::get_stats: batting h 0x44, hr 0x54, sb 0x58, r 0x64; avg 0xb8, obp 0xc0, slg 0xc8, ops 0xf0 (double); pitching r 0x1bc,
//     era 0x2d8, whip 0x2f0; record (TEAM_RECORD_STRUCT, +0x880): games, won, lost, tied, place (16-bit), pct, games behind (double), streak.
//   WORLD schedule: SCHEDULED_GAME* array +0x280, count +0x28c. A game: id 0xc, league 0x10, home 0x14, away 0x18, day 0x20, month 0x21,
//     year 0x22, time 0x24, type 0x26 (0 regular season), played 0x2a, innings 0x2f, runs away / home 0x80 / 0x81, hits 0x82 / 0x83,
//     winner 0x8c, loser 0x90, save 0x94, starters away / home 0x98 / 0x9c.
//   PARK name +0x800, seats +0x85c. PLAYER roster status: IL 0x863, 60-day 0x864, waivers 0x882, designated 0x883, days left on waivers
//     0x886 / as designated 0x887, trade status 0x888 (2: on the block); injuries PTRARRAY +0x16c0, count +0x16cc.
//   PLAYER prospect ranking +0xdd0 (16-bit, 0 none): LEAGUE::make_top_prospects_list writes it and leaves it on a player
//     who is no prospect any more. The game's page (LEAGUE::get_top_prospects) takes PLAYER::is_prospect as of January 1, sorts by it and counts from 1.
#include "advstats.h"
#include "club.h"
#include "core.h"
#include "evaluation/listfilter.h"
#include "game.h"
#include "record.h"
#include "stove.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

enum { T_ABBR = 0x30, T_PARK = 0x11c, T_SUB = 0x124, T_DIV = 0x128, T_ROTATION = 0x1894, T_ACTIVE = 0x2aa0, T_FORTY = 0x2dc0, LIST_MAX = 200,
       DB_PARKS = 0x108, DB_PARK_COUNT = 0x114, PARK_SEATS = 0x85c, GAMES = 0x280, GAME_COUNT = 0x28c,
       P_RETIRED = 0x40, P_BATS = 0x7e, P_THROWS = 0x7f, P_SERVICE = 0x86c, P_PROSPECT = 0xdd0, P_ROLE = 0xcb1, P_HAS_CONTRACT = 0x8d0, P_INJURIES = 0x16cc, SEATS_MAX = 200000 };

static const uint8_t *(*stats_fn)(const void *team, int league);
static const uint8_t *(*division_fn)(const void *team, int league);   // PISD_STRING *, text at +8
static const uint8_t *(*park_fn)(const void *team);
static const uint8_t *(*injury_fn)(void *db, void *player);
static int (*injury_left_fn)(void *player, void *injury);
static uint8_t (*is_prospect_fn)(const void *player, const void *date, uint8_t unranked, uint8_t this_season);
void club_init(void) {
    stats_fn = (void *)sym("__ZNK4TEAM9get_statsEi");
    division_fn = (void *)sym("__ZNK4TEAM17get_division_nameEi");
    park_fn = (void *)sym("__ZN4TEAM15get_park_stringEv");
    injury_fn = (void *)sym("__ZN8DATABASE15get_injury_nameEP6PLAYER");
    injury_left_fn = (void *)sym("__ZN6PLAYER15get_injury_leftEP13PLAYER_INJURY");
    is_prospect_fn = (void *)sym("__ZNK6PLAYER11is_prospectERK13CALENDAR_DATEhh");
    if (!stats_fn || !division_fn || !park_fn || !injury_fn || !injury_left_fn || !is_prospect_fn)
        ed_log("club", "순위·부상·유망주 함수 일부를 이 게임 빌드에서 찾지 못했어요 (그 칸은 비워 둬요)");
}

static double rdd(const uint8_t *p, size_t off) { double v; memcpy(&v, p + off, 8); return v; }
static void text_of(const uint8_t *s, char *out, size_t cap) { out[0] = 0; const char *t = s ? rdptr(s, 8) : NULL; if (t && *t) g_decode(t, out, cap); }
static int my_league(void) { uint8_t *t = g_solo_db() ? g_team(g_my_team()) : NULL; return t ? rd32(t, TEAM_LEAGUE) : 0; }
void club_abbr(int team, char *out, int cap) {
    uint8_t *t = g_team(team); out[0] = 0;
    if (t) g_decode(rdptr(t, T_ABBR), out, (size_t)cap);
    if (!out[0]) snprintf(out, (size_t)cap, "-");
}

// ---- schedule ------------------------------------------------------------------------------------
static uint8_t **schedule(int *n) {
    uint8_t *db = g_solo_db(), *world = db ? rdptr(db, DB_WORLD) : NULL; *n = world ? rd32(world, GAME_COUNT) : 0;
    uint8_t **g = world ? rdptr(world, GAMES) : NULL;
    if (!g || *n < 0 || *n > 200000) *n = 0;
    return g;
}
int club_season(void) {
    static const void *db; static int day, season;
    int y, m, d; g_date(&y, &m, &d); int now = y * 400 + m * 32 + d;
    if (db == g_db() && day == now && season) return season;
    int n, lg = my_league(), last = 0; uint8_t **g = schedule(&n);
    for (int i = 0; i < n; i++) if (g[i] && g[i][0x2a] && rd32(g[i], 0x10) == lg && rd16(g[i], 0x22) > last) last = rd16(g[i], 0x22);
    db = g_db(); day = now;
    return season = last ? last : lg ? g_league_season(lg) : 0;
}
static int cmp_game(const void *a, const void *b) {
    const ClubGame *x = a, *y = b;
    int p = x->year * 400 + x->month * 32 + x->day, q = y->year * 400 + y->month * 32 + y->day;
    return p != q ? (p > q) - (p < q) : x->time != y->time ? x->time - y->time : x->id - y->id;
}
int club_games(ClubGame *out, int cap, bool mine) {
    int n, k = 0, my = g_my_team(), lg = my_league(); uint8_t **g = schedule(&n);
    for (int i = 0; i < n && k < cap; i++) {
        const uint8_t *x = g[i]; if (!x || rd32(x, 0x10) != lg || rd16(x, 0x26) || x[0x2d]) continue;
        int home = rd32(x, 0x14), away = rd32(x, 0x18); if (mine && home != my && away != my) continue;
        out[k++] = (ClubGame){ .id = rd32(x, 0xc), .home = home, .away = away, .year = rd16(x, 0x22), .month = x[0x21], .day = x[0x20], .time = rd16(x, 0x24),
            .ar = x[0x80], .hr = x[0x81], .ah = x[0x82], .hh = x[0x83], .innings = x[0x2f], .win = rd32(x, 0x8c), .lose = rd32(x, 0x90), .save = rd32(x, 0x94),
            .sp_away = rd32(x, 0x98), .sp_home = rd32(x, 0x9c), .played = x[0x2a] != 0 };
    }
    qsort(out, (size_t)k, sizeof *out, cmp_game);
    return k;
}

// ---- clubs -----------------------------------------------------------------------------------------
static int cmp_club(const void *a, const void *b) {
    const ClubLine *x = a, *y = b;
    return x->sub != y->sub ? x->sub - y->sub : x->div != y->div ? x->div - y->div : x->pos != y->pos ? x->pos - y->pos : x->id - y->id;
}
int club_lines(ClubLine *out, int cap) {
    int lg = my_league(), my = g_my_team(), teams = lg ? rd32(g_db(), DB_TEAM_COUNT) : 0, k = 0;
    for (int id = 1; id <= teams && k < cap; id++) {
        uint8_t *t = g_team(id); if (!t || rd32(t, TEAM_LEAGUE) != lg || rd32(t, TEAM_PARENT) || g_all_stars(lg, id)) continue;
        ClubLine *c = &out[k]; *c = (ClubLine){ .id = id, .sub = rd32(t, T_SUB), .div = rd32(t, T_DIV), .mine = id == my };
        c->pct = c->gb = c->avg = c->obp = c->slg = c->ops = c->era = c->whip = NAN;
        club_abbr(id, c->abbr, sizeof c->abbr);
        if (!g_team_name(id, c->name, sizeof c->name)) continue;
        if (division_fn && g_owner_thread()) text_of(division_fn(t, 0), c->group, sizeof c->group);
        const uint8_t *s = stats_fn && g_owner_thread() ? stats_fn(t, 0) : NULL;
        if (s) {
            c->g = rd16(s, 0x880); c->w = rd16(s, 0x882); c->l = rd16(s, 0x884); c->pos = rd16(s, 0x888); c->streak = rd16(s, 0x8a0);
            if (c->g > 0) {
                c->pct = rdd(s, 0x890); c->gb = rdd(s, 0x898); c->avg = rdd(s, 0xb8); c->obp = rdd(s, 0xc0); c->slg = rdd(s, 0xc8); c->ops = rdd(s, 0xf0);
                c->era = rdd(s, 0x2d8); c->whip = rdd(s, 0x2f0); c->r = rd32(s, 0x64); c->ra = rd32(s, 0x1bc); c->hr = rd32(s, 0x54); c->sb = rd32(s, 0x58);
            }
        }
        k++;
    }
    qsort(out, (size_t)k, sizeof *out, cmp_club);
    return k;
}
bool club_park(char *name, int cap, int *seats) {
    uint8_t *db = g_solo_db(), *t = db ? g_team(g_my_team()) : NULL; name[0] = 0; *seats = 0;
    if (!t || !park_fn || !g_owner_thread()) return false;
    text_of(park_fn(t), name, (size_t)cap);
    int id = rd32(t, T_PARK); uint8_t **parks = rdptr(db, DB_PARKS);
    if (parks && id > 0 && id <= rd32(db, DB_PARK_COUNT) && parks[id - 1]) *seats = rd32(parks[id - 1], PARK_SEATS);
    if (*seats < 0 || *seats > SEATS_MAX) *seats = 0;
    return name[0] && strcmp(name, "-");
}

// ---- player lists ----------------------------------------------------------------------------------
// Which club's roster a player is on, for every player of my league's clubs: built once per list.
typedef struct { int *flags, n; } Rosters;
static Rosters rosters(int lg) {
    Rosters r = { NULL, 0 }; int teams = rd32(g_db(), DB_TEAM_COUNT), count = g_player_count();
    for (int i = 0; i < count; i++) { uint8_t *p = g_player_at(i); if (p && rd32(p, P_ID) > r.n) r.n = rd32(p, P_ID); }
    r.flags = calloc((size_t)r.n + 1, sizeof *r.flags); if (!r.flags) { r.n = 0; return r; }
    static const struct { int off, n, flag; } list[] = { { T_ACTIVE, LIST_MAX, PR_ACTIVE }, { T_FORTY, LIST_MAX, PR_FORTY }, { T_ROTATION, 6, PR_ROTATION } };
    for (int t = 1; t <= teams; t++) {
        uint8_t *tm = g_team(t); if (!tm || rd32(tm, TEAM_LEAGUE) != lg || rd32(tm, TEAM_PARENT)) continue;
        for (int k = 0; k < 3; k++) for (int i = 0; i < list[k].n; i++) {
            int id = rd32(tm, (size_t)list[k].off + 4 * (size_t)i); if (id > 0 && id <= r.n) r.flags[id] |= list[k].flag;
        }
    }
    return r;
}
static int injury_days(uint8_t *p) {
    if (rd32(p, P_INJURIES) <= 0) return 0;
    return injury_left_fn && g_owner_thread() ? injury_left_fn(p, NULL) : 1;
}
static double season_war(const uint8_t *p, int year, int level) {   // over every club he played for that season
    int clubs[8], n = 0; double sum = 0; bool pit = p[P_POSITION] == 1;
    int k = rd32(p, pit ? 0x1454 : 0x1354); uint8_t **arr = rdptr(p, pit ? 0x1448 : 0x1348); if (!arr || k <= 0 || k > 5000) return NAN;
    for (int i = 0; i < k; i++) {
        const uint8_t *l = arr[i]; if (!l || l[0x31] != 1 || l[0x30] != level || rd16(l, 0x20) != year) continue;
        int team = rd32(l, 0x24), j = 0; while (j < n && clubs[j] != team) j++;
        if (team <= 0 || j < n || n == 8) continue;
        clubs[n++] = team; sum += record_war(p, year, level, team);
    }
    return n ? sum : NAN;
}
static int view_season;
void club_view(int season) { view_season = season; }
int club_viewed(void) { return view_season ? view_season : club_season(); }
static double runs_saved(const uint8_t *p, int year, int league) { double v; return adv_fld_any(p, year, league) && g_fielding_runs(p, year, league, 0, 0, true, &v) ? v : NAN; }
static void fill(ListRow *r, uint8_t *p, int flags, int season, int level) {
    int days = r->days;
    *r = (ListRow){ .id = rd32(p, P_ID), .pos = p[P_POSITION], .role = p[P_ROLE], .team = rd32(p, P_TEAM), .org = rd32(p, P_ORG), .age = rd16(p, P_AGE), .service = p[P_SERVICE],
                    .bats = p[P_BATS], .throws_ = p[P_THROWS], .ovr = r->ovr, .pot = r->pot, .flags = flags, .days = days, .rank = r->rank };
    if (!g_player_name(p, r->name, sizeof r->name)) snprintf(r->name, sizeof r->name, "선수 %d", r->id);
    if (r->team > 0) club_abbr(r->team, r->abbr, sizeof r->abbr); else strlcpy(r->abbr, "FA", sizeof r->abbr);
    profile_bars(p, &r->bars);
    bool pit = r->pos == 1; season_total(p, season, level, 1, pit, &r->now);
    r->war = season_war(p, season, level); r->war3 = NAN;
    for (int y = season - 2; y <= season; y++) { double w = y == season ? r->war : season_war(p, y, level); if (!isnan(w)) r->war3 = isnan(r->war3) ? w : r->war3 + w; }
    r->level = level; r->rung = g_league_rung(r->team > 0 && g_team(r->team) ? rd32(g_team(r->team), TEAM_LEAGUE) : my_league(), r->lvl, sizeof r->lvl); r->rotation = flags & PR_ROTATION;
    for (int i = 0; i < PF_PERSONA; i++) { int s = persona_step(profile_trait(p, i)); if (s >= 3) r->traits |= 1 << i; else if (s <= 1) r->low |= 1 << i; }
    uint8_t *tm = r->team > 0 ? g_team(r->team) : NULL; int lg = tm ? rd32(tm, TEAM_LEAGUE) : my_league(); GameAdv a;
    for (int i = 0; i < 3; i++) r->raa3[i] = runs_saved(p, season - i, lg);
    r->raa = r->raa3[0]; r->wrc = r->erap = NAN;
    if ((r->now.g || r->now.pa || r->now.pit.outs) && g_season_adv(p, pit, season, lg, 0, level, &a)) { r->wrc = a.wrc_plus; r->erap = a.era_plus; }
    if (p[P_HAS_CONTRACT] && r->team > 0) { r->salary = g_salary_now(p); r->years_left = g_contract_years(p) - p[P_SALARY_YEAR]; if (r->years_left == 1) r->flags |= PR_EXPIRES; }
    if (flags & PR_IL || rd32(p, P_INJURIES) > 0) if (injury_fn && g_owner_thread()) text_of(injury_fn(g_db(), p), r->note, sizeof r->note);
}
typedef struct { uint8_t *p; int flags, days, ovr, pot, rank; } Pick;
// His place in the game's prospect ranking while he still is a prospect of my league; gaps where others dropped out.
static int prospect_rank(const uint8_t *p, int lg) {
    const uint8_t *world = rdptr(g_db(), DB_WORLD), *org = rd32(p, P_ORG) > 0 ? g_team(rd32(p, P_ORG)) : NULL; int rank = (uint16_t)rd16(p, P_PROSPECT);
    if (!rank || !world || !org || rd32(org, TEAM_LEAGUE) != lg || !is_prospect_fn || !g_owner_thread()) return 0;
    _Alignas(16) uint8_t day[64]; memcpy(day, world + WORLD_YEAR - 8, sizeof day);   // CALENDAR_DATE: eight bytes, then the year
    day[8 + WORLD_DAY - WORLD_YEAR] = day[8 + WORLD_MONTH - WORLD_YEAR] = 1;
    return is_prospect_fn(p, day, 0, 0) ? rank : 0;
}
static int cmp_ovr(const void *a, const void *b) { const Pick *x = a, *y = b; return x->ovr != y->ovr ? y->ovr - x->ovr : y->pot - x->pot; }
static int cmp_prospect(const void *a, const void *b) { const Pick *x = a, *y = b; return prospect_order((ProspectKey){ x->rank, x->pot, x->ovr }, (ProspectKey){ y->rank, y->pot, y->ovr }); }
static int list_of(ListKind kind, int club, ListRow *out, int cap, int *total) {   // club: whose men LIST_ORG means, 0 mine
    int lg = my_league(), my = g_my_team(), n = 0, count = lg ? g_player_count() : 0; *total = 0;
    if (!lg) return 0;
    int level = g_team_level(my), season = club_viewed(); Rosters R = rosters(lg); Pick *pick = calloc((size_t)count + 1, sizeof *pick);
    if (!pick || !R.flags) { free(pick); free(R.flags); return 0; }
    for (int i = 0; i < count; i++) {
        uint8_t *p = g_player_at(i); if (!p || p[P_RETIRED]) continue;
        if (rd32(p, P_TEAM) <= 0 && kind != LIST_FREE && kind != LIST_PROSPECTS) continue;   // every other list is of men with a club
        int id = rd32(p, P_ID), team = rd32(p, P_TEAM), f = R.flags[id], days = 0, rank = 0; uint8_t *tm = team > 0 ? g_team(team) : NULL;
        bool major = tm && rd32(tm, TEAM_LEAGUE) == lg, mine = tm && (team == my || rd32(p, P_ORG) == my || rd32(tm, TEAM_PARENT) == my);
        uint8_t *org = tm && !major ? g_team(rd32(tm, TEAM_PARENT)) : tm; bool inside = org && rd32(org, TEAM_LEAGUE) == lg;   // my league's clubs and their farms
        if (p[0x863]) f |= PR_IL;
        if (p[0x864]) f |= PR_IL60;
        if (p[0x883]) f |= PR_DFA;
        if (p[0x882]) f |= PR_WAIVER;
        if (p[0x888] == 2) f |= PR_BLOCK;
        if (mine) f |= PR_MINE;
        bool keep = false;
        switch (kind) {
            case LIST_ACTIVE: keep = team == my; break;
            case LIST_FARM: keep = mine && team != my; break;
            case LIST_ORG: keep = club && club != my ? tm && (team == club || rd32(p, P_ORG) == club) : mine && team > 0; break;
            case LIST_LEAGUE: keep = major; break;
            case LIST_PROSPECTS:
                if ((rank = prospect_rank(p, lg))) keep = true;   // the game's list, called up or not
                else if (inside && !(f & PR_ACTIVE) && p[P_SERVICE] == 0) {
                    ProfileSeason b, q; season_total(p, -1, level, 1, false, &b); season_total(p, -1, level, 1, true, &q);
                    keep = rookie_line(b.bat.ab, q.pit.outs);
                }
                break;
            case LIST_FREE: keep = is_free_agent(p); if (keep) f |= PR_FREE; break;
            case LIST_MOVES: keep = inside && (f & (PR_DFA | PR_WAIVER)); days = f & PR_DFA ? p[0x887] : p[0x886]; break;
            case LIST_BLOCK: keep = inside && (f & PR_BLOCK); break;
            case LIST_INJURED: keep = mine || major; if (keep) { days = injury_days(p); keep = days > 0 || (f & PR_IL); } break;
            default: break;
        }
        if (keep) pick[n++] = (Pick){ p, f, days, g_ovr(p, 0), g_pot(p, 0), rank };
    }
    qsort(pick, (size_t)n, sizeof *pick, kind == LIST_PROSPECTS ? cmp_prospect : cmp_ovr);
    for (int i = 0; i < n && pick[i].rank; i++) pick[i].rank = i + 1;
    *total = n; if (n > cap) n = cap;
    for (int i = 0; i < n; i++) {
        uint8_t *p = pick[i].p; int lv = level;
        if (kind == LIST_FARM || kind == LIST_ORG || kind == LIST_PROSPECTS) { int at = g_team_level(rd32(p, P_TEAM)); if (at) lv = at; }   // what he did at his own level
        out[i].ovr = pick[i].ovr; out[i].pot = pick[i].pot; out[i].days = pick[i].days; out[i].rank = pick[i].rank; fill(&out[i], p, pick[i].flags, season, lv);
    }
    free(pick); free(R.flags);
    return n;
}

int club_list(ListKind kind, ListRow *out, int cap, int *total) { return list_of(kind, 0, out, cap, total); }
int club_org(int team, ListRow *out, int cap, int *total) { return list_of(LIST_ORG, team, out, cap, total); }

void club_sample(ListRow *rows, int n, ClubLine *clubs, int nclubs) {
    static const char *const nm[] = { "예시 선수 하나", "예시 선수 둘", "예시 선수 셋", "예시 선수 넷", "예시 선수 다섯", "예시 선수 여섯" }, *const ab[] = { "SD", "LAD", "SF", "COL", "ARI" };
    static const int pos[] = { 6, 1, 8, 1, 2, 9 };
    for (int i = 0; i < n; i++) {
        bool pit = pos[i % 6] == 1; int o = 74 - 2 * (i % 18);
        rows[i] = (ListRow){ .id = i + 1, .pos = pos[i % 6], .role = i % 4 == 1 ? 11 : 13, .team = 1, .age = 22 + i % 14, .service = i % 9, .bats = 1 + i % 3, .throws_ = 1 + i % 2, .ovr = o, .pot = o + i % 5,
            .flags = PR_ACTIVE | PR_FORTY | PR_MINE | (i % 7 == 3 ? PR_IL : 0) | (i % 5 == 4 ? PR_EXPIRES : 0), .bars = { { o - 3, o + 4, 55, 61, 48 }, { o, o + 4, 58, 0, 0 } }, .war = 5.4 - .3 * i, .war3 = 14.2 - .8 * i,
            .salary = 31500000 - i * 900000, .years_left = 1 + i % 5, .days = 12 + i, .rank = i < 30 ? i + 1 : 0 };
        rows[i].now = (ProfileSeason){ .g = 142, .pa = 602, .rbi = 88, .sb = 14, .w = 14, .l = 7, .pitching = pit, .bat = { .ab = 540, .h = 158, .d = 31, .t = 3, .hr = 29, .bb = 55, .sf = 4, .hp = 3, .k = 120 }, .pit = { .outs = 551, .er = 66, .h = 148, .bb = 44, .k = 208 } };
        rows[i].raa = 11.4 - i; rows[i].raa3[0] = 11.4 - i; rows[i].raa3[1] = 8.2 - i; rows[i].raa3[2] = i % 3 ? 4.1 : NAN; rows[i].wrc = 151 - 2 * i; rows[i].erap = 133 - i; rows[i].level = 1 + i / 26; rows[i].rung = 1 + i / 26 * (1 + i % 5); strlcpy(rows[i].lvl, rows[i].rung == 1 ? "MLB" : (const char *[]){ "AAA", "AA", "A+", "A", "S A" }[i % 5], sizeof rows[i].lvl); rows[i].traits = i % 5 == 0 ? 6 : i % 5 == 2 ? 32 : i % 5 == 3 ? 2 : 0; rows[i].now.year = 2027;
        strlcpy(rows[i].name, nm[i % 6], sizeof rows[i].name); strlcpy(rows[i].abbr, "SD", sizeof rows[i].abbr); strlcpy(rows[i].note, "햄스트링 염좌", sizeof rows[i].note);
    }
    for (int i = 0; i < nclubs; i++) {
        clubs[i] = (ClubLine){ .id = i + 1, .sub = i / 15, .div = i / 5 % 3, .g = 162, .w = 98 - 6 * (i % 5), .l = 64 + 6 * (i % 5), .pos = i % 5 + 1, .streak = i % 2 ? -2 : 3, .r = 780 - 5 * i, .ra = 640 + 6 * i, .hr = 221 - i, .sb = 90,
            .pct = (98 - 6 * (i % 5)) / 162.0, .gb = 6.0 * (i % 5), .avg = .262 - .001 * i, .obp = .334, .slg = .441, .ops = .775 - .003 * i, .era = 3.62 + .04 * i, .whip = 1.21 + .01 * i, .mine = i == 1 };
        strlcpy(clubs[i].abbr, ab[i % 5], sizeof clubs[i].abbr); snprintf(clubs[i].name, sizeof clubs[i].name, "예시 구단 %d", i + 1); snprintf(clubs[i].group, sizeof clubs[i].group, "%s %s", i < 15 ? "AL" : "NL", (const char *[]){ "동부", "중부", "서부" }[i / 5 % 3]);
    }
}
