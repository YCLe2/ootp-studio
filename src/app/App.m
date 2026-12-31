// OOTP Studio.app: the editor, in a program of its own. It starts the game with the editor's engine inside and talks
// to that engine over a local socket (src/remote), so the two can be closed, or fail, without each other.
// Steam's own files are never touched; a game started in Steam has no engine in it and stays plain.
#import <Cocoa/Cocoa.h>
#include "../remote/client.h"
#include "../ui.h"
#include "../evaluation/rules.h"
#import "../ui/Theme.h"
#include <sys/stat.h>

static NSString *const STEAM = @"com.valvesoftware.steam", *const APPID = @"4045750";
typedef enum { IDLE, PREPARING, STARTING, WAITING, READY, OLD, PLAIN } State;   // waiting: the game is on but does not answer yet

// The app's own file, to notice a newer one put in its place: an old program left running cannot talk to a new engine.
static ino_t own_file(void) { struct stat s; return stat(NSBundle.mainBundle.executablePath.fileSystemRepresentation, &s) ? 0 : s.st_ino; }
static ino_t started_as;
static bool cut(void) { return !remote_up(); }

@interface App : NSObject <NSApplicationDelegate>
@end
@implementation App {
    NSWindow *window; NSTextField *title, *detail; NSButton *go; NSProgressIndicator *spin;
    NSString *runtime, *steamGame, *copyExe; NSDate *started; BOOL preparing; NSString *problem;
    Link link; BOOL replaced, reread, played, offered, hadGame; uint64_t db;
}
- (instancetype)init {
    if (!(self = [super init])) return nil;
    NSString *support = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"];
    runtime = [support stringByAppendingPathComponent:@"OOTP27 Editor"];
    steamGame = game_folder();
    copyExe = [runtime stringByAppendingPathComponent:@"game/OOTP Baseball 27.app/Contents/MacOS/OOTP Baseball 27"];
    return self;
}
- (NSRunningApplication *)game:(BOOL *)edited {   // the running game, and whether it is the one started here
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications) {
        if (![a.executableURL.lastPathComponent isEqual:@"OOTP Baseball 27"] || a.terminated) continue;
        *edited = [a.executableURL.path.stringByResolvingSymlinksInPath isEqual:copyExe.stringByResolvingSymlinksInPath];
        return a;
    }
    return nil;
}
- (State)state {
    BOOL edited = NO;
    if ([self game:&edited]) { started = nil; return !edited ? PLAIN : link == LINK_OK ? READY : link == LINK_OLD ? OLD : WAITING; }
    if (preparing) return PREPARING;
    if (started && -started.timeIntervalSinceNow < 30) return STARTING;
    if (started) { started = nil; problem = @"게임이 켜지지 않았어요. Steam에 로그인돼 있는지 확인하고 다시 눌러 주세요."; }
    return IDLE;
}
- (void)refresh {
    State s = [self state];
    static NSString *const titles[] = { @"게임이 꺼져 있어요", @"게임 파일 확인 중…", @"게임을 켜는 중…", @"게임과 연결하는 중…", @"에디터 사용 가능", @"게임을 다시 켜 주세요", @"에디터 없이 켜진 게임이에요" };
    static NSString *const details[] = { @"아래 버튼을 누르면 에디터와 연결되는 게임이 켜져요. Steam에서 켜면 에디터 없이 원래 게임만 켜져요.",
        @"Steam에서 업데이트가 있었으면 새 버전으로 맞춰요.", @"잠시만 기다려 주세요.", @"게임이 준비되면 저절로 연결돼요.", @"게임에서 세이브를 불러오면 에디터 창이 열려요.",
        @"켜져 있는 게임이 에디터와 버전이 달라요. 저장하고 게임을 끈 뒤 여기서 다시 켜 주세요.", @"Steam에서 켠 게임에는 에디터를 연결할 수 없어요. 저장하고 게임을 끈 뒤 여기서 다시 켜 주세요." };
    title.stringValue = titles[s]; detail.stringValue = s == IDLE && problem ? problem : s == READY && db ? @"버튼을 누르면 에디터 창이 열려요." : details[s];
    go.title = s == READY ? @"에디터 열기" : @"에디터로 게임 켜기"; go.enabled = s == READY || (s == IDLE && !getenv("OOTP_EDITOR_DATA"));   // a window opened by a test never starts a real game
    if (s == PREPARING || s == STARTING || s == WAITING) [spin startAnimation:nil]; else [spin stopAnimation:nil];
    if (s == WAITING || s == READY) hadGame = YES;
    if (hadGame && s == IDLE) { hadGame = offered = NO; db = 0; if (ui_visible()) { ui_hide(); [window makeKeyAndOrderFront:nil]; } }   // the game was closed, or failed
}
// ---- the connection ----
- (void)beat:(Link)k pulse:(const Pulse *)p {   // four times a second while the game answers
    link = k; if (!p) { remote_close(); return; }
    if (!remote_up()) { if (remote_open() != LINK_OK) return; reread = YES; }
    db = p->db;
    for (int i = 0; i < p->photos; i++) ui_photo(p->photo[i]);
    if (db && !offered) {   // the first save since the game came up
        offered = YES; if (ui_visible()) return;
        if (NSApp.active) ui_show(); else { ui_ready(); [NSApp requestUserAttention:NSInformationalRequest]; }
        [window orderOut:nil]; reread = NO;
    }
}
- (void)startAgain {
    if (replaced) return;
    replaced = YES; NSWorkspaceOpenConfiguration *c = [NSWorkspaceOpenConfiguration configuration]; c.createsNewApplicationInstance = YES;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:NSBundle.mainBundle.bundleURL configuration:c completionHandler:^(NSRunningApplication *a, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (a) [NSApp terminate:nil]; else { ed_log("app", "새 버전으로 다시 켜지 못했어요: %s", e.localizedDescription.UTF8String); started_as = own_file(); self->replaced = NO; } });
    }];
}
- (void)tick {
    ino_t now = own_file(); if (now && now != started_as && !preparing && !started) { [self startAgain]; return; }
    [self refresh]; if (!ui_visible()) return;
    BOOL quiet = remote_quiet() > 1.5;
    ui_status(link == LINK_OLD ? @"게임을 다시 켜 주세요" : link != LINK_OK ? @"게임과 다시 연결하는 중…" : quiet ? @"게임이 계산 중이에요. 끝나면 이어서 쓸 수 있어요" : @"");
    if (link != LINK_OK || remote_quiet() > .8 || !remote_up()) return;   // beats come four times a second: a late one means a busy game
    if (reread) { reread = NO; ui_reread(); } else ui_tick();
}
- (void)openEditor { ui_show(); [window orderOut:nil]; }
- (void)press:(id)sender { [self turnOn]; }
- (void)turnOn {
    if ([self state] == READY) { [self openEditor]; return; }
    if ([self state] != IDLE) return;
    problem = nil;
    if (![NSRunningApplication runningApplicationsWithBundleIdentifier:STEAM].count) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"steam://open/main"]];
        problem = @"Steam을 먼저 켰어요. 로그인이 끝나면 버튼을 다시 눌러 주세요."; [self refresh]; return;
    }
    preparing = YES; [self refresh];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *why = [self prepare];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->preparing = NO;
            if (why) self->problem = why; else [self start];
            [self refresh];
        });
    });
}
- (NSString *)prepare {   // the copy the editor runs follows Steam's updates; nil when it is ready
    NSTask *t = [NSTask new]; NSError *e = nil;
    t.executableURL = [NSURL fileURLWithPath:[runtime stringByAppendingPathComponent:@"OOTP27 Editor Updater.app/Contents/MacOS/OOTP27 Editor Updater"]];
    t.arguments = @[@"--sync-only"]; t.standardOutput = t.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![t launchAndReturnError:&e]) return @"설치 파일이 없어요. 에디터를 다시 설치해 주세요.";
    [t waitUntilExit];
    NSFileManager *f = NSFileManager.defaultManager;
    if (t.terminationStatus || ![f isExecutableFileAtPath:copyExe]) return @"게임 파일을 준비하지 못했어요. Steam에서 게임 파일 무결성 확인을 한 뒤 다시 눌러 주세요.";
    if (![f fileExistsAtPath:[runtime stringByAppendingPathComponent:@"ootp27-editor.dylib"]]) return @"에디터 파일이 없어요. 에디터를 다시 설치해 주세요.";
    return nil;
}
- (void)start {
    NSTask *t = [NSTask new]; NSError *e = nil; NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"DYLD_INSERT_LIBRARIES"] = [runtime stringByAppendingPathComponent:@"ootp27-editor.dylib"];
    env[@"SteamAppId"] = env[@"SteamGameId"] = APPID;   // what Steam itself sets: without it the game hands over to Steam and quits
    t.executableURL = [NSURL fileURLWithPath:copyExe]; t.currentDirectoryURL = [NSURL fileURLWithPath:steamGame]; t.environment = env;
    t.standardOutput = t.standardError = NSFileHandle.fileHandleWithNullDevice;
    if ([t launchAndReturnError:&e]) started = [NSDate date]; else problem = [@"게임을 켜지 못했어요: " stringByAppendingString:e.localizedDescription];
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    NSMenu *bar = [NSMenu new]; NSApp.mainMenu = bar;
    NSMenu *(^menu)(NSString *) = ^(NSString *name) { NSMenuItem *i = [bar addItemWithTitle:name action:nil keyEquivalent:@""]; i.submenu = [[NSMenu alloc] initWithTitle:name]; return i.submenu; };
    NSMenu *m = menu(@"OOTP Studio"); [m addItemWithTitle:@"OOTP Studio 가리기" action:@selector(hide:) keyEquivalent:@"h"]; [m addItemWithTitle:@"OOTP Studio 종료" action:@selector(terminate:) keyEquivalent:@"q"];
    m = menu(@"편집"); [m addItemWithTitle:@"실행 취소" action:@selector(undo:) keyEquivalent:@"z"]; [m addItemWithTitle:@"잘라내기" action:@selector(cut:) keyEquivalent:@"x"];
    [m addItemWithTitle:@"복사" action:@selector(copy:) keyEquivalent:@"c"]; [m addItemWithTitle:@"붙여넣기" action:@selector(paste:) keyEquivalent:@"v"]; [m addItemWithTitle:@"모두 선택" action:@selector(selectAll:) keyEquivalent:@"a"];
    m = menu(@"윈도우"); [m addItemWithTitle:@"최소화" action:@selector(performMiniaturize:) keyEquivalent:@"m"]; [m addItemWithTitle:@"닫기" action:@selector(performClose:) keyEquivalent:@"w"];
    [m addItemWithTitle:@"게임 켜기·연결 상태" action:@selector(showState:) keyEquivalent:@"0"].target = self;
    window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 190) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    window.title = @"OOTP Studio"; window.releasedWhenClosed = NO; NSView *v = window.contentView;
    title = [NSTextField labelWithString:@""]; title.font = [NSFont systemFontOfSize:20 weight:NSFontWeightBold]; title.frame = NSMakeRect(24, 138, 340, 28);
    detail = [NSTextField wrappingLabelWithString:@""]; detail.font = [NSFont systemFontOfSize:13]; detail.textColor = NSColor.secondaryLabelColor; detail.frame = NSMakeRect(24, 74, 372, 56);
    go = [NSButton buttonWithTitle:@"" target:self action:@selector(press:)]; go.controlSize = NSControlSizeLarge; go.keyEquivalent = @"\r"; go.frame = NSMakeRect(210, 20, 190, 36);
    spin = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(372, 142, 20, 20)]; spin.style = NSProgressIndicatorStyleSpinning; spin.displayedWhenStopped = NO;
    for (NSView *x in @[title, detail, go, spin]) [v addSubview:x];
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) { [self tick]; }];
    started_as = own_file(); ui_cut = cut; ui_install(); remote_watch(^(Link k, const Pulse *p) { [self beat:k pulse:p]; });
    [self refresh]; [window center]; [window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
}
- (void)showState:(id)s { [window makeKeyAndOrderFront:nil]; }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)a hasVisibleWindows:(BOOL)visible {   // the Dock icon
    if ([self state] == READY && (db || ui_visible())) [self openEditor]; else [window makeKeyAndOrderFront:nil];
    return NO;
}
@end

