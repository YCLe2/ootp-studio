// OOTP27 Editor Updater — keeps the editor's auto-start working across Steam updates.
//
// Why a copy: macOS rejects a freshly written executable inside an app bundle whose signature
// seal was changed. So the game itself runs from an untouched copy of Steam's bundle in
//   ~/Library/Application Support/OOTP27 Editor/game/OOTP Baseball 27.app
// (with `data` and the other game files linked beside it, because the game finds its data
// next to its own .app). Steam's bundle keeps everything except its executable, which becomes
// a small start script that runs the copy with the editor loaded.
//
//   (no argument)  sync: refresh the copy if Steam changed the game, then install the script
//   --sync-only    refresh the copy only (used by the start script when the copy is missing)
//   --restore      uninstall: put the original executable back into Steam's bundle
//
// Changing Steam's bundle needs "App Management" permission (Privacy & Security), which the
// user grants to this helper once.
#include <dirent.h>
#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;
static const char *MARK = "# OOTP27 Editor launcher";
static const char *EXE_NAME = "OOTP Baseball 27";
static const char *LAUNCHER =
    "#!/bin/zsh\n"
    "# OOTP27 Editor launcher — runs the game copy with the editor loaded.\n"
    "# Undo: ~/Library/Application Support/OOTP27 Editor/uninstall.sh (or Steam: verify game files)\n"
    "RT=\"$HOME/Library/Application Support/OOTP27 Editor\"\n"
    "GAME=\"$RT/game/OOTP Baseball 27.app/Contents/MacOS/OOTP Baseball 27\"\n"
    "UPD=\"$RT/OOTP27 Editor Updater.app/Contents/MacOS/OOTP27 Editor Updater\"\n"
    "[[ -x \"$GAME\" ]] || \"$UPD\" --sync-only\n"
    "if [[ ! -x \"$GAME\" ]]; then\n"
    "  osascript -e 'display alert \"OOTP 27을 시작하지 못했어요\" message \"Steam에서 게임 파일 무결성 확인을 한 뒤 다시 실행해 주세요.\"'\n"
    "  exit 1\n"
    "fi\n"
    "if [[ -f \"$RT/ootp27-editor.dylib\" && ! -e \"$RT/disabled\" ]]; then\n"
    "  export DYLD_INSERT_LIBRARIES=\"$RT/ootp27-editor.dylib${DYLD_INSERT_LIBRARIES:+:$DYLD_INSERT_LIBRARIES}\"\n"
    "fi\n"
    "exec \"$GAME\" \"$@\"\n";

static char runtime[1024], logpath[1100], gamedir[1100], steamdir[1100], steam_app[1200], steam_exe[1400],
    steam_real[1400], copy_app[1200], copy_exe[1400], staging[1200];

static void logmsg(const char *msg, const char *detail) {
    FILE *f = fopen(logpath, "a");
    time_t t = time(NULL); struct tm tm; localtime_r(&t, &tm);
    char ts[32]; strftime(ts, sizeof ts, "%Y-%m-%d %H:%M:%S", &tm);
    if (f) { fprintf(f, "%s %s%s%s\n", ts, msg, detail ? " " : "", detail ? detail : ""); fclose(f); }
    printf("%s%s%s\n", msg, detail ? " " : "", detail ? detail : "");
}

static int run(const char *const argv[]) {
    pid_t pid; int st;
    if (posix_spawn(&pid, argv[0], NULL, NULL, (char *const *)argv, environ)) return -1;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}
static int head(const char *path, char *buf, size_t n) {
    FILE *f = fopen(path, "rb"); if (!f) return -1;
    size_t k = fread(buf, 1, n - 1, f); fclose(f); buf[k] = 0; return (int)k;
}
static int is_macho(const char *path) {
    unsigned char m[5]; if (head(path, (char *)m, sizeof m) < 4) return 0;
    return (m[0] == 0xcf && m[1] == 0xfa && m[2] == 0xed && m[3] == 0xfe) || (m[0] == 0xca && m[1] == 0xfe && m[2] == 0xba && m[3] == 0xbe);
}
static int is_launcher(const char *path) { char b[301]; return head(path, b, sizeof b) > 0 && strstr(b, MARK); }
static long long size_of(const char *p) { struct stat st; return stat(p, &st) ? -1 : (long long)st.st_size; }
static int same_file(const char *a, const char *b) {
    FILE *x = fopen(a, "rb"), *y = fopen(b, "rb"); int same = x && y;
    char p[65536], q[65536];
    while (same) { size_t n = fread(p, 1, sizeof p, x), m = fread(q, 1, sizeof q, y); if (n != m || memcmp(p, q, n)) same = 0; if (!n) break; }
    if (x) fclose(x); if (y) fclose(y); return same;
}
static void rm_rf(const char *path) { const char *a[] = { "/bin/rm", "-rf", path, NULL }; run(a); }

