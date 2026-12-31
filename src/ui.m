// The editor window and the controls its pages share. It runs in the editor app; the engine it asks runs in the game (src/remote).
#import "ui/Draw.h"
#import "ui/Sheet.h"
#import "ui/Shell.h"
#include "photo.h"

// ---------------------------------------------------------------------------
// small helpers
// ---------------------------------------------------------------------------
NSFont *font(CGFloat s) { return [NSFont systemFontOfSize:s]; }
NSFont *boldf(CGFloat s) { return [NSFont systemFontOfSize:s weight:NSFontWeightSemibold]; }

NSTextField *label(NSView *v, NSString *text, NSRect r, NSFont *f, NSColor *c) {
    NSTextField *l = [NSTextField wrappingLabelWithString:text ?: @""];
    l.frame = r; l.font = f ?: font(13); l.textColor = c ?: C_INK;
    l.selectable = NO;
    [v addSubview:l]; return l;
}
NSTextField *note(NSView *v, NSString *text, NSRect r) { return label(v, text, r, font(11.5), C_MUTED); }
NSTextField *heading(NSView *v, NSString *text, NSRect r) { return label(v, text, r, boldf(14), nil); }

// Buttons: filled for the main action, outlined otherwise; dimmed while pressed.
@interface Pill : NSButton
@property(nonatomic) BOOL prominent;
@end
@implementation Pill
- (void)restyle {
    self.wantsLayer = YES; self.bordered = NO;
    theme_resolve(self, ^{ self.layer.backgroundColor = (self.prominent ? C_PRIMARY : C_CALLOUT).CGColor; self.layer.borderColor = C_HAIR.CGColor; });
    self.layer.borderWidth = self.prominent ? 0 : 1;
    self.layer.cornerRadius = 7;
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.alignment = NSTextAlignmentCenter;
    self.attributedTitle = [[NSAttributedString alloc] initWithString:self.title ?: @"" attributes:@{
        NSForegroundColorAttributeName: self.prominent ? NSColor.whiteColor : C_INK,
        NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
        NSParagraphStyleAttributeName: ps }];
    self.alphaValue = self.enabled ? 1 : 0.4;
}
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self restyle]; }
- (void)setEnabled:(BOOL)e { [super setEnabled:e]; self.alphaValue = e ? 1 : 0.4; }
- (void)mouseDown:(NSEvent *)e {
    if (self.enabled) self.alphaValue = 0.7;
    [super mouseDown:e];
    self.alphaValue = self.enabled ? 1 : 0.4;
}
@end

NSButton *check(NSView *v, NSString *title, NSRect r, id target, SEL action) {
    NSButton *b = [NSButton checkboxWithTitle:title target:target action:action];
    b.frame = r; b.font = font(13); [v addSubview:b]; return b;
}
NSButton *button(NSView *v, NSString *title, NSRect r, id target, SEL action) {
    Pill *b = [Pill buttonWithTitle:title target:target action:action];
    b.frame = r; [b restyle]; [v addSubview:b]; return b;
}
NSPopUpButton *popup(NSView *v, NSArray<NSString *> *items, NSRect r, id target, SEL action) {
    NSPopUpButton *p = [[MenuButton alloc] initWithFrame:r pullsDown:NO];
    [p addItemsWithTitles:items]; p.target = target; p.action = action; p.font = font(13);
    [v addSubview:p]; return p;
}
// A card.
NSView *tall_box(NSView *v, NSRect r) { NSView *c = box(v, r); c.superview.identifier = @"stretch"; return c; }
NSView *box(NSView *v, NSRect r) {
    NSBox *b = [[NSBox alloc] initWithFrame:r];
    b.boxType = NSBoxCustom; b.cornerRadius = ROUND; b.borderWidth = 1; b.borderColor = C_HAIR;
    b.fillColor = C_CARD; b.titlePosition = NSNoTitle;
    b.contentViewMargins = NSMakeSize(0, 0);
    [v addSubview:b]; return b.contentView;
}
NSButton *primary(NSButton *b) {
    if ([b isKindOfClass:Pill.class]) { ((Pill *)b).prominent = YES; [(Pill *)b restyle]; }
    else { b.bezelColor = C_PRIMARY; b.font = boldf(13); }
    return b;
}
// A switch on the right of a card row; keeps the NSButton-like state/enabled API.
NSSwitch *toggle(NSView *v, NSRect r, id target, SEL action) {
    NSSwitch *s = [[NSSwitch alloc] initWithFrame:r];
    s.target = target; s.action = action; [v addSubview:s]; return s;
}
NSString *S(const char *s) {   // a buffer cut mid-character by snprintf loses only that character
    NSString *r = [NSString stringWithUTF8String:s ?: ""]; if (r) return r;
    size_t n = strlen(s);
    for (int cut = 1; cut <= 3 && cut <= (int)n; cut++) { r = [[NSString alloc] initWithBytes:s length:n - cut encoding:NSUTF8StringEncoding]; if (r) return r; }
    return @"";
}
NSArray<NSString *> *age_items(int from, int to) {
    NSMutableArray *a = [NSMutableArray array]; for (int i = from; i <= to; i++) [a addObject:[NSString stringWithFormat:@"%d세", i]]; return a;
}
// Colour of a rating name in the history: 0 batting, 1 pitching, 2 defence, 3 running.
int rating_kind(int group) {
    switch (group) {
        case RG_BAT: case RG_BAT_POT: return 0;
        case RG_DEF: return 2;
        case RG_RUN: return 3;
        default: return 1;
    }
}
NSColor *kind_color(int kind) {
    switch (kind) {
        case 0: return C_SELECT;
        case 1: return C_BAD;
        case 2: return C_GOOD;
        default: return C_VIOLET;
    }
}
NSString *position_name(int pos) {
    static NSString *const names[] = { @"-", @"투수", @"포수", @"1루수", @"2루수", @"3루수", @"유격수", @"좌익수", @"중견수", @"우익수", @"지명타자" };
    return pos >= 0 && pos <= 10 ? names[pos] : @"-";
}

