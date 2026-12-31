#ifndef OOTP_UI_H
#define OOTP_UI_H
#include <stdbool.h>
void ui_install(void);
extern bool (*ui_cut)(void);         // set by a host that can lose the game: true while it does not answer
void ui_show(void);                  // the editor window of the open save, in front
void ui_ready(void);                 // the same without taking the front from the game
bool ui_visible(void);
void ui_hide(void);
#ifdef __OBJC__
@class NSString;
NSString *game_folder(void);         // where Steam keeps the game
void ui_status(NSString *line);      // beside the window's title
#endif
void ui_tick(void);                  // once a second: a new window when the save or the club changed
void ui_reread(void);                // the page shown, again
void ui_photo(int player);           // his large photo was drawn
void ui_snapshot(const char *dir);   // every page as PNG with made-up players, at the built size and enlarged
#endif
