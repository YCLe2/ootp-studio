// The one part of the editor that stays inside the game: a small floating panel over the live game screen that sets the
// next plate appearance's result, and the "에디터" menu that brings it back.
#import <Cocoa/Cocoa.h>
#include "features.h"
#include "store.h"
#include "lookup.h"
#include "panel.h"

static const int pa_codes[] = { PA_K, PA_BB, PA_GROUND, PA_FLY, PA_SINGLE, PA_DOUBLE, PA_TRIPLE, PA_HR };
static NSString *S(const char *s) { return s ? @(s) ?: @"" : @""; }
static NSFont *font(CGFloat s) { return [NSFont systemFontOfSize:s]; }
static NSFont *boldf(CGFloat s) { return [NSFont systemFontOfSize:s weight:NSFontWeightSemibold]; }
static NSTextField *label(NSView *v, NSString *text, NSRect r, NSFont *f, NSColor *c) {
    NSTextField *l = [NSTextField labelWithString:text]; l.frame = r; l.font = f; l.textColor = c; [v addSubview:l]; return l;
}

@interface ResultPanel : NSObject <NSWindowDelegate>
@property(nonatomic, strong) NSPanel *panel;
@property(nonatomic, strong) NSTextField *who, *status;
@property(nonatomic, strong) NSArray<NSButton *> *buttons;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic) int seenSeq;
@property(nonatomic) NSTimeInterval flashUntil;
@property(nonatomic) BOOL closedByUser;
@end

static ResultPanel *result_panel;
static NSString *const pa_short[] = { @"삼진", @"볼넷", @"땅볼", @"뜬공", @"단타", @"2루타", @"3루타", @"홈런" };

@implementation ResultPanel
- (instancetype)init {
    if (!(self = [super init])) return nil;
    const CGFloat W = 228, H = 84;
    self.panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, W, H)
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskUtilityWindow |
                                                      NSWindowStyleMaskHUDWindow | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered defer:NO];
    self.panel.title = @"다음 결과";
    self.panel.floatingPanel = YES; self.panel.level = NSFloatingWindowLevel;
    self.panel.becomesKeyOnlyIfNeeded = YES; self.panel.hidesOnDeactivate = NO;
    self.panel.releasedWhenClosed = NO; self.panel.delegate = self;
    self.panel.movableByWindowBackground = YES;
    self.panel.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorMoveToActiveSpace;
    NSView *v = self.panel.contentView;
    self.who = label(v, @"", NSMakeRect(8, H - 22, W - 84, 18), boldf(12), NSColor.whiteColor);
    self.who.lineBreakMode = NSLineBreakByTruncatingTail; self.who.maximumNumberOfLines = 1;
    NSMutableArray *bs = [NSMutableArray array];
    const CGFloat bw = (W - 16) / 4;
    for (int i = 0; i < 8; i++) {
        NSButton *b = [NSButton buttonWithTitle:pa_short[i] target:self action:@selector(pick:)];
        b.tag = i; b.bezelStyle = NSBezelStyleRecessed; b.buttonType = NSButtonTypePushOnPushOff;
        b.controlSize = NSControlSizeSmall; b.font = font(11);
        b.frame = NSMakeRect(8 + (i % 4) * bw, i < 4 ? 30 : 6, bw - 2, 22);
        [v addSubview:b]; [bs addObject:b];
    }
    self.buttons = bs;
    self.status = label(v, @"", NSMakeRect(W - 80, H - 22, 72, 18), font(11), NSColor.systemYellowColor);
    self.status.alignment = NSTextAlignmentRight;
    return self;
}

- (void)place {
    if ([self.panel setFrameUsingName:@"OOTP27EditorResultPanel"]) return;
    NSWindow *game = nil;
    for (NSWindow *w in NSApp.windows) if (w != self.panel && w.visible && !w.isSheet && w.frame.size.width > 600) { game = w; break; }
    NSRect area = game ? game.frame : NSScreen.mainScreen.visibleFrame;
    NSRect f = self.panel.frame;
    [self.panel setFrameOrigin:NSMakePoint(NSMaxX(area) - f.size.width - 16, NSMaxY(area) - f.size.height - 48)];
}

