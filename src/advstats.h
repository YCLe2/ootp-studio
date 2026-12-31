// Advanced stats on PLAYER (27.6.x Steam build, x86_64): OPS+/wRC+, fielding (ZR, framing, arm,
// per-position lines) and Statcast (batted ball, pitch value). Offsets were read from the code that
// uses them; the function each one comes from is named beside it.
//
// Two kinds of data:
//  - Season lines: PTRARRAYs of compact per-season records (pointer array +0, count +0xc), kept for
//    the player's career. These always exist.
//  - The "active" cache: full stat objects embedded in PLAYER that the game fills for the year,
//    team and league a stats screen or a worker asked for (FILL_ACTIVE_STATCAST::execute). Read
//    them only right after the game filled them; they hold whatever the last fill selected.
#ifndef OOTP_ADVSTATS_H
#define OOTP_ADVSTATS_H
#include "game.h"
#include <math.h>
#include <stdlib.h>

static inline double rdf64(const void *p, size_t off) { double v; memcpy(&v, (const char *)p + off, 8); return v; }
static inline float rdf32(const void *p, size_t off) { float v; memcpy(&v, (const char *)p + off, 4); return v; }

// ---- The active cache inside PLAYER (FILL_ACTIVE_STATCAST::execute, sort_player_by_active_*_X)
enum {
    P_ACT_BAT = 0x100,      // BATTING_STATS
    P_ACT_PIT = 0x260,      // PITCHING_STATS
    P_ACT_FLD = 0x470,      // FIELDING_STATS
    P_ACT_BBD_BAT = 0x558,  // BATTED_BALL_DATA, as a hitter
    P_ACT_BBD_PIT = 0x5f0,  // BATTED_BALL_DATA, allowed as a pitcher
    P_ACT_PVD_PIT = 0x688,  // PITCH_VALUE_DATA, as a pitcher
    P_ACT_PVD_BAT = 0x738,  // PITCH_VALUE_DATA, as a hitter
};

// BATTING_STATS doubles, written by BATTING_STATS::calc_league_adj_stats.
enum { BS_WOBA = 0xe0, BS_OPS = 0xe8, BS_OPS_PLUS = 0xf8, BS_WAR = 0x100,
       BS_WRC = 0x120, BS_WRC_PLUS = 0x128, BS_WRAA = 0x130 };

typedef struct { double woba, ops, ops_plus, wrc, wrc_plus, wraa, war; } AdvBat;
static inline void adv_active_bat(const uint8_t *p, AdvBat *o) {
    const uint8_t *s = p + P_ACT_BAT;
    o->woba = rdf64(s, BS_WOBA); o->ops = rdf64(s, BS_OPS); o->ops_plus = rdf64(s, BS_OPS_PLUS);
    o->wrc = rdf64(s, BS_WRC); o->wrc_plus = rdf64(s, BS_WRC_PLUS); o->wraa = rdf64(s, BS_WRAA);
    o->war = rdf64(s, BS_WAR);
}

// FIELDING_STATS (sort_player_by_active_fielding_stats_*, FIELDING_STATS::operator+=). ZR is computed
// by FIELDING_STATS::calc_zr from the zone opportunities; season lines do not store it. For a season's ZR
// or Fielding RV use g_season_zr / g_fielding_runs (game.h), which run the game's own code.
enum { FS_POS = 0x2e /* u16 */, FS_G = 0x30, FS_GS = 0x34, FS_TC = 0x38, FS_A = 0x3c, FS_PO = 0x40,
       FS_E = 0x44, FS_DP = 0x48, FS_TP = 0x4c, FS_PB = 0x50, FS_SBA = 0x54, FS_RTO = 0x58, FS_ER = 0x5c,
       FS_IP = 0x60, FS_IP_OUTS = 0x64,
       FS_PCT = 0x78, FS_RNG = 0x80, FS_RTO_PCT = 0x88, FS_CERA = 0x90, FS_ZR = 0x98, FS_EFF = 0xa0,
       FS_OPPS = 0xa8 /* int[6] */, FS_MADE = 0xc0 /* int[6] */, FS_FRAMING = 0xd8, FS_ARM = 0xe0 };

