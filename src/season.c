// The game's side of season.h. A day is played by the game itself (WORLD::advance_world with 1: it plays today's games and moves the date), once a frame on
// the game's own thread (APP_FRAMEWORK::monitor). The editor's window is answered on the main thread: remote_pause keeps the two apart, so a page is read, and
// 멈춤 heard, between two days and never in the middle of one.
// Where the game will not go on, its own staff settles that day: HUMAN_MANAGER keeps one byte for each thing my staff may do (1: they do it). Only rosters,
// lineups and draft picks are ever handed over, never trades, signings or releases of mine, and the bytes are put back at once. In the winter it also does
// what the editor has no plan for: coaches whose contracts end, the farm's free agents and international amateurs. My club's own contracts are signings.h's.
#include "season.h"
#include "clublog.h"
#include "core.h"
#include "game.h"
#include "club.h"
#include "core/membership.h"
#include "features.h"
#include "hub.h"
#include "planning/season.h"
#include "remote/server.h"
#include "roles.h"
#include "roster.h"
#include "signings.h"
#include "store.h"
#include "trade.h"
#include "core/calendar.h"
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
enum { RULE5 = 0x6f8, LG_PHASE = 0x4640, LG_GAMES = 0x3dc, TS_WINS = 0x882, TS_LOSSES = 0x884, CONTROLS = 0x23d, NCONTROLS = 0x15, FARM_LINEUPS = 0x245, FARM_MOVES = 0x246, FARM_SIGNS = 0x242, PICKS = 0x249, P_WAIVERS = 0x882, P_DFA = 0x883, P_WAIVER_DAYS = 0x886, P_DFA_DAYS = 0x887, P_IL = 0x863 };
static const int staff_does[] = { 0x23d, 0x241, FARM_LINEUPS, FARM_MOVES, 0x248, PICKS };   // active roster, lineups, the farm's lineups, promotions and demotions, pitching staff, draft picks
static const struct { int job, who; } winter_jobs[] = { { FARM_SIGNS, 1 }, { 0x247, 1 }, { 0x24a, 1 }, { 0x24c, 1 }, { 0x24d, 2 } };   // the farm's free agents (all year: a club that runs short of men has nobody else to fill it, and the game calls its match off), my coaches, international amateurs, the farm's coaches, bench coaches: as the game's own page sets them
static uint8_t (*advance_fn)(void *world, uint8_t play), (*active_fn)(void *team, uint8_t all);
static void (*minor_fn)(void *team, uint8_t all), (*demote_fn)(void *team, void *player, int to, uint8_t silent);
static void (*protect_fn)(void *team, uint8_t submit); static uint8_t (*refuses_fn)(void *player, int team), (*release_fn)(void *team, void *player, uint8_t designated, uint8_t flag); static void *(*highest_fn)(void *team);
static const uint8_t *(*stats_fn)(const void *team, int split);
static uint8_t (*orig_monitor)(void); static uintptr_t (*orig_sim)(void *);
static volatile uint8_t *notice, *refresh; static const uint8_t *notice_text;
static SeasonRun run; static SeasonEvent *events; static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static const void *run_db, *last_db; static int run_team, tries, handed, handed_on, handed_at, last_lineup, last_farm, last_stove, was_phase; static bool picking, busy, stop_asked, ready; static double sim_seen; static int *org, norg;
static bool on_screen(void) { return core_seconds() - sim_seen < 2 || atbat_on_screen(); }   // the game's own simulation or live game page
static int today(void) { int y, m, d; g_date(&y, &m, &d); return y * 10000 + m * 100 + d; }

