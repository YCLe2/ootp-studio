// A page drawn as one scrolling sheet: banners, cards, tables, pill buttons and menus. Names on it open the card and the profile.
#pragma once
#import "Draw.h"
@class Board;
typedef CGFloat (^BoardPaint)(Board *b, CGFloat w);          // draws the page for a width, returns its height
@interface Board : NSView
+ (Board *)boardIn:(NSView *)v paint:(BoardPaint)paint;      // fills v, in a scroll view
- (void)changed;                                             // draw again
- (void)banner:(NSRect)r color:(NSColor *)c parts:(NSArray *)parts;      // parts: strings, or [string, colour]; the first is bold
- (CGFloat)parts:(NSArray *)parts at:(NSPoint)p size:(CGFloat)s width:(CGFloat)w;   // returns where they end
- (void)panel:(NSRect)r title:(NSString *)t note:(NSString *)n;
- (void)card:(NSRect)r title:(NSString *)t value:(NSString *)v color:(NSColor *)c note:(NSString *)n;
- (CGFloat)pill:(NSString *)t at:(NSPoint)p on:(BOOL)on tap:(void (^)(void))tap;   // returns its width
- (void)menu:(NSArray<NSString *> *)items chosen:(NSInteger)i in:(NSRect)r pick:(void (^)(NSInteger i))pick;
- (void)tick:(NSString *)t on:(BOOL)on at:(NSPoint)p tap:(void (^)(void))tap;
- (CGFloat)name:(int)id text:(NSString *)t at:(NSPoint)p size:(CGFloat)s width:(CGFloat)w;          // underlined; returns its width
- (CGFloat)pair:(int)a of:(int)b at:(NSPoint)p;              // 60 / 65
- (void)area:(NSRect)r tap:(void (^)(void))tap;
// A table. cols: title, weight. A cell is a string or an array: @[@"tag", text, colour], @[@"box", text, colour], @[@"pair", a, b, after], @[@"name", id, text, tags, after],
// @[@"text", text, colour, bold], @[@"parts", parts], @[@"two", above, below], @[@"grade", value, text, colour], @[@"bar", share, text]. mine: rows with a lit background. Returns the height.
- (CGFloat)table:(NSArray<NSArray *> *)cols rows:(NSArray<NSArray *> *)rows at:(NSPoint)p width:(CGFloat)w line:(CGFloat)line mine:(NSIndexSet *)mine;
@end
#define N(x) @(x)