// ---------------------------------------------------------------------------
// table with string rows
// ---------------------------------------------------------------------------
@interface DbRow : NSTableRowView
@end
@implementation DbRow
- (void)drawSelectionInRect:(NSRect)r { [[C_SELECT colorWithAlphaComponent:0.14] setFill]; NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver); }
- (NSBackgroundStyle)interiorBackgroundStyle { return NSBackgroundStyleNormal; }
- (void)drawSeparatorInRect:(NSRect)r { [ROW_LINE setFill]; NSRectFill(NSMakeRect(0, NSMaxY(self.bounds) - 1, self.bounds.size.width, 1)); }
@end
// A drawn cell: rating badges ("62/58", coloured per ten points), a tinted tag, or a name with small tags after it.
typedef enum { CELL_RATING, CELL_TAG, CELL_NAME } CellKind;
@interface ChipCell : NSView
@property(nonatomic, copy) NSString *string;
@property(nonatomic) CellKind kind;
@property(nonatomic, strong) NSColor *color;
@property(nonatomic, copy) NSArray<NSArray *> *marks;
@end
@implementation ChipCell
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    CGFloat w = self.bounds.size.width, mid = self.bounds.size.height / 2, x = 0;
    if (self.kind == CELL_NAME) {   // the name first; a tag that does not fit beside it is left out
        CGFloat name = fmin(text_width(self.string, 13, NSFontWeightSemibold), w - 2);
        text(self.string, NSMakeRect(0, mid - 9, name + 2, 18), 13, NSFontWeightSemibold, self.color ?: C_INK, NSTextAlignmentLeft); x = name + 7;
        [[C_SELECT colorWithAlphaComponent:.5] setFill]; NSRectFillUsingOperation(NSMakeRect(0, mid + 9, name, 1), NSCompositingOperationSourceOver);
        for (NSArray *m in self.marks) { if (x + tag_width(m[0]) > w) continue; x += tag(m[0], x, mid, m[1], ROUNDED, w - x) + 4; }
        return;
    }
    if (self.kind == CELL_TAG) { if (self.string.length && ![self.string isEqual:@"-"]) tag(self.string, 0, mid, self.color ?: C_MUTED, ROUNDED, w); return; }
    NSRange par = [self.string rangeOfString:@" ("]; NSString *badges = par.location == NSNotFound ? self.string : [self.string substringToIndex:par.location];
    for (NSString *t in [badges componentsSeparatedByString:@"/"]) { if (t.intValue <= 0) continue; chip(t.intValue, x, mid - 9.5); x += CHIP_W + 4; }
    if (par.location != NSNotFound) text([self.string substringFromIndex:par.location + 1], NSMakeRect(x, mid - 7, w - x, 15), 10.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);   // potential
}
@end
// The rows' table: tells its owner which name the mouse is over.
@interface Table ()
- (void)remeasure;
@end
@interface PlayerTable : NSTableView
@property(nonatomic, readonly) bool sharing;   // the columns are getting their widths one after another
- (void)reshare;
@end
@implementation PlayerTable { NSTrackingArea *area; CGFloat given; NSUInteger counted; }
enum { LEAD = 6 };   // before the first column
- (NSRect)frameOfCellAtColumn:(NSInteger)c row:(NSInteger)r {
    NSRect f = [super frameOfCellAtColumn:c row:r]; f.origin.x += LEAD; if (c == self.numberOfColumns - 1) f.size.width -= LEAD; return f;
}
- (void)drawGridInClipRect:(NSRect)r {}   // each row draws its own line; the empty space below has none
- (void)tile { [super tile]; [self share]; }
- (void)share {   // the columns share the width in their built proportions; a table that scrolls sideways never makes them narrower than built
    NSScrollView *s = self.enclosingScrollView; Table *t = (Table *)self.delegate; if (_sharing || !s || !t.widths) return;
    CGFloat room = s.contentSize.width, sum = 0; NSUInteger n = 0;
    for (NSTableColumn *c in self.tableColumns) if (!c.hidden) { sum += t.widths[(NSUInteger)c.identifier.integerValue].doubleValue; n++; }
    if (sum <= 0 || (fabs(room - given) < 1 && n == counted)) return;
    CGFloat k = (room - n * self.intercellSpacing.width - LEAD) / sum; if (t.sideways) k = fmax(1, k); if (k <= 0) return;
    _sharing = true; given = room; counted = n; for (NSTableColumn *c in self.tableColumns) if (!c.hidden) c.width = floor(t.widths[(NSUInteger)c.identifier.integerValue].doubleValue * k); _sharing = false; [t remeasure];   // the rows are measured once, at the last widths
}
- (void)reshare { given = 0; [self share]; }
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty]; if (self.numberOfRows) return;
    NSRect r = self.visibleRect; text(((Table *)self.delegate).empty, NSMakeRect(r.origin.x + 8, r.origin.y + fmin(40, r.size.height / 3), r.size.width - 16, 18), TEXT, NSFontWeightRegular, C_MUTED, NSTextAlignmentCenter);
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas]; if (area) [self removeTrackingArea:area];
    area = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:area];
}
- (void)mouseMoved:(NSEvent *)e {
    Table *t = (Table *)self.delegate; NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSInteger row = [self rowAtPoint:p], col = [self columnAtPoint:p]; int id = 0; bool name = false;
    if (row >= 0 && col >= 0 && self.tableColumns[(NSUInteger)col].identifier.integerValue == t.nameColumn) { id = [t playerAt:[t dataRow:row]]; name = id || t.onName; }
    [(name ? NSCursor.pointingHandCursor : NSCursor.arrowCursor) set];
    if (!id) { hover_wait(0, NSZeroRect, nil); return; }
    NSRect r = NSIntersectionRect([self frameOfCellAtColumn:col row:row], self.visibleRect);
    hover_wait(id, [self.window convertRectToScreen:[self convertRect:r toView:nil]], self.window);
}
- (void)mouseExited:(NSEvent *)e { hover_wait(0, NSZeroRect, nil); }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; CALayer *frame = self.enclosingScrollView.layer; theme_resolve(self, ^{ frame.borderColor = C_HAIR.CGColor; }); }
- (void)scrollWheel:(NSEvent *)e { hover_close(); [super scrollWheel:e]; }
@end

