// Messages between the editor app and the running game: one request, one answer, over a local socket.
// Values travel as they lie in memory (seam_layout() makes sure both ends agree on that); the zero tail of a block is left out.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
typedef enum { SEND, BACK, BOTH } Way;   // a block the game only reads, only fills, or changes
enum { OWNED_MAX = 16, SMALL = 4096 };   // a BACK block this small also goes out, so what the game leaves alone stays as it was
typedef struct { uint8_t *b; size_t n, cap, at; bool bad; void *own[OWNED_MAX]; int nown; } Msg;

void put(Msg *m, const void *p, size_t n);
void get(Msg *m, void *p, size_t n);                  // zeros and `bad` past the end
void put_text(Msg *m, const char *s);                 // NULL stays NULL
const char *get_text(Msg *m);                         // lives as long as the message
void put_block(Msg *m, const void *p, size_t n, Way way);
void *get_block(Msg *m, size_t *n, Way way);          // zero-filled memory owned by the message, or NULL when NULL was sent
void put_back(Msg *m, const void *p, size_t n);
void get_back(Msg *m, void *p, size_t n, bool ok, Way way);   // not ok: a BACK block is cleared, a BOTH block stays
void msg_free(Msg *m);
uint16_t msg_u16(Msg *m);
static inline size_t bytes_of(long long count, size_t each) { return count > 0 ? (size_t)count * each : 0; }

int socket_path(const char *path, void *address);     // fills a sockaddr_un; 0 when the path is too long, else its length
bool io_send(int fd, const void *p, size_t n);
bool io_read(int fd, void *p, size_t n);
bool msg_send(int fd, const Msg *m);
bool msg_read(int fd, Msg *m);
uint32_t seam_layout(void);
