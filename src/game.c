#include "game.h"
#include "core/membership.h"
#include "evaluation/office.h"
#include "core.h"
#include <stdio.h>
#include <stdlib.h>
#include <pthread.h>
#include <math.h>

static uint8_t **db_slot;
static uint8_t *pt_slot;
static void *(*get_player_fn)(void *db, int id);
static uint8_t (*in_org_fn)(void *team, int player), (*has_affiliates_fn)(void *team);
static bool org_layout;   // the lists are where in_org_fn reads them (membership.h)
static void (*splits_fn)(void *player, uint8_t a, uint8_t b);
static void (*sanity_fn)(void *player);
static void (*recalc_fn)(void *player, uint8_t flag);
static void *(*person_name_fn)(void *person, uint8_t nick); // PERSON::get_name -> PISD_STRING (text at +8)
static uint8_t (*overall_fn)(const void *p, int league, int pos, uint8_t b, uint8_t c);
static uint8_t (*potential_fn)(const void *p, int league, int pos, uint8_t b);
static void *(*get_league_fn)(void *world, int id);
static int (*league_season_fn)(void *db, int league);
static int (*payroll_fn)(const void *team, uint8_t a, uint8_t b, uint8_t c);
static void (*forget_fn)(void *team);   // TEAM::clear_temp_finances
static int (*avail_fn)(const void *team, uint8_t allow_negative, int extra, int b, int c, uint8_t d);
// Fielding: PLAYER::get_fielding_runs (Fielding RV, column 742) and FIELDING_STATS, whose ZR
// FIELDING_STATS::operator+=(BASIC_FIELDING_STATS) computes per line with FIELDING_STATS::calc_zr.
static double (*fielding_runs_fn)(const void *p, int year, int league, int team, int level, int no_pos_adj,
                                  int unused, uint8_t u1, uint8_t u2);
static void (*fld_add_fn)(void *fs, const void *basic);
static void (*fld_dtor_fn)(void *fs);
static uintptr_t fld_vtable, pisd_vtable, pisd_min_sz;
static bool fielding_ok;
// PLAYER::make_*_stats_by_year fill a BATTING_STATS / PITCHING_STATS with one season; calc_league_adj_stats adds OPS+, ERA+ ...
static void (*year_fn[2])(const void *p, void *stats, int year, int league, int team, int split, int sub, int level);
static void (*adj_fn[2])(void *stats, void *ratings);
static void (*stats_dtor_fn[2])(void *stats);
static void (*rates_fn)(void *dbl, const void *ratings, int pa, double triples);
static double (*triples_fn)(const void *p, uint8_t real);
static void (*add_dbl_fn)(void *stats, const void *dbl);
static void (*averages_fn)(void *stats);
static short (*morale_fn)(const void *p, short kind);
static int (*balls_fn)(const void *p);
static void (*slot_text)(void *out, uint8_t slot), (*string_dtor_fn)(void *s);   // returns a PISD_STRING by value: the caller passes where it goes
static const uint8_t *(*morale_text)(short), *(*balls_text)(int, uint8_t), *(*spray_text)(int, uint8_t);   // PISD_STRING, text at +8
static uintptr_t stats_vtable[2]; static bool adv_ok; static const int *speed_unit;
static bool league_names_ok;
static bool league_original_name_ok;
enum { LG_NAME = 0x48, LG_ABBR = 0x60, LG_ORIGINAL_NAME = 0xf0 };