@implementation Table
+ (instancetype)tableIn:(NSView *)v frame:(NSRect)r columns:(NSArray<NSArray *> *)cols {
    Table *t = [Table new];
    t.scroll = [[NSScrollView alloc] initWithFrame:r];
    t.scroll.hasVerticalScroller = YES; t.scroll.borderType = NSNoBorder; t.scroll.autohidesScrollers = YES;
    bool inside = [v.superview isKindOfClass:NSBox.class];   // on a card already: no frame of its own
    t.scroll.wantsLayer = YES; t.scroll.layer.cornerRadius = inside ? 4 : ROUND; t.scroll.layer.masksToBounds = YES;
    t.scroll.layer.borderWidth = inside ? 0 : 1; t.empty = @"보여 줄 내용이 없어요";
    t.view = [[PlayerTable alloc] initWithFrame:NSMakeRect(0, 0, r.size.width, r.size.height)];
    t.view.usesAlternatingRowBackgroundColors = NO; t.view.rowHeight = 30; t.view.allowsEmptySelection = YES;
    t.view.style = NSTableViewStyleFullWidth; t.view.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing; t.view.gridStyleMask = NSTableViewSolidHorizontalGridLineMask;
    t.view.gridColor = ROW_LINE; t.view.headerView = [[HeadView alloc] initWithFrame:NSMakeRect(0, 0, r.size.width, 30)]; t.view.intercellSpacing = NSMakeSize(8, 0); t.view.backgroundColor = C_CARD;
    for (NSUInteger i = 0; i < cols.count; i++) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"%lu", (unsigned long)i]];
        c.title = cols[i][0]; c.width = [cols[i][1] doubleValue]; c.minWidth = 20;
        c.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:c.identifier ascending:YES];   // click to sort, again to flip
        [t.view addTableColumn:c];
    }
    NSMutableArray *widths = [NSMutableArray array]; for (NSArray *c in cols) [widths addObject:c[1]];
    t.widths = widths; t.view.dataSource = t; t.view.delegate = t; t.rows = @[];
    t.view.target = t; t.view.action = @selector(clicked:);
    t.scroll.documentView = t.view; [t.view viewDidChangeEffectiveAppearance];
    [v addSubview:t.scroll];
    return t;
}
- (void)setSideways:(BOOL)w { _sideways = w; self.scroll.hasHorizontalScroller = w; [(PlayerTable *)self.view reshare]; }
- (void)setWraps:(BOOL)w {
    _wraps = w; self.scroll.hasHorizontalScroller = NO;
}
enum { WRAP_PAD = 3, WRAP_SLACK = 4 };   // above and below the text of a wrapping table; what drawing needs beyond the measured height to keep its last line
static NSTextField *wrapping_cell(void) { NSTextField *f = [NSTextField wrappingLabelWithString:@""]; f.identifier = @"cell"; f.font = font(13); f.selectable = NO; return f; }
- (CGFloat)tableView:(NSTableView *)tv heightOfRow:(NSInteger)shown {
    NSInteger at = [self dataRow:shown]; CGFloat h = 0; if (!self.wraps || at < 0) return tv.rowHeight;
    static NSTextField *ruler; if (!ruler) ruler = wrapping_cell();
    for (NSTableColumn *c in tv.tableColumns) {
        NSUInteger i = (NSUInteger)c.identifier.integerValue; if (c.hidden || i >= self.rows[(NSUInteger)at].count) continue;
        ruler.stringValue = self.rows[(NSUInteger)at][i]; h = fmax(h, ceil([ruler.cell cellSizeForBounds:NSMakeRect(0, 0, c.width, 1e4)].height) + WRAP_SLACK + 2 * WRAP_PAD);
    }
    return h;
}
- (void)tableViewColumnDidResize:(NSNotification *)n { if (!((PlayerTable *)self.view).sharing) [self remeasure]; }
- (void)remeasure {   // other widths, other line breaks
    if (!self.wraps || !self.rows.count) return;
    [NSAnimationContext beginGrouping]; NSAnimationContext.currentContext.duration = 0;
    [self.view noteHeightOfRowsWithIndexesChanged:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.rows.count)]];
    [NSAnimationContext endGrouping];
}
- (void)resort {
    NSUInteger n = self.rows.count; NSMutableArray *o = [NSMutableArray arrayWithCapacity:n];
    for (NSUInteger i = 0; i < n; i++) [o addObject:@(i)];
    NSSortDescriptor *d = self.view.sortDescriptors.firstObject;
    if (d) {
        NSUInteger c = d.key.integerValue; BOOL up = d.ascending; NSArray *rows = self.rows;
        [o sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSNumber *x, NSNumber *y) {
            NSArray *a = rows[x.unsignedIntegerValue], *b = rows[y.unsignedIntegerValue];
            const char *p = c < a.count ? [a[c] UTF8String] : "", *q = c < b.count ? [b[c] UTF8String] : "";
            int r = cell_compare(p ?: "", q ?: "", up);
            return r < 0 ? NSOrderedAscending : r > 0 ? NSOrderedDescending : NSOrderedSame;
        }];
    }
    _order = o;
}
- (NSInteger)dataRow:(NSInteger)shown { return shown >= 0 && shown < (NSInteger)self.order.count ? self.order[shown].integerValue : -1; }
- (NSInteger)selectedIndex { return [self dataRow:self.view.selectedRow]; }
- (void)selectIndex:(NSInteger)i {
    NSUInteger shown = [self.order indexOfObject:@(i)]; if (shown == NSNotFound) return;
    [self.view selectRowIndexes:[NSIndexSet indexSetWithIndex:shown] byExtendingSelection:NO];
    [self.view scrollRowToVisible:(NSInteger)shown];
}
- (void)setRows:(NSArray<NSArray<NSString *> *> *)rows { _rows = rows ?: @[]; [self resort]; [self.view reloadData]; }
- (void)tableView:(NSTableView *)tv sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)old {
    NSInteger keep = self.selectedIndex;
    [self resort]; [tv reloadData];
    if (keep >= 0) [self selectIndex:keep]; else [tv deselectAll:nil];
}
- (int)playerAt:(NSInteger)i { return i >= 0 && i < (NSInteger)self.ids.count && i < (NSInteger)self.rows.count ? self.ids[(NSUInteger)i].intValue : 0; }
- (void)clicked:(NSTableView *)tv {   // a name opens his profile; its arrows walk the list in the order shown
    if (tv.clickedColumn < 0 || tv.tableColumns[(NSUInteger)tv.clickedColumn].identifier.integerValue != self.nameColumn) return;
    if (self.onName && !self.ids) { NSInteger i = [self dataRow:tv.clickedRow]; if (i >= 0) self.onName(i); return; }
    int id = [self playerAt:[self dataRow:tv.clickedRow]]; if (!id) return;
    NSMutableArray *ids = [NSMutableArray array]; NSInteger at = 0;
    for (NSInteger i = 0; i < (NSInteger)self.order.count; i++) {
        int k = [self playerAt:[self dataRow:i]]; if (!k) continue;
        if (i == tv.clickedRow) at = (NSInteger)ids.count;
        [ids addObject:@(k)];
    }
    hover_close(); profile_show(ids, at);
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv { return self.rows.count; }
- (NSView *)tableView:(NSTableView *)tv viewForTableColumn:(NSTableColumn *)col row:(NSInteger)shown {
    NSNumber *column = @(col.identifier.integerValue);
    NSInteger at = [self dataRow:shown]; bool name = column.integerValue == self.nameColumn && (self.onName || [self playerAt:at]);
    if (name || [self.badges containsObject:column] || [self.labels containsObject:column]) {
        ChipCell *c = [tv makeViewWithIdentifier:@"chip" owner:self];
        if (!c) { c = [ChipCell new]; c.identifier = @"chip"; }
        NSArray *r = at < 0 ? @[] : self.rows[(NSUInteger)at];
        c.kind = name ? CELL_NAME : [self.badges containsObject:column] ? CELL_RATING : CELL_TAG; c.string = column.unsignedIntegerValue < r.count ? r[column.unsignedIntegerValue] : @"";
        c.color = at >= 0 && at < (NSInteger)self.colors.count ? self.colors[(NSUInteger)at][column] : nil;
        c.marks = name && at < (NSInteger)self.marks.count ? self.marks[(NSUInteger)at] : nil;
        c.needsDisplay = YES; return c;
    }
    NSTextField *f = [tv makeViewWithIdentifier:@"line" owner:self].subviews.firstObject;   // in the middle of its row, as the drawn cells are
    if (!f && self.wraps) f = wrapping_cell();
    if (!f) { f = [NSTextField labelWithString:@""]; f.identifier = @"cell"; f.font = font(13); f.lineBreakMode = NSLineBreakByTruncatingTail; }
    NSInteger row = [self dataRow:shown]; if (row < 0) return nil;
    NSArray *r = self.rows[row]; NSUInteger i = col.identifier.integerValue;
    f.stringValue = i < r.count ? r[i] : @"";
    NSColor *c = row < (NSInteger)self.colors.count ? self.colors[row][@(i)] : nil;
    f.textColor = c ?: C_INK;
    NSView *line = f.superview ?: [NSView new];
    if (!f.superview) {
        line.identifier = @"line"; line.frame = NSMakeRect(0, 0, 100, 30); f.frame = NSMakeRect(0, 6, 100, 18);
        f.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin; [line addSubview:f];
        if (self.wraps) { f.frame = NSMakeRect(0, WRAP_PAD, 100, 30 - 2 * WRAP_PAD); f.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; }
    }
    return line;
}
- (NSTableRowView *)tableView:(NSTableView *)tv rowViewForRow:(NSInteger)row { return [DbRow new]; }
- (void)tableViewSelectionDidChange:(NSNotification *)n { if (self.onSelect) self.onSelect(self.selectedIndex); }
- (id)selectedTag { NSInteger r = self.selectedIndex; return r >= 0 && r < (NSInteger)self.tags.count ? self.tags[r] : nil; }
@end

// ---------------------------------------------------------------------------
// growth rule editor (used for players and the team)
// ---------------------------------------------------------------------------
@implementation RuleEditor
+ (instancetype)editorIn:(NSView *)v top:(CGFloat)y width:(CGFloat)w {
    RuleEditor *e = [RuleEditor new];
    bool wide = w >= 700; CGFloat x = wide ? w / 2 : 16, t = wide ? y - 26 : y - 96, half = wide ? 0 : w / 2, line = wide ? 34 : 26;   // on a wide card the checks stand beside the ages
    e.enabled = check(v, @"이 규칙 사용", NSMakeRect(16, y - 26, 120, 22), e, @selector(changed:));
    e.enabled.font = boldf(13);
    label(v, @"적용 나이", NSMakeRect(16, y - 60, 68, 20), font(13), nil);
    e.from = popup(v, age_items(14, 50), NSMakeRect(96, y - 64, 90, 26), nil, nil);
    label(v, @"~", NSMakeRect(192, y - 60, 14, 20), font(13), nil);
    e.to = popup(v, age_items(14, 50), NSMakeRect(208, y - 64, 90, 26), nil, nil);
    e.noDrop = check(v, @"현재 능력치 하락 줄이기", NSMakeRect(x, t, 168, 22), nil, nil);
    e.cut = popup(v, @[@"25%", @"50%", @"75%", @"전부 막기"], NSMakeRect(x + 170, t - 3, 88, 26), nil, nil);
    if (wide) t -= line;
    e.noPot = check(v, @"잠재력 하락 방지", NSMakeRect(wide ? x : 282, t, 160, 22), nil, nil); t -= line;
    e.def = check(v, @"수비 능력치 하락 방지", NSMakeRect(x, t, 180, 22), nil, nil); if (wide) t -= line;
    e.run = check(v, @"주루 능력치 하락 방지", NSMakeRect(x + half, t, 180, 22), nil, nil); t -= line;
    e.injury = check(v, @"새 부상 막기", NSMakeRect(x, t, 180, 22), nil, nil);
    CGFloat g = wide ? y - 98 : y - 182;
    label(v, @"최소 성장", NSMakeRect(16, g, 68, 20), font(13), nil);
    e.gain = popup(v, @[@"끔", @"+1", @"+2", @"+3", @"+4", @"+5"], NSMakeRect(96, g - 4, 90, 26), nil, nil);
    e.raise = check(v, @"필요하면 잠재력도 올리기", NSMakeRect(196, g, 190, 22), nil, nil);
    note(v, @"최소 성장은 성장 처리 한 번마다 타격·투구·구종 능력치에 더해지는 내부 수치예요. 없는 구종은 만들지 않고, 600에서 멈춰요.",
         NSMakeRect(16, g - 40, wide ? w / 2 - 40 : w - 24, 32));
    for (NSButton *b in [e options]) { b.target = e; b.action = @selector(optionChanged:); }
    [e set:(GrowthRule){ 0, 14, 50, .drop_cut = 50 }];
    return e;
}
- (NSArray<NSButton *> *)options { return @[self.noDrop, self.noPot, self.def, self.run, self.injury, self.raise]; }
// A "check everything" box next to "이 규칙 사용" (team editor).
- (void)addSelectAllAt:(NSRect)r in:(NSView *)v {
    self.all = check(v, @"옵션 모두 체크", r, self, @selector(allChanged:));
    self.all.allowsMixedState = YES;
    [self syncAll]; [self refreshEnabled];
}
- (void)allChanged:(id)s {
    if (self.all.state == NSControlStateValueMixed) self.all.state = NSControlStateValueOn;
    for (NSButton *b in [self options]) b.state = self.all.state;
}
- (void)optionChanged:(id)s { [self syncAll]; }
- (void)syncAll {
    if (!self.all) return;
    int on = 0; for (NSButton *b in [self options]) on += b.state == NSControlStateValueOn;
    self.all.state = on == 0 ? NSControlStateValueOff : on == (int)[self options].count ? NSControlStateValueOn : NSControlStateValueMixed;
}
- (void)changed:(id)s { [self refreshEnabled]; }
- (void)refreshEnabled {
    BOOL on = self.enabled.state == NSControlStateValueOn;
    for (NSControl *c in @[self.from, self.to, self.cut, self.noDrop, self.noPot, self.def, self.run, self.injury, self.gain, self.raise]) c.enabled = on;
    self.all.enabled = on;
}
- (void)set:(GrowthRule)r {
    self.enabled.state = r.enabled; [self.from selectItemAtIndex:r.start_age - 14]; [self.to selectItemAtIndex:r.end_age - 14];
    self.noDrop.state = r.no_drop; self.noPot.state = r.no_pot_drop; self.def.state = r.protect_def; self.run.state = r.protect_run;
    self.injury.state = r.no_injury; [self.gain selectItemAtIndex:r.min_gain]; self.raise.state = r.raise_pot;
    int cut = r.drop_cut > 0 ? r.drop_cut : 100; [self.cut selectItemAtIndex:cut <= 25 ? 0 : cut <= 50 ? 1 : cut <= 75 ? 2 : 3];
    [self syncAll]; [self refreshEnabled];
}
- (GrowthRule)get {
    GrowthRule r = { (int)self.enabled.state, (int)self.from.indexOfSelectedItem + 14, (int)self.to.indexOfSelectedItem + 14,
                     (int)self.noDrop.state, (int)self.noPot.state, (int)self.def.state, (int)self.run.state,
                     (int)self.gain.indexOfSelectedItem, (int)self.raise.state, (int)self.injury.state,
                     (int)(self.cut.indexOfSelectedItem + 1) * 25 };
    if (r.end_age < r.start_age) { int t = r.end_age; r.end_age = r.start_age; r.start_age = t; }
    return r;
}
@end

// ---------------------------------------------------------------------------
// player rows
// ---------------------------------------------------------------------------

// Which players a list shows. Major = on my team's own roster, minor = my affiliates.

NSArray<NSValue *> *collect_players(Scope scope, NSString *query, NSSet<NSNumber *> *include_ids) {
    enum { ROWS_MAX = 3000 };
    static PlayerRow rows[ROWS_MAX]; int ids[ROWS_MAX], n = 0;
    for (NSNumber *x in include_ids) if (n < ROWS_MAX) ids[n++] = x.intValue;
    n = lookup_players(scope, ids, n, rows, ROWS_MAX);
    NSMutableArray *out = [NSMutableArray array];
    for (int i = 0; i < n; i++) {
        PlayerRow *r = &rows[i];
        if (query.length && ![S(r->name) localizedCaseInsensitiveContainsString:query] && ![[@(r->id) stringValue] isEqualToString:query]) continue;
        [out addObject:[NSValue valueWithBytes:r objCType:@encode(PlayerRow)]];
    }
    [out sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
        PlayerRow x, y; [a getValue:&x]; [b getValue:&y];
        return [S(x.name) localizedStandardCompare:S(y.name)];
    }];
    return out;
}
NSString *team_short(int team) { char out[96]; return club_nick(team, out, sizeof out) ? S(out) : team_label(team); }
NSString *team_label(int team) { char t[160]; return g_team_name(team, t, sizeof t) ? S(t) : @"-"; }

