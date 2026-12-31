#include "wire.h"
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

enum { BLOCK_MAX = 256 << 20 };   // more than anything the pages exchange: a larger length is a broken message
void put(Msg *m, const void *p, size_t n) {
    if (m->n + n > m->cap) { m->cap = (m->n + n) * 2 + 256; m->b = realloc(m->b, m->cap); if (!m->b) abort(); }
    if (n) memcpy(m->b + m->n, p, n);
    m->n += n;
}
static const uint8_t *take(Msg *m, size_t n) {
    if (m->bad || n > m->n - m->at) { m->bad = true; return NULL; }
    m->at += n; return m->b + m->at - n;
}
void get(Msg *m, void *p, size_t n) { const uint8_t *q = take(m, n); if (q) memcpy(p, q, n); else memset(p, 0, n); }
uint16_t msg_u16(Msg *m) { uint16_t v; get(m, &v, sizeof v); return v; }
void put_text(Msg *m, const char *s) { uint32_t n = s ? (uint32_t)strlen(s) + 1 : 0; put(m, &n, sizeof n); put(m, s, n); }
const char *get_text(Msg *m) {
    uint32_t n; get(m, &n, sizeof n); const uint8_t *q = n ? take(m, n) : NULL;
    if (q && q[n - 1]) { m->bad = true; return NULL; }
    return (const char *)q;
}
static size_t used(const uint8_t *p, size_t n) { while (n && !p[n - 1]) n--; return n; }
static void put_bytes(Msg *m, const void *p, size_t n, bool contents) {
    uint8_t there = p != NULL; put(m, &there, 1); if (!there) return;
    uint64_t v[2] = { n, contents ? used(p, n) : 0 }; put(m, v, sizeof v); put(m, p, v[1]);
}
void put_block(Msg *m, const void *p, size_t n, Way way) { put_bytes(m, p, n, way != BACK || n <= SMALL); }
void *get_block(Msg *m, size_t *n, Way way) {
    uint8_t there; uint64_t v[2]; *n = 0; get(m, &there, 1); if (!there) return NULL;
    get(m, v, sizeof v); const uint8_t *q = take(m, v[1]);
    if (m->bad || v[0] > BLOCK_MAX || v[1] > v[0] || m->nown == OWNED_MAX) { m->bad = true; return NULL; }
    void *p = calloc(1, v[0] ?: 1); if (!p) { m->bad = true; return NULL; }
    m->own[m->nown++] = p; memcpy(p, q, v[1]); *n = v[0]; return p;
}
void put_back(Msg *m, const void *p, size_t n) { put_bytes(m, p, n, true); }
void get_back(Msg *m, void *p, size_t n, bool ok, Way way) {
    if (ok) {
        uint8_t there; uint64_t v[2]; get(m, &there, 1); if (!there) return;
        get(m, v, sizeof v); const uint8_t *q = take(m, v[1]);
        if (!m->bad && p && v[0] == n && v[1] <= n) { memcpy(p, q, v[1]); memset((uint8_t *)p + v[1], 0, n - v[1]); return; }
        m->bad = true;
    }
    if (p && way == BACK) memset(p, 0, n);
}
void msg_free(Msg *m) { for (int i = 0; i < m->nown; i++) free(m->own[i]); free(m->b); memset(m, 0, sizeof *m); }

int socket_path(const char *path, void *address) {
    struct sockaddr_un *a = address; memset(a, 0, sizeof *a); a->sun_family = AF_UNIX;
    return strlcpy(a->sun_path, path, sizeof a->sun_path) < sizeof a->sun_path ? (int)sizeof *a : 0;
}
bool io_send(int fd, const void *p, size_t n) {
    for (const uint8_t *q = p; n;) { ssize_t k = send(fd, q, n, 0); if (k < 0 && errno == EINTR) continue; if (k <= 0) return false; q += k; n -= (size_t)k; }
    return true;
}
bool io_read(int fd, void *p, size_t n) {
    for (uint8_t *q = p; n;) { ssize_t k = recv(fd, q, n, 0); if (k < 0 && errno == EINTR) continue; if (k <= 0) return false; q += k; n -= (size_t)k; }
    return true;
}
bool msg_send(int fd, const Msg *m) { uint32_t n = (uint32_t)m->n; return io_send(fd, &n, sizeof n) && io_send(fd, m->b, m->n); }
bool msg_read(int fd, Msg *m) {
    uint32_t n; if (!io_read(fd, &n, sizeof n) || n > BLOCK_MAX) return false;
    msg_free(m); m->b = malloc(n ?: 1); if (!m->b) return false;
    m->n = m->cap = n; return io_read(fd, m->b, n);
}