bool g_ext_layout, g_open_layout;
bool game_init(void) {
    // sign_extension: addq $0x980,%rdi (memcpy of the offer's contract), movb 0x9ec(%rbx),%al (its years)
    g_ext_layout = find_in_function("__ZN6PLAYER14sign_extensionEP14CONTRACT_OFFERP4TEAMP6LEAGUE", "48 81 c7 80 09 00 00", NULL) > 0 &&
                   find_in_function("__ZN6PLAYER14sign_extensionEP14CONTRACT_OFFERP4TEAMP6LEAGUE", "8a 83 ec 09 00 00", NULL) > 0;
    // set_start_date: movw %dx,0x120(%rbx) (the year), movb %al,0x122(%rbx) (the day), movb %cl,0x123(%rbx) (the month)
    g_open_layout = find_in_function("__ZN6LEAGUE14set_start_dateEh", "66 89 93 20 01 00 00", NULL) > 0 &&
                    find_in_function("__ZN6LEAGUE14set_start_dateEh", "88 83 22 01 00 00", NULL) > 0 &&
                    find_in_function("__ZN6LEAGUE14set_start_dateEh", "88 8b 23 01 00 00", NULL) > 0;
    if (!g_open_layout) ed_log("game", "리그 개막일 위치를 이 게임 빌드에서 확인하지 못했어요");
    if (!g_ext_layout) ed_log("game", "연장 계약 위치를 이 게임 빌드에서 확인하지 못했어요 (연장분은 계약 기간에서 빠져요)");
    db_slot = (uint8_t **)sym("_db");
    pt_slot = (uint8_t *)sym("__ZN13APP_FRAMEWORK9pt_activeE");
    get_player_fn = (void *)sym("__ZN8DATABASE10get_playerEi");
    in_org_fn = (void *)sym("__ZNK4TEAM18is_in_organizationEi"); has_affiliates_fn = (void *)sym("__ZNK4TEAM14has_affiliatesEv");
    // is_in_organization: movl $0x9e0,%eax (its own list, in ints) .. cmpq $0xaa8,%rax; movl 0x134(%r14,%rcx,4),%edx (an affiliate) .. cmpq $0x28,%rcx; cmpl %ebx,0x2780(%rdx,%rsi,4) .. cmpq $0xc8,%rsi
    static const char *const org[] = { "b8 e0 09 00 00", "48 3d a8 0a 00 00", "41 8b 94 8e 34 01 00 00", "48 83 f9 28", "39 9c b2 80 27 00 00", "48 81 fe c8 00 00 00" };
    org_layout = has_affiliates_fn != NULL;
    for (size_t i = 0; org_layout && i < sizeof org / sizeof *org; i++) org_layout = find_in_function("__ZNK4TEAM18is_in_organizationEi", org[i], NULL) > 0;
    if (!org_layout) ed_log("game", "조직 명단 위치를 이 게임 빌드에서 확인하지 못해 게임 함수로 확인해요 (느려요)");
    splits_fn = (void *)sym("__ZN6PLAYER24turn_overall_into_splitsEhh");
    sanity_fn = (void *)sym("__ZN6PLAYER19sanity_check_splitsEv");
    recalc_fn = (void *)sym("__ZN6PLAYER22recalculate_all_valuesEh");
    person_name_fn = (void *)sym("__ZNK6PERSON8get_nameEh");
    overall_fn = (void *)sym("__ZNK6PLAYER18get_overall_ratingEiihh");
    potential_fn = (void *)sym("__ZNK6PLAYER20get_potential_ratingEiih");
    get_league_fn = (void *)sym("__ZN5WORLD10get_leagueEi");
    league_season_fn = (void *)sym("__ZN8DATABASE17get_league_seasonEi");
    payroll_fn = (void *)sym("__ZNK4TEAM18get_player_payrollEhhh");
    forget_fn = (void *)sym("__ZN4TEAM19clear_temp_financesEv");
    avail_fn = (void *)sym("__ZNK4TEAM35get_current_available_money_playersEhiiih");
    const char *export_structure = "__ZN8DATABASE23export_league_structureEv";
    league_names_ok = find_in_function(export_structure, "49 8b 77 48", NULL) > 0 &&
                      find_in_function(export_structure, "49 8b 77 60", NULL) > 0;
    fielding_runs_fn = (void *)sym("__ZNK6PLAYER17get_fielding_runsEiiiiiihh");
    fld_add_fn = (void *)sym("__ZN14FIELDING_STATSpLERK20BASIC_FIELDING_STATS");
    fld_dtor_fn = (void *)sym("__ZN14FIELDING_STATSD2Ev");
    fld_vtable = sym("__ZTV14FIELDING_STATS"); pisd_vtable = sym("__ZTV11PISD_STRING");
    pisd_min_sz = sym("__ZN11PISD_STRING18default_min_str_szE");
    // get_fielding_runs builds its FIELDING_STATS on the stack at -0x148: the PISD_STRING min size at +0x1c
    // (movl %eax,-0x12c(%rbp)), zeroes from +0x20 (movups %xmm3,-0x128(%rbp)), last qword +0xe0
    // (movq %rdx,-0x68(%rbp)); operator+= adds each line's ZR at +0x98 (movsd %xmm0,0x98(%rbx)).
    const char *fr = "__ZNK6PLAYER17get_fielding_runsEiiiiiihh";
    fielding_ok = fielding_runs_fn && fld_add_fn && fld_dtor_fn && fld_vtable && pisd_vtable && pisd_min_sz &&
                  find_in_function(fr, "89 85 d4 fe ff ff", NULL) > 0 && find_in_function(fr, "0f 11 9d d8 fe ff ff", NULL) > 0 &&
                  find_in_function(fr, "48 89 55 98", NULL) > 0 &&
                  find_in_function("__ZN14FIELDING_STATSpLERK20BASIC_FIELDING_STATS", "f2 0f 11 83 98 00 00 00", NULL) > 0;
    static const char *const by_year[] = { "__ZNK6PLAYER26make_batting_stats_by_yearER13BATTING_STATSiiiiii", "__ZNK6PLAYER27make_pitching_stats_by_yearER14PITCHING_STATSiiiiii" },
        *const adj[] = { "__ZN13BATTING_STATS21calc_league_adj_statsEP15BATTING_RATINGS", "__ZN14PITCHING_STATS21calc_league_adj_statsEP16PITCHING_RATINGS" };
    for (int i = 0; i < 2; i++) { year_fn[i] = (void *)sym(by_year[i]); adj_fn[i] = (void *)sym(adj[i]); }
    stats_dtor_fn[0] = (void *)sym("__ZN13BATTING_STATSD2Ev"); stats_dtor_fn[1] = (void *)sym("__ZN14PITCHING_STATSD2Ev");
    stats_vtable[0] = sym("__ZTV13BATTING_STATS"); stats_vtable[1] = sym("__ZTV14PITCHING_STATS");
    rates_fn = (void *)sym("__ZN6PLAYER31turn_batting_ratings_into_statsER20DOUBLE_BATTING_STATSRK15BATTING_RATINGSid");
    triples_fn = (void *)sym("__ZNK6PLAYER23get_triple_double_ratioEh");
    add_dbl_fn = (void *)sym("__ZN13BATTING_STATSpLERK20DOUBLE_BATTING_STATS"); averages_fn = (void *)sym("__ZN13BATTING_STATS13calc_averagesEv");
    morale_fn = (void *)sym("__ZNK6PLAYER10get_moraleEs"); balls_fn = (void *)sym("__ZNK6PLAYER20get_batted_ball_typeEv");
    slot_text = (void *)sym("__Z19get_arm_slot_stringh"); string_dtor_fn = (void *)sym("__ZN11PISD_STRINGD1Ev");
    morale_text = (void *)sym("__Z24get_player_morale_strings"); balls_text = (void *)sym("__Z22get_batted_ball_stringih"); spray_text = (void *)sym("__Z22get_hitter_type_stringih");
    speed_unit = (const int *)sym("__ZN13APP_FRAMEWORK10speed_unitE");
    // sizes cleared from +0x20 (movl $0x130 / $0x1e0,%esi); 100 stored at OPS+ +0xf8, wRC+ +0x128 and ERA+ +0x1a8
    // (movq %rax,off(%r14)); calc_fip stores FIP at +0x138 (movsd %xmm4,0x138(%rdi))
    adv_ok = year_fn[0] && year_fn[1] && adj_fn[0] && adj_fn[1] && stats_dtor_fn[0] && stats_dtor_fn[1] && stats_vtable[0] && stats_vtable[1] &&
             pisd_vtable && pisd_min_sz && find_in_function(by_year[0], "be 30 01 00 00", NULL) > 0 && find_in_function(by_year[1], "be e0 01 00 00", NULL) > 0 &&
             find_in_function(adj[0], "49 89 86 f8 00 00 00", NULL) > 0 && find_in_function(adj[0], "49 89 86 28 01 00 00", NULL) > 0 &&
             find_in_function(adj[1], "49 89 86 a8 01 00 00", NULL) > 0 && find_in_function("__ZN14PITCHING_STATS8calc_fipEddd", "f2 0f 11 a7 38 01 00 00", NULL) > 0;
    if (!adv_ok) ed_log("game", "OPS+·wRC+·ERA+·FIP 계산 위치를 이 게임 빌드에서 확인하지 못했어요");
    if (!fielding_ok) ed_log("game", "수비 기록(ZR·수비 RV) 위치를 이 게임 빌드에서 확인하지 못했어요");
    league_original_name_ok = find_in_function("__ZN6LEAGUE17is_default_leagueEi", "49 8b be f0 00 00 00", NULL) > 0;
    return db_slot && pt_slot && get_player_fn && in_org_fn && splits_fn && sanity_fn && recalc_fn;
}

