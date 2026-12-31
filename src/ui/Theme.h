// Every colour of the editor, by what it is for. A colour resolves when it is drawn, so one value serves the light and the dark theme
// and the open windows follow a switch by themselves. Colours kept outside drawing (a layer's CGColor) are set inside theme_resolve.
#pragma once
#import <Cocoa/Cocoa.h>
typedef enum {
    TONE_PAGE, TONE_SIDEBAR, TONE_CARD, TONE_CALLOUT, TONE_SOFT, TONE_RAISED, TONE_HAIR, TONE_ACTIVE,
    TONE_INK, TONE_SLATE, TONE_MUTED, TONE_FAINT, TONE_SELECT, TONE_PRIMARY,
    TONE_POT, TONE_GOOD, TONE_BAD, TONE_VIOLET, TONE_ORANGE,
    TONE_TIER70, TONE_TIER60, TONE_TIER50, TONE_TIER40, TONE_TIER20, TONE_TOP, TONE_LOW,
    TONE_GRASS, TONE_GRASS_EDGE, TONE_DIRT, TONE_DIRT_EDGE, TONE_PHOTO, TONE_SCALE, TONE_COUNT
} Tone;
NSColor *tone(Tone t);
NSColor *mix(NSColor *a, NSColor *b, CGFloat share_b);   // for the theme being drawn
void theme_resolve(NSView *v, void (^set)(void));
bool theme_dark(void);
void theme_start(void);          // the theme picked last time; dark until one is picked
void theme_show(bool dark);      // every window of the app, now
void theme_pick(bool dark);      // theme_show, and remember it

#define C_PAGE     tone(TONE_PAGE)      // canvas
#define C_SIDEBAR  tone(TONE_SIDEBAR)   // sidebar
#define C_CALLOUT  tone(TONE_CALLOUT)   // surface (callout / card)
#define C_CARD     tone(TONE_CARD)      // table background
#define C_INK      tone(TONE_INK)       // text
#define C_SLATE    tone(TONE_SLATE)     // softer text
#define C_MUTED    tone(TONE_MUTED)     // captions
#define C_HAIR     tone(TONE_HAIR)      // hairline
#define C_SOFT     tone(TONE_SOFT)      // table grid
#define C_RAISED   tone(TONE_RAISED)    // column heads, strips and tracks on a surface
#define C_FAINT    tone(TONE_FAINT)     // nothing known: empty ratings, edges of floating cards
#define C_ACTIVE   tone(TONE_ACTIVE)    // the chosen card
#define C_PRIMARY  tone(TONE_PRIMARY)   // filled buttons, under white text
#define C_SELECT   tone(TONE_SELECT)    // the accent: selection, links
#define C_POT      tone(TONE_POT)
#define C_GOOD     tone(TONE_GOOD)
#define C_BAD      tone(TONE_BAD)
#define C_VIOLET   tone(TONE_VIOLET)
#define C_ORANGE   tone(TONE_ORANGE)
#define ROW_LINE   C_RAISED   // between the rows of a table
