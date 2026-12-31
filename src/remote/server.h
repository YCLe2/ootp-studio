// The game's end of the link: answers the editor app on the game's main thread, one visit for a burst of questions.
#pragma once
#include "wire.h"
bool remote_serve(const char *path);      // listens in the background
bool remote_serve_until_left(const char *path, double wait);   // preflight: answers here until the first visitor has gone
void bridge_init(void);
void seam_serve(Msg *question, Msg *answer);
bool remote_pause(void);     // no page is answered until remote_resume; false: one is being answered now
void remote_resume(void);