uint8_t *g_db(void) { return db_slot ? *db_slot : NULL; }
bool g_pt_active(void) { return pt_slot && *pt_slot; }

uint8_t *g_solo_db(void) {
    uint8_t *db = g_db();
    if (!db || g_pt_active()) return NULL;
    int mode = rd32(db, DB_MODE);
    if (!mode_supported(mode)) return NULL;
    uint8_t *world = rdptr(db, DB_WORLD), *manager = rdptr(db, DB_MANAGER);
    if (!world || world[WORLD_ONLINE] || !manager || rd32(manager, MANAGER_TEAM) <= 0) return NULL;
    const char *name = rdptr(db, DB_SAVE_NAME);
    return (name && *name) ? db : NULL;
}

const char *g_context_problem(void) {
    uint8_t *db = g_db();
    if (g_pt_active()) return "퍼펙트팀에서는 쓸 수 없어요. 일반 또는 챌린지 세이브를 열어 주세요.";
    if (!db) return "아직 세이브가 열리지 않았어요. 세이브를 불러온 뒤 다시 열어 주세요.";
    int mode = rd32(db, DB_MODE);
    if (!mode_supported(mode)) return "이 게임 모드는 지원하지 않아요. 일반·챌린지·드라이브 싱글플레이에서 쓸 수 있어요.";
    uint8_t *world = rdptr(db, DB_WORLD), *manager = rdptr(db, DB_MANAGER);
    if (!world) return "리그 정보를 아직 읽지 못했어요. 로딩이 끝난 뒤 다시 열어 주세요.";
    if (world[WORLD_ONLINE]) return "온라인 리그에서는 쓸 수 없어요.";
    if (!manager || rd32(manager, MANAGER_TEAM) <= 0) return "맡은 팀이 없어요. 감독을 고른 뒤 다시 열어 주세요.";
    return "세이브 상태를 확인하지 못했어요.";
}

