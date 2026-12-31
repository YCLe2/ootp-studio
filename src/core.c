#include "core.h"
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// ============================================================================
// logging
// ============================================================================
static pthread_mutex_t log_lock = PTHREAD_MUTEX_INITIALIZER;
static FILE *log_file;
void core_log_file(const char *path) {
    pthread_mutex_lock(&log_lock);
    {   // the last launch's log stays as editor.prev.log
        char prev[1200]; size_t n = strlen(path);
        if (n > 4 && n < sizeof prev - 8 && !strcmp(path + n - 4, ".log")) { snprintf(prev, sizeof prev, "%.*s.prev.log", (int)(n - 4), path); rename(path, prev); }
    }
    FILE *f = fopen(path, "w");
    if (f) { if (log_file) fclose(log_file); log_file = f; }
    pthread_mutex_unlock(&log_lock);
}
double core_seconds(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec + (double)t.tv_nsec * 1e-9; }
static void (*_Atomic tap)(const char *, const char *);
void core_log_tap(void (*heard)(const char *, const char *)) { tap = heard; }
void ed_log(const char *tag, const char *fmt, ...) {
    char line[1024];
    va_list ap; va_start(ap, fmt); vsnprintf(line, sizeof line, fmt, ap); va_end(ap);
    pthread_mutex_lock(&log_lock);
    time_t now = time(NULL); struct tm tm; localtime_r(&now, &tm);
    FILE *out = log_file ? log_file : stderr;
    fprintf(out, "%02d:%02d:%02d [%s] %s\n", tm.tm_hour, tm.tm_min, tm.tm_sec, tag, line);
    fflush(out);
    pthread_mutex_unlock(&log_lock);
    void (*heard)(const char *, const char *) = tap; if (heard) heard(tag, line);
}

// ============================================================================
// symbols
// ============================================================================
typedef struct { uintptr_t addr; const char *name; } Sym;
static const struct mach_header_64 *image;
static intptr_t slide;
static Sym *text_syms;      // sorted N_SECT symbols of __TEXT,__text
static size_t text_count;
static Sym *all_syms;       // every defined symbol, sorted by name for lookup
static size_t all_count;
static uintptr_t text_start, text_end;
static uint8_t uuid[16];

static int by_addr(const void *a, const void *b) {
    uintptr_t x = ((const Sym *)a)->addr, y = ((const Sym *)b)->addr;
    return x < y ? -1 : x > y;
}
static int by_name(const void *a, const void *b) {
    return strcmp(((const Sym *)a)->name, ((const Sym *)b)->name);
}

intptr_t core_slide(void) { return slide; }
void core_uuid(char out[37]) {
    snprintf(out, 37, "%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X",
             uuid[0], uuid[1], uuid[2], uuid[3], uuid[4], uuid[5], uuid[6], uuid[7], uuid[8],
             uuid[9], uuid[10], uuid[11], uuid[12], uuid[13], uuid[14], uuid[15]);
}