// ---------------------------------------------------------------------------
// the window
// ---------------------------------------------------------------------------

static Editor *editor;
enum { PAGE_W = 890, PAGE_H = 570, MIN_W = SIDE + 1044, MIN_H = PAGE_H + BAR_H + TABS_H + ABOUT_H + STRIP_H + 6, WANT_W = 1380, WANT_H = 860 };
static CGFloat ui_scale = 1.1, zoom = 1;   // canvas points to screen points; smaller when the smallest window would not fit the screen

static NSString *editor_title(LeagueEditor league) {
    if (league == LEAGUE_EDITOR_MLB) return @"OOTP 27 MLB 에디터";
    if (league == LEAGUE_EDITOR_KBO) return @"OOTP 27 KBO 에디터";
    return @"OOTP Studio";
}

// ---- resizable window ------------------------------------------------------
// Pages are laid out once at a fixed size. When the window grows, each container maps its children's
// built frames: along each axis the "stretch band" is where the tall (or, across, all) scrolling areas
// overlap - or, when they do not overlap (stacked tables), the span they cover together. Inside the band
// positions stretch in proportion; above / right of it they move by the growth; below / left they stay.
// Scrolling areas stretch their size; other controls keep theirs (wide text stretches across).
static NSMapTable<NSView *, NSValue *> *built_frames;   // view -> frame as built
static void remember_frames(NSView *v) {
    if (!built_frames) built_frames = [NSMapTable weakToStrongObjectsMapTable];
    for (NSView *c in v.subviews) {
        [built_frames setObject:[NSValue valueWithRect:c.frame] forKey:c];
        if ([c isKindOfClass:NSBox.class]) { NSView *cv = ((NSBox *)c).contentView; [built_frames setObject:[NSValue valueWithRect:cv.frame] forKey:cv]; remember_frames(cv); }
        else if (![c isKindOfClass:NSScrollView.class] && ![c isKindOfClass:NSControl.class] && ![c isKindOfClass:NSTabView.class]) remember_frames(c);
    }
}
static bool tall_view(NSView *c, NSRect f) {
    if ([c isKindOfClass:NSScrollView.class]) return f.size.height >= 60 || [c.identifier isEqual:@"stretch"];
    if ([c isKindOfClass:NSBox.class]) { if ([c.identifier isEqual:@"stretch"]) return true; c = ((NSBox *)c).contentView; }
    if ([c isKindOfClass:NSControl.class]) return false;
    for (NSView *d in c.subviews) { NSValue *b = [built_frames objectForKey:d]; if (b && tall_view(d, b.rectValue)) return true; }
    return false;
}
typedef struct { CGFloat lo, hi, grow; } Band;
static CGFloat band_map(Band b, CGFloat x) {
    if (b.hi <= b.lo || x <= b.lo) return x;
    if (x >= b.hi) return x + b.grow;
    return b.lo + (x - b.lo) * (b.hi - b.lo + b.grow) / (b.hi - b.lo);
}
static Band band_of(CGFloat *lo, CGFloat *hi, int n, CGFloat grow) {
    Band in = { -1e9, 1e9, grow }, all = { 1e9, -1e9, grow };
    for (int i = 0; i < n; i++) { in.lo = fmax(in.lo, lo[i]); in.hi = fmin(in.hi, hi[i]); all.lo = fmin(all.lo, lo[i]); all.hi = fmax(all.hi, hi[i]); }
    if (!n) return (Band){ 0, 0, grow };
    return in.hi - in.lo >= 40 ? in : all;
}
// Small controls standing side by side in a row keep their distances and move as one: with the left edge, the right edge, or where the first of them goes.
static void keep_rows(NSView *v, NSSize built, CGFloat dx) {
    enum { NEAR = 13, EDGE = 40, ROW = 7 };
    NSMutableArray<NSView *> *row = [NSMutableArray array];
    for (NSView *c in v.subviews) { NSValue *b = [built_frames objectForKey:c]; if (b && b.rectValue.size.width < 300 && ([c isKindOfClass:NSControl.class] || [c isKindOfClass:Choice.class]) && ![c isKindOfClass:NSScroller.class]) [row addObject:c]; }
    NSRect (^at)(NSView *) = ^(NSView *c) { return [built_frames objectForKey:c].rectValue; };
    [row sortUsingComparator:^NSComparisonResult(NSView *a, NSView *b) { return NSMinX(at(a)) < NSMinX(at(b)) ? NSOrderedAscending : NSOrderedDescending; }];
    while (row.count) {
        NSMutableArray<NSView *> *run = [NSMutableArray arrayWithObject:row[0]]; [row removeObjectAtIndex:0];
        for (NSUInteger i = 0; i < row.count; i++) {
            NSRect a = at(run.lastObject), b = at(row[i]);
            if (fabs(NSMidY(a) - NSMidY(b)) <= ROW && NSMinX(b) >= NSMaxX(a) - 2 && NSMinX(b) - NSMaxX(a) <= NEAR) { [run addObject:row[i]]; [row removeObjectAtIndex:i--]; }
        }
        CGFloat lo = NSMinX(at(run[0])), hi = NSMaxX(at(run.lastObject));
        CGFloat move = lo <= EDGE ? 0 : hi >= built.width - EDGE ? dx : NSMinX(run[0].frame) - lo;
        for (NSView *c in run) { NSRect f = c.frame, b = at(c); f.origin.x = b.origin.x + move; if (!NSEqualRects(c.frame, f)) c.frame = f; }
    }
}
static void stretch_layout(NSView *v, NSSize built) {
    NSSize now = v.bounds.size; CGFloat dx = now.width - built.width, dy = now.height - built.height;
    NSArray<NSView *> *kids = v.subviews; int n = 0;
    CGFloat ylo[64], yhi[64], xlo[64], xhi[64];
    for (NSView *c in kids) {
        NSValue *b = [built_frames objectForKey:c]; if (!b || n >= 64) continue;
        NSRect f = b.rectValue; if (!tall_view(c, f)) continue;
        ylo[n] = NSMinY(f); yhi[n] = NSMaxY(f); xlo[n] = NSMinX(f); xhi[n] = NSMaxX(f); n++;
    }
    Band by = band_of(ylo, yhi, n, dy), bx = band_of(xlo, xhi, n, dx);
    bool open = !n && built.width >= 800;   // nothing to stretch: everything keeps to the top, and a page as wide as this opens in its middle
    if (!n) by = (Band){ 0, 0, dy };
    if (open) bx = (Band){ built.width * .55, built.width * .8, dx };
    for (NSView *c in kids) {
        NSValue *b = [built_frames objectForKey:c]; if (!b) continue;
        NSRect f = b.rectValue, g = f; bool tall = tall_view(c, f);
        if (!n) g.origin.y = NSMinY(f) + (NSMaxY(f) < 50 && [v.superview.identifier isEqual:@"stretch"] ? 0 : dy);   // the buttons at the foot of a card stay there
        else if (tall) { g.origin.y = band_map(by, NSMinY(f)); g.size.height = band_map(by, NSMaxY(f)) - g.origin.y; }
        else g.origin.y = band_map(by, NSMaxY(f)) - f.size.height;   // keep its top where the band puts it
        if (!n && f.size.width >= 200 && [c isKindOfClass:NSTextField.class] && [v.superview.identifier isEqual:@"stretch"]) g.size.width += dx;
        if (n || open) {
            g.origin.x = band_map(bx, NSMinX(f));
            if (tall || f.size.width >= ([c isKindOfClass:NSBox.class] ? 200 : 300)) g.size.width = band_map(bx, NSMaxX(f)) - g.origin.x;
        }
        if (!NSEqualRects(c.frame, g)) c.frame = g;
        if ([c isKindOfClass:NSBox.class]) {
            NSView *cv = ((NSBox *)c).contentView; NSValue *cb = [built_frames objectForKey:cv];
            if (cb) stretch_layout(cv, cb.rectValue.size);
        } else if (![c isKindOfClass:NSScrollView.class] && ![c isKindOfClass:NSControl.class] && ![c isKindOfClass:NSTabView.class])
            stretch_layout(c, f.size);
    }
    if (n || open || [v.superview.identifier isEqual:@"stretch"]) keep_rows(v, built, dx);
}
// A page: lays its children out again from their built frames whenever it is resized.
@interface PageView : NSView
@end
@implementation PageView
- (void)resizeSubviewsWithOldSize:(NSSize)old { if ([built_frames objectForKey:self.subviews.firstObject]) stretch_layout(self, NSMakeSize(PAGE_W, PAGE_H)); }
@end