int g_mode(void) { uint8_t *db = g_db(); return db ? rd32(db, DB_MODE) : 0; }

int g_my_team(void) {
    uint8_t *db = g_solo_db();
    uint8_t *manager = db ? rdptr(db, DB_MANAGER) : NULL;
    return manager ? rd32(manager, MANAGER_TEAM) : 0;
}

static LeagueEditor league_editor_for_name(const char *name) {
    if (!name) return LEAGUE_EDITOR_GENERAL;
    while (*name == ' ' || *name == '\t') name++;
    size_t n = strlen(name);
    while (n && (name[n - 1] == ' ' || name[n - 1] == '\t')) n--;
    static const char *const mlb[] = { "MLB", "Major League Baseball", "메이저 리그 베이스볼", "메이저리그" };
    for (size_t i = 0; i < sizeof mlb / sizeof *mlb; i++)
        if (strlen(mlb[i]) == n && strncasecmp(name, mlb[i], n) == 0) return LEAGUE_EDITOR_MLB;
    static const char *const kbo[] = { "KBO", "KBO League", "KBO 리그", "KBO리그", "Korea Baseball Organization", "Korean Baseball Organization", "한국 프로야구", "한국프로야구" };
    for (size_t i = 0; i < sizeof kbo / sizeof *kbo; i++)
        if (strlen(kbo[i]) == n && strncasecmp(name, kbo[i], n) == 0) return LEAGUE_EDITOR_KBO;
    return LEAGUE_EDITOR_GENERAL;
}

LeagueEditor g_league_editor(void) {
    if (!league_names_ok) return LEAGUE_EDITOR_GENERAL;
    int id = g_my_team();
    for (int depth = 0; id > 0 && depth < 8; depth++) {
        const uint8_t *team = g_team(id);
        if (!team) break;
        const uint8_t *league = g_league(rd32(team, TEAM_LEAGUE));
        if (league) {
            const size_t offsets[] = { LG_ORIGINAL_NAME, LG_NAME, LG_ABBR };
            for (size_t i = league_original_name_ok ? 0 : 1; i < sizeof offsets / sizeof *offsets; i++) {
                char decoded[160];
                const char *raw = rdptr(league, offsets[i]);
                LeagueEditor kind = league_editor_for_name(raw);
                if (kind == LEAGUE_EDITOR_GENERAL && raw && strchr(raw, 1)) {
                    g_decode(raw, decoded, sizeof decoded);
                    kind = league_editor_for_name(decoded);
                }
                if (kind != LEAGUE_EDITOR_GENERAL) return kind;
            }
        }
        int parent = rd32(team, TEAM_PARENT);
        if (parent == id) break;
        id = parent;
    }
    return LEAGUE_EDITOR_GENERAL;
}

bool g_league_name(int league, char *out, size_t cap) {
    if (!cap) return false;
    const uint8_t *lg = league_names_ok ? g_league(league) : NULL;
    g_decode(lg ? rdptr(lg, LG_NAME) : NULL, out, cap);
    return *out != 0;
}

const char *league_names_self_test(void) {
    if (league_editor_for_name("Major League Baseball") != LEAGUE_EDITOR_MLB ||
        league_editor_for_name(" mlb\t") != LEAGUE_EDITOR_MLB ||
        league_editor_for_name("Korean Baseball Organization") != LEAGUE_EDITOR_KBO ||
        league_editor_for_name("KBO League ") != LEAGUE_EDITOR_KBO ||
        league_editor_for_name("KBO 리그") != LEAGUE_EDITOR_KBO ||
        league_editor_for_name("KBO 퓨처스리그") != LEAGUE_EDITOR_GENERAL ||
        league_editor_for_name("NPB") != LEAGUE_EDITOR_GENERAL ||
        league_editor_for_name("MLB Fictional League") != LEAGUE_EDITOR_GENERAL ||
        league_editor_for_name(NULL) != LEAGUE_EDITOR_GENERAL) return "리그 식별 이름 검사 실패";
    return NULL;
}

const char *g_league_editor_self_test(void) {
    if (!league_names_ok) return "리그 이름과 약칭의 위치를 확인하지 못했어요";
    return league_names_self_test();
}

const char *g_save_raw(void) {
    uint8_t *db = g_db();
    return db ? rdptr(db, DB_SAVE_NAME) : NULL;
}

