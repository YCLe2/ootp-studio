// Season stat lines on PLAYER (27.6.89): PTRARRAY of BASIC_BATTING_STATS at +0x1348 (count +0x1354),
// BASIC_PITCHING_STATS at +0x1448 (count +0x1454). A line is keyed like
// PLAYER::get_season_batting_stats reads it: +0x20 year (short), +0x24 team, +0x2c league,
// +0x30 league level, +0x31 split (1 all, 2 vs LHP, 3 vs RHP).
// The counts are compact (BATTING_STATS::operator+=(BASIC_BATTING_STATS const&) and the pitching
// one widen them): batting AB s16 0x34, H s16 0x36, BB s16 0x42, 2B u8 0x4a, 3B u8 0x4b,
// HR u8 0x4c, IBB u8 0x4e, SF u8 0x51, HP u8 0x52. Pitching IP s16 0x34 + outs u8 0x4e,
// H s16 0x3a, K s16 0x3c, BB s16 0x42, ER s16 0x46, HR u8 0x59, IBB u8 0x5c, HP u8 0x5e.
#ifndef OOTP_STATLINE_H
#define OOTP_STATLINE_H
#include "game.h"
#include <stdio.h>

typedef struct { double ab, h, d, t, hr, bb, ibb, hp, sf; } StatBat;
typedef struct { double ip, k, bb, ibb, hp, hr, er; } StatPit;

static inline bool sl_key(const uint8_t *s, int season, int league, int split, int team) {
    return s && rd16(s, 0x20) == season && rd32(s, 0x2c) == league && s[0x31] == split && rd32(s, 0x24) > 0 &&
           (team == 0 || (team > 0 ? rd32(s, 0x24) == team : rd32(s, 0x24) != -team));
}
static int sl_rejected;
static inline void sl_reject(const uint8_t *l, const char *kind) {
    if (sl_rejected++ == 0)
        ed_log("stats", "%s 기록 줄 건너뜀: %d %d %d %d %d %d %d (팀 %d 레벨 %d)", kind,
               rd16(l, 0x34), rd16(l, 0x36), rd16(l, 0x3a), rd16(l, 0x3c), rd16(l, 0x42), l[0x4c], l[0x4e], rd32(l, 0x24), l[0x30]);
}
// team: 0 every team in the league that season, > 0 only that team, < 0 every team but -team
static inline void sl_bat(const uint8_t *p, int season, int league, int split, int team, StatBat *o) {
    memset(o, 0, sizeof *o);
    int n = rd32(p, 0x1354); uint8_t **arr = rdptr(p, 0x1348);
    if (!arr || n <= 0 || n > 5000 || season <= 0) return;
    for (int i = 0; i < n; i++) {
        const uint8_t *l = arr[i]; if (!sl_key(l, season, league, split, team)) continue;
        int ab = rd16(l, 0x34), h = rd16(l, 0x36), bb = rd16(l, 0x42), d = l[0x4a], t = l[0x4b], hr = l[0x4c];
        int ibb = l[0x4e], sf = l[0x51], hp = l[0x52];
        if (ab < 0 || ab > 800 || h < 0 || h > ab || d + t + hr > h || bb < 0 || bb > 300 || ibb > bb) { sl_reject(l, "타격"); continue; }
        o->ab += ab; o->h += h; o->d += d; o->t += t; o->hr += hr; o->bb += bb; o->ibb += ibb; o->hp += hp; o->sf += sf;
    }
}
static inline void sl_pit(const uint8_t *p, int season, int league, int team, StatPit *o) {
    memset(o, 0, sizeof *o);
    int n = rd32(p, 0x1454); uint8_t **arr = rdptr(p, 0x1448);
    if (!arr || n <= 0 || n > 5000 || season <= 0) return;
    for (int i = 0; i < n; i++) {
        const uint8_t *l = arr[i]; if (!sl_key(l, season, league, 1, team)) continue;
        int ip = rd16(l, 0x34), outs = l[0x4e], k = rd16(l, 0x3c), bb = rd16(l, 0x42), er = rd16(l, 0x46);
        int hr = l[0x59], ibb = l[0x5c], hp = l[0x5e];
        if (ip < 0 || ip > 400 || outs > 2 || k < 0 || k > 500 || bb < 0 || bb > 300 || er < 0 || ibb > bb) { sl_reject(l, "투구"); continue; }
        o->ip += ip + outs / 3.0; o->k += k; o->bb += bb; o->ibb += ibb; o->hp += hp; o->hr += hr; o->er += er;
    }
}
#endif