typedef struct {
    int pos, g, gs, tc, a, po, e, dp, ip, ip_outs, opps[6], made[6];
    double pct, rng, zr, eff, framing, arm;
} AdvFld;
static inline void adv_active_fld(const uint8_t *p, AdvFld *o) {
    const uint8_t *s = p + P_ACT_FLD;
    o->pos = (uint16_t)rd16(s, FS_POS);
    o->g = rd32(s, FS_G); o->gs = rd32(s, FS_GS); o->tc = rd32(s, FS_TC); o->a = rd32(s, FS_A);
    o->po = rd32(s, FS_PO); o->e = rd32(s, FS_E); o->dp = rd32(s, FS_DP);
    o->ip = rd32(s, FS_IP); o->ip_outs = rd32(s, FS_IP_OUTS);
    for (int i = 0; i < 6; i++) { o->opps[i] = rd32(s, FS_OPPS + 4 * i); o->made[i] = rd32(s, FS_MADE + 4 * i); }
    o->pct = rdf64(s, FS_PCT); o->rng = rdf64(s, FS_RNG); o->zr = rdf64(s, FS_ZR); o->eff = rdf64(s, FS_EFF);
    o->framing = rdf64(s, FS_FRAMING); o->arm = rdf64(s, FS_ARM);
}

// ---- Season fielding lines: BASIC_FIELDING_STATS, one per season, league, level, team and position
// (PLAYER::get_season_fielding_stats, FIELDING_STATS::operator+=(BASIC_FIELDING_STATS const&)).
// Position: 1 P, 2 C, 3 1B, 4 2B, 5 3B, 6 SS, 7 LF, 8 CF, 9 RF.
enum { P_FLD_LINES = 0x1508, P_FLD_COUNT = 0x1514 };
enum { BF_YEAR = 0x20 /* s16 */, BF_TEAM = 0x24, BF_LEAGUE = 0x28, BF_LEVEL = 0x2c /* u8 */, BF_SPLIT = 0x2d /* u8, the game sums <= 1 */, BF_POS = 0x2e /* u8 */,
       BF_TC = 0x30, BF_A = 0x32, BF_PO = 0x34, BF_ER = 0x36, BF_IP = 0x38, BF_G = 0x3a, BF_GS = 0x3c,
       BF_E = 0x3e, BF_DP = 0x40, BF_TP = 0x42, BF_PB = 0x44, BF_SBA = 0x46, BF_RTO = 0x48, BF_IP_OUTS = 0x4a,
       BF_OPPS = 0x52 /* s16[6] */, BF_MADE = 0x5e /* s16[6] */, BF_FRAMING = 0x6c /* f32 */, BF_ARM = 0x70 /* f32 */ };

typedef struct { double g, gs, tc, a, po, e, dp, ip, opps[6], made[6], framing, arm, sba, rto; } AdvFldLine;

// Sums the player's lines for one season (league season year) and league. pos 0 every position;
// team 0 every team, > 0 only that team, < 0 every team but -team (as statline.h).
// Returns the number of lines summed.
static inline int adv_fld_season(const uint8_t *p, int season, int league, int pos, int team, AdvFldLine *o) {
    memset(o, 0, sizeof *o);
    int n = rd32(p, P_FLD_COUNT), used = 0; uint8_t **arr = rdptr(p, P_FLD_LINES);
    if (!arr || n <= 0 || n > 5000 || season <= 0) return 0;
    for (int i = 0; i < n; i++) {
        const uint8_t *l = arr[i];
        if (!l || rd16(l, BF_YEAR) != season || rd32(l, BF_LEAGUE) != league || rd32(l, BF_TEAM) <= 0 || l[BF_SPLIT] > 1) continue;
        if (pos && l[BF_POS] != pos) continue;
        if (team > 0 ? rd32(l, BF_TEAM) != team : team < 0 && rd32(l, BF_TEAM) == -team) continue;
        int g = rd16(l, BF_G), ip = rd16(l, BF_IP), outs = rd16(l, BF_IP_OUTS);
        if (g < 0 || g > 200 || ip < 0 || ip > 2000 || outs < 0 || outs > 2) continue;
        o->g += g; o->gs += rd16(l, BF_GS); o->tc += rd16(l, BF_TC); o->a += rd16(l, BF_A);
        o->po += rd16(l, BF_PO); o->e += rd16(l, BF_E); o->dp += rd16(l, BF_DP); o->ip += ip + outs / 3.0;
        for (int k = 0; k < 6; k++) { o->opps[k] += rd16(l, BF_OPPS + 2 * k); o->made[k] += rd16(l, BF_MADE + 2 * k); }
        o->framing += rdf32(l, BF_FRAMING); o->arm += rdf32(l, BF_ARM);
        o->sba += rd16(l, BF_SBA); o->rto += rd16(l, BF_RTO);
        used++;
    }
    return used;
}