uint8_t *g_team(int id) {
    uint8_t *db = g_db();
    if (!db || id <= 0 || id > rd32(db, DB_TEAM_COUNT)) return NULL;
    uint8_t **teams = rdptr(db, DB_TEAMS);
    return teams ? teams[id - 1] : NULL;
}
bool g_all_stars(int league, int team) {   // LEAGUE::clear_allstar_teams: the clubs made up for the all-star and the futures game, a pair each
    const uint8_t *lg = g_league(league); for (int i = 0; lg && i < 2; i++) if (rd32(lg, 0x4748 + 4 * i) == team || rd32(lg, 0x4b0c + 4 * i) == team) return true;
    return false;
}
uint8_t *g_club_in(int league, int id) { uint8_t *t = g_team(id); return t && rd32(t, TEAM_LEAGUE) == league && !g_all_stars(league, id) ? t : NULL; }

uint8_t *g_player(int id) {
    uint8_t *db = g_db();
    if (!db || id <= 0) return NULL;
    uint8_t *p = get_player_fn(db, id);
    return (p && rd32(p, P_ID) == id && !p[P_DELETED]) ? p : NULL;
}

bool g_in_org(int team, int player_id) {
    uint8_t *t = g_team(team);
    if (!t || player_id <= 0) return false;
    if (!org_layout) return in_org_fn(t, player_id);
    if (list_has(t + ORG_LIST, player_id)) return true;
    uint8_t *db = g_db(); return has_affiliates_fn(t) && affiliates_have(t, rdptr(db, DB_TEAMS), rd32(db, DB_TEAM_COUNT), player_id);
}

int g_team_level(int team) {
    uint8_t *t = g_team(team), *db = g_db(), *world = db ? rdptr(db, DB_WORLD) : NULL;
    uint8_t *lg = t && world && get_league_fn ? get_league_fn(world, rd32(t, TEAM_LEAGUE)) : NULL;
    return lg ? lg[LEAGUE_LEVEL] : 0;
}

static const char *person_name_text(const uint8_t *nm) {
    if (!nm) return NULL;
    const char *local = rdptr(nm, 0x30), *base = rdptr(nm, 0x18);
    return (local && *local) ? local : base;
}

static _Thread_local int sim_hook_depth;
bool g_owner_thread(void) { return pthread_main_np() || sim_hook_depth > 0; }
void g_sim_hook_enter(void) { sim_hook_depth++; }
void g_sim_hook_leave(void) { if (sim_hook_depth > 0) sim_hook_depth--; }

bool g_player_name(uint8_t *player, char *out, size_t cap) {
    if (!player || !cap) return false;
    // The game's own full name: it puts the family name first for Korean, Japanese and other
    // East Asian players when the game language asks for it.
    if (person_name_fn && g_owner_thread()) {
        const uint8_t *str = person_name_fn(player, 0);
        const char *text = str ? rdptr(str, 8) : NULL;
        if (text && *text) { g_decode(text, out, cap); if (out[0]) return true; }
    }
    const char *first = person_name_text(rdptr(player, 0x8)), *last = person_name_text(rdptr(player, 0x10));
    char raw[256];
    snprintf(raw, sizeof raw, "%s%s%s", first ? first : "", (first && *first && last && *last) ? " " : "", last ? last : "");
    g_decode(raw, out, cap);
    return out[0] != 0;
}

bool g_team_name(int team, char *out, size_t cap) {
    uint8_t *t = g_team(team);
    if (!t || !cap) return false;
    const char *name = rdptr(t, 0xc0), *nick = rdptr(t, 0xd8);
    if (!(name && *name) && !(nick && *nick)) { name = rdptr(t, 0x18); nick = rdptr(t, 0x48); }   // a historical club has only the names the game shows (TEAM::get_team_name)
    char raw[256];
    snprintf(raw, sizeof raw, "%s%s%s", name ? name : "", (nick && *nick) ? " " : "", nick ? nick : "");
    g_decode(raw, out, cap);
    return out[0] != 0;
}

// His Baseball-Reference id, which DATABASE::get_player_by_lahman_id looks men up by.

void g_refresh_player(uint8_t *player) {
    if (!player) return;
    splits_fn(player, 1, 1);
    sanity_fn(player);
    recalc_fn(player, 0);
}

int g_player_count(void) {
    uint8_t *db = g_db();
    int n = db ? rd32(db, DB_PLAYER_COUNT) : 0;
    return n < 0 ? 0 : n;
}

uint8_t *g_player_at(int index) {
    uint8_t *db = g_db();
    if (!db || index < 0 || index >= rd32(db, DB_PLAYER_COUNT)) return NULL;
    uint8_t **arr = rdptr(db, DB_PLAYERS);
    enum { AHEAD = 12 };   // the walk over everybody waits mostly for memory: ask for the men to come
    if (arr && index + AHEAD < rd32(db, DB_PLAYER_COUNT) && arr[index + AHEAD]) __builtin_prefetch(arr[index + AHEAD] + P_ID);
    uint8_t *p = arr ? arr[index] : NULL;
    return (p && rd32(p, P_ID) > 0 && !p[P_DELETED]) ? p : NULL;
}

