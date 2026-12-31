// Hangul (and other input method) typing in the game window.
// The game's view (MyView) reads [event characters] in keyDown: and never asks the input
// method to compose, so the Korean IME's jamo arrive one by one ("ㅎㅏㄴ"). Here MyView becomes
// an NSTextInputClient while an input method is selected: keys go through interpretKeyEvents,
// the composing syllable is typed into the game's text field as it changes (erased with
// backspace and retyped), and committed text stays. Characters reach the game through its own
// input globals one per process_os_events() call, the same path a real key press takes.
#import <Cocoa/Cocoa.h>
#include <objc/runtime.h>
#include <pthread.h>
#include "features.h"
#include "core.h"

typedef struct { int code; unsigned ch; } KeyItem;   // code -1: character only
enum { QUEUE_CAP = 256 };
static KeyItem queue[QUEUE_CAP];
static int q_head, q_tail;
static pthread_mutex_t q_lock = PTHREAD_MUTEX_INITIALIZER;

static pthread_mutex_t *input_mutex;
static unsigned *input_key_char;
static int *input_key_code;
static uint8_t *key_info;               // 3 bytes per key code; byte 0 = held (set in keyDown:, cleared in keyUp:)
static void (*orig_process)(void);
static IMP orig_keydown;

static NSUInteger marked_len;          // characters of the composing text already typed into the game
static NSString *marked_text;          // that composing text
static NSEvent *current_event;         // key event being interpreted
static bool current_handled;

static void q_push(int code, unsigned ch) {
    pthread_mutex_lock(&q_lock);
    int next = (q_tail + 1) % QUEUE_CAP;
    if (next != q_head) { queue[q_tail] = (KeyItem){ code, ch }; q_tail = next; }
    pthread_mutex_unlock(&q_lock);
}
static void q_push_string(NSString *s) {
    // one game character per Unicode scalar
    [s enumerateSubstringsInRange:NSMakeRange(0, s.length) options:NSStringEnumerationByComposedCharacterSequences
                       usingBlock:^(NSString *sub, NSRange r, NSRange er, BOOL *stop) {
        NSData *d = [sub dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
        const uint32_t *cp = d.bytes;
        for (NSUInteger i = 0; i < d.length / 4; i++) if (cp[i]) q_push(-1, cp[i] == '\r' ? '\n' : cp[i]);
    }];
}
static void q_backspace(NSUInteger n) { for (NSUInteger i = 0; i < n; i++) q_push(-1, 8); }
// A non-text key: held state now (as keyDown: does), code and character queued together.
static void q_key(unsigned short code, unsigned ch) {
    if (key_info && input_mutex && code <= 0x7f) { pthread_mutex_lock(input_mutex); key_info[code * 3] = 1; pthread_mutex_unlock(input_mutex); }
    q_push(code, ch);
}

// Game loop: deliver one queued item when the game's input slot is free.
static void hook_process(void) {
    if (input_mutex && input_key_char && input_key_code) {
        pthread_mutex_lock(input_mutex);
        if (*input_key_char == 0 && *input_key_code == -1) {
            pthread_mutex_lock(&q_lock);
            if (q_head != q_tail) {
                KeyItem it = queue[q_head]; q_head = (q_head + 1) % QUEUE_CAP;
                *input_key_char = it.ch; *input_key_code = it.code;
            }
            pthread_mutex_unlock(&q_lock);
        }
        pthread_mutex_unlock(input_mutex);
    }
    orig_process();
}

static bool ime_selected(NSView *v) {
    NSString *src = v.inputContext.selectedKeyboardInputSource;
    return src && [src rangeOfString:@".inputmethod."].location != NSNotFound;
}

static NSEvent *without_characters(NSEvent *e) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:e.locationInWindow modifierFlags:e.modifierFlags
                           timestamp:e.timestamp windowNumber:e.windowNumber context:nil characters:@""
         charactersIgnoringModifiers:@"" isARepeat:e.isARepeat keyCode:e.keyCode];
}

static void my_keydown(NSView *self, SEL _cmd, NSEvent *e) {
    NSEventModifierFlags mods = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl);
    if (mods || !ime_selected(self)) {
        if (marked_len) { marked_len = 0; marked_text = nil; [self.inputContext discardMarkedText]; }
        ((void (*)(id, SEL, NSEvent *))orig_keydown)(self, _cmd, e);
        return;
    }
    // Characters come from the IME. Keys it does not turn into text (return, backspace, arrows...)
    // reach the game like a normal key press: key code and character together, queued after the
    // committed text so the field holds the whole name before Enter arrives.
    current_event = e; current_handled = false;
    [self interpretKeyEvents:@[e]];
    current_event = nil;
    if (!current_handled && (e.keyCode == 36 || e.keyCode == 76)) {   // return / keypad enter only committed
        q_key(e.keyCode, '\n'); current_handled = true;
    }
    // text keys: key state and key code as before (hotkeys keep working), without characters
    if (!current_handled) ((void (*)(id, SEL, NSEvent *))orig_keydown)(self, _cmd, without_characters(e));
}