// ---- Statcast season lines (PLAYER::make_active_batted_ball_stats / make_active_pitch_run_value_stats).
// Both record kinds start with the same key: +0x8 year (s16), +0xc league (clear_season_stats looks it up by that), +0x10 level (u8), +0x14 team.
enum { P_BBD_BAT_LINES = 0x1408, P_BBD_BAT_COUNT = 0x1414,
       P_BBD_PIT_LINES = 0x14c8, P_BBD_PIT_COUNT = 0x14d4,
       P_PVD_BAT_LINES = 0x1428, P_PVD_BAT_COUNT = 0x1434,
       P_PVD_PIT_LINES = 0x14e8, P_PVD_PIT_COUNT = 0x14f4 };
enum { SC_YEAR = 0x8, SC_LEAGUE = 0xc, SC_LEVEL = 0x10, SC_TEAM = 0x14 };

// BATTED_BALL_DATA (BATTED_BALL_DATA::get_stat, ids 1205-1233 hitter / 1305-1333 pitcher).
enum { BB_PULL = 0x18, BB_CENT = 0x1c, BB_OPPO = 0x20, BB_SOFT = 0x24, BB_MED = 0x28, BB_SOLID = 0x2c,
       BB_GB = 0x30, BB_FB = 0x34, BB_LD = 0x38, BB_IFFB = 0x3c,             // int; BIP = GB+FB+LD+IFFB,
                                                                        // FB% and HR/FB use FB+IFFB
       BB_HR = 0x40, BB_IFH = 0x42, BB_BUNT_H = 0x44, BB_BUNTS = 0x46,       // u16
       BB_EV_SUM = 0x48, BB_LA_SUM = 0x4c, BB_EV_MAX = 0x50 /* f32 */,       // EV mph
       BB_BARRELS = 0x54, BB_HARD = 0x58,
       BB_XBACON = 0x60, BB_XSLGCON = 0x68, BB_XWOBACON = 0x70,              // doubles
       BB_XBA = 0x78, BB_XSLG = 0x80, BB_XWOBA = 0x88, BB_XERA = 0x90 };

// PITCH_VALUE_DATA (PITCH_VALUE_DATA::get_stat, ids 1405-1465 pitcher / 1505-1565 hitter).
// Pitch types for PV_TYPE_N: 0 FB, 1 SL, 2 CB, 3 SC, 4 FO, 5 CH, 6 SI, 7 SP, 8 KN, 9 CT, 10 CC, 11 KC.
enum { PV_PITCHES = 0x18, PV_SWINGS = 0x1c, PV_O_SWINGS = 0x20, PV_WHIFFS = 0x24, PV_CHASES = 0x28,
       PV_ZONE = 0x30 /* int[9], zones 1-9 */, PV_ZONE_X = 0x54, PV_ZONE_OUT = 0x58 /* int[4], zones 11-14 */,
       PV_RV_FB = 0x68, PV_RV_BR = 0x6c, PV_RV_OFF = 0x70, PV_RV = 0x74, // f32 run values, pitcher's view
       PV_FB_VELO_SUM = 0x78, PV_TYPE_N = 0x7c /* int[12] */ };

typedef struct {
    double bip, gb, fb, ld, iffb, hr, pull, cent, oppo, soft, med, solid, ev_sum, la_sum, ev_max, barrels, hard;
    double xba, xslg, xwoba;   // weighted by BIP across lines
} AdvBBD;

static inline bool sc_key(const uint8_t *s, int season, int league, int team) {
    return s && rd16(s, SC_YEAR) == season && rd32(s, SC_LEAGUE) == league && rd32(s, SC_TEAM) > 0 &&
           (team == 0 || (team > 0 ? rd32(s, SC_TEAM) == team : rd32(s, SC_TEAM) != -team));
}