// ---- what is told afterwards ----
static void tell(SeasonEventKind kind, const char *text) {
    pthread_mutex_lock(&lock); if (run.nevents == SEASON_EVENTS) { int old = SEASON_EVENTS / 4; memmove(events, events + old, sizeof *events * (size_t)(SEASON_EVENTS - old)); run.nevents -= old; }
    SeasonEvent *e = &events[run.nevents++]; { e->year = run.day[0]; e->month = run.day[1]; e->day = run.day[2]; e->kind = kind; strlcpy(e->text, text, sizeof e->text); size_t n = strlen(e->text); while (n && (e->text[n - 1] & 0xc0) == 0x80 && strlen(text) >= sizeof e->text) e->text[--n] = 0; if (strlen(text) >= sizeof e->text && n && (e->text[n - 1] & 0x80)) e->text[n - 1] = 0; }
    pthread_mutex_unlock(&lock);
}
static void hears(const char *tag, const char *line) {   // the automations already say what they do, in the log
    static const struct { const char *tag; SeasonEventKind kind; } of[] = { { "il", EV_HURT }, { "farm", EV_FARM }, { "trade", EV_TRADE }, { "draft", EV_DRAFT }, { "focus", EV_FOCUS } };
    for (unsigned i = 0; i < sizeof of / sizeof *of; i++) if (!strcmp(tag, of[i].tag)) {
        if (of[i].kind == EV_HURT) {
            if (strstr(line, "재활 추적") || strstr(line, "자동 관리: ")) return;   // bookkeeping
            run.hurt += strstr(line, "IL 등록") && !strstr(line, "보류") && !strstr(line, "콜업"); run.back += strstr(line, " 복귀: ") != NULL; run.called += strstr(line, " 콜업: ") != NULL;
        }
        if (of[i].kind == EV_TRADE && (strstr(line, "올림 0명 · 내림 0명") || strstr(line, "팀 기조"))) return;   // nothing happened
        if (of[i].kind == EV_TRADE) run.trades += strstr(line, "수락함") != NULL;
        char said[300]; strlcpy(said, line, sizeof said); char *mark = strstr(said, " (verified)"); if (mark) *mark = 0;   // the journal's word
        if (of[i].kind == EV_DRAFT && (mark = strstr(said, " 선택"))) *mark = 0;   // the name, without the reasons
        tell(of[i].kind, said); return;
    }
}
static int by_id(const void *a, const void *b) { int x = *(const int *)a, y = *(const int *)b; return x < y ? -1 : x > y; }
static int my_men(int *out) { int n = 0; for (int i = 0, c = g_player_count(); i < c; i++) { uint8_t *p = g_player_at(i); if (p && rd32(p, P_TEAM) > 0 && g_mine(p)) out[n++] = rd32(p, P_ID); } qsort(out, (size_t)n, sizeof *out, by_id); return n; }
static void tell_moves(const char *what, const int *a, int na, const int *b, int nb) {   // the men of a not in b
    char s[300] = ""; size_t l = 0; int n = 0, named = 0;
    for (int i = 0; i < na; i++) { if (bsearch(&a[i], b, (size_t)nb, sizeof *b, by_id)) continue; n++; uint8_t *p = g_player(a[i]); char nm[96]; if (l < 220 && p && g_player_name(p, nm, sizeof nm)) { l += (size_t)snprintf(s + l, sizeof s - l, "%s%s", l ? ", " : "", nm); named++; } }
    char t[420]; snprintf(t, sizeof t, "%s %d명%s%s%s", what, n, named ? ": " : "", s, n > named ? " 등" : ""); if (n) tell(EV_MOVED, t);
}
static double in_game;   // seconds the game itself took
static void finish(int state, const char *why) {
    store_season(false); core_log_tap(NULL); run.state = state; strlcpy(run.why, why, sizeof run.why); if (refresh) *refresh = 1;
    int *nowm = run_db == g_solo_db() ? malloc(sizeof(int) * (size_t)(g_player_count() + 1)) : NULL;
    if (nowm && org) { int n = my_men(nowm); tell_moves("조직에 새로 들어온 선수", nowm, n, org, norg); tell_moves("조직을 떠난 선수", org, norg, nowm, n); }
    free(nowm); free(org); org = NULL; run_db = NULL;
    ed_log("season", "자동 진행 멈춤: %d일, 끝낸 시즌 %d, 게임 AI에 맡긴 날 %d, %.0f초 (게임의 하루 계산 %.0f초). %s", run.days, run.nyears, run.handed, run.seconds, in_game, why);
}

