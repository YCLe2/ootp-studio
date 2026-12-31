// OOTP Studio entry point. Loaded into the game with DYLD_INSERT_LIBRARIES by the launcher
// script that replaces the game's executable inside the app bundle.
#import <Foundation/Foundation.h>
#include "record.h"
#include "profile.h"
#include "club.h"
#include "photo.h"
#include "core.h"
#include "game.h"
#include "store.h"
#include "features.h"
#include "tabutil.h"
#include "roster.h"
#include "panel.h"
#include "remote/server.h"
#include "roles.h"
#include "trade.h"
#include "stove.h"
#include "votes.h"
#include "asks.h"
#include "office.h"
#include "season.h"
#include "fa.h"
#include "tradepolicy.h"
#include <dlfcn.h>
#include <libgen.h>
#include <mach-o/dyld.h>
#include <unistd.h>

static const char *KNOWN_UUID = "7B2A3A94-A33C-359C-BB34-E6D0F90BB54F"; // 27.6.88

static void own_directory(char *out, size_t cap) {
    Dl_info info;
    if (dladdr((void *)own_directory, &info) && info.dli_fname) {
        char tmp[1024]; strlcpy(tmp, info.dli_fname, sizeof tmp);
        strlcpy(out, dirname(tmp), cap);
    } else snprintf(out, cap, "%s/Library/Application Support/OOTP27 Editor", getenv("HOME") ?: "/tmp");
}

static bool is_game_process(void) {
    const char *path = _dyld_get_image_name(0);
    return path && strstr(path, "OOTP Baseball 27.app/Contents/MacOS/");
}

static int preflight(void) {
    int failures = 0;
    const char *t;
    if ((t = g_league_editor_self_test())) { ed_log("preflight", "리그 선택 자체 검사 실패: %s", t); failures++; }
    else ed_log("preflight", "리그 선택 자체 검사 통과");
    profile_init();
    if ((t = profile_self_test())) { ed_log("preflight", "투수 능력치 자체 검사 실패: %s", t); failures++; }
    if ((t = g_words_self_test())) { ed_log("preflight", "게임 글자 함수 자체 검사 실패: %s", t); failures++; }
    if ((t = growth_self_test())) { ed_log("preflight", "성장 규칙 자체 검사 실패: %s", t); failures++; }
    else ed_log("preflight", "성장 규칙 자체 검사 통과");
    if ((t = atbat_self_test())) { ed_log("preflight", "타석 예약 자체 검사 실패: %s", t); failures++; }
    else ed_log("preflight", "타석 예약 자체 검사 통과");
    if ((t = ime_self_test())) { ed_log("preflight", "한글 기록 저장 자체 검사 실패: %s", t); failures++; }
    else ed_log("preflight", "한글 기록 저장 자체 검사 통과");
    if ((t = roles_self_test())) { ed_log("preflight", "타순 자체 검사 실패: %s", t); failures++; }
    else ed_log("preflight", "타순 자체 검사 통과");
    if ((t = trade_policy_self_test())) { ed_log("preflight", "트레이드 판정 자체 검사 실패: %s", t); failures++; }
    else ed_log("preflight", "트레이드 판정 자체 검사 통과");
    if ((t = record_self_test())) { ed_log("preflight", "영입 기록 자체 검사 실패: %s", t); failures++; }
    else ed_log("preflight", "영입 기록 자체 검사 통과");
    if ((t = office_self_test())) { ed_log("preflight", "구단 운영 자체 검사 실패: %s", t); failures++; }
    if ((t = fa_self_test())) { ed_log("preflight", "외국인 규칙 자체 검사 실패: %s", t); failures++; }
    if ((t = asks_self_test())) { ed_log("preflight", "거래 대가 자체 검사 실패: %s", t); failures++; }
    if ((t = stove_self_test())) { ed_log("preflight", "스토브리그 자체 검사 실패: %s", t); failures++; }
    else ed_log("preflight", "스토브리그 자체 검사 통과");
    if (!g_open_layout) { ed_log("preflight", "리그 개막일 위치 확인 실패 (LEAGUE::set_start_date)"); failures++; }
    else ed_log("preflight", "리그 개막일 위치 확인 통과");
    if (!g_ext_layout) { ed_log("preflight", "연장 계약 위치 확인 실패 (PLAYER::sign_extension)"); failures++; }
    else ed_log("preflight", "연장 계약 위치 확인 통과");
    if ((t = rosterplan_self_test())) { ed_log("preflight", "로스터 판단 자체 검사 실패: %s", t); failures++; }
    else ed_log("preflight", "로스터 판단 자체 검사 통과");
    if ((t = tabutil_self_test())) { ed_log("preflight", "표 정렬 자체 검사 실패: %s", t); failures++; }
    else ed_log("preflight", "표 정렬 자체 검사 통과");
    for (int i = 0; i < F_COUNT; i++) {
        const FeatureState *s = feature_state(i);
        if (!s->ok && !s->skipped) failures++;
        ed_log("preflight", "%s %s %s", s->ok ? "OK  " : s->skipped ? "SKIP" : "FAIL", s->name, s->why);
    }
    ed_log("preflight", failures ? "실패 %d건" : "모두 통과", failures);
    return failures;
}

