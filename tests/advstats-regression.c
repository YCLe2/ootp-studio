// Advanced stat readers (src/advstats.h) on a synthetic PLAYER: season fielding lines filtered by
// season, league, team and position; Statcast lines for hitter and pitcher; the active cache.
#include "../src/advstats.h"
#include <assert.h>
#include <math.h>
#include <stdlib.h>

static void wrf32(uint8_t *p, size_t off, float v) { memcpy(p + off, &v, 4); }
static void wrf64(uint8_t *p, size_t off, double v) { memcpy(p + off, &v, 8); }
static void wrptr(uint8_t *p, size_t off, void *v) { memcpy(p + off, &v, 8); }
static bool near(double a, double b) { return fabs(a - b) < 1e-6; }

static uint8_t *fld_line(int year, int league, int team, int pos, int g, int ip, int outs, short opp0, short made0) {
    uint8_t *l = calloc(1, 0x80);
    wr16(l, BF_YEAR, year); wr32(l, BF_TEAM, team); wr32(l, BF_LEAGUE, league); l[BF_LEVEL] = 1; l[BF_POS] = pos;
    wr16(l, BF_G, g); wr16(l, BF_GS, g - 1); wr16(l, BF_PO, 100); wr16(l, BF_A, 50); wr16(l, BF_E, 3);
    wr16(l, BF_IP, ip); wr16(l, BF_IP_OUTS, outs);
    wr16(l, BF_OPPS, opp0); wr16(l, BF_MADE, made0);
    wrf32(l, BF_FRAMING, pos == 2 ? 4.5f : 0); wrf32(l, BF_ARM, pos >= 7 ? 1.25f : 0);
    return l;
}
static uint8_t *bbd_line(int year, int league, int team, int gb, int fb, int ld, int iffb, int ev_sum, float ev_max, int barrels, double xwoba) {
    uint8_t *l = calloc(1, 0x98);
    wr16(l, 0x8, year); wr32(l, 0xc, league); l[0x10] = 1; wr32(l, 0x14, team);   // as GAME::update_batted_ball_data_for_ab writes them
    wr32(l, BB_GB, gb); wr32(l, BB_FB, fb); wr32(l, BB_LD, ld); wr32(l, BB_IFFB, iffb);
    wr32(l, BB_EV_SUM, ev_sum); wrf32(l, BB_EV_MAX, ev_max); wr32(l, BB_BARRELS, barrels); wrf64(l, BB_XWOBA, xwoba);
    return l;
}