void rebuild_frame(NSView *v, NSRect f) {   // as if the page had been built with v there
    [built_frames setObject:[NSValue valueWithRect:f] forKey:v]; NSView *p = v; while (p && ![p isKindOfClass:PageView.class]) p = p.superview;
    v.frame = f; [p resizeSubviewsWithOldSize:p.bounds.size];
}

@implementation Canvas
- (void)setPanel:(NSRect)r { _panel = r; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirty { [C_PAGE setFill]; NSRectFill(dirty); if (self.panel.size.width > 0) { [C_SIDEBAR setFill]; NSRectFill(self.panel); [C_HAIR setFill]; NSRectFill(NSMakeRect(self.panel.origin.x, self.panel.origin.y, self.panel.size.width, 1)); } }
@end

@implementation Editor
- (instancetype)initWithLeague:(LeagueEditor)league db:(const void *)db team:(int)team save:(NSString *)save {
    if (!(self = [super init])) return nil;
    self.openPages = shell_pages(league);
    self.leagueEditor = league;
    self.saveDb = db; self.saveTeam = team; self.saveName = save;
    NSSize room = NSScreen.mainScreen ? NSScreen.mainScreen.visibleFrame.size : NSMakeSize(1440, 900);
    ui_scale = zoom * fmin(1.1, fmin(room.width / MIN_W, room.height / MIN_H));
    NSRect f = NSMakeRect(0, 0, round(fmin(WANT_W * ui_scale, room.width)), round(fmin(WANT_H * ui_scale, room.height)));
    self.window = [[NSWindow alloc] initWithContentRect:f
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                                                        NSWindowStyleMaskFullSizeContentView | NSWindowStyleMaskResizable
                                                backing:NSBackingStoreBuffered defer:NO];
    self.window.title = editor_title(league); self.window.backgroundColor = C_PAGE;
    self.window.titlebarAppearsTransparent = YES; self.window.titleVisibility = NSWindowTitleHidden;
    self.window.releasedWhenClosed = NO; self.window.delegate = self;
    // Laid out on a canvas of W x H points that the window shows at ui_scale.
    NSView *root = [[Canvas alloc] initWithFrame:f]; [root setBoundsSize:NSMakeSize(f.size.width / ui_scale, f.size.height / ui_scale)];
    self.window.contentView = root;
    self.tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, PAGE_W, PAGE_H)];
    self.tabs.tabViewType = NSNoTabsNoBorder; self.tabs.delegate = self;
    [root addSubview:self.tabs];
    [self buildShellIn:root];
    [self buildLists]; [self buildLeague]; [self buildCompare]; [self buildSheets]; [self buildNews]; [self buildHub];
    [self buildStatus]; [self buildPlayers]; [self buildTeam]; [self buildContracts]; [self buildHistory]; [self buildRoles];
    if (league == LEAGUE_EDITOR_MLB) { [self buildTrades]; [self buildStopgap]; [self buildRoster]; }
    if (league != LEAGUE_EDITOR_GENERAL) { [self buildStove]; [self buildHome]; [self buildCamp]; }
    for (NSTabViewItem *it in self.tabs.tabViewItems) remember_frames(it.view);   // pages as built; the window never goes below that size
    [self openPage:!db ? @"상태" : @"1군 로스터"];
    self.window.contentMinSize = NSMakeSize(round(MIN_W * ui_scale / fmax(1, zoom)), round(MIN_H * ui_scale / fmax(1, zoom)));
    [self.window center]; [self restoreLayout];
    self.ready = YES; [self syncTabs];
    return self;
}
- (void)windowDidResize:(NSNotification *)n {
    NSView *root = self.window.contentView; NSSize size = root.frame.size;
    [root setBoundsSize:NSMakeSize(size.width / ui_scale, size.height / ui_scale)]; [root setBoundsOrigin:NSZeroPoint];
    [self layoutShell:root.bounds.size]; hover_close();
}
- (void)zoomBy:(CGFloat)k {
    ui_scale *= k / zoom; zoom = k; [self windowDidResize:nil];
}
- (void)windowWillClose:(NSNotification *)n { hover_close(); }