bool core_init(void) {
    if (image) return true;
    // Image 0 is the main executable.
    const struct mach_header_64 *h = (const void *)_dyld_get_image_header(0);
    if (!h || h->magic != MH_MAGIC_64 || h->cputype != CPU_TYPE_X86_64) return false;
    intptr_t s = _dyld_get_image_vmaddr_slide(0);
    const struct load_command *lc = (const void *)(h + 1);
    const struct symtab_command *st = NULL;
    const struct segment_command_64 *linkedit = NULL;
    uint8_t text_sect = 0, sect_index = 0;
    for (uint32_t i = 0; i < h->ncmds; i++) {
        if (lc->cmd == LC_SYMTAB) st = (const void *)lc;
        if (lc->cmd == LC_UUID) memcpy(uuid, ((const struct uuid_command *)lc)->uuid, 16);
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const void *)lc;
            if (!strcmp(seg->segname, SEG_LINKEDIT)) linkedit = seg;
            const struct section_64 *sec = (const void *)(seg + 1);
            for (uint32_t k = 0; k < seg->nsects; k++) {
                sect_index++;
                if (!strcmp(sec[k].segname, "__TEXT") && !strcmp(sec[k].sectname, "__text")) {
                    text_sect = sect_index;
                    text_start = sec[k].addr + s;
                    text_end = sec[k].addr + sec[k].size + s;
                }
            }
        }
        lc = (const void *)((const char *)lc + lc->cmdsize);
    }
    if (!st || !linkedit || !text_sect) return false;
    uintptr_t base = linkedit->vmaddr + s - linkedit->fileoff;
    const struct nlist_64 *nl = (const void *)(base + st->symoff);
    const char *strs = (const char *)(base + st->stroff);
    text_syms = calloc(st->nsyms, sizeof *text_syms);
    all_syms = calloc(st->nsyms, sizeof *all_syms);
    if (!text_syms || !all_syms) return false;
    for (uint32_t i = 0; i < st->nsyms; i++) {
        if (nl[i].n_type & N_STAB) continue;
        if ((nl[i].n_type & N_TYPE) != N_SECT) continue;
        uint32_t sx = nl[i].n_un.n_strx;
        if (!sx || sx >= st->strsize) continue;
        Sym e = { nl[i].n_value + s, strs + sx };
        all_syms[all_count++] = e;
        if (nl[i].n_sect == text_sect) text_syms[text_count++] = e;
    }
    qsort(text_syms, text_count, sizeof *text_syms, by_addr);
    qsort(all_syms, all_count, sizeof *all_syms, by_name);
    image = h; slide = s;
    return true;
}

uintptr_t sym(const char *mangled) {
    if (!image || !mangled) return 0;
    // Mach-O symbol names carry a leading underscore; accept names with or without it.
    char buf[512];
    const char *want = mangled;
    if (mangled[0] != '_') { snprintf(buf, sizeof buf, "_%s", mangled); want = buf; }
    Sym key = { 0, want };
    Sym *hit = bsearch(&key, all_syms, all_count, sizeof *all_syms, by_name);
    return hit ? hit->addr : 0;
}

void core_release_symbols(void) {
    free(text_syms); free(all_syms); text_syms = all_syms = NULL; text_count = all_count = 0;
}

static size_t text_index(uintptr_t addr) { // last symbol with start <= addr, or SIZE_MAX
    size_t lo = 0, hi = text_count;
    while (lo < hi) { size_t mid = (lo + hi) / 2; if (text_syms[mid].addr <= addr) lo = mid + 1; else hi = mid; }
    return lo ? lo - 1 : SIZE_MAX;
}

bool sym_range(const char *mangled, uintptr_t *start, uintptr_t *end) {
    uintptr_t a = sym(mangled);
    if (!a || a < text_start || a >= text_end) return false;
    size_t i = text_index(a);
    if (i == SIZE_MAX) return false;
    uintptr_t e = text_end;
    for (size_t k = i + 1; k < text_count; k++) if (text_syms[k].addr > a) { e = text_syms[k].addr; break; }
    *start = a; *end = e;
    return true;
}

// ============================================================================
// pattern search
// ============================================================================
static int parse_pattern(const char *pattern, uint8_t *bytes, uint8_t *mask, int max) {
    int n = 0;
    for (const char *p = pattern; *p && n < max;) {
        while (*p == ' ') p++;
        if (!*p) break;
        if (p[0] == '?' ) { bytes[n] = 0; mask[n] = 0; n++; p += (p[1] == '?') ? 2 : 1; continue; }
        unsigned v; if (sscanf(p, "%2x", &v) != 1) return -1;
        bytes[n] = (uint8_t)v; mask[n] = 1; n++; p += 2;
    }
    return n;
}

int find_pattern(uintptr_t start, uintptr_t end, const char *pattern, uintptr_t *found) {
    uint8_t b[128], m[128];
    int n = parse_pattern(pattern, b, m, sizeof b);
    if (n <= 0 || end <= start || (uintptr_t)n > end - start) return 0;
    int count = 0;
    for (uintptr_t a = start; a + n <= end; a++) {
        const uint8_t *p = (const uint8_t *)a;
        int k = 0;
        for (; k < n; k++) if (m[k] && p[k] != b[k]) break;
        if (k == n) { if (!count && found) *found = a; count++; }
    }
    return count;
}

int find_in_function(const char *fn, const char *pattern, uintptr_t *found) {
    uintptr_t s, e;
    if (!sym_range(fn, &s, &e)) return 0;
    return find_pattern(s, e, pattern, found);
}