- (void)open {
    if (self.closedByUser) return;
    if (!self.panel.visible) { [self place]; [self.panel orderFront:nil]; }
    self.panel.frameAutosaveName = @"OOTP27EditorResultPanel";
    if (!self.timer) {
        __weak ResultPanel *w = self;
        self.timer = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) { [w refresh]; }];
        [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
    }
    [self refresh];
}
- (void)close { [self.timer invalidate]; self.timer = nil; [self.panel orderOut:nil]; self.closedByUser = NO; }
- (void)windowWillClose:(NSNotification *)n { [self.timer invalidate]; self.timer = nil; self.closedByUser = YES; }

- (void)refresh {
    AtBatLive s; atbat_live(&s);
    if (s.applied_seq != self.seenSeq) {
        if (self.seenSeq) self.flashUntil = NSDate.timeIntervalSinceReferenceDate + 2.5;
        self.seenSeq = s.applied_seq;
    }
    BOOL mine = s.state == AB_BATTING || s.state == AB_PITCHING;
    NSString *who;
    if (mine) {
        char name[96] = ""; player_name(s.player_id, name, sizeof name);
        who = [NSString stringWithFormat:@"%@ %@", s.state == AB_BATTING ? @"타석" : @"마운드", S(name)];
    } else who = s.state == AB_OTHER ? @"상대 차례" : @"경기 대기 중";
    self.who.stringValue = who;
    self.who.textColor = mine ? NSColor.whiteColor : NSColor.secondaryLabelColor;
    int sel = -1;
    for (int i = 0; i < 8; i++) if (pa_codes[i] == s.pending) sel = i;
    for (NSButton *b in self.buttons) { b.enabled = mine; b.state = b.tag == sel ? NSControlStateValueOn : NSControlStateValueOff; }
    if (NSDate.timeIntervalSinceReferenceDate < self.flashUntil) {
        int k = -1; for (int i = 0; i < 8; i++) if (pa_codes[i] == s.applied) k = i;
        self.status.stringValue = k >= 0 ? [NSString stringWithFormat:@"%@ 적용됨", pa_short[k]] : @"적용됨";
    } else self.status.stringValue = sel >= 0 ? @"예약됨" : @"";
}

- (void)pick:(NSButton *)b {
    AtBatLive s; atbat_live(&s);
    if (s.state != AB_BATTING && s.state != AB_PITCHING) { [self refresh]; return; }
    int code = pa_codes[b.tag];
    if (!atbat_set_next(s.player_id, s.pending == code ? 0 : code)) { self.status.stringValue = @"예약 충돌"; return; }   // the same button again cancels
    [self refresh];
}
@end

void ui_game_screen_opened(void) {
    if (!feature_state(F_ATBAT)->ok) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!result_panel) result_panel = [ResultPanel new];
        [result_panel open];
    });
}
void ui_game_screen_closed(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ [result_panel close]; });
}

@interface MenuTarget : NSObject
@end
@implementation MenuTarget
- (void)openPanel:(id)s {
    AtBatLive l; atbat_live(&l);
    if (!result_panel || l.state == AB_NONE) return;
    result_panel.closedByUser = NO; [result_panel open];
}
@end
static MenuTarget *menu_target;

static void install_menu(void) {
    NSMenu *main = NSApp.mainMenu;
    if (!main) return;
    for (NSMenuItem *it in main.itemArray) if ([it.title isEqual:@"에디터"]) return;
    menu_target = [MenuTarget new];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"에디터" action:nil keyEquivalent:@""];
    NSMenu *m = [[NSMenu alloc] initWithTitle:@"에디터"];
    NSMenuItem *panel = [[NSMenuItem alloc] initWithTitle:@"다음 결과 창 다시 열기" action:@selector(openPanel:) keyEquivalent:@""];
    panel.target = menu_target; [m addItem:panel];
    top.submenu = m; [main addItem:top];
}

void panel_install(void) {
    // The game may build its menu bar after launch; check again a few times.
    for (int i = 0; i <= 4; i++)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)i * 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ install_menu(); });
}
