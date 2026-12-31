#import <Foundation/Foundation.h>
#include "client.h"
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

enum { WAIT_MS = 3000 };   // the game may be simulating: longer than this and the page gives up (the next beat connects again)
typedef struct { int fd; pthread_mutex_t lock; } Line;
static Line pages = { -1, PTHREAD_MUTEX_INITIALIZER }, pulse_line = { -1, PTHREAD_MUTEX_INITIALIZER };
static _Thread_local bool pulse_thread;
static char where[1100], log_file[1100];
static _Atomic double last_beat;

void remote_path(const char *socket, const char *log) { strlcpy(where, socket, sizeof where); strlcpy(log_file, log, sizeof log_file); }
void ed_log(const char *tag, const char *fmt, ...) {
    char s[2000]; va_list v; va_start(v, fmt); vsnprintf(s, sizeof s, fmt, v); va_end(v);
    FILE *f = log_file[0] ? fopen(log_file, "a") : stderr; if (!f) return;
    time_t now = time(NULL); struct tm t; char d[32]; localtime_r(&now, &t); strftime(d, sizeof d, "%F %T", &t);
    fprintf(f, "%s [%s] %s\n", d, tag, s); if (f != stderr) fclose(f);
}
static void hang_up(Line *l) { if (l->fd >= 0) close(l->fd); l->fd = -1; }
static Link dial(Line *l) {
    hang_up(l); struct sockaddr_un a; int len = socket_path(where, &a), yes = 1, room = 1 << 20; uint32_t layout; struct timeval wait = { 2, 0 }, none = { 0 };
    int fd = len ? socket(AF_UNIX, SOCK_STREAM, 0) : -1; if (fd < 0) return LINK_NONE;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes); setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &room, sizeof room); setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &room, sizeof room);
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof wait);
    if (connect(fd, (struct sockaddr *)&a, (socklen_t)len) || !io_read(fd, &layout, sizeof layout)) { close(fd); return LINK_NONE; }
    if (layout != seam_layout()) { close(fd); return LINK_OLD; }
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &none, sizeof none); l->fd = fd; return LINK_OK;
}
Link remote_open(void) { pthread_mutex_lock(&pages.lock); Link k = dial(&pages); pthread_mutex_unlock(&pages.lock); return k; }
void remote_close(void) { pthread_mutex_lock(&pages.lock); hang_up(&pages); pthread_mutex_unlock(&pages.lock); }
bool remote_up(void) { pthread_mutex_lock(&pages.lock); bool up = pages.fd >= 0; pthread_mutex_unlock(&pages.lock); return up; }

void call_begin(Call *c, int fn) { memset(c, 0, sizeof *c); uint16_t v = (uint16_t)fn; put(&c->q, &v, sizeof v); }
static bool ready(int fd, int ms) { struct pollfd p = { fd, POLLIN, 0 }; int k; while ((k = poll(&p, 1, ms)) < 0 && errno == EINTR) {} return k > 0; }
bool call_run(Call *c) {
    Line *l = pulse_thread ? &pulse_line : &pages; uint8_t started;
    pthread_mutex_lock(&l->lock);
    bool ok = l->fd >= 0 && msg_send(l->fd, &c->q) && ready(l->fd, pulse_thread ? -1 : WAIT_MS) && io_read(l->fd, &started, 1) && msg_read(l->fd, &c->a);
    if (!ok) hang_up(l);
    pthread_mutex_unlock(&l->lock); return ok;
}
void call_end(Call *c) { msg_free(&c->q); msg_free(&c->a); }
const char *keep_text(const char *s) {
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER; static struct Kept { struct Kept *next; char s[]; } *all; if (!s) return NULL;
    pthread_mutex_lock(&lock); struct Kept *k = all; while (k && strcmp(k->s, s)) k = k->next;
    if (!k && (k = malloc(sizeof *k + strlen(s) + 1))) { strcpy(k->s, s); k->next = all; all = k; }
    pthread_mutex_unlock(&lock); return k ? k->s : NULL;
}

static double now(void) { return (double)clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9; }
double remote_quiet(void) { return now() - atomic_load(&last_beat); }
void remote_watch(void (^beat)(Link, const Pulse *)) {
    atomic_store(&last_beat, now());
    [NSThread detachNewThreadWithBlock:^{
        pulse_thread = true; dispatch_semaphore_t heard = dispatch_semaphore_create(0);
        for (;; usleep(250000)) @autoreleasepool {
            Link k = pulse_line.fd >= 0 ? LINK_OK : dial(&pulse_line); Pulse p = { 0 };
            if (k == LINK_OK) { p = bridge_pulse(); if (pulse_line.fd < 0) k = LINK_NONE; }
            atomic_store(&last_beat, now());
            dispatch_async(dispatch_get_main_queue(), ^{ beat(k, k == LINK_OK ? &p : NULL); dispatch_semaphore_signal(heard); });
            dispatch_semaphore_wait(heard, DISPATCH_TIME_FOREVER);
        }
    }];
}

// ---- the functions that cannot cross as they are (bridge.h) ----
const FeatureState *feature_state(FeatureId f) {
    static FeatureState s[F_COUNT]; FeatureWire w = bridge_feature(f); FeatureState *o = &s[f];
    o->name = keep_text(w.name); o->ok = w.ok; o->skipped = w.skipped; strlcpy(o->why, w.why, sizeof o->why); return o;
}
NSString *record_forecast_history(void) { char *s = bridge_forecast_history(); NSString *t = s ? @(s) : nil; free(s); return t ?: @"기록을 확인할 수 없어요."; }
void offer_watch(NSArray<NSDictionary *> *legs) {
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:legs ?: @[] format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (d) bridge_offer_watch(d.bytes, (int)d.length);
}
void stove_analyze_async(StoveReport *r, uint64_t revision, void (^done)(bool, bool)) {
    int job = bridge_stove_start(revision);
    [NSTimer scheduledTimerWithTimeInterval:.2 repeats:YES block:^(NSTimer *t) {
        bool stale = false; int k = job && remote_up() ? bridge_stove_result(job, r, &stale) : JOB_GONE; if (k == JOB_RUNNING) return;
        [t invalidate]; if (k == JOB_GONE) { memset(r, 0, sizeof *r); strlcpy(r->error, "게임과 연결이 끊겨 분석을 마치지 못했어요. 다시 눌러 주세요.", sizeof r->error); }
        done(k == JOB_DONE, stale);
    }];
}
