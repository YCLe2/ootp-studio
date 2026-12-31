// Read access to OOTP game state. Field offsets were confirmed against 27.6.88 code that
// reads them; functions are resolved by symbol name at startup.
#ifndef OOTP_GAME_H
#define OOTP_GAME_H
#include <stdint.h>
#include <stdbool.h>
#include <string.h>

static inline int32_t rd32(const void *p, size_t off) { int32_t v; memcpy(&v, (const char *)p + off, 4); return v; }
static inline int16_t rd16(const void *p, size_t off) { int16_t v; memcpy(&v, (const char *)p + off, 2); return v; }
static inline void *rdptr(const void *p, size_t off) { void *v; memcpy(&v, (const char *)p + off, 8); return v; }
static inline void wr16(void *p, size_t off, int v) { int16_t n = (int16_t)v; memcpy((char *)p + off, &n, 2); }
static inline void wr32(void *p, size_t off, int32_t v) { memcpy((char *)p + off, &v, 4); }

// DATABASE
#include "decision.h"
enum { P_STAMINA = 0xbff };
typedef struct { double mean, sd; } StaminaScale;
StaminaScale g_stamina_scale(int league);
static inline int g_stamina(const uint8_t *p, StaminaScale scale) {
    return p ? stamina_rating(p[P_STAMINA], scale.mean, scale.sd) : 0;
}

enum { DB_TEAMS = 0x88, DB_TEAM_COUNT = 0x94, DB_WORLD = 0x2e8, DB_MANAGER = 0x2f0,
       DB_SAVE_NAME = 0x3010, DB_MODE = 0x3148 };
enum { WORLD_ONLINE = 0x414 };
enum { MANAGER_TEAM = 0x58 };
enum { MODE_NORMAL = 1, MODE_CHALLENGE = 2, MODE_DRIVE = 5 }; // DRIVE = Drive for the Pennant
static inline bool mode_supported(int m) { return m == MODE_NORMAL || m == MODE_CHALLENGE || m == MODE_DRIVE; }
// TEAM
enum { TEAM_ID = 0x44b8, TEAM_LEAGUE = 0x120, TEAM_PARENT = 0x130 };
// PLAYER
enum { P_BIRTH = 0x38, P_TEAM = 0x58, P_ORG = 0x60, P_AGE = 0x7c, P_ID = 0xb4, P_DELETED = 0xb8,
       P_SEED = 0x1000, P_POSITION = 0xcb0 };
enum { DB_PLAYERS = 0x28, DB_PLAYER_COUNT = 0x34 };
// GAME world date (CALENDAR_DATE at world+0x220)
enum { WORLD_YEAR = 0x228, WORLD_DAY = 0x22a, WORLD_MONTH = 0x22b };
// DEVELOP_PERSON
enum { DEV_PLAYER = 0x10, DEV_PITCHER = 0x58, DEV_HITTER = 0x59 };

bool game_init(void);               // resolve symbols; false if a required one is missing
uint8_t *g_db(void);                // current DATABASE or NULL
bool g_pt_active(void);
// Offline single-player (normal, Challenge or Drive for the Pennant), loaded, with a human manager.
uint8_t *g_solo_db(void);
const char *g_context_problem(void);     // Korean explanation when g_solo_db() is NULL
int g_mode(void);
int g_my_team(void);
typedef enum { LEAGUE_EDITOR_GENERAL, LEAGUE_EDITOR_MLB, LEAGUE_EDITOR_KBO } LeagueEditor;
LeagueEditor g_league_editor(void);
bool g_league_name(int league, char *out, size_t cap);
const char *g_league_editor_self_test(void);
const char *g_save_raw(void);       // game's save name (may contain encoded Unicode)
void g_decode(const char *raw, char *out, size_t cap); // game text -> UTF-8
uint8_t *g_team(int id);
bool g_all_stars(int league, int team);        // a side made up for the all-star or the futures game: in the league's list, but no club
uint8_t *g_club_in(int league, int id);         // the team when it is a club of that league, else NULL
uint8_t *g_player(int id);
bool g_in_org(int team, int player_id);  // player belongs to team or its affiliates
// Level of a team's league as the game names it (get_league_level_string): 1 major league,
// 2 triple A, 3 double A, ... 0 unknown.
enum { LEVEL_MAJOR = 1, LEVEL_AAA = 2, LEAGUE_LEVEL = 0x464a };
int g_team_level(int team);
bool g_player_name(uint8_t *player, char *out, size_t cap);
// The thread that may run the game's own logic now: the main thread, or the game's simulation thread
// while it is inside one of the editor's day hooks (g_sim_hook_enter/leave around the editor's work).
bool g_owner_thread(void);
void g_sim_hook_enter(void);
void g_sim_hook_leave(void);
bool g_team_name(int team, char *out, size_t cap);
int g_player_count(void);
uint8_t *g_player_at(int index);  // 0-based slot in the player table, NULL for empty/deleted
// Player belongs to my organization (team, affiliates or org field).
bool g_mine(const uint8_t *player);
void g_date(int *year, int *month, int *day);
// Recompute splits / derived values after base ratings change (game's own routines).
void g_refresh_player(uint8_t *player);