// pitcher: false the hitter's batted balls, true those allowed as a pitcher.
static inline int adv_bbd_season(const uint8_t *p, bool pitcher, int season, int league, int team, AdvBBD *o) {
    memset(o, 0, sizeof *o);
    int n = rd32(p, pitcher ? P_BBD_PIT_COUNT : P_BBD_BAT_COUNT), used = 0;
    uint8_t **arr = rdptr(p, pitcher ? P_BBD_PIT_LINES : P_BBD_BAT_LINES);
    if (!arr || n <= 0 || n > 5000 || season <= 0) return 0;
    for (int i = 0; i < n; i++) {
        const uint8_t *l = arr[i]; if (!sc_key(l, season, league, team)) continue;
        double gb = rd32(l, BB_GB), fb = rd32(l, BB_FB), ld = rd32(l, BB_LD), iffb = rd32(l, BB_IFFB);
        double bip = gb + fb + ld + iffb;
        if (gb < 0 || fb < 0 || ld < 0 || iffb < 0 || bip > 1000) continue;
        o->bip += bip; o->gb += gb; o->fb += fb; o->ld += ld; o->iffb += iffb;
        o->hr += (uint16_t)rd16(l, BB_HR);
        o->pull += rd32(l, BB_PULL); o->cent += rd32(l, BB_CENT); o->oppo += rd32(l, BB_OPPO);
        o->soft += rd32(l, BB_SOFT); o->med += rd32(l, BB_MED); o->solid += rd32(l, BB_SOLID);
        o->ev_sum += rd32(l, BB_EV_SUM); o->la_sum += rd32(l, BB_LA_SUM);
        if (rdf32(l, BB_EV_MAX) > o->ev_max) o->ev_max = rdf32(l, BB_EV_MAX);
        o->barrels += rd32(l, BB_BARRELS); o->hard += rd32(l, BB_HARD);
        o->xba += rdf64(l, BB_XBA) * bip; o->xslg += rdf64(l, BB_XSLG) * bip; o->xwoba += rdf64(l, BB_XWOBA) * bip;
        used++;
    }
    if (o->bip > 0) { o->xba /= o->bip; o->xslg /= o->bip; o->xwoba /= o->bip; }
    return used;
}
static inline double adv_bbd_avg_ev(const AdvBBD *b) { return b->bip > 0 ? b->ev_sum / b->bip : 0; }
static inline double adv_bbd_avg_la(const AdvBBD *b) { return b->bip > 0 ? b->la_sum / b->bip : 0; }
static inline double adv_bbd_barrel_pct(const AdvBBD *b) { return b->bip > 0 ? 100 * b->barrels / b->bip : 0; }
static inline double adv_bbd_hard_pct(const AdvBBD *b) { return b->bip > 0 ? 100 * b->hard / b->bip : 0; }

typedef struct {
    double pitches, swings, o_swings, whiffs, chases, zone, zone_x, zone_out, rv_fb, rv_br, rv_off, rv;
    double fb_velo_sum, type_n[12];
} AdvPVD;

// pitcher: false pitches seen as a hitter, true pitches thrown. Run values are the pitcher's view;
// the game shows them negated for a hitter.
static inline int adv_pvd_season(const uint8_t *p, bool pitcher, int season, int league, int team, AdvPVD *o) {
    memset(o, 0, sizeof *o);
    int n = rd32(p, pitcher ? P_PVD_PIT_COUNT : P_PVD_BAT_COUNT), used = 0;
    uint8_t **arr = rdptr(p, pitcher ? P_PVD_PIT_LINES : P_PVD_BAT_LINES);
    if (!arr || n <= 0 || n > 5000 || season <= 0) return 0;
    for (int i = 0; i < n; i++) {
        const uint8_t *l = arr[i]; if (!sc_key(l, season, league, team)) continue;
        int pi = rd32(l, PV_PITCHES);
        if (pi < 0 || pi > 10000 || rd32(l, PV_SWINGS) > pi) continue;
        o->pitches += pi; o->swings += rd32(l, PV_SWINGS); o->o_swings += rd32(l, PV_O_SWINGS);
        o->whiffs += rd32(l, PV_WHIFFS); o->chases += rd32(l, PV_CHASES);
        for (int k = 0; k < 9; k++) o->zone += rd32(l, PV_ZONE + 4 * k);
        o->zone_x += rd32(l, PV_ZONE_X);
        for (int k = 0; k < 4; k++) o->zone_out += rd32(l, PV_ZONE_OUT + 4 * k);
        o->rv_fb += rdf32(l, PV_RV_FB); o->rv_br += rdf32(l, PV_RV_BR); o->rv_off += rdf32(l, PV_RV_OFF);
        o->rv += rdf32(l, PV_RV); o->fb_velo_sum += rd32(l, PV_FB_VELO_SUM);
        for (int k = 0; k < 12; k++) o->type_n[k] += rd32(l, PV_TYPE_N + 4 * k);
        used++;
    }
    return used;
}
static inline double adv_pvd_whiff_pct(const AdvPVD *v) { return v->swings > 0 ? 100 * v->whiffs / v->swings : 0; }
static inline double adv_pvd_zone_pct(const AdvPVD *v) { return v->pitches > 0 ? 100 * v->zone / v->pitches : 0; }
// Chase: swings at pitches outside the zone (get_stat divides by pitches minus the nine zone counts).
static inline double adv_pvd_chase_pct(const AdvPVD *v) { double out = v->pitches - v->zone; return out > 0 ? 100 * v->o_swings / out : 0; }
// Average fastball, mph: four-seamers, sinkers and cutters (PITCH_VALUE_DATA::pi_by_type). NAN without one.
static inline double adv_pvd_velo(const AdvPVD *v) { double n = v->type_n[0] + v->type_n[6] + v->type_n[9]; return n > 0 ? v->fb_velo_sum / n : NAN; }
static inline double adv_fld_pct(const AdvFldLine *f) { double n = f->po + f->a + f->e; return n > 0 ? (f->po + f->a) / n : NAN; }   // NAN without a chance

