// The app's end of the link. The engine's functions (seam.txt) work here as they do inside the game; while there is no
// connection they answer zero, so a page shows what it shows without a save.
#pragma once
#include "bridge.h"
typedef struct { Msg q, a; } Call;
void call_begin(Call *c, int fn);
bool call_run(Call *c);
void call_end(Call *c);
const char *keep_text(const char *s);   // a copy that stays for good; the same text gives the same copy

typedef enum { LINK_NONE, LINK_OLD, LINK_OK } Link;   // no game / a game with another version of the editor in it / connected
void remote_path(const char *socket, const char *log);
Link remote_open(void);                 // the pages' connection, again after it was lost
void remote_close(void);
bool remote_up(void);                   // false after a question went unanswered: nothing more is asked until remote_open
// Asks the game four times a second how it is, and tells the main thread: NULL while there is no answer to be had.
void remote_watch(void (^beat)(Link link, const Pulse *pulse));
double remote_quiet(void);              // seconds since the game last answered that