int find_calls(uintptr_t start, uintptr_t end, uintptr_t target, uintptr_t *out, int max) {
    int count = 0;
    for (uintptr_t a = start; a + 5 <= end && count < max; a++) {
        const uint8_t *p = (const uint8_t *)a;
        if (p[0] != 0xe8) continue;
        int32_t rel; memcpy(&rel, p + 1, 4);
        if (a + 5 + (intptr_t)rel == target) out[count++] = a;
    }
    return count;
}

// ============================================================================
// x86-64 instruction length (prologue subset, position independent only)
// ============================================================================
static size_t modrm_len(const uint8_t *p, bool *riprel) {
    uint8_t modrm = p[0], mod = modrm >> 6, rm = modrm & 7;
    size_t n = 1;
    if (mod == 3) return n;
    if (rm == 4) { // SIB
        uint8_t sib = p[1]; n++;
        if (mod == 0 && (sib & 7) == 5) n += 4;
    } else if (mod == 0 && rm == 5) { *riprel = true; n += 4; }
    if (mod == 1) n += 1;
    if (mod == 2) n += 4;
    return n;
}

size_t insn_len(const uint8_t *p) {
    size_t n = 0;
    bool opsize = false, rexw = false, rip = false;
    while (p[n] == 0x66) { opsize = true; n++; }
    if ((p[n] & 0xf0) == 0x40) { rexw = (p[n] & 8) != 0; n++; }
    uint8_t op = p[n++];
    switch (op) {
    case 0x50 ... 0x5f: case 0x90: return n;
    case 0x01: case 0x03: case 0x09: case 0x0b: case 0x21: case 0x23: case 0x29: case 0x2b:
    case 0x31: case 0x33: case 0x38: case 0x39: case 0x3a: case 0x3b: case 0x84: case 0x85:
    case 0x88: case 0x89: case 0x8a: case 0x8b: case 0x8d:
        n += modrm_len(p + n, &rip); break;
    case 0x80: case 0x83: case 0xc6:
        n += modrm_len(p + n, &rip) + 1; break;
    case 0xfe: case 0xff: { // inc/dec (and push for ff /6) on memory or register
        uint8_t reg = (p[n] >> 3) & 7;
        if (!(reg == 0 || reg == 1 || (op == 0xff && reg == 6))) return 0;
        n += modrm_len(p + n, &rip); break;
    }
    case 0x81: case 0xc7:
        n += modrm_len(p + n, &rip) + (opsize ? 2 : 4); break;
    case 0xb8 ... 0xbf:
        n += rexw ? 8 : (opsize ? 2 : 4); break;
    case 0x0f: {
        uint8_t op2 = p[n++];
        if (op2 == 0xb6 || op2 == 0xb7 || op2 == 0xbe || op2 == 0xbf || op2 == 0x1f)
            n += modrm_len(p + n, &rip);
        else return 0;
        break;
    }
    default: return 0;
    }
    return rip ? 0 : n;
}

