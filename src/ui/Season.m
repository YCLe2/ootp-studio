// My club against another in a series, and the season as it went.
#import "Sheet.h"
#include "evaluation/nine.h"
#include "evaluation/office.h"
#include "hub.h"
static NSString *pct(double v) { return isnan(v) ? @"-" : [NSString stringWithFormat:@"%.0f%%", v * 100]; }
static NSString *f2(double v) { return num(v, @"%.2f"); }
@implementation SeriesSheet { ClubLine clubs[CLUB_MAX]; int nclubs, me_, foe, need, nb[2], na[2]; HubBat *bats[2]; HubArm *arms[2]; }
- (instancetype)init { if ((self = [super init])) { need = 4; foe = -1; for (int s = 0; s < 2; s++) { bats[s] = calloc(HUB_BATS, sizeof(HubBat)); arms[s] = calloc(HUB_ARMS, sizeof(HubArm)); } } return self; }
- (void)find:(int)want { me_ = foe = -1; for (int i = 0; i < nclubs; i++) if (clubs[i].mine) me_ = i; for (int i = 0; i < nclubs; i++) { if (i == me_) continue; if (want ? clubs[i].id == want : me_ >= 0 && clubs[i].sub == clubs[me_].sub && (foe < 0 || clubs[i].pct > clubs[foe].pct)) foe = i; } }   // unless picked: the best other club of my half
- (void)load { int want = foe >= 0 ? clubs[foe].id : 0; bool on = g_solo_db() != NULL; nclubs = on ? club_lines(clubs, CLUB_MAX) : 0; [self find:want]; if (foe < 0) [self find:0]; for (int s = 0; s < 2; s++) { int c = s ? foe : me_; nb[s] = c < 0 ? 0 : hub_bats(clubs[c].id, bats[s], HUB_BATS, false); na[s] = c < 0 ? 0 : hub_arms(clubs[c].id, arms[s], HUB_ARMS); } [self changed]; }
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc {
    nclubs = nc; memcpy(clubs, cl, sizeof *cl * (size_t)nc); [self find:0];
    for (int s = 0; s < 2; s++) {
        nb[s] = 13; for (int i = 0; i < 13; i++) { HubBat *b = &bats[s][i]; *b = (HubBat){ .id = i + 1, .pos = 2 + i % 9, .hand = 1 + i % 3, .ovr = 66 - i, .known = { true, true }, .con = 60, .pow = 55, .eye = 50, .spd = 50 }; memcpy(b->name, r[i].name, sizeof b->name); for (int k = 0; k < 2; k++) { b->obp[k] = .345 - .004 * i; b->slg[k] = .46 - .008 * i; b->woba[k] = .35 - .004 * i; } for (int p = 2; p < 11; p++) { b->glove[p] = 50; b->field[p] = 50; b->can[p] = p == 10 || p == b->pos; b->raa[p] = NAN; } }
        na[s] = 12; for (int i = 0; i < 12; i++) { HubArm *a = &arms[s][i]; *a = (HubArm){ .id = i + 1, .hand = 1 + i % 2, .role = i < 5 ? 11 : 12, .slot = i < 5 ? i + 1 : 0, .sp = 68 - 2 * i, .rp = 66 - i, .era = 3.1 + .1 * i, .fip = 3.3 + .1 * i, .active = true }; memcpy(a->name, r[i].name, sizeof a->name); }
    }
}
- (void)foe:(int)i { int k = 0; for (int j = 0; j < nclubs; j++) if (j != me_ && k++ == i) { foe = j; break; } [self load]; }
- (void)length:(int)k { need = k; [self changed]; }
- (int)starters:(int)s into:(const HubArm **)out {   // best first: October has the days off for it
    int m = 0; for (int i = 0; i < na[s]; i++) if (arms[s][i].active && !arms[s][i].hurt && arms[s][i].slot && arms[s][i].sp) out[m++] = &arms[s][i];
    qsort_b(out, (size_t)m, sizeof *out, ^int(const void *p, const void *q) { return (*(const HubArm *const *)q)->sp - (*(const HubArm *const *)p)->sp; }); return m;
}
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    if (me_ < 0 || foe < 0) return empty_sheet(b, w, @"구단 기록을");
    __weak SeriesSheet *me = self; const ClubLine *c[2] = { &clubs[me_], &clubs[foe] }; NSMutableArray *names = [NSMutableArray array]; NSInteger chosen = 0; for (int i = 0; i < nclubs; i++) if (i != me_) { if (i == foe) chosen = (NSInteger)names.count; [names addObject:S(clubs[i].name)]; }
    text(@"상대", NSMakeRect(0, 5, 40, 18), 12.5, NSFontWeightSemibold, C_SLATE, NSTextAlignmentLeft); [b menu:names chosen:chosen in:NSMakeRect(38, 0, 220, 28) pick:^(NSInteger i) { [me foe:(int)i]; }];
    CGFloat x = 274; for (int k = 2; k <= 4; k++) x += [b pill:[NSString stringWithFormat:@"%d전 %d승제", 2 * k - 1, k] at:NSMakePoint(x, 1) on:need == k tap:^{ [me length:k]; }] + 6;
    double st[2]; for (int s = 0; s < 2; s++) st[s] = club_strength(c[s]->r, c[s]->ra, c[s]->g); double one = match_game(st[0], st[1]), all = match_series(one, need); CGFloat y = 40, cw = (w - 36) / 4;
    [b card:NSMakeRect(0, y, cw, 70) title:@"시리즈 승리 확률" value:pct(all) color:isnan(all) ? C_MUTED : all >= .5 ? N_GOOD : N_BAD note:isnan(all) ? @"아직 치른 경기가 없어요" : [NSString stringWithFormat:@"한 경기 %@ · 득점과 실점으로 본 전력", pct(one)]];
    for (int s = 0; s < 2; s++) [b card:NSMakeRect((1 + s) * (cw + 12), y, cw, 70) title:S(c[s]->name) value:[NSString stringWithFormat:@"%d승 %d패", c[s]->w, c[s]->l] color:nil note:[NSString stringWithFormat:@"경기당 %.1f득점 · %.1f실점", c[s]->g ? (double)c[s]->r / c[s]->g : 0, c[s]->g ? (double)c[s]->ra / c[s]->g : 0]];
    const HubArm *sp[2][HUB_ARMS]; int ns[2]; for (int s = 0; s < 2; s++) ns[s] = [self starters:s into:sp[s]];
    int lefts = 0, games = MIN(ns[1], 4); for (int i = 0; i < games; i++) lefts += sp[1][i]->hand == 2;
    [b card:NSMakeRect(3 * (cw + 12), y, cw, 70) title:@"상대 선발의 손" value:[NSString stringWithFormat:@"우완 %d · 좌완 %d", games - lefts, lefts] color:nil note:@"아래 타순은 각 선발의 손에 맞췄어요"];
    y += 82; int rows = MIN(4, MAX(ns[0], ns[1])); CGFloat h = 44 + 30 + rows * 34 + 12; [b panel:NSMakeRect(0, y, w, h) title:@"선발 맞대결" note:@"로테이션에서 선발 능력치가 좋은 순"]; NSMutableArray *t = [NSMutableArray array];
    for (int i = 0; i < rows; i++) { NSMutableArray *row = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"%d선발", i + 1]]; for (int s = 0; s < 2; s++) { if (i >= ns[s]) { [row addObjectsFromArray:@[ @"-", @"", @"", @"" ]]; continue; } const HubArm *a = sp[s][i]; [row addObjectsFromArray:@[ @[ @"name", N(a->id), S(a->name) ], a->hand == 2 ? @"좌투" : @"우투", @[ @"grade", N(a->sp), @"", C_INK ], [NSString stringWithFormat:@"%@ / %@", f2(a->era), f2(a->fip)] ]]; }
        int d = i < ns[0] && i < ns[1] ? sp[0][i]->sp - sp[1][i]->sp : 0; [row addObject:@[ @"text", d > 0 ? [NSString stringWithFormat:@"우리 +%d", d] : d < 0 ? [NSString stringWithFormat:@"상대 +%d", -d] : @"-", d > 0 ? N_GOOD : d < 0 ? N_BAD : C_MUTED, @1 ]]; [t addObject:row]; }
    [b table:@[ @[ @"", @50 ], @[ @"우리 선발", @170 ], @[ @"손", @40 ], @[ @"능력", @50 ], @[ @"ERA / FIP", @90 ], @[ @"상대 선발", @170 ], @[ @"손", @40 ], @[ @"능력", @50 ], @[ @"ERA / FIP", @90 ], @[ @"우세", @70 ] ] rows:t at:NSMakePoint(12, y + 42) width:w - 24 line:34 mine:nil];
    y += h + 12; CGFloat half = (w - 12) / 2; h = 62 + 30 + 9 * 31 + 12;
    for (int k = 0; k < 2; k++) {   // mine against each hand, right first
        x = k * (half + 12); Nine q = club_nine(bats[0], nb[0], k, store_options(g_save_raw()).order_preset, true), z = club_nine(bats[1], nb[1], k, ORDER_SABER, true); [b panel:NSMakeRect(x, y, half, h) title:[NSString stringWithFormat:@"%@완 선발이 나오면 우리 타순", k ? @"좌" : @"우"] note:q.ok ? [NSString stringWithFormat:@"예상 %.2f점", q.runs] : nil];
        if (!q.ok) { text(@"아홉 명을 채우지 못했어요.", NSMakeRect(x + 14, y + 40, half - 28, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); continue; }
        text(z.ok ? [NSString stringWithFormat:@"상대 타선은 %@완 상대로 예상 %.2f점", k ? @"좌" : @"우", z.runs] : @"상대 타선은 읽지 못했어요", NSMakeRect(x + 14, y + 36, half - 28, 16), 11.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); t = [NSMutableArray array];
        for (int s = 0; s < 9; s++) { const HubBat *p = &bats[0][q.man[s]]; [t addObject:@[ [NSString stringWithFormat:@"%d번", s + 1], @[ @"tag", spot_short(q.field[s], 0), C_SELECT ], @[ @"name", N(p->id), S(p->name) ], p->hand == 3 ? @"양타" : p->hand == 2 ? @"좌타" : @"우타", @[ @"text", rate3(p->woba[k]), C_SELECT, @1 ] ]]; }
        [b table:@[ @[ @"타순", @44 ], @[ @"수비", @50 ], @[ @"선수", @190 ], @[ @"타석", @50 ], @[ @"예상 wOBA", @80 ] ] rows:t at:NSMakePoint(x + 12, y + 60) width:half - 24 line:31 mine:nil];
    }
    y += h + 12; h = 44 + 30 + 5 * 31 + 12;
    for (int s = 0; s < 2; s++) {
        x = s * (half + 12); const HubArm *rp[HUB_ARMS]; int m = 0; for (int i = 0; i < na[s]; i++) if (arms[s][i].active && !arms[s][i].hurt && !arms[s][i].slot) rp[m++] = &arms[s][i];
        qsort_b(rp, (size_t)m, sizeof *rp, ^int(const void *p, const void *q) { return (*(const HubArm *const *)q)->rp - (*(const HubArm *const *)p)->rp; }); t = [NSMutableArray array];
        for (int i = 0; i < m && i < 5; i++) [t addObject:@[ @[ @"name", N(rp[i]->id), S(rp[i]->name) ], rp[i]->hand == 2 ? @"좌투" : @"우투", @[ @"grade", N(rp[i]->rp), @"", C_INK ], [NSString stringWithFormat:@"%@ / %@", f2(rp[i]->era), f2(rp[i]->fip)] ]];
        [b panel:NSMakeRect(x, y, half, h) title:s ? @"상대 불펜 핵심" : @"우리 불펜 핵심" note:nil]; [b table:@[ @[ @"투수", @190 ], @[ @"손", @44 ], @[ @"능력", @54 ], @[ @"ERA / FIP", @100 ] ] rows:t at:NSMakePoint(x + 12, y + 42) width:half - 24 line:31 mine:nil];
    }
    return y + h;
}
@end