bool g_mine(const uint8_t *player) {
    int team = g_my_team();
    if (!player || team <= 0) return false;
    if (rd32(player, P_TEAM) == team || rd32(player, P_ORG) == team) return true;
    return g_in_org(team, rd32(player, P_ID));
}

void g_date(int *year, int *month, int *day) {
    uint8_t *db = g_db(), *world = db ? rdptr(db, DB_WORLD) : NULL;
    *year = world ? rd16(world, WORLD_YEAR) : 0;
    *month = world ? world[WORLD_MONTH] : 0;
    *day = world ? world[WORLD_DAY] : 0;
}

bool g_econ_ok(void) { return overall_fn && potential_fn && get_league_fn && league_season_fn && payroll_fn && avail_fn && forget_fn; }
// The league the game rates players against (PLAYER::get_relative_overall_ratings): 0 its best league, the majors.
// A KBO club sees its men against the KBO, as the game shows them there.
int g_rating_league(void) {
    static const uint8_t *seen_db, *seen_lg; static const char *seen_name; static int answer;
    const uint8_t *db = g_solo_db(), *team = db ? g_team(g_my_team()) : NULL, *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL;
    const char *name = lg && league_names_ok ? rdptr(lg, LG_NAME) : NULL;
    if (!lg) return 0;
    if (db == seen_db && lg == seen_lg && name == seen_name) return answer;
    answer = 0;
    if (g_league_editor() == LEAGUE_EDITOR_KBO)
        for (int id = g_my_team(), depth = 0; id > 0 && depth < 8; depth++) {   // the top club's league, also for a farm club's manager
            const uint8_t *t = g_team(id); if (!t) break;
            answer = rd32(t, TEAM_LEAGUE); int parent = rd32(t, TEAM_PARENT); if (parent == id) break; id = parent;
        }
    seen_db = db; seen_lg = lg; seen_name = name; return answer;
}
// Use the game's read-only scouting rating getters on the live player.
int g_ovr(const void *p, int pos) { return p && overall_fn ? overall_fn(p, g_rating_league(), pos, 1, 1) : 0; }
int g_ovr_in(const void *p, int league) { return p && overall_fn && league > 0 ? overall_fn(p, league, 0, 1, 1) : 0; }
int g_pot(const void *p, int pos) { return p && potential_fn ? potential_fn(p, g_rating_league(), pos, 1) : 0; }
uint8_t *g_league(int id) {
    uint8_t *db = g_db(); void *world = db ? rdptr(db, DB_WORLD) : NULL;
    return world && get_league_fn ? get_league_fn(world, id) : NULL;
}
int g_league_season(int league) { uint8_t *db = g_db(); return db && league_season_fn ? league_season_fn(db, league) : 0; }
long long g_payroll(const void *team) { return team && payroll_fn ? payroll_fn(team, 0, 1, 1) : 0; }
ClubFunds g_club_funds(const void *team) {
    if (!team || !avail_fn || !payroll_fn) return (ClubFunds){0};
    long long gross=avail_fn(team,1,0,0,0,0);
    return club_funds(g_payroll(team),gross,g_room(team));
}
// The game keeps the figure with my offers taken off until it signs, offers or shows the club again; read after a contract
// changed any other way it is more than the club has at all. Cleared as its own pages do, it is worked out anew.
long long g_room(const void *team) { if (!team || !avail_fn || !forget_fn) return 0; forget_fn((void *)team); return avail_fn(team, 1, 0, 0, 0, 1); }
int g_salary_now(const uint8_t *p) {
    int y = p[P_SALARY_YEAR]; if (y > 14) return 0;
    int s = rd32(p, P_SALARY + 4 * y);
    return s < 0 || s > 2000000000 ? 0 : s;
}

// Build once per analysis, never share a save-dependent scale across threads.
StaminaScale g_stamina_scale(int league) {
    double sum = 0, sq = 0;
    int n = 0;
    uint8_t *db = g_solo_db();
    if (!db || league <= 0) return (StaminaScale){0};
    int teams = rd32(db, DB_TEAM_COUNT);
    for (int t = 1; t <= teams; t++) {
        uint8_t *team = g_team(t);
        if (!team || rd32(team, TEAM_LEAGUE) != league) continue;
        for (int i = 0; i < 200; i++) {
            int id = rd32(team, 0x2aa0 + 4*i);
            uint8_t *p = id > 0 ? g_player(id) : NULL;
            if (!p || p[P_POSITION] != 1 || !p[P_STAMINA]) continue;
            int v = p[P_STAMINA];
            sum += v; sq += v*v; n++;
        }
    }
    if (n < 5) return (StaminaScale){0};
    double mean = sum/n;
    return (StaminaScale){mean, sqrt(fmax(1, sq/n - mean*mean))};
}

bool g_fielding_runs(const uint8_t *p, int season, int league, int team, int level, bool no_pos_adj, double *out) {
    if (!p || !out || !fielding_ok || !g_owner_thread()) return false;
    *out = fielding_runs_fn(p, season, league, team, level, no_pos_adj ? 1 : 0, 0, 0, 0);
    return isfinite(*out);
}