// ---- NSTextInputClient ------------------------------------------------------------------
static NSString *plain(id s) { return [s isKindOfClass:NSAttributedString.class] ? [s string] : (NSString *)s; }

static void ti_insert(NSView *self, SEL _cmd, id s, NSRange rr) {
    NSString *text = plain(s);
    // the composing text is already typed into the game: retype only when the commit differs
    if (!(marked_len && [text isEqualToString:marked_text])) { q_backspace(marked_len); q_push_string(text); }
    marked_len = 0; marked_text = nil;
}
static void ti_insert1(NSView *self, SEL _cmd, id s) { ti_insert(self, _cmd, s, NSMakeRange(NSNotFound, 0)); }

static void ti_set_marked(NSView *self, SEL _cmd, id s, NSRange sel, NSRange rr) {
    NSString *text = plain(s);
    if ([text isEqualToString:marked_text]) return;
    // keep the common prefix, erase and retype the rest
    NSUInteger keep = 0, old = marked_text.length;
    while (keep < old && keep < text.length && [marked_text characterAtIndex:keep] == [text characterAtIndex:keep]) keep++;
    q_backspace(old - keep);
    q_push_string([text substringFromIndex:keep]);
    marked_len = text.length; marked_text = [text copy];
}
static void ti_unmark(NSView *self, SEL _cmd) { marked_len = 0; marked_text = nil; }
static BOOL ti_has_marked(NSView *self, SEL _cmd) { return marked_len > 0; }
static NSRange ti_marked_range(NSView *self, SEL _cmd) { return marked_len ? NSMakeRange(0, marked_len) : NSMakeRange(NSNotFound, 0); }
static NSRange ti_selected_range(NSView *self, SEL _cmd) { return NSMakeRange(marked_len, 0); }
static NSArray *ti_valid_attrs(NSView *self, SEL _cmd) { return @[]; }
static NSAttributedString *ti_substring(NSView *self, SEL _cmd, NSRange r, NSRangePointer actual) { return nil; }
static NSUInteger ti_char_index(NSView *self, SEL _cmd, NSPoint p) { return 0; }
static NSRect ti_first_rect(NSView *self, SEL _cmd, NSRange r, NSRangePointer actual) {
    NSPoint m = NSEvent.mouseLocation;     // candidate windows appear near the pointer
    return NSMakeRect(m.x, m.y - 24, 1, 20);
}
// Keys the IME does not turn into text (return, backspace, arrows, tab, escape...).
static void ti_command(NSView *self, SEL _cmd, SEL command) {
    NSEvent *e = current_event;
    if (!e || current_handled) return;
    current_handled = true;
    NSString *c = e.characters;
    unsigned ch = c.length ? [c characterAtIndex:0] : 0;
    if (ch >= 0xe000 && ch <= 0xf8ff) ch = 0;     // function keys: key code only (as the game does)
    if (ch == 0x7f) ch = 8; else if (ch == '\r') ch = '\n';
    q_key(e.keyCode, ch);                         // key code and character together, as the game does
}

static bool add(Class c, SEL s, IMP imp, const char *types) {
    return class_addMethod(c, s, imp, types) || (method_setImplementation(class_getInstanceMethod(c, s), imp), true);
}

// The game's PISD_STRING::operator=(unsigned) writes a character above 0xFE as "\1,%04X\1" into a
// 10-byte stack buffer: a value past 0xFFFFFF (seen in a manager note) overflows it and the game
// aborts (stack check) every time the home page draws that note. No real character is that large.
static void *(*orig_str_char)(void *s, unsigned v);
static void *guard_str_char(void *s, unsigned v) {
    if (v > 0x10FFFF) {
        static int logged;
        if (logged++ < 5) ed_log("ime", "문자열에 비정상 글자 %#x → '?'로 바꿈 (게임이 멈추는 것을 막음)", v);
        v = '?';
    }
    return orig_str_char(s, v);
}