// ============================================================================
// memory: patch text pages, allocate executable stubs within rel32 reach
// ============================================================================
static bool write_code(uintptr_t at, const void *bytes, size_t n) {
    uintptr_t page = at & ~((uintptr_t)vm_page_size - 1);
    size_t len = ((at + n + vm_page_size - 1) & ~((uintptr_t)vm_page_size - 1)) - page;
    if (mach_vm_protect(mach_task_self(), page, len, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS)
        return false;
    memcpy((void *)at, bytes, n);
    if (mach_vm_protect(mach_task_self(), page, len, FALSE, VM_PROT_READ | VM_PROT_EXECUTE) != KERN_SUCCESS)
        return false;
    return !memcmp((void *)at, bytes, n);
}

static uint8_t *pool, *pool_next, *pool_end;
static const size_t POOL_SIZE = 0x10000;

static uint8_t *pool_alloc(size_t n) {
    if (!pool) {
        uintptr_t base = (uintptr_t)image;
        for (uintptr_t delta = 0x05000000; delta < 0x70000000; delta += 0x100000) {
            mach_vm_address_t want = (base + delta + vm_page_size - 1) & ~((uintptr_t)vm_page_size - 1);
            if (mach_vm_allocate(mach_task_self(), &want, POOL_SIZE, VM_FLAGS_FIXED) == KERN_SUCCESS) {
                pool = pool_next = (uint8_t *)want; pool_end = pool + POOL_SIZE; break;
            }
        }
        if (!pool) return NULL;
    }
    n = (n + 15) & ~(size_t)15;
    if (pool_next + n > pool_end) return NULL;
    uint8_t *r = pool_next; pool_next += n; return r;
}

// Stubs are written while the pool is writable, then the whole pool becomes RX once per batch.
static bool pool_set(bool writable) {
    if (!pool) return true;
    vm_prot_t prot = writable ? (VM_PROT_READ | VM_PROT_WRITE) : (VM_PROT_READ | VM_PROT_EXECUTE);
    return mach_vm_protect(mach_task_self(), (mach_vm_address_t)pool, POOL_SIZE, FALSE, prot) == KERN_SUCCESS;
}

static bool in_rel32(uintptr_t from_next, uintptr_t to) {
    intptr_t d = (intptr_t)to - (intptr_t)from_next;
    return d >= INT32_MIN && d <= INT32_MAX;
}

static size_t emit_abs_jmp(uint8_t *p, uintptr_t target) { // jmp qword [rip+0]; dq target
    p[0] = 0xff; p[1] = 0x25; memset(p + 2, 0, 4); memcpy(p + 6, &target, 8); return 14;
}

bool patch_bytes(uintptr_t at, const void *expected, const void *replacement, size_t n) {
    if (expected && memcmp((void *)at, expected, n)) return false;
    return write_code(at, replacement, n);
}

// near stub that jumps to an arbitrary 64-bit address
static uint8_t *near_jump(uintptr_t target) {
    uint8_t *s = pool_alloc(16);
    if (!s || !pool_set(true)) return NULL;
    emit_abs_jmp(s, target);
    return pool_set(false) ? s : NULL;
}

bool hook_function(uintptr_t fn, void *replacement, void **original) {
    if (!fn || !replacement) return false;
    const uint8_t *p = (const uint8_t *)fn;
    size_t len = 0;
    while (len < 5) { size_t k = insn_len(p + len); if (!k) return false; len += k; }
    uint8_t *tramp = pool_alloc(len + 14);
    uint8_t *gate = pool_alloc(16);
    if (!tramp || !gate || !pool_set(true)) return false;
    memcpy(tramp, p, len);
    emit_abs_jmp(tramp + len, fn + len);
    emit_abs_jmp(gate, (uintptr_t)replacement);
    if (!pool_set(false)) return false;
    if (!in_rel32(fn + 5, (uintptr_t)gate)) return false;
    uint8_t jmp[16]; memset(jmp, 0x90, sizeof jmp);
    jmp[0] = 0xe9; int32_t rel = (int32_t)((intptr_t)gate - (intptr_t)(fn + 5)); memcpy(jmp + 1, &rel, 4);
    if (original) *original = tramp;
    return write_code(fn, jmp, len);
}

bool redirect_call(uintptr_t site, uintptr_t expected_target, void *replacement) {
    const uint8_t *p = (const uint8_t *)site;
    if (p[0] != 0xe8) return false;
    int32_t rel; memcpy(&rel, p + 1, 4);
    if (expected_target && site + 5 + (intptr_t)rel != expected_target) return false;
    uint8_t *gate = near_jump((uintptr_t)replacement);
    if (!gate || !in_rel32(site + 5, (uintptr_t)gate)) return false;
    uint8_t call[5] = { 0xe8 };
    int32_t nrel = (int32_t)((intptr_t)gate - (intptr_t)(site + 5)); memcpy(call + 1, &nrel, 4);
    return write_code(site, call, 5);
}

// Save every GPR and flags, call handler(ctx) with an aligned stack and saved x87/SSE state.
// On return: if ctx->resume (original rsp-8) is set, restore everything and `ret` to it,
// otherwise restore everything and fall through to whatever follows the emitted code.
static size_t emit_save_call_restore(uint8_t *p, MidHandler handler) {
    static const uint8_t save[] = {
        0x48, 0x8d, 0x64, 0x24, 0x80,            // lea rsp,[rsp-128]  (skip red zone)
        0x9c,                                    // pushfq
        0x50, 0x51, 0x52, 0x53, 0x55, 0x56, 0x57,// push rax rcx rdx rbx rbp rsi rdi
        0x41, 0x50, 0x41, 0x51, 0x41, 0x52, 0x41, 0x53,
        0x41, 0x54, 0x41, 0x55, 0x41, 0x56, 0x41, 0x57, // push r8..r15
        0x48, 0x89, 0xe7,                        // mov rdi,rsp   (HookCtx*)
        0x48, 0x89, 0xe3,                        // mov rbx,rsp
        0x48, 0xc7, 0x83, 0xf8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // mov qword [rbx+248],0
        0x48, 0x83, 0xe4, 0xf0,                  // and rsp,-16
        0x48, 0x81, 0xec, 0x00, 0x02, 0x00, 0x00,// sub rsp,512
        0x48, 0x0f, 0xae, 0x04, 0x24,            // fxsave64 [rsp]
        0x48, 0xb8                               // mov rax, imm64
    };
    static const uint8_t after_call[] = {
        0xff, 0xd0,                              // call rax
        0x48, 0x0f, 0xae, 0x0c, 0x24,            // fxrstor64 [rsp]
        0x48, 0x8b, 0x83, 0xf8, 0x00, 0x00, 0x00,// mov rax,[rbx+248]
        0x48, 0x85, 0xc0,                        // test rax,rax
    };
    static const uint8_t restore[] = {
        0x48, 0x89, 0xdc,                        // mov rsp,rbx
        0x41, 0x5f, 0x41, 0x5e, 0x41, 0x5d, 0x41, 0x5c,
        0x41, 0x5b, 0x41, 0x5a, 0x41, 0x59, 0x41, 0x58, // pop r15..r8
        0x5f, 0x5e, 0x5d, 0x5b, 0x5a, 0x59, 0x58,// pop rdi rsi rbp rbx rdx rcx rax
        0x9d,                                    // popfq
    };
    static const uint8_t resume_tail[] = { 0x48, 0x8d, 0x64, 0x24, 0x78, 0xc3 }; // lea rsp,[rsp+120]; ret
    static const uint8_t normal_tail[] = { 0x48, 0x8d, 0xa4, 0x24, 0x80, 0x00, 0x00, 0x00 }; // lea rsp,[rsp+128]
    size_t n = 0;
    memcpy(p + n, save, sizeof save); n += sizeof save;
    uintptr_t h = (uintptr_t)handler; memcpy(p + n, &h, 8); n += 8;
    memcpy(p + n, after_call, sizeof after_call); n += sizeof after_call;
    p[n++] = 0x74; p[n++] = (uint8_t)(sizeof restore + sizeof resume_tail); // jz normal
    memcpy(p + n, restore, sizeof restore); n += sizeof restore;
    memcpy(p + n, resume_tail, sizeof resume_tail); n += sizeof resume_tail;
    memcpy(p + n, restore, sizeof restore); n += sizeof restore;
    memcpy(p + n, normal_tail, sizeof normal_tail); n += sizeof normal_tail;
    return n;
}

_Static_assert(offsetof(HookCtx, resume) == 248, "resume slot must sit at original rsp-8");

bool hook_mid(uintptr_t site, MidHandler handler, bool after) {
    const uint8_t *p = (const uint8_t *)site;
    size_t len = 0;
    while (len < 5) { size_t k = insn_len(p + len); if (!k) return false; len += k; }
    uint8_t *g = pool_alloc(256);
    if (!g || !pool_set(true)) return false;
    size_t n = 0;
    if (after) { memcpy(g + n, p, len); n += len; }
    n += emit_save_call_restore(g + n, handler);
    if (!after) { memcpy(g + n, p, len); n += len; }
    n += emit_abs_jmp(g + n, site + len);
    if (!pool_set(false) || !in_rel32(site + 5, (uintptr_t)g)) return false;
    uint8_t jmp[16]; memset(jmp, 0x90, sizeof jmp);
    jmp[0] = 0xe9; int32_t rel = (int32_t)((intptr_t)g - (intptr_t)(site + 5)); memcpy(jmp + 1, &rel, 4);
    return write_code(site, jmp, len);
}