bool g_season_zr(const uint8_t *p, int season, int league, int team, int pos, GameZr *out) {
    if (!p || !out || !fielding_ok || !g_owner_thread()) return false;
    memset(out, 0, sizeof *out);
    int n = rd32(p, 0x1514); uint8_t **arr = rdptr(p, 0x1508);
    if (!arr || n <= 0 || n > 5000) return n == 0;
    // A FIELDING_STATS laid out as get_fielding_runs builds it: vtable, PISD_STRING (vtable, text, length,
    // minimum size), zeroed stats. operator+= sets the key from the line and adds that line's ZR.
    _Alignas(16) uint8_t fs[0xe8] = {0};
    uintptr_t v = fld_vtable + 0x10, sv = pisd_vtable + 0x10;
    memcpy(fs, &v, 8); memcpy(fs + 8, &sv, 8); wr32(fs, 0x1c, *(const int32_t *)pisd_min_sz);
    for (int i = 0; i < n; i++) {
        const uint8_t *l = arr[i];
        if (!l || rd16(l, 0x20) != season || rd32(l, 0x28) != league || l[0x2d] > 1) continue;
        if (pos && l[0x2e] != pos) continue;
        if (team > 0 ? rd32(l, 0x24) != team : team < 0 && rd32(l, 0x24) == -team) continue;
        fld_add_fn(fs, l);
        out->lines++;
    }
    double zr; memcpy(&zr, fs + 0x98, 8);
    memcpy(&out->framing, fs + 0xd8, 8); memcpy(&out->arm, fs + 0xe0, 8);
    out->zr = zr; out->games = rd32(fs, 0x30); out->ip = rd32(fs, 0x60) + rd32(fs, 0x64) / 3.0;
    fld_dtor_fn(fs);
    return isfinite(zr);
}

static void new_stats(uint8_t *st, bool pitching);
int g_speed_unit(void) { return speed_unit ? *speed_unit : 0; }
bool g_season_adv(const uint8_t *p, bool pitching, int season, int league, int team, int level, GameAdv *out) {
    if (!p || !out || !adv_ok || season <= 0 || !g_owner_thread()) return false;
    // Laid out as PLAYER::get_batting_war / get_pitching_war build theirs on the stack: vtable, PISD_STRING, zeroed stats.
    _Alignas(16) uint8_t st[0x400] = {0};
    new_stats(st, pitching);
    year_fn[pitching](p, st, season, league, team, 1, -1, level);
    bool any = rd16(st, 0x20) == season;   // the key of the last line added
    if (any) adj_fn[pitching](st, NULL);
    double x[5]; static const int at[] = { 0xe0, 0xf8, 0x128, 0x138, 0x1a8 };
    for (int i = 0; i < 5; i++) memcpy(&x[i], st + at[i], 8);
    stats_dtor_fn[pitching](st);
    *out = pitching ? (GameAdv){ NAN, NAN, NAN, x[3], x[4] } : (GameAdv){ x[0], x[1], x[2], NAN, NAN };
    return any;
}

