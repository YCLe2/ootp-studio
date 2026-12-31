#import "Controls.h"
#import "Draw.h"

enum { PAD = 12, GAP = 5, SMALL_H = 22 };
CGFloat choice_width(NSString *t, CGFloat size) { return text_width(t, size, NSFontWeightSemibold) + 2 * PAD; }
void choice_draw(NSString *t, NSRect r, CGFloat size, BOOL on, BOOL over) {
    pill(r, r.size.height / 2, on ? [C_SELECT colorWithAlphaComponent:.18] : C_CALLOUT, on ? C_SELECT : over ? C_MUTED : C_HAIR);
    text(t, NSMakeRect(r.origin.x, NSMidY(r) - size * .66, r.size.width, size + 5), size, NSFontWeightSemibold, on ? C_SELECT : over ? C_INK : C_SLATE, NSTextAlignmentCenter);
}
void menu_draw(NSString *t, NSRect r, CGFloat size, NSColor *fill) {
    pill(r, 7, fill ?: C_CALLOUT, C_HAIR); text(t, NSMakeRect(r.origin.x + 10, NSMidY(r) - size * .66, r.size.width - 28, size + 5), size, NSFontWeightMedium, C_INK, NSTextAlignmentLeft);
    symbol(@"chevron.down", NSMakeRect(NSMaxX(r) - 21, NSMidY(r) - 8, 16, 16), 9, C_MUTED);
}

@interface ChoiceButton : NSButton
@property(nonatomic) CGFloat size;
@end
@implementation ChoiceButton { NSTrackingArea *area; BOOL over; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas]; if (area) [self removeTrackingArea:area];
    area = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect owner:self userInfo:nil]; [self addTrackingArea:area];
}
- (void)mouseEntered:(NSEvent *)e { over = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)e { over = NO; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirty { choice_draw(self.title, self.bounds, self.size, self.state == NSControlStateValueOn, over); }
@end
@implementation Choice { NSArray<ChoiceButton *> *buttons; __weak id receiver; SEL act; }
+ (instancetype)choiceOf:(NSArray<NSString *> *)labels target:(id)t action:(SEL)a {
    Choice *c = [Choice new]; c->receiver = t; c->act = a; NSMutableArray *all = [NSMutableArray array];
    for (NSString *s in labels) { ChoiceButton *b = [ChoiceButton buttonWithTitle:s target:c action:@selector(pressed:)]; [b setButtonType:NSButtonTypeRadio]; b.bordered = NO; b.tag = (NSInteger)all.count; [all addObject:b]; [c addSubview:b]; }
    c->buttons = all; c.selectedSegment = 0; return c;
}
- (BOOL)isFlipped { return YES; }
- (void)setSelectedSegment:(NSInteger)i { _selectedSegment = i; for (ChoiceButton *b in buttons) { b.state = b.tag == i ? NSControlStateValueOn : NSControlStateValueOff; b.needsDisplay = YES; } }
- (void)pressed:(NSButton *)b { self.selectedSegment = b.tag; [NSApp sendAction:act to:receiver from:self]; }
- (void)setLabel:(NSString *)s forSegment:(NSInteger)i { buttons[(NSUInteger)i].title = s; [self place]; }
- (void)setHidden:(BOOL)h forSegment:(NSInteger)i { buttons[(NSUInteger)i].hidden = h; }
- (void)setTrailing:(BOOL)t { _trailing = t; [self place]; }
- (void)setFrameSize:(NSSize)n { [super setFrameSize:n]; [self place]; }
- (void)place {   // as wide as their words; closer together where the frame is too narrow for that
    CGFloat h = fmin(self.bounds.size.height, PILL_H), size = h < SMALL_H ? 11 : 12, need = GAP * (buttons.count - 1), room = self.bounds.size.width;
    for (NSButton *b in buttons) need += choice_width(b.title, size);
    CGFloat less = need > room ? fmin(2 * PAD - 8, (need - room) / buttons.count) : 0, x = self.trailing && need < room ? room - need : 0, y = (self.bounds.size.height - h) / 2;
    for (ChoiceButton *b in buttons) { CGFloat w = choice_width(b.title, size) - less; b.size = size; b.frame = NSMakeRect(x, y, w, h); b.needsDisplay = YES; x += w + GAP; }
}
@end

@implementation MenuButton
- (void)drawRect:(NSRect)dirty {
    CGFloat h = fmin(self.bounds.size.height, PILL_H); self.alphaValue = self.enabled ? 1 : .45;
    menu_draw(self.titleOfSelectedItem ?: @"", NSMakeRect(0, (self.bounds.size.height - h) / 2, self.bounds.size.width, h), fmin(self.font.pointSize, TEXT), self.bezelColor);
}
- (void)setEnabled:(BOOL)e { [super setEnabled:e]; self.needsDisplay = YES; }
@end

@implementation HeadView   // the column titles; the sorted column carries an arrow
- (void)drawRect:(NSRect)dirty {
    [C_RAISED setFill]; NSRectFill(self.bounds);
    NSSortDescriptor *by = self.tableView.sortDescriptors.firstObject; NSInteger i = -1;
    for (NSTableColumn *c in self.tableView.tableColumns) {
        i++; if (c.hidden) continue;
        BOOL sorted = by && [by.key isEqual:c.identifier]; NSRect r = [self headerRectOfColumn:i]; CGFloat pad = self.tableView.intercellSpacing.width / 2 + 8;   // the words of the cells start here
        text(sorted ? [c.title stringByAppendingString:by.ascending ? @" ▲" : @" ▼"] : c.title, NSMakeRect(r.origin.x + pad, NSMidY(r) - 8, r.size.width - pad, 17), 11.5, NSFontWeightSemibold, sorted ? C_SELECT : C_MUTED, NSTextAlignmentLeft);
    }
}
@end