- (NSView *)tab:(NSString *)title {
    NSTabViewItem *it = [[NSTabViewItem alloc] initWithIdentifier:title];
    it.label = title; NSView *v = [[PageView alloc] initWithFrame:NSMakeRect(0, 0, PAGE_W, PAGE_H)];
    it.view = v; [self.tabs addTabViewItem:it]; return v;
}

NSString *money_m(long long v) { return [NSString stringWithFormat:@"%@", @(money_text(v, v % 10000 && llabs(v) < 1000000 ? 3 : 2))]; }
// ---- tab switching / refresh ---------------------------------------------------------------
- (void)tabView:(NSTabView *)tv didSelectTabViewItem:(NSTabViewItem *)item { if (!self.ready) return; hover_close(); [self syncTabs]; [self refreshTab]; }

- (void)refreshTab {
    NSString *t = self.tabs.selectedTabViewItem.identifier;
    if (!t) return;
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    [self refreshPage:t];
    double sec = CFAbsoluteTimeGetCurrent() - t0;
    if (sec >= 0.05) ed_log("ui", "%s 계산 %.2f초", t.UTF8String, sec);
}
- (void)refreshPage:(NSString *)t {
    if (self.lists[t]) [self refreshList:t];
    else if ([t isEqual:@"순위"] || [t isEqual:@"경기·일정"] || [t isEqual:@"기록 리더"]) [self refreshLeague:t];
    else if ([t isEqual:@"선수 비교"] || [t isEqual:@"스카우팅 리포트"]) [self refreshCompare:t];
    else if (self.sheets[t]) [self.sheets[t] load];
    else if ([@[@"타순", @"투수진", @"마이너 관제", @"직원 교체", @"40인 가드", @"어워드 레이스", @"마일스톤"] containsObject:t]) [self refreshHub:t];
    else if ([t isEqual:@"뉴스"]) [self refreshNews];
    else if ([t isEqual:@"상태"]) [self refreshStatus];
    else if ([t isEqual:@"선수 성장"]) { [self reloadPlayers]; }
    else if ([t isEqual:@"팀 규칙"]) [self refreshTeam];
    else if ([t isEqual:@"계약·육성"]) [self refreshContracts];
    else if ([t isEqual:@"성장 기록"]) { [self reloadHistoryPlayers]; [self reloadHistory]; }
    else if ([t isEqual:@"역할 추천"]) [self refreshRoles];
    else if ([t isEqual:@"트레이드"]) [self refreshTrades];
    else if ([t isEqual:@"스토브리그"]) [self refreshStove];
    else if ([t isEqual:@"육성캠프"]) [self refreshCamp:NO];
    else if ([t isEqual:@"단기 보강"]) [self refreshStopgap:nil];
    else if ([t isEqual:@"프랜차이즈"]) [self refreshHome:nil];
    else if ([t isEqual:@"로스터 관리"]) [self refreshRoster:nil];
}

