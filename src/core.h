// OOTP Studio — core runtime: symbol lookup, pattern search and in-memory hooks.
// Nothing here writes to disk or to the game executable; all patches live in process memory.
#ifndef OOTP_CORE_H
#define OOTP_CORE_H
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

// ---- logging ---------------------------------------------------------------
void core_log_file(const char *path);   // send the log to a file (default stderr)
void core_log_tap(void (*heard)(const char *tag, const char *line));   // hears every line too, on the thread that wrote it; NULL ends it
double core_seconds(void);     // a clock that only goes forward
void ed_log(const char *tag, const char *fmt, ...) __attribute__((format(printf, 2, 3)));

// ---- symbols ---------------------------------------------------------------
// Resolve mangled symbol names of the main executable (local symbols included) at runtime.
// Every feature asks for its symbols by name, so a game update that keeps the name keeps working.
bool core_init(void);
uintptr_t sym(const char *mangled);                 // runtime address, 0 if missing
bool sym_range(const char *mangled, uintptr_t *start, uintptr_t *end); // function bounds
intptr_t core_slide(void);
void core_uuid(char out[37]);
// Frees the symbol tables (~13 MB) once every feature is installed; sym() then returns 0.
void core_release_symbols(void);

// ---- pattern search --------------------------------------------------------
// Pattern syntax: hex bytes separated by spaces, "??" matches any byte.
// Returns number of matches inside [start,end); first match stored in *found.
int find_pattern(uintptr_t start, uintptr_t end, const char *pattern, uintptr_t *found);
// Same, restricted to a named function. Returns match count.
int find_in_function(const char *fn, const char *pattern, uintptr_t *found);
// Collect rel32 call sites inside [start,end) that call `target`. Returns count (<= max).
int find_calls(uintptr_t start, uintptr_t end, uintptr_t target, uintptr_t *out, int max);

// ---- patching --------------------------------------------------------------
bool patch_bytes(uintptr_t at, const void *expected, const void *replacement, size_t n);
// Entry hook: replace the start of `fn` with a jump to `replacement`. *original receives a
// callable trampoline that runs the original function. Only whole, position-independent
// prologue instructions are relocated; anything else refuses the hook.
bool hook_function(uintptr_t fn, void *replacement, void **original);
// Retarget one rel32 call instruction at `site` (opcode E8) to `replacement`.
bool redirect_call(uintptr_t site, uintptr_t expected_target, void *replacement);

// Mid-function hook. The handler sees and may change the registers.
typedef struct {
    uint64_t r15, r14, r13, r12, r11, r10, r9, r8, rdi, rsi, rbp, rbx, rdx, rcx, rax, flags;
    uint64_t scratch_[15];
    // Set to a code address to continue there (with every register restored) instead of after
    // the hooked instructions. Uses the slot just below the original stack pointer, so only use
    // it at sites inside functions that keep no data in the red zone (non-leaf functions).
    uint64_t resume;
} HookCtx;
typedef void (*MidHandler)(HookCtx *ctx);
// Displaced instructions at `site` (at least 5 bytes of whole instructions, no RIP-relative
// operands or branches) run before the handler when `after` is true, otherwise after it.
// When the handler sets ctx->resume, the displaced instructions that would follow it are skipped.
bool hook_mid(uintptr_t site, MidHandler handler, bool after);

// Length of a supported instruction at p, 0 if unsupported / position-dependent.
size_t insn_len(const uint8_t *p);

#endif