// ---- 시즌 결산 -----------------------------------------------------------------------------------------------
enum { RECAP_MEN = 700, RECAP_GAMES = 400, STATS = 8 };
static NSString *const stat_name[STATS] = { @"득점", @"실점", @"홈런", @"출루율", @"장타율", @"도루", @"평균자책점", @"WHIP" };
static double stat(const ClubLine *c, int k) { return k == 0 ? c->r : k == 1 ? c->ra : k == 2 ? c->hr : k == 3 ? c->obp : k == 4 ? c->slg : k == 5 ? c->sb : k == 6 ? c->era : c->whip; }
@implementation RecapSheet { ClubLine clubs[CLUB_MAX]; int nclubs, n, ng, season, my; ListRow *men; ClubGame *games; }
- (instancetype)init { if ((self = [super init])) { men = calloc(RECAP_MEN, sizeof *men); games = calloc(RECAP_GAMES, sizeof *games); } return self; }
- (void)load { bool on = g_solo_db() != NULL; int all; nclubs = on ? club_lines(clubs, CLUB_MAX) : 0; season = on ? club_viewed() : 0; my = on ? g_my_team() : 0; n = on ? club_list(LIST_ORG, men, RECAP_MEN, &all) : 0; ng = on ? club_games(games, RECAP_GAMES, true) : 0; [self changed]; }
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc {
    nclubs = nc; memcpy(clubs, cl, sizeof *cl * (size_t)nc); n = c; memcpy(men, r, sizeof *r * (size_t)c); season = 2027; my = 2; ng = 162; for (int i = 0; i < ng; i++) games[i] = (ClubGame){ .home = i % 2 ? 2 : 3, .away = i % 2 ? 3 : 2, .year = 2027, .month = 4 + i / 27, .day = 1 + i % 27, .hr = 2 + i % 5, .ar = 1 + i * 7 % 6, .innings = 9, .played = true }; for (int i = 0; i < ng; i++) if (games[i].hr == games[i].ar) games[i].hr++;
}
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    const ClubLine *c = NULL; for (int i = 0; i < nclubs; i++) if (clubs[i].mine) c = &clubs[i];
    if (!c || !c->g) return empty_sheet(b, w, @"이번 시즌 경기를");
    int home[2] = { 0 }, away[2] = { 0 }, close[2] = { 0 }, month[13][2] = { { 0 } }, run = 0, best = 0, worst = 0;
    for (int i = 0; i < ng; i++) { const ClubGame *g = &games[i]; if (!g->played) continue; bool h = g->home == my, won = h == (g->hr > g->ar); (h ? home : away)[!won]++; if (abs(g->hr - g->ar) == 1) close[!won]++; if (g->month > 0 && g->month < 13) month[g->month][!won]++; run = won ? run > 0 ? run + 1 : 1 : run < 0 ? run - 1 : -1; best = MAX(best, run); worst = MIN(worst, run); }
    double due = club_strength(c->r, c->ra, c->g) * c->g, over = c->w - due; CGFloat cw = (w - 36) / 4, y = 0;
    [b card:NSMakeRect(0, y, cw, 70) title:[NSString stringWithFormat:@"%d 시즌", season] value:[NSString stringWithFormat:@"%d승 %d패", c->w, c->l] color:nil note:[NSString stringWithFormat:@"%@ %d위 · 승률 %@", S(c->group), c->pos, rate3(c->pct)]];
    [b card:NSMakeRect(cw + 12, y, cw, 70) title:@"득점과 실점으로 본 승수" value:[NSString stringWithFormat:@"%.0f승", due] color:nil note:[NSString stringWithFormat:@"실제가 %.0f승 %@ · 득실 차 %+d", fabs(over), over >= 0 ? @"더 많아요" : @"더 적어요", c->r - c->ra]];
    [b card:NSMakeRect(2 * (cw + 12), y, cw, 70) title:@"홈 · 원정" value:[NSString stringWithFormat:@"%d-%d · %d-%d", home[0], home[1], away[0], away[1]] color:nil note:[NSString stringWithFormat:@"한 점 차 경기 %d승 %d패", close[0], close[1]]];
    [b card:NSMakeRect(3 * (cw + 12), y, cw, 70) title:@"가장 긴 연승 · 연패" value:[NSString stringWithFormat:@"%d연승 · %d연패", best, -worst] color:nil note:@"정규시즌 기준"];
    y += 82; CGFloat half = (w - 12) / 2, h = 44 + 30 + STATS * 31 + 12; [b panel:NSMakeRect(0, y, half, h) title:@"팀 기록과 리그 순위" note:[NSString stringWithFormat:@"%d개 구단 중", nclubs]]; NSMutableArray *t = [NSMutableArray array];
    for (int k = 0; k < STATS; k++) { double v[CLUB_MAX]; for (int i = 0; i < nclubs; i++) v[i] = stat(&clubs[i], k); int place = value_rank(v, nclubs, stat(c, k), !(k == 1 || k >= 6)); double x = stat(c, k); NSColor *col = place * 3 <= nclubs ? N_GOOD : place * 3 > nclubs * 2 ? N_BAD : C_INK; [t addObject:@[ stat_name[k], k == 3 || k == 4 ? rate3(x) : k >= 6 ? f2(x) : num(x, @"%.0f"), @[ @"text", place ? [NSString stringWithFormat:@"%d위", place] : @"-", col, @1 ], @[ @"bar", N(place ? 1 - (place - 1.0) / MAX(1, nclubs - 1) : 0), @"" ] ]]; }
    [b table:@[ @[ @"항목", @90 ], @[ @"기록", @70 ], @[ @"순위", @60 ], @[ @"", @200 ] ] rows:t at:NSMakePoint(12, y + 42) width:half - 24 line:31 mine:nil];
    t = [NSMutableArray array]; for (int m = 1; m < 13; m++) if (month[m][0] + month[m][1]) { double p = (double)month[m][0] / (month[m][0] + month[m][1]); [t addObject:@[ [NSString stringWithFormat:@"%d월", m], [NSString stringWithFormat:@"%d승 %d패", month[m][0], month[m][1]], @[ @"bar", N(p), rate3(p) ] ]]; }
    [b panel:NSMakeRect(half + 12, y, half, h) title:@"월별 성적" note:nil]; [b table:@[ @[ @"달", @50 ], @[ @"성적", @90 ], @[ @"승률", @240 ] ] rows:t at:NSMakePoint(half + 24, y + 42) width:half - 24 line:31 mine:nil];
    y += h + 12; static NSString *const head[4] = { @"🏅 팀을 이끈 선수", @"💎 연봉보다 잘한 선수", @"💸 연봉만큼 못 한 선수", @"🌱 25세 이하 활약" }; static NSString *const sub[4] = { @"WAR 순", @"WAR당 연봉이 싼 순 · WAR 1 이상", @"연봉이 비싼 순 · WAR 1 미만", @"WAR 순" }; enum { TOP = 6 }; h = 44 + 30 + TOP * 31 + 12;
    for (int q = 0; q < 4; q++) {
        int idx[RECAP_MEN], m = 0; for (int i = 0; i < n; i++) { const ListRow *r = &men[i]; if (isnan(r->war) || (r->now.pa <= 0 && r->now.pit.outs <= 0) || (q == 1 && (r->war < 1 || r->salary <= 0)) || (q == 2 && (r->war >= 1 || r->salary <= 0)) || (q == 3 && r->age > 25)) continue; idx[m++] = i; }
        const ListRow *all = men; qsort_b(idx, (size_t)m, sizeof *idx, ^int(const void *p, const void *z) { const ListRow *a = &all[*(const int *)p], *d = &all[*(const int *)z]; double u = q == 1 ? -a->salary / a->war : q == 2 ? a->salary : a->war, v = q == 1 ? -d->salary / d->war : q == 2 ? d->salary : d->war; return u != v ? u < v ? 1 : -1 : a->id - d->id; });
        CGFloat x = (q % 2) * (half + 12), py = y + (q / 2) * (h + 12); [b panel:NSMakeRect(x, py, half, h) title:head[q] note:sub[q]]; t = [NSMutableArray array];
        for (int i = 0; i < m && i < TOP; i++) { const ListRow *r = &all[idx[i]]; char line[96]; [t addObject:@[ @[ @"name", N(r->id), S(r->name) ], @[ @"tag", spot_short(r->pos, r->role), C_SELECT ], season_line(&r->now, line, sizeof line) ? S(line) : @"-", @[ @"text", num(r->war, @"%.1f"), r->war >= 1 ? N_GOOD : C_MUTED, @1 ], r->salary > 0 ? [NSString stringWithFormat:@"%@", @(money_text(r->salary, 1))] : @"-" ]]; }
        [b table:@[ @[ @"선수", @150 ], @[ @"포지션", @52 ], @[ @"성적", @190 ], @[ @"WAR", @44 ], @[ @"연봉", @56 ] ] rows:t at:NSMakePoint(x + 12, py + 42) width:half - 24 line:31 mine:nil];
    }
    return y + 2 * (h + 12);
}
@end