static const char *link_path(const char *dir) { static char s[1100]; snprintf(s, sizeof s, "%s/editor.sock", dir); return s; }   // the app looks here
__attribute__((constructor)) static void editor_main(void) {
    // Child processes (crash reporter, helpers) must not inherit the editor.
    unsetenv("DYLD_INSERT_LIBRARIES");
    if (!is_game_process()) return;
    bool pre = getenv("OOTP_EDITOR_PREFLIGHT") != NULL;
    @autoreleasepool {
        char dir[1024]; own_directory(dir, sizeof dir);
        const char *override = getenv("OOTP_EDITOR_DATA");
        if (override && *override) strlcpy(dir, override, sizeof dir);
        if (!pre) { char log[1100]; snprintf(log, sizeof log, "%s/editor.log", dir); core_log_file(log); }
        if (!core_init()) { ed_log("main", "게임 실행 파일을 읽지 못했어요 (x86_64 OOTP 27이 아님). 에디터를 끕니다."); if (pre) _exit(2); return; }
        char uuid[37]; core_uuid(uuid);
        if (strcmp(uuid, KNOWN_UUID))
            ed_log("main", "게임 빌드 %s — 확인된 27.6.88과 달라요. 위치를 다시 찾아 적용하고, 못 찾은 기능만 꺼요.", uuid);
        else ed_log("main", "게임 빌드 27.6.88 (%s)", uuid);
        store_init(dir);
        ed_log("main", "설정 폴더 %s", dir);
        if (!game_init()) {
            for (int i = 0; i < F_COUNT; i++) feature_fail(i, "게임 기본 정보를 읽는 함수를 찾지 못했어요");
        } else {
            growth_install();
            lab_install();
            contract_install();
            unlock_install(store_global().challenge_unlock);
            atbat_install();
            ime_install();
            profile_init(); club_init(); hub_init(); votes_init(); { char photos[1100]; snprintf(photos, sizeof photos, "%s/photos", store_directory()); photo_init(photos); }
            if (roles_init()) feature_ok(F_ROLES);
            else feature_fail(F_ROLES, "액티브 로스터·선수 전략 위치를 이 게임 빌드에서 찾지 못했어요");
            trade_install();
            stove_init(); asks_init(); office_init(); fa_init();
            draft_install();
            il_install();
            focus_install();
            if (!season_install()) ed_log("season", "이 게임 빌드에서는 시즌 자동 진행을 쓸 수 없어요");
            if (roster_install()) feature_ok(F_ROSTER);
            else feature_fail(F_ROSTER, "로스터 관리 함수를 이 게임 빌드에서 찾지 못했어요");
            record_init();
        }
        if (pre) { int bad = preflight(); if (getenv("OOTP_EDITOR_SERVE") && !remote_serve_until_left(link_path(dir), 20)) bad++; _exit(bad ? 1 : 0); }
        core_release_symbols();
        panel_install();
        remote_serve(link_path(dir));
    }
}