- (void)show:(NSString *)tab {
    [self refreshShell];
    NSString *was = self.tabs.selectedTabViewItem.identifier;
    if (tab) [self.tabs selectTabViewItemWithIdentifier:tab];
    if (!tab || [tab isEqual:was]) [self refreshTab];   // a different tab already refreshed when it was selected
    [NSApp activateIgnoringOtherApps:YES];
    [self.window makeKeyAndOrderFront:nil];
}
@end

// ---------------------------------------------------------------------------
// entry points
// ---------------------------------------------------------------------------
bool (*ui_cut)(void);
static void read_rules(void) {   // anew from the save: a season may bring other rules, and with them other pages and other money
    LeagueRules now, before; if (!league_rules(&now, &before)) { if (ui_cut && ui_cut()) return; now = before = (LeagueRules){ 0 }; }
    shell_rules = now; shell_rules_before = before; money_small = now.small_money;
}
static bool ensure_editor(void) {
    const void *db = g_solo_db();
    if (editor && ui_cut && ui_cut()) return false;   // no answer is not "no save": the window stays as it is
    int team = db ? g_my_team() : 0;
    NSString *save = db ? S(g_save_raw()) : @"";
    LeagueEditor league = db ? g_league_editor() : LEAGUE_EDITOR_GENERAL;
    bool small = money_small; read_rules();
    if (editor && ui_cut && ui_cut()) return false;
    if (editor && small == money_small && editor.openPages == shell_pages(league) && editor.saveDb == db && editor.saveTeam == team &&
        editor.leagueEditor == league && [editor.saveName isEqual:save]) return false;
    bool visible = editor.window.visible;
    NSPoint origin = visible ? editor.window.frame.origin : NSZeroPoint;
    [editor.window orderOut:nil];
    editor = [[Editor alloc] initWithLeague:league db:db team:team save:save];
    if (visible) [editor.window setFrameOrigin:origin];
    return true;
}

