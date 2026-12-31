// Large player photos. The game keeps 90x135 pictures; this has its own face renderer draw one at print size into
// the editor's data folder, so the saved game's pictures stay as they are.
#ifndef OOTP_PHOTO_H
#define OOTP_PHOTO_H
#include <stdbool.h>
#include <stddef.h>
enum { PHOTO_W = 360, PHOTO_H = 540 };
void photo_init(const char *folder);        // before the symbol table is released
// True with the file's path when a large photo of him as he looks now is on disk; otherwise it is drawn on the
// game's next idle page tick and photo_ready is called. Only the newest request is kept.
bool photo_large(int player, char *path, size_t cap);
extern void (*photo_ready)(int player);
#endif