// Shared game queries (MLB scale). Optional symbols: g_econ_ok() says whether all resolved.
enum { P_SALARY = 0x900, P_SALARY_YEAR = 0x93d };
bool g_econ_ok(void);
// A signed contract extension: PLAYER::sign_extension copies the offer's PLAYER_CONTRACT body to +0x980
// (has +0x980, int salary[15] +0x9b0, years +0x9ec), beside the current contract (has +0x8d0, salary
// +0x900, years +0x93c, current season +0x93d). Its seasons follow the current contract's: OOTP caps one
// contract at ten years, so a longer deal (Tatis Jr.'s fourteen) is a contract plus an extension.
enum { P_EXT_HAS = 0x980, P_EXT_SALARY = 0x9b0, P_EXT_YEARS = 0x9ec };
extern bool g_ext_layout;
// The league's opening day: a CALENDAR_DATE at LEAGUE+0x118 (year +0x120, day +0x122, month +0x123, the
// world date's layout), as LEAGUE::set_start_date writes it. False when unreadable.
enum { LG_OPEN_DAY = 0x122, LG_OPEN_MONTH = 0x123 };
extern bool g_open_layout;
static inline bool g_league_opening(const uint8_t *lg, int *month, int *day) {
    int m = lg[LG_OPEN_MONTH], d = lg[LG_OPEN_DAY];
    if (!g_open_layout || m < 1 || m > 12 || d < 1 || d > 31) return false;
    *month = m; *day = d; return true;
}   // the layout above checked against this build's sign_extension
static inline int g_ext_years(const uint8_t *p) {
    int y = g_ext_layout && p[0x8d0] && p[P_EXT_HAS] ? p[P_EXT_YEARS] : 0;
    return y > 0 && y <= 15 ? y : 0;
}
static inline int g_contract_years(const uint8_t *p) { return p[0x93c] + g_ext_years(p); }   // contract + extension
static inline int g_contract_salary(const uint8_t *p, int j) {   // season j from the contract's first, 0 past the end
    int y = p[0x93c];
    if (j < 0) return 0;
    if (j < y) return j < 15 ? rd32(p, 0x900 + 4 * j) : 0;
    j -= y;
    return j < g_ext_years(p) ? rd32(p, P_EXT_SALARY + 4 * j) : 0;
}
int g_rating_league(void);                    // whose level ratings are against: 0 the majors, or the KBO's league id
int g_ovr_in(const void *player, int league);  // his own position's, against any league
int g_ovr(const void *player, int pos);       // get_overall_rating against that league; pos 0 = his own
int g_pot(const void *player, int pos);
uint8_t *g_league(int id);                    // WORLD::get_league
int g_league_season(int league);              // DATABASE::get_league_season (0 unknown)
long long g_payroll(const void *team);        // player payroll
ClubFunds g_club_funds(const void *team);
long long g_room(const void *team);           // budget room for players (negative = over)
int g_salary_now(const uint8_t *player);
// Fielding, computed by the game itself (owner thread only; false when not allowed or the layout is unknown).
// Fielding RV (the game's column 742): sum over the season's lines of ZR, + framing at C, + arm at LF/CF/RF,
// + the positional adjustment (C +10, 1B -12.5, 2B +3, 3B +2, SS +7.5, LF -7.5, CF +2.5, RF -7.5, DH -17.5
// runs per 1458 innings). no_pos_adj leaves the adjustment out (pure defensive runs).
// season 0 / league 0 / team 0 / level 0 = any.
bool g_fielding_runs(const uint8_t *player, int season, int league, int team, int level, bool no_pos_adj, double *out);
typedef struct { double zr, framing, arm, ip; int games, lines; } GameZr;
// ZR for one season and league, by position (pos 0 = all; 2 C ... 9 RF); team as statline.h.
bool g_season_zr(const uint8_t *player, int season, int league, int team, int pos, GameZr *out);      // this contract year's salary (0 unknown)

// League-adjusted season stats, computed by the game itself (owner thread only; false when not allowed, unknown or without a line).
typedef struct { double woba, ops_plus, wrc_plus, fip, era_plus; } GameAdv;   // batting: the first three; pitching: the last two
bool g_season_adv(const uint8_t *player, bool pitching, int season, int league, int team, int level, GameAdv *out);
int g_speed_unit(void);                       // the game's speed setting: 0 mph, else km/h
// What his split ratings should hit (the game's own conversion): on-base and slugging. Hitters, owner thread; false: unknown.
bool g_expected_bat(const uint8_t *player, bool vs_left, double *obp, double *slg);
// The same with wOBA (usual linear weights).
bool g_expected_line(const uint8_t *player, bool vs_left, double *obp, double *slg, double *woba);
// A league's level: its own short name where it has one ("A+"), else the game's. Returns the rung of the farm ladder:
// 1 majors, 2 AAA, 3 AA, 4 High-A, 5 A, 6 short season, 7 rookie, 8 Dominican, 9 international complex, 10 other.
int g_league_rung(int league, char *name, size_t cap);
void g_arm_slot(const uint8_t *player, char *out, size_t cap);    // where a pitcher releases the ball
const char *g_words_self_test(void);                              // preflight
// Words the game shows for him, in the game's language: overall morale, batted-ball type, where he hits grounders and flies. "" unknown.
typedef struct { char morale[40], balls[48], ground[48], fly[48]; int mood; } GameWords;   // mood: 0 angry ... 3 normal ... 6 great, -1 unknown
void g_player_words(const uint8_t *player, GameWords *out);
#endif
