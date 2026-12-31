#import "Board.h"
@interface BoardHit : NSObject
@property(nonatomic) NSRect r; @property(nonatomic) int id; @property(nonatomic, copy) void (^tap)(void);
@end
@implementation BoardHit
@end
@implementation Board { BoardPaint paint; NSMutableArray<BoardHit *> *hits; NSTrackingArea *track; NSMutableArray<NSNumber *> *ids; }
+ (Board *)boardIn:(NSView *)v paint:(BoardPaint)p {
    NSScrollView *s = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 6, v.bounds.size.width - 34, v.bounds.size.height - 10)]; s.hasVerticalScroller = YES; s.autohidesScrollers = YES; s.drawsBackground = NO; s.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    Board *b = [[Board alloc] initWithFrame:s.contentView.bounds]; b->paint = [p copy]; b->hits = [NSMutableArray array]; b->ids = [NSMutableArray array]; b.autoresizingMask = NSViewWidthSizable; s.documentView = b; [v addSubview:s]; return b;
}
- (BOOL)isFlipped { return YES; }
- (void)changed { self.needsDisplay = YES; }
enum { LEAST = 1180 };   // a narrower window shows the sheet smaller rather than cutting its text
- (CGFloat)shrink { return fmin(1, self.frame.size.width / LEAST); }
- (void)setFrameSize:(NSSize)n { [super setFrameSize:n]; CGFloat k = [self shrink]; [self setBoundsSize:NSMakeSize(n.width / k, n.height / k)]; [self setBoundsOrigin:NSZeroPoint]; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirty {
    [hits removeAllObjects]; [ids removeAllObjects]; CGFloat h = ceil((paint(self, self.bounds.size.width) + 8) * [self shrink]), seen = self.enclosingScrollView.contentSize.height; h = fmax(h, seen);
    if (fabs(h - self.frame.size.height) > 1) { __weak Board *w = self; CGFloat width = self.frame.size.width; dispatch_async(dispatch_get_main_queue(), ^{ [w setFrameSize:NSMakeSize(width, h)]; }); }
}
- (void)area:(NSRect)r tap:(void (^)(void))tap { BoardHit *x = [BoardHit new]; x.r = r; x.tap = tap; [hits addObject:x]; }
- (BoardHit *)hit:(NSEvent *)e { NSPoint p = [self convertPoint:e.locationInWindow fromView:nil]; for (BoardHit *x in hits.reverseObjectEnumerator) if (NSPointInRect(p, x.r)) return x; return nil; }
- (void)mouseDown:(NSEvent *)e {
    BoardHit *x = [self hit:e]; if (!x) return;
    if (x.tap) { x.tap(); return; }
    hover_close(); NSUInteger at = [ids indexOfObject:@(x.id)]; profile_show(ids, at == NSNotFound ? 0 : (NSInteger)at);
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas]; if (track) [self removeTrackingArea:track];
    track = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect owner:self userInfo:nil]; [self addTrackingArea:track];
}
- (void)mouseMoved:(NSEvent *)e {
    BoardHit *x = [self hit:e]; [(x ? NSCursor.pointingHandCursor : NSCursor.arrowCursor) set];
    if (!x.id) { hover_wait(0, NSZeroRect, nil); return; }
    hover_wait(x.id, [self.window convertRectToScreen:[self convertRect:x.r toView:nil]], self.window);
}
- (void)mouseExited:(NSEvent *)e { hover_wait(0, NSZeroRect, nil); }