// Steam's bundle still holds the real executable (fresh install / after an update or verify).
static const char *steam_binary(void) {
    if (is_macho(steam_exe)) return steam_exe;
    if (is_launcher(steam_exe) && is_macho(steam_real)) return steam_real;   // left over from an older install
    return NULL;
}

// The copy is current when it was made from the same signed bundle (CodeResources + Info.plist).
static int copy_current(void) {
    char a[1400], b[1400];
    if (!is_macho(copy_exe)) return 0;
    snprintf(a, sizeof a, "%s/Contents/_CodeSignature/CodeResources", steam_app);
    snprintf(b, sizeof b, "%s/Contents/_CodeSignature/CodeResources", copy_app);
    if (!same_file(a, b)) return 0;
    snprintf(a, sizeof a, "%s/Contents/Info.plist", steam_app);
    snprintf(b, sizeof b, "%s/Contents/Info.plist", copy_app);
    if (!same_file(a, b)) return 0;
    const char *bin = steam_binary();
    return !bin || same_file(bin, copy_exe);
}

// Link every other item of Steam's game folder (data, …) next to the copy.
static void link_siblings(void) {
    DIR *d = opendir(steamdir); struct dirent *e;
    while (d && (e = readdir(d))) {
        if (e->d_name[0] == '.' || !strcmp(e->d_name, "OOTP Baseball 27.app")) continue;
        char from[2400], to[2400];
        snprintf(from, sizeof from, "%s/%s", steamdir, e->d_name);
        snprintf(to, sizeof to, "%s/%s", gamedir, e->d_name);
        struct stat st;
        if (!lstat(to, &st)) { if (S_ISLNK(st.st_mode)) unlink(to); else continue; }
        symlink(from, to);
    }
    if (d) closedir(d);
}

static int sync_copy(void) {
    const char *bin = steam_binary();
    if (copy_current()) { link_siblings(); return 0; }
    if (!bin) { logmsg(is_macho(copy_exe) ? "Steam 쪽 게임 파일이 없어 기존 복사본을 그대로 써요." : "원본 게임 실행 파일이 없어요. Steam에서 게임 파일 무결성 확인을 해 주세요.", NULL); return is_macho(copy_exe) ? 0 : 1; }
    // Steam may still be writing: wait for the executable to settle.
    long long a = size_of(bin); sleep(6);
    if (a != size_of(bin) || !is_macho(bin)) { logmsg("게임 파일이 아직 바뀌는 중이라 다음에 다시 확인해요.", NULL); return 2; }
    mkdir(gamedir, 0755);
    rm_rf(staging);
    const char *dit[] = { "/usr/bin/ditto", steam_app, staging, NULL };
    if (run(dit)) { logmsg("게임 복사 실패", NULL); rm_rf(staging); return 1; }
    char se[1400], sr[1400];
    snprintf(se, sizeof se, "%s/Contents/MacOS/%s", staging, EXE_NAME);
    snprintf(sr, sizeof sr, "%s.real", se);
    if (bin == steam_real) { unlink(se); if (rename(sr, se)) { logmsg("복사본 정리 실패", NULL); return 1; } }
    else unlink(sr);
    const char *cs[] = { "/usr/bin/codesign", "--verify", staging, NULL };
    if (run(cs)) { logmsg("복사한 게임의 서명 확인 실패 — Steam에서 게임 파일 무결성 확인을 해 주세요.", NULL); rm_rf(staging); return 1; }
    char old[1300]; snprintf(old, sizeof old, "%s.old", copy_app);
    rm_rf(old); rename(copy_app, old);
    if (rename(staging, copy_app)) { rename(old, copy_app); logmsg("복사본 교체 실패", NULL); return 1; }
    rm_rf(old);
    link_siblings();
    logmsg("게임 복사본을 새로 만들었어요.", NULL);
    return 0;
}

