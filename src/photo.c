// Large player photos (photo.h). Checked against 27.6.90:
//   MYFACEGEN::make_photo(person, mood, colours, age, team, folder, file, width, height, parts, background, spare, now, inline, done)
//     draws at once in the caller's thread when `inline` is set, so it must run on the game's thread with its graphics context:
//     PAGE_BASE::process_photos, which every game page calls while idle, is that place.
//   MYFACEGEN +0x1141: the renderer gave up. DATABASE +0x3029 photos on, +0x2be8 its picture folder. WORLD +0x460 colours.
//   FOLDER path text +8.
//   PERSON +0x90 / +0x94 / +0xa0 picture states, face +0x98; the face remembers what its last picture showed (+0x2c age, +0x34, +0x4c
//     team, +0x68, +0x6a, +0x80..0x83): all put back afterwards, so the game still knows about its own picture.
#include "photo.h"
#include "core.h"
#include "game.h"
#include <dirent.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

enum { FG_STOPPED = 0x1141, DB_PHOTOS_ON = 0x3029, DB_PICTURES = 0x2be8, W_COLOURS = 0x460, P_FACE = 0x98 };
typedef struct { void *object, *control; } Shared;   // std::shared_ptr, passed by reference
typedef void (*MakePhoto)(void *fg, void *person, int mood, int colours, int age, int team, void *folder, const char *file, short w, short h,
                          uint8_t parts, int background, uint8_t spare, uint8_t now, uint8_t in_line, Shared *done);
static MakePhoto make;
static void **facegen; static uint8_t *progress, *disabled; static pthread_mutex_t *image_lock;
static void (*folder_new)(void *);
static void (*process_orig)(void *);
static char root[700]; static int wanted, failed;
void (*photo_ready)(int);

// <folder>/<save>/<player>_<team>_<age>.png: a new club or birthday means a new picture
static bool where(const uint8_t *p, char *dir, size_t dcap, char *file, size_t fcap) {
    const char *save = g_save_raw(); if (!root[0] || !save || !*save || strchr(save, '/')) return false;
    snprintf(dir, dcap, "%s/%s", root, save);
    snprintf(file, fcap, "%d_%d_%d.png", rd32(p, P_ID), rd32(p, P_TEAM), rd16(p, P_AGE));
    return true;
}
static void drop_older(const char *dir, int id, const char *keep) {
    DIR *d = opendir(dir); if (!d) return;
    char head[24], path[1100]; int n = snprintf(head, sizeof head, "%d_", id);
    for (struct dirent *e; (e = readdir(d));) if (!strncmp(e->d_name, head, (size_t)n) && strcmp(e->d_name, keep)) { snprintf(path, sizeof path, "%s/%s", dir, e->d_name); unlink(path); }
    closedir(d);
}
static bool draw(uint8_t *p) {
    uint8_t *db = g_solo_db(), *world = db ? rdptr(db, DB_WORLD) : NULL, *fg = *facegen, *face = rdptr(p, P_FACE);
    if (!world || !fg || !face || *disabled || fg[FG_STOPPED] || !db[DB_PHOTOS_ON] || !rdptr(db, DB_PICTURES)) return false;
    char dir[900], path[1100]; static char file[80];   // the renderer keeps the pointer to the name
    if (!where(p, dir, sizeof dir, file, sizeof file)) return false;
    mkdir(root, 0755); mkdir(dir, 0755);
    static _Alignas(16) uint8_t folder[0x2000]; static bool made;
    if (!made) { folder_new(folder); made = true; }
    snprintf((char *)folder + 8, sizeof folder - 8, "%s", dir);   // FOLDER::set only follows paths below the game folder
    int state[3] = { rd32(p, 0x90), rd32(p, 0x94), rd32(p, 0xa0) }; uint8_t look[0x84], bar = *progress;
    memcpy(look, face, sizeof look); *progress = 0;
    Shared none = { 0 };
    pthread_mutex_lock(image_lock);
    make(fg, p, 0, rd32(world, W_COLOURS), -1, -1, folder, file, PHOTO_W, PHOTO_H, 0, 0, 0, 1, 1, &none);
    pthread_mutex_unlock(image_lock);
    *progress = bar; face = rdptr(p, P_FACE);
    memcpy(p + 0x90, state, 8); memcpy(p + 0xa0, state + 2, 4);
    if (face) { memcpy(face + 0x2c, look + 0x2c, 2); memcpy(face + 0x34, look + 0x34, 4); memcpy(face + 0x4c, look + 0x4c, 2); memcpy(face + 0x68, look + 0x68, 4); memcpy(face + 0x80, look + 0x80, 4); }
    struct stat st; snprintf(path, sizeof path, "%s/%s", dir, file);
    if (stat(path, &st) || !st.st_size) return false;
    drop_older(dir, rd32(p, P_ID), file);
    return true;
}
static void process_photos(void *page) {
    process_orig(page);
    int id = wanted; if (!id) return;
    wanted = 0;
    uint8_t *p = g_solo_db() ? g_player(id) : NULL;
    if (p && draw(p)) { failed = 0; if (photo_ready) photo_ready(id); }
    else if (p && !failed++) ed_log("photo", "큰 선수 사진을 만들지 못해 게임의 작은 사진을 써요");
}
void photo_init(const char *folder) {
    make = (MakePhoto)sym("__ZN9MYFACEGEN10make_photoEP6PERSON9EFG_MOODS17E_FACE_COLOR_MODEiiP7OFOLDERPcssh25E_FACEGEN_BACKGROUND_MODEhhhNSt3__110shared_ptrIhEE");
    facegen = (void **)sym("_myfacegen"); disabled = (uint8_t *)sym("_gs_disable_facegen"); progress = (uint8_t *)sym("__ZN9MYFACEGEN17show_progress_barE");
    image_lock = (pthread_mutex_t *)sym("__ZN13APP_FRAMEWORK10image_lockE");   // std::recursive_mutex is one pthread mutex
    folder_new = (void *)sym("__ZN7OFOLDERC1Ev"); if (!folder_new) folder_new = (void *)sym("__ZN7OFOLDERC2Ev");
    uintptr_t tick = sym("__ZN9PAGE_BASE14process_photosEv");
    bool ok = make && facegen && disabled && progress && image_lock && folder_new && tick && hook_function(tick, (void *)process_photos, (void **)&process_orig);
    if (ok && folder) strlcpy(root, folder, sizeof root);
    if (!ok) ed_log("photo", "사진 렌더러를 이 게임 빌드에서 찾지 못해 게임의 작은 사진을 써요");
}
bool photo_large(int player, char *path, size_t cap) {
    uint8_t *p = root[0] && g_solo_db() ? g_player(player) : NULL; char dir[900], file[80];
    if (!p || !where(p, dir, sizeof dir, file, sizeof file)) return false;
    snprintf(path, cap, "%s/%s", dir, file);
    struct stat st; if (!stat(path, &st) && st.st_size) return true;
    if (failed < 3) wanted = player;
    return false;
}