// ---- the editor's own rounds ----
static void tell_farm(const char *text) { tell(EV_FARM, text); }
// A designated man whose time is up may only be sent down, seated or released; the game's staff releases him, so he is sent to my highest farm club first, or seated if he may refuse.
static void settle_designated(uint8_t *team) {
    uint8_t *farm = highest_fn(team); if (!farm || farm == team) return;
    for (int i = 0, n = g_player_count(); i < n; i++) {
        uint8_t *p = g_player_at(i); if (!p || rd32(p, P_TEAM) != rd32(team, TEAM_ID) || !p[P_DFA] || p[P_DFA_DAYS] || (p[P_WAIVERS] && p[P_WAIVER_DAYS])) continue;   // on waivers with no days left: nobody claimed him
        char nm[96], say[200]; g_player_name(p, nm, sizeof nm); if (refuses_fn(p, 0)) {   // he cannot be sent down: back onto the active roster, a lesser man goes
            bool ok = roster_forty(p, tell_farm) && il_seat(p) && !p[P_DFA]; if (ok) run.moves++;
            if (!ok) { release_fn(team, p, 1, 0); if (rd32(p, P_TEAM) != rd32(team, TEAM_ID)) run.moves++; }   // no day passes with him: what the game does with every other club's man (TEAM::check_dfa_release)
            snprintf(say, sizeof say, ok ? "%s: 마이너행을 거부할 수 있는 선수라 지명할당을 풀고 1군에 등록했어요" : rd32(p, P_TEAM) != rd32(team, TEAM_ID) ? "%s: 지명할당 기한이 끝났고 마이너행을 거부할 수 있는데 1군에 자리가 없어 방출했어요" : "%s: 지명할당 기한이 끝났지만 1군에 자리가 없고 방출도 되지 않았어요", nm); tell(rd32(p, P_TEAM) != rd32(team, TEAM_ID) || ok ? EV_FARM : EV_NOTE, say); ed_log("season", "%s", say); continue;
        }
        demote_fn(team, p, rd32(farm, TEAM_ID), 0); bool ok = rd32(p, P_TEAM) == rd32(farm, TEAM_ID) && !p[P_DFA] && !p[P_WAIVERS]; if (ok) run.moves++;
        snprintf(say, sizeof say, "%s: 지명할당 기한이 끝나 마이너로 %s", nm, ok ? "보냈어요" : "보내려 했지만 게임이 받지 않았어요"); tell(EV_FARM, say); ed_log("season", "%s", say);
    }
}
static void farm_count(const char *when) {   // the affiliates as a refused day finds them: the game wants nine on the active list
    static HubClub c[FARM_CLUBS]; int n = hub_farm_clubs(c, FARM_CLUBS); char s[900] = ""; size_t l = 0;
    for (int k = 0; k < n && l < sizeof s - 100; k++) {
        int men = 0, hurt = 0; for (int i = 0, all = g_player_count(); i < all; i++) { const uint8_t *p = g_player_at(i); if (p && rd32(p, P_TEAM) == c[k].team) men++, hurt += p[P_IL] != 0; }
        l += (size_t)snprintf(s + l, sizeof s - l, "%s%s 액티브 %d/%d (소속 %d, IL %d)", l ? " · " : "", c[k].name, c[k].active, c[k].limit, men, hurt);
    }
    ed_log("season", "산하 인원, %s: %s", when, s);
}
static void farm_round(void) {
    static HubFarm men[HUB_FARM]; static HubClub clubs[FARM_CLUBS]; static FarmVerdict v[HUB_FARM]; static FarmMove mv[HUB_FARM]; static FarmGo go[HUB_FARM]; char msg[400] = "";
    if (hub_farm_ai()) return;   // his own staff does it
    int nc = hub_farm_clubs(clubs, FARM_CLUBS), n = hub_farm(men, HUB_FARM); if (nc < 1 || n < 1) return;
    hub_plan(men, n, clubs, nc, false, v, mv); int k = hub_plan_moves(men, n, clubs, mv, go); if (!k) return;
    farm_count("옮기기 전"); int moved = hub_farm_apply(go, k, msg, sizeof msg); farm_count("옮긴 뒤"); if (moved > 0) run.moves += moved; else ed_log("farm", "승격·강등을 하지 못했어요: %s", msg);
}
static int farm_fewest(void) { static HubClub c[FARM_CLUBS]; int n = hub_farm_ai() ? 0 : hub_farm_clubs(c, FARM_CLUBS), least = FARM_LEAST; for (int k = 0; k < n; k++) if (c[k].active < least) least = c[k].active; return least; }
static void tell_deal(const char *text) { tell(EV_DEAL, text); ed_log("signing", "%s", text); }
static void rounds(int phase, uint8_t *lg, uint8_t *team) {   // the farm waits for the first game: opening day settles the big club
    if (phase == SEASON_WINTER || phase == SEASON_NEW) roster_seat(tell_deal);
    settle_designated(team);
    int day = days_from_civil(run.day[0], run.day[1], run.day[2]), month = run.day[0] * 12 + run.day[1]; unsigned due = season_duties(phase, day, month, last_lineup, last_farm, last_stove, farm_fewest());
    if (due & DUTY_FARM && run.w + run.l) { last_farm = month; farm_round(); }
    if (due & DUTY_LINEUP) { last_lineup = day; if (feature_state(F_ROLES)->ok && roles_apply_club(NULL, 0) >= 0) run.lineups++; }
    signings_day(lg, team, tell_deal);
    if (due & DUTY_STOVE && feature_state(F_STOVE)->ok) {
        last_stove = day; signings_plan(lg, team, tell_deal);
    }
    if (phase == SEASON_WINTER && g_league_editor() == LEAGUE_EDITOR_MLB && days_from_civil(rd16(lg, RULE5), lg[RULE5 + 3], lg[RULE5 + 2]) - day == 1) {   // the evening before: until then the open spots are for signings
        char msg[400] = ""; if (roster_rule5_apply(msg, sizeof msg) > 0) tell_deal(msg);
    }
    SigningCount c = signings_count(); run.offered = c.offered; run.kept = c.mine; run.joined = c.joined; run.lost = c.lost; run.spent = c.spent;
    if (g_league_editor() != LEAGUE_EDITOR_MLB) run.declined += trade_decline_all();
}
static void close_season(void) {   // its page of the report; the counts of the season start again
    if (run.nyears == SEASON_YEARS) { memmove(run.years, run.years + 1, sizeof *run.years * (SEASON_YEARS - 1)); run.nyears--; }
    run.years[run.nyears++] = (SeasonYear){ run.day[0], run.w, run.l, run.place, run.champion }; char say[200];
    snprintf(say, sizeof say, "%d 시즌이 끝났어요: %d승 %d패%s. 스토브리그를 시작해요", run.day[0], run.w, run.l, run.champion ? ", 우승" : ""); tell(EV_NOTE, say); ed_log("season", "%s", say);
    run.w = run.l = run.place = 0; run.champion = false; last_stove = -1; signings_reset();
}