static int install_launcher(void) {
    char cur[4096];
    if (is_launcher(steam_exe) && head(steam_exe, cur, sizeof cur) >= 0 && !strcmp(cur, LAUNCHER)) {
        if (is_macho(steam_real)) unlink(steam_real);
        return 0;
    }
    char tmp[1500]; snprintf(tmp, sizeof tmp, "%s.editor-tmp", steam_exe);
    FILE *f = fopen(tmp, "w");
    if (!f) goto denied;
    fputs(LAUNCHER, f); fclose(f); chmod(tmp, 0755);
    if (rename(tmp, steam_exe)) { unlink(tmp); goto denied; }
    unlink(steam_real);
    logmsg("에디터 시작 스크립트를 설치했어요.", NULL);
    return 0;
denied:
    if (errno == EPERM || errno == EACCES)
        logmsg("macOS가 막았어요. 시스템 설정 → 개인정보 보호 및 보안 → 앱 관리에서 ‘OOTP27 Editor Updater’를 켜 주세요.", strerror(errno));
    else logmsg("시작 스크립트 설치 실패:", strerror(errno));
    return 1;
}

static int restore(void) {
    if (!is_launcher(steam_exe)) return 0;
    const char *src = is_macho(copy_exe) ? copy_exe : steam_real;
    if (!is_macho(src)) { logmsg("되돌릴 원본이 없어요. Steam에서 게임 파일 무결성 확인을 해 주세요.", NULL); return 1; }
    char tmp[1500]; snprintf(tmp, sizeof tmp, "%s.editor-tmp", steam_exe);
    const char *cp[] = { "/bin/cp", "-p", src, tmp, NULL };
    if (run(cp) || rename(tmp, steam_exe)) { unlink(tmp); logmsg("원래 실행 파일을 되돌리지 못했어요:", strerror(errno)); return 1; }
    unlink(steam_real);
    logmsg("원래 게임 실행 파일을 되돌렸어요.", NULL);
    return 0;
}

int main(int argc, char **argv) {
    const char *home = getenv("HOME"); if (!home) return 1;
    snprintf(runtime, sizeof runtime, "%s/Library/Application Support/OOTP27 Editor", home);
    snprintf(logpath, sizeof logpath, "%s/install.log", runtime);
    snprintf(gamedir, sizeof gamedir, "%s/game", runtime);
    snprintf(steamdir, sizeof steamdir, "%s/Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27", home);
    snprintf(steam_app, sizeof steam_app, "%s/OOTP Baseball 27.app", steamdir);
    snprintf(steam_exe, sizeof steam_exe, "%s/Contents/MacOS/%s", steam_app, EXE_NAME);
    snprintf(steam_real, sizeof steam_real, "%s.real", steam_exe);
    snprintf(copy_app, sizeof copy_app, "%s/OOTP Baseball 27.app", gamedir);
    snprintf(copy_exe, sizeof copy_exe, "%s/Contents/MacOS/%s", copy_app, EXE_NAME);
    snprintf(staging, sizeof staging, "%s/.staging.app", gamedir);

    // One run at a time (LaunchAgent, installer and start script may overlap).
    char lock[1100]; snprintf(lock, sizeof lock, "%s/.updater.lock", runtime);
    for (int i = 0; mkdir(lock, 0755); i++) {
        struct stat st; if (!stat(lock, &st) && time(NULL) - st.st_mtime > 120) { rmdir(lock); continue; }
        if (i > 60) return 0;
        sleep(1);
    }
    int rc;
    if (argc > 1 && !strcmp(argv[1], "--restore")) rc = restore();
    else if (argc > 1 && !strcmp(argv[1], "--sync-only")) rc = sync_copy();
    else { struct stat st; rc = stat(steam_app, &st) ? 0 : sync_copy(); if (!rc && is_macho(copy_exe)) rc = install_launcher(); }
    rmdir(lock);
    return rc == 2 ? 0 : rc;
}
