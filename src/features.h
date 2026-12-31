// Feature registry: each feature installs independently. A feature whose code sites cannot be
// found in this game build is switched off with a reason; the rest keep working.
#ifndef OOTP_FEATURES_H
#define OOTP_FEATURES_H
#include <stdbool.h>
#include <stdint.h>
#include "evaluation/clubbook.h"
const uint8_t *contract_pending(const uint8_t *player, int team, int league);

typedef enum { F_GROWTH, F_DEV_CURVE, F_INJURY, F_HISTORY, F_LAB, F_FA, F_ARBITRATION, F_DEMOTION,
               F_WAIVER, F_UNLOCK, F_ATBAT, F_IME, F_ROLES, F_TRADE, F_STOVE, F_DRAFT, F_IL, F_ROSTER, F_FOCUS, F_COUNT } FeatureId;

typedef struct { const char *name; bool ok; bool skipped; char why[160]; } FeatureState;

void feature_ok(FeatureId f);
void feature_fail(FeatureId f, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
void feature_skip(FeatureId f, const char *why);   // intentionally not installed (option off)
const FeatureState *feature_state(FeatureId f);

// Installers (main.m calls them in order).
void growth_install(void);   // F_GROWTH, F_DEV_CURVE, F_INJURY, F_HISTORY
void lab_install(void);
bool contract_club_arbitration(void);          // arbitration hearings pay my club's figure (the editor's switch)
bool injury_protected(const uint8_t *p);       // the editor's rule keeps him from getting hurt
bool lab_forced(void);                         // my players' programs end in critical success (the editor's switch)
bool lab_goals(void *program, int goal[3]);     // the game's failure, success and critical goals for a DEVELOPMENT_STRUCT
void contract_install(void); // F_FA, F_ARBITRATION, F_DEMOTION
void unlock_install(bool enabled);
void atbat_install(void);
void ime_install(void);      // F_IME
const char *ime_self_test(void);
void draft_install(void);    // F_DRAFT
void il_install(void);       // F_IL
void focus_install(void);    // F_FOCUS
bool day_install(void);      // the daily hooks both use (day.c)
bool il_seat(uint8_t *player);   // a man of my club who may not be sent down gets an active spot; the least of his kind who may be goes down for him. false: nobody can
typedef struct { int id, ovr, instead, instead_ovr; HoldFacts facts; } IlHold;   // instead: the least of his kind on the active roster
int il_holds(IlHold *out, int cap);      // my men who are well and not on the active roster because of the injured list
void il_maybe(void);         // called for each day the game is about to play or has played
void focus_day(void);

// Self tests of pure logic (preflight). Return NULL or a failure message.
const char *growth_self_test(void);
const char *atbat_self_test(void);

// Rating catalogue shared by the growth engine, history and UI.
typedef struct { unsigned short off; unsigned char wide; unsigned char group; const char *name; } RatingDef;
enum { RG_BAT, RG_BAT_POT, RG_PIT, RG_PIT_POT, RG_PITCH, RG_PITCH_POT, RG_PMISC, RG_DEF, RG_RUN };
enum { RATING_COUNT = 57 };
extern const RatingDef rating_defs[RATING_COUNT];
extern const int rating_def_count;

// Live game state for the next-result panel (atbat.c).
#include <stdint.h>
enum { AB_NONE, AB_OTHER, AB_BATTING, AB_PITCHING }; // no game screen / not my turn / my batter / my pitcher
typedef struct { int state; uint8_t *player; int player_id; int pending; int applied, applied_seq; } AtBatLive;
void atbat_live(AtBatLive *out);
bool atbat_on_screen(void);   // the live game screen was up within the last two seconds
bool atbat_set_next(int player_id, int result); // result 0 cancels

// At-bat window hooks into the UI layer (ui.m).
void ui_game_screen_opened(void);
void ui_game_screen_closed(void);
#endif