// ---- a day ----
static const char *translations(void) {   // the game's own table, read once when it is first needed
    static char *all; static bool tried; if (tried) return all; tried = true;
    char path[1200]; uint32_t cap = sizeof path; if (_NSGetExecutablePath(path, &cap)) return NULL;
    char *app = strstr(path, ".app/"); if (app) *app = 0; char *cut = app ? strrchr(path, '/') : NULL; if (!cut) return NULL;
    snprintf(cut, sizeof path - (size_t)(cut - path), "/data/text/gui_translations.xml"); FILE *f = fopen(path, "rb"); if (!f) { ed_log("season", "게임의 번역표를 열지 못했어요: %s", path); return NULL; }
    fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f); all = n > 0 ? malloc((size_t)n + 1) : NULL; if (all) all[fread(all, 1, (size_t)n, f)] = 0; fclose(f); return all;
}
static SeasonNotice read_notice(char *text, size_t cap, const char **korean) {
    text[0] = 0; *korean = NULL; if (!*notice) return NOTICE_NONE;
    const char *raw = rdptr(notice_text, 8); if (raw) g_decode(raw, text, cap);
    SeasonNotice n = season_notice(text, korean); if (n != NOTICE_STOP) return n;
    char en[2048]; if (!notice_english(translations(), text, en, sizeof en)) return NOTICE_STOP;   // the game speaks another language
    n = season_notice(en, korean); return n == NOTICE_READ && (strchr(text, '?') || strstr(text, "？")) ? NOTICE_STOP : n;
}
static void play(void *world) { g_sim_hook_leave(); double t = core_seconds(); advance_fn(world, 1); in_game += core_seconds() - t; g_sim_hook_enter(); }   // the game's data is ours to ask about before and after, not during
static void ask_day(void *db, uint8_t *team, int phase, int hand, bool draft) {   // the big club first; the farm too only if that was not enough
    void *world = rdptr(db, DB_WORLD); uint8_t *boss = rdptr(db, DB_MANAGER), was[NCONTROLS]; bool winter = phase != SEASON_REGULAR && phase != SEASON_PLAYOFFS; if (!boss) { play(world); return; }
    memcpy(was, boss + CONTROLS, NCONTROLS);
    for (unsigned i = 0; i < sizeof winter_jobs / sizeof *winter_jobs; i++) if ((winter || winter_jobs[i].job == FARM_SIGNS) && !boss[winter_jobs[i].job]) boss[winter_jobs[i].job] = (uint8_t)winter_jobs[i].who;
    if (hand) for (unsigned i = 0; i < sizeof staff_does / sizeof *staff_does; i++) if (draft ? staff_does[i] == PICKS : hand >= HAND_ALL || (staff_does[i] != FARM_LINEUPS && staff_does[i] != FARM_MOVES)) boss[staff_does[i]] = 1;   // the draft is no reason to touch the rosters
    if (hand && !draft) { if (hand >= HAND_ALL) { farm_count("맡기기 전"); minor_fn(team, 0); farm_count("맡긴 뒤"); } active_fn(team, 0); if (feature_state(F_ROLES)->ok) roles_apply_club(NULL, 0); if (phase == SEASON_REGULAR && farm_fewest() < FARM_LEAST) farm_round(); }   // 0: from the club's own men. With 1 the game draws on the whole organisation and leaves every affiliate's list empty
    play(world);
    if (rdptr(db, DB_MANAGER) == boss) memcpy(boss + CONTROLS, was, NCONTROLS);
}
static void one_day(void) {
    uint8_t *db = g_solo_db(), *team = db ? g_team(g_my_team()) : NULL, *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL; char text[2048], say[700]; const char *ko;
    if (!lg || db != run_db || g_my_team() != run_team) { ed_log("season", "맡은 팀 %d → %d, 세이브 %s, 성적 %d승 %d패", run_team, g_my_team(), db == run_db ? "그대로" : g_db() == run_db ? "그대로, 맡은 구단 없음 (해고)" : "바뀜", run.w, run.l); finish(RUN_STOPPED, "세이브나 맡은 팀이 바뀌어서 멈췄어요."); return; }
    if (stop_asked) { finish(RUN_STOPPED, "자동 진행 중지를 눌러서 멈췄어요. 이어서 하려면 다시 시작하면 돼요."); return; }
    if (on_screen()) { finish(RUN_STOPPED, "게임에서 경기나 시뮬레이션 화면을 열어서 멈췄어요. 그 화면을 나온 뒤 다시 시작해 주세요."); return; }
    double began = core_seconds(); int phase = lg[LG_PHASE], before = today(); g_date(&run.day[0], &run.day[1], &run.day[2]); run.phase = phase;
    const uint8_t *s = stats_fn(team, 0); if (s && phase == SEASON_REGULAR) { run.w = rd16(s, TS_WINS); run.l = rd16(s, TS_LOSSES); }
    if (phase == SEASON_REGULAR || phase == SEASON_PLAYOFFS) {
        if (phase == SEASON_PLAYOFFS && !run.place) {   // the table as the regular season left it
            static ClubLine c[CLUB_MAX]; int n = club_lines(c, CLUB_MAX); for (int i = 0; i < n; i++) if (c[i].mine) { run.place = c[i].pos; run.w = c[i].w; run.l = c[i].l; }
        }
    }
    if (!tries) clublog_day(lg, team, phase);
    if (season_ended(was_phase, phase)) { clublog_end(run.day[0], run.w, run.l, run.place, run.champion); close_season(); }
    was_phase = phase;
    int hand = handed_on == before ? handed : 0; if (!tries) rounds(phase, lg, team);
    ask_day(db, team, phase, hand, picking); run.seconds += core_seconds() - began;
    if (g_solo_db() != run_db) return;   // told on the next frame
    SeasonNotice said = read_notice(text, sizeof text, &ko); bool moved = today() != before; if (moved) { run.days++; tries = 0; } else tries++;
    if (said == NOTICE_READ) { if (ko && !strcmp(ko, "우승")) run.champion = true; *notice = 0; }
    if (hand && moved && !picking) run.handed++;
    SeasonNext next = season_next(moved, said, moved ? 0 : hand, tries); g_date(&run.day[0], &run.day[1], &run.day[2]);
    if (next == NEXT_HAND) {
        handed = hand && !moved ? hand + 1 : handed_on && run.days - handed_at <= 1 ? HAND_ALL : HAND_CLUB; handed_on = today(); handed_at = run.days;   // a second day running: the farm has to be put right too
        bool guard = ko && protect_fn && !strcmp(ko, SEASON_PROTECT); if (guard) protect_fn(team, 1);   // the game's own choice, as for the other clubs; does nothing once a list is in
        *notice = 0; bool picks = picking = ko && strstr(ko, "드래프트"); if (picks) strlcpy(say, strstr(text, "Expansion") || strstr(text, "확장") ? "확장 드래프트를 진행했어요" : phase == SEASON_WINTER ? "룰5 드래프트를 진행했어요" : "신인 드래프트를 진행했어요", sizeof say); else if (guard) strlcpy(say, "확장팀에 내주지 않을 보호 명단을 게임의 추천대로 냈어요", sizeof say); else snprintf(say, sizeof say, "게임 AI에 하루 맡김%s: %s", handed >= HAND_ALL ? "(산하 포함)" : "", ko ? ko : "하루가 넘어가지 않아 로스터를 다시 맞춤");
        tell(picks ? EV_DRAFT : EV_HANDED, say);
        ed_log("season", "%d %s | %.300s", handed_on, say, text);
    } else if (next == NEXT_STOP) {   // left on the game's own screen
        snprintf(say, sizeof say, "직접 정해야 하는 일이 있어서 멈췄어요%s%s. %s%s", ko ? ": " : "", ko ? ko : "", text[0] ? "게임 알림: " : "게임이 다음 날로 넘어가지 않는데 이유를 알려 주지 않았어요.", text); finish(RUN_STOPPED, say);
    }
}
static uint8_t hook_monitor(void) {   // false: the game is closing
    uint8_t on = orig_monitor(); if (!on || run.state != RUN_PLAYING || busy) return on;
    if (!remote_pause()) return on;   // a page is being read: the next frame
    busy = true; g_sim_hook_enter(); one_day(); g_sim_hook_leave(); busy = false; remote_resume(); return on;
}
static uintptr_t hook_sim(void *page) { sim_seen = core_seconds(); return orig_sim(page); }

