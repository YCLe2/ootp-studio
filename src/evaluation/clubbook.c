#include "clubbook.h"
#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static void put(BookLine *l, const char *s, size_t n) { if (l->n + n + 3 > sizeof l->s) { l->full = true; return; } memcpy(l->s + l->n, s, n); l->n += n; l->s[l->n] = 0; }
static void puts_in(BookLine *l, const char *s) { put(l, s, strlen(s)); }
static void quoted(BookLine *l, const char *v) {
    puts_in(l, "\""); bool gap = false;
    for (const char *c = v ? v : ""; *c; c++) {
        const char *end; if (*c == '<' && (c[1] == '/' || (c[1] >= 'a' && c[1] <= 'z') || (c[1] >= 'A' && c[1] <= 'Z')) && (end = strchr(c, '>'))) { c = end; continue; }
        if ((unsigned char)*c <= ' ') { if (!gap) puts_in(l, " "); gap = true; continue; }
        gap = false; if (*c == '"' || *c == '\\') puts_in(l, "\\"); put(l, c, 1);
    }
    puts_in(l, "\"");
}
static void key(BookLine *l, const char *name) { puts_in(l, ",\""); puts_in(l, name); puts_in(l, "\":"); }
static void number(BookLine *l, double v) { char t[40]; if (!isfinite(v)) { puts_in(l, "null"); return; } snprintf(t, sizeof t, v == floor(v) && fabs(v) < 1e15 ? "%.0f" : "%.5g", v); puts_in(l, t); }
void line_open(BookLine *l, const char *what) { l->n = 0; l->full = false; puts_in(l, "{\"what\":"); quoted(l, what); }
void line_num(BookLine *l, const char *name, double v) { key(l, name); number(l, v); }
void line_nums(BookLine *l, const char *name, const float *v, int n) { key(l, name); puts_in(l, "["); for (int i = 0; i < n; i++) { if (i) puts_in(l, ","); number(l, v[i]); } puts_in(l, "]"); }
void line_text(BookLine *l, const char *name, const char *v) { key(l, name); quoted(l, v); }
void line_raw(BookLine *l, const char *name, const char *json) { key(l, name); puts_in(l, json); }
bool line_write(BookLine *l, const char *path) {
    if (l->full) return false;
    puts_in(l, "}\n"); int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644); if (fd < 0) return false;
    bool ok = write(fd, l->s, l->n) == (ssize_t)l->n; return !close(fd) && ok;
}

HoldCause hold_cause(HoldFacts f) { return f.hurt > 0 ? HOLD_HURT : f.least > 0 ? HOLD_LEAST : f.rehab > 0 ? HOLD_REHAB : f.foreign_full ? HOLD_FOREIGN : f.seat || f.swap ? HOLD_MISSED : f.worse ? HOLD_LOCKED : HOLD_WORST; }
const char *hold_name(HoldCause c) { static const char *const n[HOLD_CAUSES] = { "부상 중", "IL 최소 기간", "재활 경기", "외국인 한도", "복귀시킬 수 있었는데 안 함", "더 약한 선수가 있지만 마이너로 못 내림", "뛰는 선수들보다 낫지 않음" }; return (unsigned)c < HOLD_CAUSES ? n[c] : ""; }
bool hold_rule(HoldCause c) { return c <= HOLD_FOREIGN; }

double pythagoras(double scored, double allowed, double x, double games) { if (!(scored > 0 || allowed > 0)) return NAN; double a = pow(scored, x), b = pow(allowed, x); return games * a / (a + b); }

enum { MODEL_MOST = 1 << 22 };
static ssize_t whole(const char *path, char *buf) { int fd = open(path, O_RDONLY); if (fd < 0) return -1; ssize_t n = read(fd, buf, MODEL_MOST); close(fd); return n; }
static bool keep(const char *file, int season, const char *engine, const char *note) {
    static char now[MODEL_MOST], old[MODEL_MOST]; static BookLine l; char dir[1200], at[1500], name[300]; strlcpy(dir, file, sizeof dir); char *cut = strrchr(dir, '/'); if (!cut) return false;
    strlcpy(name, cut + 1, sizeof name); *cut = 0; strlcat(dir, "/models", sizeof dir); ssize_t n = whole(file, now); if (n <= 0 || n == MODEL_MOST) return false;
    mkdir(dir, 0755); int k = 1;
    for (;; k++) { snprintf(at, sizeof at, "%s/%s.%d.%d", dir, name, season, k); ssize_t was = whole(at, old); if (was < 0) break; if (was == n && !memcmp(now, old, (size_t)n)) return true; }
    int fd = open(at, O_WRONLY | O_CREAT | O_EXCL, 0444); if (fd < 0) return false;
    bool ok = write(fd, now, (size_t)n) == n; ok = !close(fd) && ok; if (!ok) { unlink(at); return false; }
    line_open(&l, "model"); line_text(&l, "file", strrchr(at, '/') + 1); line_num(&l, "season", season); line_text(&l, "engine", engine); line_text(&l, "note", note); snprintf(at, sizeof at, "%s/index.jsonl", dir); return line_write(&l, at);
}
bool model_keep(const char *file, int season, const char *engine, const char *note) {   // the growth and the season networks learn side by side
    static pthread_mutex_t one = PTHREAD_MUTEX_INITIALIZER; pthread_mutex_lock(&one); bool ok = keep(file, season, engine, note); pthread_mutex_unlock(&one); return ok;
}