// The game cuts a player's history into lines with explode() when it is saved, carrying the text over one byte at a time
// with operator+=. That reads the lone \1 around "\1,c218,c0c1\1" as the start of an empty code and drops it, so every
// Korean word of that player's history came back as ",c218,c0c1". Bytes are copied as they are here instead.
typedef struct { void *vtable; char *text; int size, min; } GameString;
typedef struct { GameString **items; int spare, count; short step; int start; void *drop; } GameList;
static bool (*str_room)(GameString *s, int bytes);
static void (*explode)(const char *text, const char *at, GameList *out);
static GameString *add_bytes(GameString *s, const char *bytes) {
    size_t have = s->text ? strlen(s->text) : 0, more = strlen(bytes);
    if (str_room(s, (int)(have + more) + 2)) memcpy(s->text + have, bytes, more + 1);
    return s;
}
static bool keep_code_marks(void) {
    uintptr_t from, to, site, add_text = sym("__ZN11PISD_STRINGpLEPKc");
    str_room = (void *)sym("__ZN11PISD_STRING17reallocate_stringEi");
    return str_room && add_text && sym_range("__Z7explodePcS_R8PTRARRAY", &from, &to) && find_calls(from, to, add_text, &site, 1) == 1
        && redirect_call(site, add_text, (void *)add_bytes);
}
const char *ime_self_test(void) {
    static const char *const lines[] = { "20260315 \1,c218,c0c1\1 \1,ae30,b85d\1 2", "20270101 MVP", "20280101 \1,c0c1\1" };
    if (!explode) return "글을 줄로 나누는 게임 함수가 없어요";
    char all[200]; snprintf(all, sizeof all, "%s\n%s\n%s", lines[0], lines[1], lines[2]);
    GameList l = { .step = 8, .start = 8 }; explode(all, "\n", &l);
    if (l.count != 3) return "한글이 든 글이 줄대로 나뉘지 않아요";
    for (int i = 0; i < 3; i++) if (!l.items[i]->text || strcmp(l.items[i]->text, lines[i])) return "기록을 저장할 때 한글 표시가 빠져요";
    return NULL;
}

void ime_install(void) {
    explode = (void *)sym("__Z7explodePcS_R8PTRARRAY");
    if (!keep_code_marks()) ed_log("ime", "기록 저장 때 한글을 지키는 연결을 하지 못했어요");
    uintptr_t sc = sym("__ZN11PISD_STRINGaSEj");
    if (!sc || !hook_function(sc, (void *)guard_str_char, (void **)&orig_str_char)) ed_log("ime", "문자열 안전장치를 걸지 못했어요");
    input_mutex = (pthread_mutex_t *)sym("__ZL11input_mutex");
    input_key_char = (unsigned *)sym("__ZL14input_key_char");
    input_key_code = (int *)sym("__ZL14input_key_code");
    key_info = (uint8_t *)sym("_key_info");
    uintptr_t process = sym("__Z17process_os_eventsv");
    Class view = objc_getClass("MyView");
    Method kd = view ? class_getInstanceMethod(view, @selector(keyDown:)) : NULL;
    if (!input_mutex || !input_key_char || !input_key_code || !process || !kd) {
        feature_fail(F_IME, "게임 창의 키 입력 위치를 찾지 못했어요");
        return;
    }
    if (!hook_function(process, (void *)hook_process, (void **)&orig_process)) {
        feature_fail(F_IME, "입력 처리 함수에 연결하지 못했어요");
        return;
    }
    class_addProtocol(view, @protocol(NSTextInputClient));
    add(view, @selector(insertText:replacementRange:), (IMP)ti_insert, "v@:@{_NSRange=QQ}");
    add(view, @selector(insertText:), (IMP)ti_insert1, "v@:@");
    add(view, @selector(setMarkedText:selectedRange:replacementRange:), (IMP)ti_set_marked, "v@:@{_NSRange=QQ}{_NSRange=QQ}");
    add(view, @selector(unmarkText), (IMP)ti_unmark, "v@:");
    add(view, @selector(hasMarkedText), (IMP)ti_has_marked, "c@:");
    add(view, @selector(markedRange), (IMP)ti_marked_range, "{_NSRange=QQ}@:");
    add(view, @selector(selectedRange), (IMP)ti_selected_range, "{_NSRange=QQ}@:");
    add(view, @selector(validAttributesForMarkedText), (IMP)ti_valid_attrs, "@@:");
    add(view, @selector(attributedSubstringForProposedRange:actualRange:), (IMP)ti_substring, "@@:{_NSRange=QQ}^{_NSRange=QQ}");
    add(view, @selector(characterIndexForPoint:), (IMP)ti_char_index, "Q@:{CGPoint=dd}");
    add(view, @selector(firstRectForCharacterRange:actualRange:), (IMP)ti_first_rect, "{CGRect={CGPoint=dd}{CGSize=dd}}@:{_NSRange=QQ}^{_NSRange=QQ}");
    add(view, @selector(doCommandBySelector:), (IMP)ti_command, "v@::");
    orig_keydown = method_setImplementation(kd, (IMP)my_keydown);
    feature_ok(F_IME);
}
