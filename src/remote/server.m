#import <Foundation/Foundation.h>
#include "server.h"
#include "../core.h"
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

// A page asks hundreds of small questions in a row, and the main thread looks at its queue once a frame: after an answer it
// stays this long for the next one, so a whole page is read in one visit.
enum { LINGER_MS = 2, STALL_S = 5 };   // and gives up on an app that stopped reading
static atomic_int visitors, seen;
static pthread_mutex_t turn = PTHREAD_MUTEX_INITIALIZER;   // held around every visit
bool remote_pause(void) { return !pthread_mutex_trylock(&turn); }
void remote_resume(void) { pthread_mutex_unlock(&turn); }

static bool left(int fd) { char c; ssize_t k = recv(fd, &c, 1, MSG_PEEK | MSG_DONTWAIT); return !k || (k < 0 && errno != EAGAIN && errno != EINTR); }
static bool answer(int fd, Msg *q) {   // main thread
    do {
        if (left(fd)) return false;   // it gave up waiting: the question is no longer wanted
        uint8_t started = 1; Msg a = { 0 }; bool ok = io_send(fd, &started, 1);
        if (ok) { @autoreleasepool { seam_serve(q, &a); } if (q->bad) ed_log("link", "알 수 없는 요청을 받아 연결을 닫아요"); ok = !q->bad && msg_send(fd, &a); }
        msg_free(&a); if (!ok) return false;
        struct pollfd p = { fd, POLLIN, 0 }; if (poll(&p, 1, LINGER_MS) <= 0) return true;
    } while (msg_read(fd, q));
    return false;
}
static void *visit(void *arg) {
    int fd = (int)(intptr_t)arg; Msg q = { 0 }; uint32_t layout = seam_layout();
    atomic_fetch_add(&visitors, 1); atomic_fetch_add(&seen, 1);
    for (bool on = io_send(fd, &layout, sizeof layout); on;) {
        struct pollfd p = { fd, POLLIN, 0 }; if (poll(&p, 1, -1) < 0 && errno == EINTR) continue;
        __block bool ok = msg_read(fd, &q); if (!ok) break;
        Msg *m = &q; pthread_mutex_lock(&turn); dispatch_sync(dispatch_get_main_queue(), ^{ ok = answer(fd, m); }); pthread_mutex_unlock(&turn); on = ok;
    }
    msg_free(&q); close(fd); atomic_fetch_sub(&visitors, 1); return NULL;
}
static void *door(void *arg) {
    int at = (int)(intptr_t)arg, yes = 1, room = 1 << 20; struct timeval stall = { STALL_S, 0 };
    for (;;) {
        int fd = accept(at, NULL, NULL); uid_t who; gid_t group; pthread_t t;
        if (fd < 0) { if (errno == EINTR || errno == ECONNABORTED) continue; usleep(200000); continue; }
        if (getpeereid(fd, &who, &group) || who != getuid()) { close(fd); continue; }
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes); setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &room, sizeof room); setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &room, sizeof room);
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &stall, sizeof stall); setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &stall, sizeof stall);
        if (pthread_create(&t, NULL, visit, (void *)(intptr_t)fd)) close(fd); else pthread_detach(t);
    }
    return NULL;
}
bool remote_serve(const char *path) {
    struct sockaddr_un a; int len = socket_path(path, &a), fd = len ? socket(AF_UNIX, SOCK_STREAM, 0) : -1; pthread_t t;
    if (fd >= 0) { unlink(path); if (!bind(fd, (struct sockaddr *)&a, (socklen_t)len) && !chmod(path, 0600) && !listen(fd, 8) && !pthread_create(&t, NULL, door, (void *)(intptr_t)fd)) { pthread_detach(t); bridge_init(); ed_log("link", "에디터 앱을 기다려요"); return true; } close(fd); }
    ed_log("link", "에디터 앱과 연결할 통로를 열지 못했어요: %s", len ? strerror(errno) : "설정 폴더 경로가 너무 길어요");
    return false;
}
bool remote_serve_until_left(const char *path, double wait) {
    if (!remote_serve(path)) return false;
    for (double t = 0; !(atomic_load(&seen) && !atomic_load(&visitors)); t += .05) {
        if (!atomic_load(&seen) && t > wait) return false;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, .05, false);
    }
    return true;
}