int main(void) {
    uint8_t *p = calloc(1, 0x1600);

    // fielding: two positions in 2026 (one split over two teams), one line from another season
    uint8_t *fl[] = { fld_line(2026, 203, 10, 6, 100, 850, 1, 300, 280), fld_line(2026, 203, 11, 6, 20, 170, 2, 60, 50),
                      fld_line(2026, 203, 10, 2, 5, 40, 0, 0, 0), fld_line(2025, 203, 10, 6, 150, 1300, 0, 400, 380) };
    wrptr(p, P_FLD_LINES, fl); wr32(p, P_FLD_COUNT, 4);
    AdvFldLine f;
    assert(adv_fld_season(p, 2026, 203, 6, 0, &f) == 2);
    assert(f.g == 120 && f.opps[0] == 360 && f.made[0] == 330 && near(f.ip, 1020 + 1.0));
    assert(adv_fld_season(p, 2026, 203, 6, 11, &f) == 1 && f.g == 20);
    assert(adv_fld_season(p, 2026, 203, 6, -11, &f) == 1 && f.g == 100);
    assert(adv_fld_season(p, 2026, 203, 0, 0, &f) == 3 && near(f.framing, 4.5));
    assert(adv_fld_season(p, 2026, 999, 0, 0, &f) == 0);
    assert(adv_fld_season(p, 2024, 203, 0, 0, &f) == 0);

    // batted balls: hitter lines on two teams, pitcher array stays separate
    uint8_t *bb[] = { bbd_line(2026, 203, 10, 100, 60, 30, 10, 200 * 90, 112.5f, 20, .400),
                      bbd_line(2026, 203, 11, 50, 30, 15, 5, 100 * 88, 115.0f, 5, .300) };
    uint8_t *bp[] = { bbd_line(2026, 203, 10, 10, 5, 4, 1, 20 * 85, 100.0f, 1, .250) };
    wrptr(p, P_BBD_BAT_LINES, bb); wr32(p, P_BBD_BAT_COUNT, 2);
    wrptr(p, P_BBD_PIT_LINES, bp); wr32(p, P_BBD_PIT_COUNT, 1);
    AdvBBD b;
    assert(adv_bbd_season(p, false, 2026, 203, 0, &b) == 2);
    assert(b.bip == 300 && b.ev_max == 115.0 && b.barrels == 25);
    assert(near(adv_bbd_avg_ev(&b), (200 * 90 + 100 * 88) / 300.0));
    assert(near(b.xwoba, (.400 * 200 + .300 * 100) / 300));
    assert(near(adv_bbd_barrel_pct(&b), 100 * 25 / 300.0));
    assert(adv_bbd_season(p, true, 2026, 203, 0, &b) == 1 && b.bip == 20);

    // pitch value: totals over the pitcher's lines
    uint8_t *pv = calloc(1, 0xb0);
    wr16(pv, 0x8, 2026); wr32(pv, 0xc, 203); wr32(pv, 0x14, 10);
    wr32(pv, PV_PITCHES, 1000); wr32(pv, PV_SWINGS, 450); wr32(pv, PV_WHIFFS, 120);
    for (int k = 0; k < 9; k++) wr32(pv, PV_ZONE + 4 * k, 50);
    wrf32(pv, PV_RV, -12.5f); wr32(pv, PV_TYPE_N, 600); wr32(pv, PV_TYPE_N + 4, 400);
    uint8_t *pvl[] = { pv };
    wrptr(p, P_PVD_PIT_LINES, pvl); wr32(p, P_PVD_PIT_COUNT, 1);
    AdvPVD v;
    assert(adv_pvd_season(p, true, 2026, 203, 0, &v) == 1);
    assert(near(adv_pvd_whiff_pct(&v), 100 * 120 / 450.0) && near(adv_pvd_zone_pct(&v), 45));
    assert(near(v.rv, -12.5) && v.type_n[0] == 600 && v.type_n[1] == 400);
    assert(adv_pvd_season(p, false, 2026, 203, 0, &v) == 0);

    // active cache
    wrf64(p, P_ACT_BAT + BS_OPS_PLUS, 142); wrf64(p, P_ACT_BAT + BS_WRC_PLUS, 150);
    wr16(p, P_ACT_FLD + FS_POS, 6); wrf64(p, P_ACT_FLD + FS_ZR, 7.25);
    AdvBat ab; adv_active_bat(p, &ab); assert(ab.ops_plus == 142 && ab.wrc_plus == 150);
    AdvFld af; adv_active_fld(p, &af); assert(af.pos == 6 && af.zr == 7.25);
    // what a profile lists: one row per season, club and position, newest first, splits and free-agent lines left out
    uint8_t *left = fld_line(2026, 203, 10, 6, 30, 250, 0, 0, 0); left[BF_SPLIT] = 2;
    uint8_t *many[] = { fld_line(2025, 203, 10, 6, 150, 1300, 0, 400, 380), fld_line(2026, 203, 10, 2, 5, 40, 0, 0, 0), fld_line(2026, 203, 10, 6, 60, 500, 0, 0, 0),
                        fld_line(2026, 203, 10, 6, 40, 350, 1, 0, 0), left, fld_line(2026, 203, 0, 6, 9, 80, 0, 0, 0) };
    wrptr(p, P_FLD_LINES, many); wr32(p, P_FLD_COUNT, 6);
    AdvKey k[8];
    assert(adv_fld_keys(p, k, 8) == 3);
    assert(k[0].year == 2026 && k[0].pos == 6 && k[1].year == 2026 && k[1].pos == 2 && k[2].year == 2025);   // more innings first within a season
    assert(adv_fld_keys(p, k, 1) == 1);
    assert(adv_sc_keys(p, P_BBD_BAT_LINES, P_BBD_BAT_COUNT, k, 8) == 2 && k[0].year == 2026 && k[0].team == 10 && k[1].team == 11);
    wr32(p, P_FLD_COUNT, 0); assert(adv_fld_keys(p, k, 8) == 0);
    // rates: 280 putouts + 10 assists + 10 errors = .967; swings at pitches outside the zone over those pitches
    AdvFldLine r = { .po = 280, .a = 10, .e = 10 }; assert(near(adv_fld_pct(&r), 290 / 300.0)); r = (AdvFldLine){ 0 }; assert(isnan(adv_fld_pct(&r)));
    AdvPVD q = { .pitches = 1000, .zone = 480, .o_swings = 130 }; assert(near(adv_pvd_chase_pct(&q), 25));
    q = (AdvPVD){ .fb_velo_sum = 95 * 300, .type_n = { [0] = 200, [6] = 100, [1] = 50 } }; assert(near(adv_pvd_velo(&q), 95));

    return 0;
}