// ---- the button ----
bool season_start(char *why, int cap) {
    uint8_t *db = g_solo_db(), *team = db ? g_team(g_my_team()) : NULL, *lg = team ? g_league(rd32(team, TEAM_LEAGUE)) : NULL; const char *no = NULL;
    if (!ready) no = "이 게임 버전에서는 시즌 자동 진행을 쓸 수 없어요."; else if (run.state == RUN_PLAYING) no = "이미 진행하고 있어요.";
    else if (!lg) no = "게임에서 세이브를 먼저 열어 주세요."; else if (rd32(team, TEAM_PARENT)) no = "1군 구단을 맡았을 때 쓸 수 있어요.";
    else if (g_league_editor() == LEAGUE_EDITOR_KBO) no = "KBO에서는 시즌 자동 진행을 쓸 수 없어요.";
    else if (!season_may_start(lg[LG_PHASE], g_league_editor() == LEAGUE_EDITOR_KBO)) no = "리그의 시즌 단계를 읽지 못했어요."; else if (on_screen()) no = "게임의 경기·시뮬레이션 화면을 나온 뒤 시작해 주세요.";
    if (!no && !events) events = calloc(SEASON_EVENTS, sizeof *events);
    if (!no && !events) no = "메모리가 부족해요.";
    if (no) { snprintf(why, (size_t)cap, "%s", no); return false; }
    // 이어서 진행: the same club in the same save, no earlier than where it stopped, goes on with its report
    int stood = run.day[0] * 10000 + run.day[1] * 100 + run.day[2], day = today();
    if (run.state == RUN_STOPPED && last_db == db && run_team == g_my_team() && run.day[0] == day / 10000 && day >= stood) { run.state = RUN_PLAYING; run.why[0] = 0; }
    else { in_game = 0; run = (SeasonRun){ .state = RUN_PLAYING, .games = rd16(lg, LG_GAMES) }; g_date(&run.from[0], &run.from[1], &run.from[2]); g_team_name(g_my_team(), run.club, sizeof run.club); last_lineup = last_farm = last_stove = -1; was_phase = lg[LG_PHASE]; signings_reset(); }
    run.phase = lg[LG_PHASE]; g_date(&run.day[0], &run.day[1], &run.day[2]); run_db = last_db = db; run_team = g_my_team(); tries = handed_on = 0; stop_asked = false;
    free(org); org = malloc(sizeof(int) * (size_t)(g_player_count() + 1)); norg = org ? my_men(org) : 0;
    store_season(true); core_log_tap(hears); ed_log("season", "자동 진행 시작: %d-%02d-%02d", run.day[0], run.day[1], run.day[2]); if (cap) why[0] = 0; return true;
}
void season_stop(void) { if (run.state == RUN_PLAYING) stop_asked = true; }
void season_status(SeasonRun *out) { *out = run; }
int season_events(SeasonEvent *out, int cap) { pthread_mutex_lock(&lock); int n = run.nevents < cap ? run.nevents : cap; if (n > 0) memcpy(out, events, sizeof *out * (size_t)n); pthread_mutex_unlock(&lock); return n; }
bool season_install(void) {
    signings_install();
    advance_fn = (void *)sym("__ZN5WORLD13advance_worldEh"); stats_fn = (void *)sym("__ZNK4TEAM9get_statsEi");
    protect_fn = (void *)sym("__ZN4TEAM15protect_playersEh"); minor_fn = (void *)sym("__ZN4TEAM25auto_manage_minor_rostersEh"); active_fn = (void *)sym("__ZN4TEAM18make_active_rosterEh");
    demote_fn = (void *)sym("__ZN4TEAM9demote_toEP6PLAYERih"); refuses_fn = (void *)sym("__ZN6PLAYER16refuses_demotionEi"); release_fn = (void *)sym("__ZN4TEAM14release_playerEP6PLAYERhh"); highest_fn = (void *)sym("__ZN4TEAM29get_highest_minor_league_teamEv");
    notice = (void *)sym("__ZN13APP_FRAMEWORK13request_eventE"); notice_text = (void *)sym("__ZN13APP_FRAMEWORK13event_messageE"); refresh = (void *)sym("__ZN13APP_FRAMEWORK15request_refreshE");
    uintptr_t tick = sym("__ZN13APP_FRAMEWORK7monitorEv"), sim = sym("__ZN8SIM_PAGE7monitorEv");
    if (!advance_fn || !stats_fn || !minor_fn || !active_fn || !demote_fn || !refuses_fn || !release_fn || !highest_fn || !notice || !notice_text || !tick || !sim) { ed_log("season", "게임 함수를 찾지 못했어요: %d%d%d%d%d%d%d%d", !!advance_fn, !!stats_fn, !!minor_fn, !!active_fn, !!notice, !!notice_text, !!tick, !!sim); return false; }
    int hooked = !day_install() ? 0 : !hook_function(sim, hook_sim, (void **)&orig_sim) ? 1 : !hook_function(tick, hook_monitor, (void **)&orig_monitor) ? 2 : 3;
    if (hooked < 3) ed_log("season", "게임의 화면 처리에 연결하지 못했어요 (%d)", hooked);
    return ready = hooked == 3;
}