- (CGFloat)parts:(NSArray *)parts at:(NSPoint)p size:(CGFloat)s width:(CGFloat)w {
    CGFloat x = p.x;
    for (id q in parts) {
        NSString *t = [q isKindOfClass:NSArray.class] ? q[0] : q; NSColor *c = [q isKindOfClass:NSArray.class] ? q[1] : C_INK; NSFontWeight k = [q isKindOfClass:NSArray.class] && [q count] > 2 ? NSFontWeightRegular : NSFontWeightSemibold;
        CGFloat left = p.x + w - x; if (left < 10) break;
        CGFloat got = text_width(t, s, k); text(t, NSMakeRect(x, p.y, fmin(got + 1, left), s + 6), s, k, c, NSTextAlignmentLeft); x += got;
    }
    return x;
}
- (void)banner:(NSRect)r color:(NSColor *)c parts:(NSArray *)parts {
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, .5, .5) xRadius:ROUND yRadius:ROUND];
    [[[NSGradient alloc] initWithStartingColor:mix(c, C_CALLOUT, .92) endingColor:mix(C_CALLOUT, C_PAGE, .45)] drawInBezierPath:p angle:0];
    [[c colorWithAlphaComponent:.45] setStroke]; [p stroke]; [self parts:parts at:NSMakePoint(r.origin.x + 14, NSMidY(r) - 9) size:12 width:r.size.width - 28];
}
- (void)panel:(NSRect)r title:(NSString *)t note:(NSString *)n {
    pill(r, ROUND, C_CARD, C_HAIR); if (t) text(t, NSMakeRect(r.origin.x + 14, r.origin.y + 12, r.size.width - 28, 20), 13.5, NSFontWeightBold, C_INK, NSTextAlignmentLeft);
    if (n) text(n, NSMakeRect(r.origin.x + r.size.width * .4, r.origin.y + 14, r.size.width * .6 - 14, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentRight);
}
- (void)card:(NSRect)r title:(NSString *)t value:(NSString *)v color:(NSColor *)c note:(NSString *)n {
    pill(r, ROUND, C_CARD, C_HAIR); CGFloat x = r.origin.x + 14, w = r.size.width - 24;
    text(t, NSMakeRect(x, r.origin.y + 9, w, 15), 11, NSFontWeightMedium, C_MUTED, NSTextAlignmentLeft); text(v, NSMakeRect(x, r.origin.y + 25, w, 22), 16, NSFontWeightBold, c ?: C_INK, NSTextAlignmentLeft); text(n, NSMakeRect(x, r.origin.y + 48, w, 15), 10.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
}
- (CGFloat)pill:(NSString *)t at:(NSPoint)p on:(BOOL)on tap:(void (^)(void))tap {
    NSRect r = NSMakeRect(p.x, p.y, choice_width(t, 12), PILL_H); choice_draw(t, r, 12, on, NO); [self area:r tap:tap]; return r.size.width;
}
- (void)tick:(NSString *)t on:(BOOL)on at:(NSPoint)p tap:(void (^)(void))tap {
    NSRect b = NSMakeRect(p.x, p.y + 2, 14, 14); pill(b, 3, on ? C_SELECT : C_PAGE, on ? nil : C_FAINT); if (on) text(@"✓", NSMakeRect(p.x, p.y, 14, 16), 11, NSFontWeightHeavy, C_PAGE, NSTextAlignmentCenter);
    CGFloat w = text_width(t, 12, NSFontWeightSemibold); text(t, NSMakeRect(p.x + 20, p.y, w + 2, 17), 12, NSFontWeightSemibold, C_SLATE, NSTextAlignmentLeft); [self area:NSMakeRect(p.x, p.y, w + 24, 20) tap:tap];
}
- (void)menu:(NSArray<NSString *> *)items chosen:(NSInteger)i in:(NSRect)r pick:(void (^)(NSInteger))pick {
    menu_draw(i >= 0 && i < (NSInteger)items.count ? items[(NSUInteger)i] : @"", r, 12, nil); __weak Board *w = self;
    [self area:r tap:^{
        NSMenu *m = [NSMenu new];
        for (NSUInteger k = 0; k < items.count; k++) { NSMenuItem *it = [m addItemWithTitle:items[k] action:@selector(menuPicked:) keyEquivalent:@""]; it.target = w; it.representedObject = ^{ pick((NSInteger)k); }; it.state = (NSInteger)k == i ? NSControlStateValueOn : NSControlStateValueOff; }
        [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(r.origin.x, NSMaxY(r) + 2) inView:w];
    }];
}
- (void)menuPicked:(NSMenuItem *)i { void (^f)(void) = i.representedObject; if (f) f(); }
- (CGFloat)name:(int)id text:(NSString *)t at:(NSPoint)p size:(CGFloat)s width:(CGFloat)w {
    CGFloat got = fmin(text_width(t, s, NSFontWeightSemibold), w); NSRect r = NSMakeRect(p.x, p.y, got + 1, s + 6); text(t, r, s, NSFontWeightSemibold, C_INK, NSTextAlignmentLeft);
    [[C_SELECT colorWithAlphaComponent:.5] setFill]; NSRectFillUsingOperation(NSMakeRect(p.x, NSMaxY(r) - 1, got, 1), NSCompositingOperationSourceOver);
    if (id) { BoardHit *x = [BoardHit new]; x.r = NSInsetRect(r, -2, -3); x.id = id; [hits addObject:x]; if (![ids containsObject:@(id)]) [ids addObject:@(id)]; }
    return got;
}
- (CGFloat)pair:(int)a of:(int)b at:(NSPoint)p { chip(a, p.x, p.y); chip(b, p.x + CHIP_W + 4, p.y); return 2 * CHIP_W + 4; }
- (void)cell:(id)c in:(NSRect)r {
    CGFloat x = r.origin.x, m = NSMidY(r), w = r.size.width - 8;
    if ([c isKindOfClass:NSString.class]) { text(c, NSMakeRect(x, m - 9, w, 18), 12, NSFontWeightMedium, C_INK, NSTextAlignmentLeft); return; }
    NSString *k = c[0];
    if ([k isEqual:@"tag"]) tag(c[1], x, m, c[2], ROUNDED, w);
    else if ([k isEqual:@"box"]) tag(c[1], x, m, c[2], 4, w);
    else if ([k isEqual:@"text"]) text(c[1], NSMakeRect(x, m - 9, w, 18), 12, [c count] > 3 ? NSFontWeightBold : NSFontWeightMedium, c[2], NSTextAlignmentLeft);
    else if ([k isEqual:@"parts"]) [self parts:c[1] at:NSMakePoint(x, m - 9) size:12 width:w];
    else if ([k isEqual:@"pair"]) { CGFloat e = x + [self pair:[c[1] intValue] of:[c[2] intValue] at:NSMakePoint(x, m - 10)]; if ([c count] > 3) text(c[3], NSMakeRect(e + 5, m - 8, w - (e - x) - 5, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); }
    else if ([k isEqual:@"two"]) { text(c[1], NSMakeRect(x, m - 16, w, 16), 12, NSFontWeightSemibold, C_INK, NSTextAlignmentLeft); text(c[2], NSMakeRect(x, m, w, 15), 10.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); }
    else if ([k isEqual:@"grade"]) { int v = [c[1] intValue]; CGFloat e = x; if (v) { chip(v, x, m - 10); e += CHIP_W + 5; } text(c[2], NSMakeRect(e, m - 9, w - (e - x), 18), 12, NSFontWeightBold, c[3], NSTextAlignmentLeft); }
    else if ([k isEqual:@"bar"]) { CGFloat tw = 52; bar(NSMakeRect(x, m - 3, w - tw, 6), [c[1] doubleValue], C_SELECT); text(c[2], NSMakeRect(x + w - tw, m - 9, tw, 18), 12, NSFontWeightBold, C_INK, NSTextAlignmentRight); }
    else if ([k isEqual:@"name"]) {
        NSArray *tags = [c count] > 3 ? c[3] : @[]; NSString *after = [c count] > 4 ? c[4] : @""; CGFloat need = text_width(after, 11.5, NSFontWeightRegular) + (after.length ? 6 : 0); for (NSArray *t in tags) need += tag_width(t[0]) + 4;
        CGFloat e = x + [self name:[c[1] intValue] text:c[2] at:NSMakePoint(x, m - 9) size:12.5 width:fmax(50, w - need)] + 6;
        for (NSArray *t in tags) { if (e > x + w - 20) return; e += tag(t[0], e, m, t[1], ROUNDED, x + w - e) + 4; }
        if (after.length) text(after, NSMakeRect(e, m - 8, x + w - e, 16), 11.5, NSFontWeightRegular, C_SLATE, NSTextAlignmentLeft);
    }
}
- (CGFloat)table:(NSArray<NSArray *> *)cols rows:(NSArray<NSArray *> *)rows at:(NSPoint)p width:(CGFloat)w line:(CGFloat)line mine:(NSIndexSet *)mine {
    double total = 0; for (NSArray *c in cols) total += [c[1] doubleValue];
    enum { HEAD = 30 }; pill(NSMakeRect(p.x, p.y, w, HEAD), 4, C_RAISED, nil);
    for (NSInteger i = -1; i < (NSInteger)rows.count; i++) {
        CGFloat y = i < 0 ? p.y : p.y + HEAD + i * line, h = i < 0 ? HEAD : line, x = p.x + 10; NSUInteger j = 0;
        if (i >= 0 && [mine containsIndex:(NSUInteger)i]) { [C_RAISED setFill]; NSRectFillUsingOperation(NSMakeRect(p.x, y, w, h), NSCompositingOperationSourceOver); }
        for (NSArray *c in cols) {
            CGFloat cw = [c[1] doubleValue] * (w - 12) / total;
            if (i < 0) text(c[0], NSMakeRect(x, y + 7, cw - 6, 16), 11, NSFontWeightSemibold, C_MUTED, NSTextAlignmentLeft); else if (j < rows[(NSUInteger)i].count) [self cell:rows[(NSUInteger)i][j] in:NSMakeRect(x, y, cw, h)];
            x += cw; j++;
        }
        if (i >= 0) { [ROW_LINE setFill]; NSRectFillUsingOperation(NSMakeRect(p.x, y + h - 1, w, 1), NSCompositingOperationSourceOver); }
    }
    return HEAD + line * rows.count;
}
@end