static NSString *folder(void) {   // where the engine keeps its data, and its socket
    const char *other = getenv("OOTP_EDITOR_DATA");
    return other && *other ? @(other) : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/OOTP27 Editor"];
}
static void keep_settings(NSString *data) {   // what the editor remembered while it ran inside the game
    NSString *game = [NSBundle bundleWithPath:[data stringByAppendingPathComponent:@"game/OOTP Baseball 27.app"]].bundleIdentifier; NSUserDefaults *mine = NSUserDefaults.standardUserDefaults;
    NSDictionary *old = game ? [mine persistentDomainForName:game] : nil;
    for (NSString *k in old) if ([k hasPrefix:@"OOTP27Editor"] && ![mine objectForKey:k]) [mine setObject:old[k] forKey:k];
}
int main(void) {
    @autoreleasepool {
        NSString *data = folder(); remote_path([data stringByAppendingPathComponent:@"editor.sock"].fileSystemRepresentation, [data stringByAppendingPathComponent:@"editor-app.log"].fileSystemRepresentation);
        [NSApplication sharedApplication]; theme_show(true); const char *snapshot = getenv("OOTP_EDITOR_SNAPSHOT");
        if (snapshot) { for (int i = 0; i < 600 && remote_open() != LINK_OK; i++) usleep(100000); if (!remote_up()) return 1; ui_snapshot(snapshot); return !remote_up(); }
        keep_settings(data); theme_start();
        App *app = [App new]; NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
        NSApp.delegate = app; [NSApp run];
    }
    return 0;
}