NSString *game_folder(void) { return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27"]; }
static void rules_sample(bool small) {   // for the snapshot: a league that pays thousands, or nothing read
    shell_rules = shell_rules_before = (LeagueRules){ 0 }; money_small = small; if (!small) return;
    LeagueRules r = { .season = 1946, .small_money = true };
    static const struct { RuleId id; int v; } some[] = { { RULE_GAMES, 154 }, { RULE_ACTIVE, 25 }, { RULE_FORTY, 40 }, { RULE_EXPANDED, 40 }, { RULE_RULE5, 1 }, { RULE_OPTIONS, 1 }, { RULE_RESERVE, 1 }, { RULE_LEAST_PAY, 5000 }, { RULE_AVERAGE_PAY, 12000 },
        { RULE_STAR_PAY, 42800 }, { RULE_TRADES, 1 }, { RULE_WAIVERS, 3 }, { RULE_DFA, 10 }, { RULE_IL_HITTERS, 15 }, { RULE_IL_PITCHERS, 15 }, { RULE_IL_LONG, 60 }, { RULE_DRAFT, 1 }, { RULE_ROUNDS, 168 }, { RULE_LONGEST, 15 } };
    for (size_t i = 0; i < sizeof some / sizeof *some; i++) r.value[some[i].id] = some[i].v;
    shell_rules = shell_rules_before = r; shell_rules_before.season = 1945; shell_rules_before.value[RULE_LEAST_PAY] = 4500; shell_rules_before.value[RULE_AVERAGE_PAY] = 11200;
}
static void snap(NSWindow *w, NSString *path) {
    NSView *v = w.contentView; [v layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}
// Made-up rows by column title, for the pages that have none without a save: shows whether words fit their columns.
static void sample_tables(NSView *v) {
    for (NSView *c in v.subviews) sample_tables([c isKindOfClass:NSBox.class] ? ((NSBox *)c).contentView : c);
    NSTableView *view = [v isKindOfClass:NSTableView.class] ? (NSTableView *)v : nil; Table *t = [view.delegate isKindOfClass:Table.class] ? (Table *)view.delegate : nil; if (!t || t.rows.count) return;
    NSDictionary *words = @{ @"선수": @"크리스토퍼 엔카나시온", @"이름": @"크리스토퍼 엔카나시온", @"지금 선수": @"크리스토퍼 엔카나시온", @"내 주전": @"크리스토퍼 엔카나시온", @"승리 투수": @"크리스토퍼 엔카나시온", @"패전 투수": @"크리스토퍼 엔카나시온", @"세이브": @"크리스토퍼 엔카나시온",
        @"구단": @"SD  샌디에이고 파드리스", @"소속팀": @"샌디에이고 파드리스", @"원정": @"샌디에이고 파드리스", @"홈": @"로스앤젤레스 다저스", @"소속": @"샌디에이고", @"포지션": @"2루수", @"날짜": @"2027-07-30 (금)", @"시작": @"19:05", @"지구": @"내셔널 리그 서부", @"경로": @"내부 콜업", @"입단 경로": @"아마추어 드래프트",
        @"추천 프로그램": @"Improve Infield Defense", @"프로그램": @"Improve Infield Defense", @"올릴 능력치": @"내야 수비", @"추천 역할": @"플래툰 (우투수 상대)", @"근거": @"wRC+ 우투 131 · 좌투 84, 수비 RAA +4.2", @"항목": @"번트 시도 (희생)", @"능력치": @"홈런 파워 잠재력", @"구분": @"DFA 후보", @"판단": @"보호 추천 · 가치 $12.4M", @"소식": @"샌디에이고 파드리스 4 : 2 로스앤젤레스 다저스",
        @"현재/잠재": @"62/68", @"OVR": @"62", @"POT": @"68", @"나이": @"27", @"비고": @"게임 하락 −3, 규칙으로 막음", @"콜업 마감일": @"2027-09-12", @"다음 연수 미달 시작": @"2028-04-14", @"올해 연봉": @"$18.50M", @"요구액": @"$18.50M", @"성공": @"64%", @"게임 구단이 받을 대가": @"윌프레드 파카이, 마리오 토레스 ($12.37M)", @"등록 판단": @"콜업 대기", @"상태": @"연장 가능", @"득점": @"775", @"실점": @"646", @"설정": @"개별" };
    NSMutableArray *rows = [NSMutableArray array], *ids = [NSMutableArray array];
    for (int i = 0; i < 40; i++) { NSMutableArray *r = [NSMutableArray array]; for (NSTableColumn *c in [view.tableColumns sortedArrayUsingComparator:^NSComparisonResult(NSTableColumn *a, NSTableColumn *b) { return a.identifier.integerValue < b.identifier.integerValue ? NSOrderedAscending : NSOrderedDescending; }]) [r addObject:words[c.title] ?: @"1.2"]; [rows addObject:r]; [ids addObject:@(i + 1)]; }
    if (t.nameColumn || [view.tableColumns[0].title isEqual:@"선수"]) t.ids = ids;
    t.rows = rows;
}
static Editor *sample_editor(LeagueEditor league) {
    Editor *e = [[Editor alloc] initWithLeague:league db:NULL team:0 save:@""];
    e.ready = NO;   // keep the made-up rows: selecting a page reads the game otherwise
    [e stovePreview]; if (league == LEAGUE_EDITOR_MLB) [e tradePreview];
    [e listPreview]; [e comparePreview]; for (NSTabViewItem *it in e.tabs.tabViewItems) sample_tables(it.view);
    const char *theme = getenv("OOTP_EDITOR_THEME"); if (theme) { theme_show(strcmp(theme, "light")); [e nameTheme]; }   // after the pages are built, as his button does
    return e;
}
static void snap_pages(Editor *e, NSString *d, NSString *kind) {
    for (int i = 0; i < page_def_count; i++) {
        if (e.leagueEditor == LEAGUE_EDITOR_KBO && page_open(e.leagueEditor, i) && ([page_defs[i].page isEqual:@"트레이드"] || [page_defs[i].page isEqual:@"트레이드 계산기"] || [page_defs[i].page isEqual:@"트레이드 찾기"])) { fprintf(stderr, "FAIL %s is open in the KBO\n", page_defs[i].page.UTF8String); _exit(6); }
        if (!page_open(e.leagueEditor, i)) { if ([e.tabs indexOfTabViewItemWithIdentifier:page_defs[i].page] != NSNotFound) { fprintf(stderr, "FAIL %s is built where it is closed\n", page_defs[i].page.UTF8String); _exit(6); } continue; }
        // by the menus, as he gets there: the group at the side, then the one tab with the page's title
        e.side.onPick(page_defs[i].group); [e syncTabs]; NSUInteger tab = [e.pageTabs.items indexOfObjectPassingTest:^BOOL(NSArray *x, NSUInteger k, BOOL *s) { return [x[0] isEqual:page_title(e.leagueEditor, i)]; }];
        if (tab != NSNotFound) e.pageTabs.onPick((NSInteger)tab);
        [e syncTabs];
        if (![e.tabs.selectedTabViewItem.identifier isEqual:page_defs[i].page] || ![e.side.current isEqual:page_defs[i].group]) { fprintf(stderr, "FAIL the menus do not lead to %s\n", page_defs[i].page.UTF8String); _exit(6); }
        snap(e.window, [d stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@.png", kind, page_defs[i].page]]);
    }
}
void ui_snapshot(const char *dir) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSString *d = S(dir); snap_pages(sample_editor(LEAGUE_EDITOR_KBO), d, @"kbo");
        rules_sample(true); Editor *old = sample_editor(LEAGUE_EDITOR_MLB);
        for (NSString *p in @[ @"스토브리그", @"재정", @"리그 규칙" ]) { [old openPage:p]; [old syncTabs]; snap(old.window, [d stringByAppendingPathComponent:[NSString stringWithFormat:@"small-%@.png", p]]); }
        rules_sample(false);
        Editor *e = sample_editor(LEAGUE_EDITOR_MLB);
        NSSize base = e.window.frame.size;
        for (int big = 0; big < 2; big++) {
            NSRect f = e.window.frame; f.size = big ? NSMakeSize(base.width + 360, base.height + 240) : base;
            [e.window setFrame:f display:NO];
            [e windowDidResize:[NSNotification notificationWithName:NSWindowDidResizeNotification object:e.window]];
            snap_pages(e, d, big ? @"big" : @"base");
        }
        [e openPage:@"트레이드"]; [e.tradeLog selectIndex:3]; snap(e.window, [d stringByAppendingPathComponent:@"card-트레이드.png"]);
        [e closeTrade:nil]; snap(e.window, [d stringByAppendingPathComponent:@"card-closed.png"]);
        for (int t = 0; t < 10; t++) {
            NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 10, 10) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
            w.releasedWhenClosed = NO; NSView *c = hover_preview(t == 4 || t == 9, t == 9 ? 8 : t); [w setContentSize:c.frame.size]; w.contentView = c;
            snap(w, [d stringByAppendingPathComponent:[NSString stringWithFormat:@"hover-%d.png", t]]);
        }
        for (int t = 0; t < 6; t++) snap(profile_preview(t < 3 ? 0 : t - 2, t < 3 ? t : 0, false), [d stringByAppendingPathComponent:[NSString stringWithFormat:@"profile-%d.png", t]]);
        for (int t = 0; t < 3; t++) snap(profile_preview(0, t, true), [d stringByAppendingPathComponent:[NSString stringWithFormat:@"profile-p%d.png", t]]);
        ed_log("preflight", "화면 스냅숏 저장: %s", dir);
    }
}
void ui_show(void) { ensure_editor(); [editor show:nil]; }
void ui_ready(void) { ensure_editor(); [editor refreshShell]; [editor refreshTab]; [editor.window orderBack:nil]; }
bool ui_visible(void) { return editor.window.visible || editor.window.miniaturized; }
void ui_hide(void) { hover_close(); for (NSWindow *w in NSApp.windows) profile_close(w); [editor.window orderOut:nil]; }
void ui_status(NSString *line) { if (![editor.window.subtitle isEqual:line]) editor.window.subtitle = line; }
void ui_tick(void) {
    if (!editor.window.visible || editor.window.attachedSheet) return;
    if (ensure_editor()) [editor.window orderFront:nil]; else { [editor pollStove]; [editor watchRun]; if ([editor.tabs.selectedTabViewItem.identifier isEqual:@"시즌 진행"]) [(RunSheet *)editor.sheets[@"시즌 진행"] poll]; }
}
void ui_reread(void) { if (editor.window.visible && !ensure_editor()) { [editor refreshShell]; [editor refreshTab]; } }
void ui_photo(int player) { profile_photo_ready(player); hover_photo_ready(player); }
void ui_install(void) {
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) { return e.keyCode == 53 /* esc */ && e.window && profile_close(e.window) ? nil : e; }];
}