static void new_stats(uint8_t *st, bool pitching) {
    uintptr_t v = stats_vtable[pitching] + 0x10, sv = pisd_vtable + 0x10;
    memcpy(st, &v, 8); memcpy(st + 8, &sv, 8); wr32(st, 0x1c, *(const int32_t *)pisd_min_sz);
}
bool g_expected_bat(const uint8_t *p, bool left, double *obp, double *slg) { double w; return g_expected_line(p, left, obp, slg, &w); }
bool g_expected_line(const uint8_t *p, bool left, double *obp, double *slg, double *woba) {
    enum { VS_R = 0xa92, VS_L = 0xaa0, SCALED = 0x1298, PA = 550 };   // as PLAYER::make_expected_batting_stats, which skips players with scaled ratings here
    if (!p || p[SCALED] || !adv_ok || !rates_fn || !triples_fn || !add_dbl_fn || !averages_fn || !g_owner_thread()) return false;
    _Alignas(16) uint8_t dbl[0x100] = {0}, st[0x400] = {0};
    rates_fn(dbl, p + (left ? VS_L : VS_R), PA, triples_fn(p, 0));
    new_stats(st, false); add_dbl_fn(st, dbl); averages_fn(st);
    memcpy(obp, st + 0xb8, 8); memcpy(slg, st + 0xc0, 8);   // BATTING_STATS: .obp, .slg beside .avg +0xb0 and OPS +0xe8
    // BATTING_STATS counts: PA +0x34, AB +0x38, H +0x3c, doubles +0x44, triples +0x48, homers +0x4c; walks and hit batsmen from the on-base rate
    int pa = rd32(st, 0x34), ab = rd32(st, 0x38), h = rd32(st, 0x3c), d = rd32(st, 0x44), t = rd32(st, 0x48), hr = rd32(st, 0x4c);
    if (pa <= 0 || ab > pa || h > ab || d + t + hr > h) { stats_dtor_fn[0](st); return false; }
    *woba = woba_of(pa, *obp * pa - h, h - d - t - hr, d, t, hr);
    stats_dtor_fn[0](st);
    return isfinite(*obp) && isfinite(*slg) && *obp > 0;
}
static void word(const uint8_t *s, char *out, size_t cap) { const char *t = s ? rdptr(s, 8) : NULL; out[0] = 0; if (t && *t) g_decode(t, out, cap); }
// In a KBO save: 1 the KBO itself, 2 a league its clubs' second teams play in (the Futures League), 0 neither or another save.
static int kbo_rung(int league) {
    static struct { const uint8_t *db; int top, league, rung; } seen[16]; int top = g_rating_league(); if (!top || league <= 0) return 0;
    if (league == top) return 1;
    uint8_t *db = g_solo_db(); int at = league % 16, rung = 0; if (seen[at].db == db && seen[at].top == top && seen[at].league == league) return seen[at].rung;
    for (int t = 1, n = db ? rd32(db, DB_TEAM_COUNT) : 0; t <= n && !rung; t++) {
        const uint8_t *tm = g_team(t), *up = tm && rd32(tm, TEAM_LEAGUE) == league && rd32(tm, TEAM_PARENT) > 0 ? g_team(rd32(tm, TEAM_PARENT)) : NULL; if (up && rd32(up, TEAM_LEAGUE) == top) rung = 2;
    }
    seen[at].db = db; seen[at].top = top; seen[at].league = league; seen[at].rung = rung; return rung;
}
int g_league_rung(int league, char *out, size_t cap) {
    enum { SHORT_LEVEL = 0x4670 };   // char *, what get_league_level_string prefers over the level's own name
    static const char *const own[] = { "-", "MLB", "AAA", "AA", "A", "S A", "R", "IND", "INT", "DL", "COL", "HS" };
    const uint8_t *lg = g_league(league); int level = lg ? lg[LEAGUE_LEVEL] : 0; char abbr[32] = ""; out[0] = 0;
    if (!lg) { snprintf(out, cap, "-"); return 10; }
    int kbo = kbo_rung(league); if (kbo) { snprintf(out, cap, kbo == 1 ? "KBO" : "2군"); return kbo; }
    const char *s = rdptr(lg, SHORT_LEVEL); if (s && *s) g_decode(s, out, cap);
    if (!out[0]) snprintf(out, cap, "%s", own[level > 0 && level < 12 ? level : 0]);
    if (league_names_ok) g_decode(rdptr(lg, LG_ABBR), abbr, sizeof abbr);
    bool dsl = strstr(out, "DSL") || strstr(abbr, "DSL") || strstr(abbr, "DOSL");
    if (dsl) snprintf(out, cap, "DSL");
    return level == 1 ? 1 : level == 2 ? 2 : level == 3 ? 3 : level == 4 ? (strchr(out, '+') ? 4 : 5) : level == 5 ? 6 : level == 6 ? (dsl ? 8 : 7) : level == 8 || level == 9 ? 9 : 10;
}
void g_arm_slot(const uint8_t *p, char *out, size_t cap) {   // +0xc04: 1-4, written by PLAYER::derive_arm_slot
    out[0] = 0; if (!slot_text || !string_dtor_fn || !p || p[0xc04] < 1 || p[0xc04] > 4) return;
    _Alignas(16) uint8_t s[0x40] = {0}; slot_text(s, p[0xc04]); word(s, out, cap); string_dtor_fn(s);
}
void g_player_words(const uint8_t *p, GameWords *o) {
    enum { OVERALL = 31, GROUND = 0xacc, FLY = 0xacd };
    *o = (GameWords){ .mood = -1 }; if (!p || !g_owner_thread()) return;
    if (morale_fn && morale_text) { int m = morale_fn(p, OVERALL); if (m >= 0 && m <= 6) { o->mood = m; word(morale_text((short)m), o->morale, sizeof o->morale); } }
    if (p[P_POSITION] == 1) return;
    if (balls_fn && balls_text) word(balls_text(balls_fn(p), 0), o->balls, sizeof o->balls);
    if (spray_text && p[GROUND] <= 3 && p[FLY] <= 3) { word(spray_text(p[GROUND], 0), o->ground, sizeof o->ground); word(spray_text(p[FLY], 0), o->fly, sizeof o->fly); }
}
const char *g_words_self_test(void) {   // the ones that use the game's shared strings (morale, batted balls) need a running game: tests/live/ui-probe.m
    static uint8_t p[0x2000]; char out[64]; if (!slot_text) return NULL;
    for (int k = 0; k <= 5; k++) { p[0xc04] = (uint8_t)k; g_arm_slot(p, out, sizeof out); if ((k >= 1 && k <= 4) != (out[0] != 0)) return "팔 각도 이름을 읽지 못함"; }
    return NULL;
}