// ---- The rows a profile lists: each season, club and (fielding) position he has lines for, newest season first.
typedef struct { int year, team, league, level, pos; double size; } AdvKey;   // size: innings or pitches / balls in play, the larger first within a season
static inline int adv_key_add(AdvKey *k, int n, int cap, AdvKey x) {
    for (int i = 0; i < n; i++) if (k[i].year == x.year && k[i].team == x.team && k[i].league == x.league && k[i].pos == x.pos) { k[i].size += x.size; return n; }
    if (n < cap) k[n++] = x;
    return n;
}
static inline int adv_key_cmp(const void *a, const void *b) {
    const AdvKey *x = a, *y = b;
    return x->year != y->year ? y->year - x->year : x->level != y->level ? x->level - y->level : (x->size < y->size) - (x->size > y->size);
}
static inline int adv_fld_keys(const uint8_t *p, AdvKey *k, int cap) {
    int n = rd32(p, P_FLD_COUNT), m = 0; uint8_t **arr = rdptr(p, P_FLD_LINES);
    if (!arr || n <= 0 || n > 5000) return 0;
    for (int i = n - 1; i >= 0; i--) {   // the newest lines are last
        const uint8_t *l = arr[i]; if (!l || rd32(l, BF_TEAM) <= 0 || l[BF_SPLIT] > 1 || rd16(l, BF_YEAR) < 1800) continue;
        m = adv_key_add(k, m, cap, (AdvKey){ rd16(l, BF_YEAR), rd32(l, BF_TEAM), rd32(l, BF_LEAGUE), l[BF_LEVEL], l[BF_POS], rd16(l, BF_IP) + rd16(l, BF_IP_OUTS) / 3.0 });
    }
    qsort(k, (size_t)m, sizeof *k, adv_key_cmp); return m;
}
static inline int adv_sc_keys(const uint8_t *p, int lines, int count, AdvKey *k, int cap) {   // Statcast lines: batted balls or pitches
    int n = rd32(p, count), m = 0; uint8_t **arr = rdptr(p, lines);
    if (!arr || n <= 0 || n > 5000) return 0;
    for (int i = n - 1; i >= 0; i--) {
        const uint8_t *l = arr[i]; if (!l || rd32(l, SC_TEAM) <= 0 || rd16(l, SC_YEAR) < 1800) continue;
        bool balls = lines == P_BBD_BAT_LINES || lines == P_BBD_PIT_LINES;
        double size = balls ? rd32(l, BB_GB) + rd32(l, BB_FB) + rd32(l, BB_LD) + rd32(l, BB_IFFB) : rd32(l, PV_PITCHES);
        m = adv_key_add(k, m, cap, (AdvKey){ rd16(l, SC_YEAR), rd32(l, SC_TEAM), rd32(l, SC_LEAGUE), l[SC_LEVEL], 0, size });
    }
    qsort(k, (size_t)m, sizeof *k, adv_key_cmp); return m;
}
static inline bool adv_fld_any(const uint8_t *p, int season, int league) { AdvFldLine f; return adv_fld_season(p, season, league, 0, 0, &f) > 0; }
#endif
