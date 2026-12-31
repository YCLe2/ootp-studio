// The controls every page shares, drawn like the canvases: the same pill, menu and table head on an NSView page and on a Board.
#pragma once
#import "Theme.h"
static const CGFloat ROUND = 9, PILL_H = 26, TEXT = 12.5;   // corner of a card, height of a choice, size of ordinary text

CGFloat choice_width(NSString *t, CGFloat size);                          // of one pill
void choice_draw(NSString *t, NSRect r, CGFloat size, BOOL on, BOOL over);
void menu_draw(NSString *t, NSRect r, CGFloat size, NSColor *fill);       // a closed menu: its choice and a chevron

@interface Choice : NSControl   // one of a few, as a row of pills
+ (instancetype)choiceOf:(NSArray<NSString *> *)labels target:(id)t action:(SEL)a;
@property(nonatomic) NSInteger selectedSegment;
@property(nonatomic) BOOL trailing;   // keeps to the right end of its frame
- (void)setLabel:(NSString *)s forSegment:(NSInteger)i;
- (void)setHidden:(BOOL)h forSegment:(NSInteger)i;   // the last ones only: the others keep their places
@end
@interface MenuButton : NSPopUpButton
@end
@interface HeadView : NSTableHeaderView
@end
