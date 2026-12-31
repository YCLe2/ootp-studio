// Drawing shared by the canvases (top bar, cards, hover card, profile, comparison): small shapes in the colours of Theme.h.
// All of them draw in flipped views.
#pragma once
#import "Editor.h"
#include "profile.h"
#define N_PAGE  C_PAGE
#define N_CARD  C_CARD
#define N_EDGE  C_HAIR
#define N_INK   C_INK
#define N_MUTED C_MUTED
#define N_TRACK C_RAISED
#define N_NOW   C_SELECT
#define N_POT   C_POT
#define N_GOOD  C_GOOD
#define N_BAD   C_BAD
NSColor *tier(int v);   // a 20-80 rating: a colour per ten points
CGFloat text(NSString *s, NSRect r, CGFloat size, NSFontWeight w, NSColor *c, NSTextAlignment a);   // one line, cut with "…"; returns its full width
CGFloat text_width(NSString *s, CGFloat size, NSFontWeight w);
CGFloat wrap(NSString *s, CGFloat x, CGFloat y, CGFloat w, CGFloat size, NSColor *c);               // returns the height it took
void pill(NSRect r, CGFloat radius, NSColor *fill, NSColor *edge);
NSRect card(CGFloat x, CGFloat y, CGFloat w, CGFloat h, NSString *title);                           // returns the area under the title
enum { CHIP_W = 30, CHIP_H = 19, TAG_H = 19, ROUNDED = TAG_H };
void chip(int v, CGFloat x, CGFloat y);                                                              // a rating in its colour
CGFloat tag(NSString *s, CGFloat x, CGFloat mid, NSColor *c, CGFloat radius, CGFloat most);           // a word in its colour around the line mid, at most that wide; returns its width
CGFloat tag_width(NSString *s);
void bar(NSRect r, double share, NSColor *c);
void symbol(NSString *name, NSRect r, CGFloat points, NSColor *c);                                   // an SF Symbol centred in r
double scale20(double v);                                                                            // 20-80 as a share of a bar
NSString *num(double v, NSString *fmt);                                                              // "-" for NAN
NSString *rate3(double v);                                                                           // .312
NSString *short_pos(const Profile *p);
NSString *spot_short(int pos, int role);                                                             // SS, SP, CL …
NSString *hand(int h);
NSImage *player_photo(const Profile *p, BOOL *large);   // the large photo when it is on disk (asks for it otherwise), else the game's small one
void draw_photo(NSImage *photo, NSRect r, CGFloat radius);   // the head and shoulders, cut at the bottom
bool season_line(const ProfileSeason *s, char *out, size_t cap);   // ".312 · 29홈런 · OPS .901" / "14승 7패 · ERA 3.10"; false: did not play
NSString *save_images(NSString *save);   // folder of the pictures the game writes for a save, nil without one
