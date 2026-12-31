// The club pages of the reference screens: batting orders, pitching staff, farm, 40-man guard, award races.
#import "Shell.h"
#import "Sheet.h"
#import "Lists.h"
#include "hub.h"
#include "features.h"
#include "roles.h"
#include "roster.h"
#include "evaluation/nine.h"
#include "evaluation/farm.h"
#include "evaluation/awards.h"
#include "roster/lineup.h"
#include "core/calendar.h"
#include "votes.h"
#include "store.h"

#define AMBER N_POT
#define VIOLET C_VIOLET
static NSString *n1(double v) { return num(v, @"%+.1f"); }
static NSColor *sign(double v) { return isnan(v) ? C_MUTED : v > 0 ? N_GOOD : v < 0 ? C_MUTED : C_INK; }
static NSString *f3(double v) { return isnan(v) ? @"-" : [NSString stringWithFormat:@"%.3f", v]; }
static NSArray *persona_tags(int traits, int low) {
    static NSString *const name[PF_PERSONA] = { @"리더십", @"성실", @"지능", @"충성", @"승부욕", @"탐욕" }; NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < PF_PERSONA; i++) { if (i == 3 || i == 4) continue; bool hi = traits & 1 << i; if (hi) [a addObject:@[ [name[i] stringByAppendingString:@" 높음"], i == 5 ? N_BAD : N_GOOD ]]; else if (low & 1 << i && (i == 1 || i == 2)) [a addObject:@[ [name[i] stringByAppendingString:@" 낮음"], N_BAD ]]; }
    return a;
}
static NSColor *level_color(NSString *l) { return [l isEqual:top_league()] ? C_SELECT : VIOLET; }

@interface HubPages : NSObject
@property(nonatomic, weak) Editor *editor;
@property(nonatomic, strong) Board *orders, *staff, *farm, *hires, *guard, *awards, *miles;
@end
@implementation HubPages {
    HubBat *bats; int nbats; int preset; BOOL withFarm; int depthSide;
    HubArm *arms; int narms; RoleRec *recs; int nrecs; int staffView, closerPlan;
    HubCoach coaches[HUB_COACHES]; int ncoach; VoteRace votes[VOTE_RACES]; int nvotes;
    HubSeat jobs[HUB_COACHES]; int njobs, market; HubClub farms[FARM_CLUBS]; int nfarms; FarmMove *moves; HubFarm *men; NSString *farmSaid; bool farmAI; int nmen, rung, verdictFilter, slotFilter, kindFilter;
    HubGuard *g40; int n40, forty, limit, guardTab; R5Row *cand, *weak; int ncand, nweak, open;
    ListRow *league; int nleague, subLeague, award; bool *rookie, rookiesDue; ClubLine clubs[CLUB_MAX]; int nclubs; BOOL mineOnly; int season;
    HubMile *mile; int nmile, mileKind, mileView; BOOL mileMine;
}
enum { LEAGUE_MAX = 2400, REC_MAX = 200, R5_MAX = 400 };
static NSString *const preset_name[ORDER_COUNT] = { @"🔥 최신 세이버 (강한 1·2·3번 + 4번 장타 + 9번 제2리드오프)", @"⚾️ 야구 기본 타순 (테이블세터 1·2번 + 클린업 3·4·5번)", @"📘 정석 The Book (2번 최고 wOBA · 4번 장타 · 1번 출루)", @"🛡 수비 RAA 강화 윈나우 (투수전/큰 구장 + 최신 세이버)" };
- (instancetype)init {
    if ((self = [super init])) { bats = calloc(HUB_BATS, sizeof *bats); mile = calloc(HUB_MILES, sizeof *mile); arms = calloc(HUB_ARMS, sizeof *arms); recs = calloc(REC_MAX, sizeof *recs); men = calloc(HUB_FARM, sizeof *men); moves = calloc(HUB_FARM, sizeof *moves); g40 = calloc(HUB_GUARD, sizeof *g40); mileKind = -1; cand = calloc(R5_MAX, sizeof *cand); weak = calloc(R5_MAX, sizeof *weak); league = calloc(LEAGUE_MAX, sizeof *league); rookie = calloc(LEAGUE_MAX, sizeof *rookie); rung = 4; }
    return self;
}

// ---- 타순 ------------------------------------------------------------------------------------------------
- (Nine)nine:(int)side { return club_nine(bats, nbats, side, preset, true); }
- (NSString *)why:(int)spot of:(const HubBat *)b side:(int)k {
    double ops = b->obp[k] + b->slg[k]; NSString *w = f3(b->woba[k]), *ob = f3(b->obp[k]), *sl = f3(b->slg[k]); w = [w substringFromIndex:1]; ob = [ob substringFromIndex:1]; sl = [sl substringFromIndex:1];
    if (b->spot == spot + 1) return [NSString stringWithFormat:@"타순 고정 (%d번) · 출루 %@ · 장타 %@", b->spot, ob, sl];
    static NSString *const head[ORDER_COUNT] = { @"최신", @"기본", @"The Book", @"수비형" }; NSString *h = head[preset];
    if (preset == ORDER_CLASSIC) switch (spot) { case 0: return [NSString stringWithFormat:@"%@ 1번(테이블세터): 출루 %@ · 주력 %d", h, ob, b->spd]; case 1: return [NSString stringWithFormat:@"%@ 2번(연결): 출루 %@", h, ob]; case 2: return [NSString stringWithFormat:@"%@ 3번(최고 타자): wOBA %@", h, w]; case 3: return [NSString stringWithFormat:@"%@ 4번(클린업): 장타 %@", h, sl]; case 4: return [NSString stringWithFormat:@"%@ 5번(클린업 보호): 장타 %@", h, sl]; default: return [NSString stringWithFormat:@"하위 타선 %d번: wOBA %@", spot + 1, w]; }
    switch (spot) {
        case 0: return [NSString stringWithFormat:@"%@ 1번(강한 리드오프): 최다타석 · OBP %@ · OPS %@ · 주력 %d", h, ob, [f3(ops) hasPrefix:@"0"] ? [f3(ops) substringFromIndex:1] : f3(ops), b->spd];
        case 1: return [NSString stringWithFormat:@"%@ 2번(최고 종합 타자): 팀 1순위 wOBA %@ · SLG %@", h, w, sl];
        case 2: return preset == ORDER_BOOK ? [NSString stringWithFormat:@"%@ 3번(2아웃 장타): SLG %@", h, sl] : [NSString stringWithFormat:@"%@ 3번(상위 Top3 집중): OPS %@ · 1~3번 초강력 화력", h, f3(ops)];
        case 3: return [NSString stringWithFormat:@"%@ 4번(클린업 장타): SLG %@ · 타점 해결", h, sl];
        case 4: return [NSString stringWithFormat:@"%@ 5번(제2 해결사): wOBA %@ · 장타 %@", h, w, sl];
        case 5: return [NSString stringWithFormat:@"중하위 연결 6번: wOBA %@", w];
        case 6: return [NSString stringWithFormat:@"하위 타선 7번: wOBA %@", w];
        case 7: return [NSString stringWithFormat:@"하위 8번(9번 보호): wOBA %@", w];
        default: return preset == ORDER_BOOK ? [NSString stringWithFormat:@"%@ 9번: wOBA %@", h, w] : [NSString stringWithFormat:@"%@ 9번(제2 리드오프): OBP %@ · 주력 %d → 강한 1·2번 연결", h, ob, b->spd];
    }
}
- (CGFloat)paintOrders:(Board *)b width:(CGFloat)w {
    static NSString *const side_name[2] = { @"vs 우투수 (+DH) 최적 9인 타순", @"vs 좌투수 (+DH) 최적 9인 타순" };
    [b banner:NSMakeRect(0, 0, w, 44) color:C_SELECT parts:@[ [NSString stringWithFormat:@"🏆 %@ 타순 최적화 (최신 세이버 · 야구 기본 타순 · The Book): ", top_league()], @[@"네 가지 타순을 전환·비교해요.", C_SLATE, @0] ]];
    pill(NSMakeRect(w - 538, 6, 532, 32), 6, C_CALLOUT, nil); __weak HubPages *me = self;
    [b menu:@[preset_name[0], preset_name[1], preset_name[2], preset_name[3]] chosen:preset in:NSMakeRect(w - 530, 8, 372, 28) pick:^(NSInteger i) { [me setPreset:(int)i]; }];
    [b tick:@"2군(마이너) 야수 포함" on:withFarm at:NSMakePoint(w - 150, 13) tap:^{ [me toggleFarm]; }];
    enum { ROW = 33, TOP_H = 9 * ROW + 30 + 70 }; BOOL two = w >= 1560; CGFloat half = two ? (w - 12) / 2 : w, y = 56; Nine nine[2];   // side by side where both fit
    for (int k = 0; k < 2; k++) {
        CGFloat x = two ? k * (half + 12) : 0; if (!two && k) y += TOP_H + 12; Nine q = nine[k] = [self nine:k];
        [b panel:NSMakeRect(x, y, half, TOP_H) title:side_name[k] note:!q.ok ? nil : withFarm ? @"2군 포함은 보기만 해요 — 게임에는 1군 선수로 다시 짜서 넣어요" : q.clash ? @"포지션·타순 고정이 서로 맞지 않아요 — 이 상태로는 게임에 넣지 않아요" : [NSString stringWithFormat:@"예상 득점 %.2f R/G · 팀 수비RAA %+.1f · 타격지수 %.1f", q.runs, q.raa, q.index]];
        if (!q.ok) { text(@"1군 야수 9명을 읽지 못했어요. 세이브를 열고 새로고침해 주세요.", NSMakeRect(x + 14, y + 44, half - 28, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); continue; }
        OrderBat h[9]; int id[9], from, len; for (int s = 0; s < 9; s++) { id[s] = s; h[s] = (OrderBat){ .hand = bats[q.man[s]].hand }; } order_same_hand(h, id, &from, &len);
        text([NSString stringWithFormat:@"%@ (예상 %.2f R/G)%@", preset_name[preset], q.runs, len >= 3 ? [NSString stringWithFormat:@" · 좌우 편중으로 %d~%d번 %d연속 동일손", from + 1, from + len, len] : @" · 좌우 균형 양호"], NSMakeRect(x + 14, y + 36, half - 28, 17), 11.5, NSFontWeightSemibold, N_GOOD, NSTextAlignmentLeft);
        NSMutableArray *rows = [NSMutableArray array];
        for (int s = 0; s < 9; s++) {
            const HubBat *p = &bats[q.man[s]]; int f = q.field[s]; NSString *hn = p->hand == 3 ? @"양타" : p->hand == 2 ? @"좌타" : @"우타";
            [rows addObject:@[ @[@"text", [NSString stringWithFormat:@"%d번", s + 1], s < 4 ? C_SELECT : C_INK, @1], @[@"tag", spot_short(f, 0), C_SELECT], @[@"name", N(p->id), S(p->name), p->farm ? @[ @[S(p->lvl), VIOLET] ] : p->lock ? @[ @[@"고정", AMBER] ] : @[]], @[@"text", hn, p->hand == 2 ? N_GOOD : p->hand == 3 ? AMBER : C_SELECT, @1],
                               @[@"parts", @[ @[[NSString stringWithFormat:@"%@ / %@ / ", f3(p->obp[k]), f3(p->slg[k])], C_INK, @0], @[f3(p->woba[k]), C_SELECT] ]], [NSString stringWithFormat:@"%d / %d / %d", p->con, p->pow, p->eye],
                               f == 10 ? @[@"text", @"DH", C_MUTED] : @[@"grade", N((int)lround(p->field[f])), n1(p->raa[f]), sign(p->raa[f])], [self why:s of:p side:k] ]];
        }
        [b table:@[ @[@"타순", @36], @[@"수비", @42], @[@"선수", @110], @[@"타석", @36], @[@"예상 OBP / SLG / wOBA", @152], @[@"컨/파/선", @84], @[@"수비(RAA)", @78], @[@"세이버 배치 근거", @270] ] rows:rows at:NSMakePoint(x + 12, y + 58) width:half - 24 line:ROW mine:nil];
    }
    y += TOP_H + 12; Nine q = nine[depthSide]; CGFloat h = 8 * ROW + 30 + 62; [b panel:NSMakeRect(0, y, w, h) title:@"📋 인게임 뎁스 차트 · 백업 선발 빈도 · 대수비 · 대타 · 대주자 그대로 입력표" note:nil];
    Depth d = club_depth(bats, nbats, &q, depthSide); CGFloat px = w - 340; for (int k = 0; k < 2; k++) px += [b pill:k ? @"vs 좌투수(+DH) 뎁스 차트" : @"vs 우투수(+DH) 뎁스 차트" at:NSMakePoint(px, y + 8) on:depthSide == k tap:^{ [me setDepth:k]; }] + 6;
    if (!q.ok) return y + h;
    CGFloat side = 330, tw = w - side - 36; bool starts[HUB_BATS] = { false }; for (int s = 0; s < 9; s++) starts[q.man[s]] = true; NSMutableArray *rows = [NSMutableArray array];
    for (int p = 2; p <= 9; p++) {
        int st = -1, sub = d.sub[p]; for (int s = 0; s < 9; s++) if (q.field[s] == p) st = q.man[s];
        id cells[4]; for (int r = 0; r < 2; r++) { int i = d.back[p][r]; cells[2 * r] = i < 0 ? (id)@"-" : @[@"name", N(bats[i].id), S(bats[i].name), @[], starts[i] ? @"(겸임)" : @""]; cells[2 * r + 1] = i < 0 ? @[@"box", @"사용 안 함", C_MUTED] : d.every[p][r] > START_TIRED ? @[@"box", [NSString stringWithFormat:@"%d게임마다", d.every[p][r]], AMBER] : @[@"box", @"선발이 피로시", C_SLATE]; }
        [rows addObject:@[ @[@"tag", spot_short(p, 0), C_SELECT], @[@"name", N(bats[st].id), S(bats[st].name), @[], [NSString stringWithFormat:@"(%d)", bats[st].at[p]]], cells[0], cells[1], cells[2], cells[3],
                           sub < 0 ? (id)@"-" : @[@"text", [NSString stringWithFormat:@"%@ (수비 %d / RAA %@)", S(bats[sub].name), (int)lround(bats[sub].field[p]), n1(bats[sub].raa[p])], N_GOOD, @1] ]];
    }
    [b table:@[ @[@"포지션", @54], @[@"선발 라인업", @160], @[@"백업 1", @150], @[@"백업 1 선발", @100], @[@"백업 2", @150], @[@"백업 2 선발", @100], @[@"대수비 요원", @200] ] rows:rows at:NSMakePoint(12, y + 44) width:tw line:ROW mine:nil];
    for (int box = 0; box < 2; box++) {
        int most = box ? 2 : 4; CGFloat bx = tw + 24, by = y + 44 + box * 152, bh = box ? 90 : 142; pill(NSMakeRect(bx, by, side, bh), 8, C_CALLOUT, C_HAIR);
        text(box ? @"⚡️ # 대주자 (Pinch Runners)" : @"🏏 # 대타 (Pinch Hitters)", NSMakeRect(bx + 12, by + 9, side - 24, 17), 12, NSFontWeightBold, C_SELECT, NSTextAlignmentLeft);
        for (int r = 0; r < most; r++) {
            int best = box ? d.run[r] : d.hit[r];
            if (best < 0) break;
            const HubBat *p = &bats[best]; CGFloat ly = by + 34 + r * 25; text([NSString stringWithFormat:@"%d.", r + 1], NSMakeRect(bx + 12, ly, 16, 17), 12, NSFontWeightBold, C_INK, NSTextAlignmentLeft);
            CGFloat e = bx + 30 + [b name:p->id text:S(p->name) at:NSMakePoint(bx + 30, ly) size:12 width:170] + 5; text(box ? [NSString stringWithFormat:@"(%@)", spot_short(p->pos, 0)] : [NSString stringWithFormat:@"(%@·%@)", p->hand == 2 ? @"좌타" : p->hand == 3 ? @"양타" : @"우타", spot_short(p->pos, 0)], NSMakeRect(e, ly, 90, 17), 11.5, NSFontWeightRegular, C_SLATE, NSTextAlignmentLeft);
            text(box ? [NSString stringWithFormat:@"주력 %d", p->spd] : [NSString stringWithFormat:@"OVR %d", p->ovr], NSMakeRect(bx + side - 82, ly, 70, 17), 12, NSFontWeightBold, box ? N_GOOD : C_SELECT, NSTextAlignmentRight);
        }
    }
    return y + h;
}
// The choices go with the save: ‘타순·뎁스·투수진 적용’ and the injured-list automation build the same club.
- (void)keep { const char *save = g_save_raw(); if (!save || !*save) return; SaveOptions o = store_options(save); o.order_preset = preset; o.stopper_plan = closerPlan; store_set_options(save, o); }
- (void)choices { const char *save = g_save_raw(); if (!save || !*save) return; SaveOptions o = store_options(save); preset = o.order_preset; closerPlan = o.stopper_plan; }
- (void)setPreset:(int)i { preset = i; [self keep]; [self.orders changed]; }
- (void)setDepth:(int)k { depthSide = k; [self.orders changed]; }
- (void)toggleFarm { withFarm = !withFarm; nbats = hub_bats(0, bats, HUB_BATS, withFarm); [self.orders changed]; }

// ---- 투수진 ------------------------------------------------------------------------------------------------
static NSString *pen_role(int r) { switch (r) { case 8: return @"마무리 투수"; case 7: return @"위기 때 등판"; case 6: return @"셋업"; case 5: return @"미들 릴리프"; case 4: return @"롱 릴리프"; case 12: return @"패전처리"; case 2: return @"임시 선발"; default: return @"-"; } }
static NSString *pen_use(int r, int u) { return r == 8 ? @"9 이닝 이후" : r == 7 ? @"7 이닝 이후" : r == 6 ? (u == 2 ? @"8 이닝 이후" : u == 1 ? @"7 이닝 이후" : @"6 이닝 이후") : r == 4 ? (u == 3 ? @"접전 제외" : @"보통") : u == 2 ? @"자주 등판" : u == 1 ? @"적당히 등판" : u == 3 ? @"접전 제외" : @"간혹 등판"; }
static NSColor *role_color(int r) { return r == 8 || r == 7 ? C_SELECT : r == 6 ? AMBER : C_SLATE; }
- (const HubArm *)arm:(int)id { for (int i = 0; i < narms; i++) if (arms[i].id == id) return &arms[i]; return NULL; }
- (CGFloat)paintStaff:(Board *)b width:(CGFloat)w {
    [b banner:NSMakeRect(0, 0, w, 44) color:C_SELECT parts:@[ @"⚾️ 1군 투수진 통합 관리 (선발 로테이션 · 불펜 아키텍트 · 보직 전환): ", @[@"선발·불펜 능력치와 구종·체력, 불펜 보직표, 보직 전환 후보까지 한 화면에서 봐요.", C_SLATE, @0] ]];
    static NSString *const v[4] = { @"전체 보기", @"⚾️ 선발 로테이션만", @"🔥 불펜 운영만", @"🔄 보직 전환만" }; __weak HubPages *me = self; CGFloat x = w - 12; for (int i = 3; i >= 0; i--) { x -= text_width(v[i], 12, NSFontWeightSemibold) + 24; [b pill:v[i] at:NSMakePoint(x, 9) on:staffView == i tap:^{ [me setStaffView:i]; }]; x -= 6; }
    CGFloat y = 56;
    if (!narms) { [b panel:NSMakeRect(0, y, w, 70) title:@"투수진을 읽지 못했어요. 세이브를 열고 새로고침해 주세요." note:nil]; return y + 70; }
    if (staffView < 2) {
        NSMutableArray *rows = [NSMutableArray array]; NSMutableIndexSet *lit = [NSMutableIndexSet indexSet]; int spare[3] = { 0 }; enum { SPARES = 2, LINE = 46 };
        for (int i = 0; i < narms; i++) {
            const HubArm *a = &arms[i]; int kind = a->slot ? -1 : a->hurt ? 1 : a->active ? 0 : 2;   // in the rotation, or a spare of one of three kinds
            if (kind >= 0 && (!starter_eligible(a->stamina) || spare[kind]++ >= SPARES || (kind == 1 && a->role != 11))) continue;
            NSString *where = kind < 0 ? [NSString stringWithFormat:@"%d선발", a->slot] : kind == 0 ? @"1군 예비선발" : kind == 1 ? @"부상 선발" : @"2군 예비선발"; if (kind < 0) [lit addIndex:rows.count];
            [rows addObject:@[ @[@"tag", where, kind < 0 ? N_GOOD : kind == 1 ? N_BAD : C_SELECT], @[@"name", N(a->id), S(a->name), persona_tags(a->traits, a->low)], @[@"tag", S(a->lvl), level_color(S(a->lvl))], N(a->age).stringValue,
                               [NSString stringWithFormat:@"%@투%@", hand(a->hand), a->arm[0] ? [@" · " stringByAppendingString:S(a->arm)] : @""], @[@"pair", N(a->sp), N(a->spp)], @[@"pair", N(a->rp), N(a->rpp)], [NSString stringWithFormat:@"%d / %d / %d / %d / %d", a->stuff, a->movement, a->homers, a->babip, a->control],
                               @[@"two", [NSString stringWithFormat:@"체력 %d · %d구종", a->stamina, a->kinds], S(a->pitches)], a->outs ? [NSString stringWithFormat:@"%d.%dIP · ERA %@ / FIP %@", a->outs / 3, a->outs % 3, num(a->era, @"%.2f"), num(a->fip, @"%.2f")] : @"기록 없음", a->salary ? money_m(a->salary) : @"-" ]];
        }
        CGFloat h = 46 + 30 + LINE * rows.count + 12; [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"⚾️ %@ 선발 로테이션 & 예비 선발 투수진 능력치 감사", top_league()] note:@"1~5선발 + 부상 선발 + 1·2군 예비 선발 · 이름에 마우스를 올리면 카드"];
        [b table:@[ @[@"로테이션", @92], @[@"선수 (마우스 오버 카드)", @206], @[@"소속", @56], @[@"나이", @38], @[@"투구·팔각도", @104], @[@"선발 OVR/POT", @92], @[@"불펜 OVR/POT", @92], @[@"구위 / 무브 / 피홈런 / 피BABIP / 제구", @196], @[@"체력 · 구종", @118], @[@"시즌 성적 (ERA/FIP)", @226], @[@"연봉", @74] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:LINE mine:lit]; y += h + 12;
    }
    if (staffView == 0 || staffView == 2) {
        NSMutableArray *rows = [NSMutableArray array]; NSMutableArray<NSNumber *> *pen = [NSMutableArray array], *rot = [NSMutableArray array]; for (int i = 0; i < nrecs; i++) if (recs[i].pitcher) [(recs[i].starter ? rot : pen) addObject:@(i)];
        static const int rank[13] = { [7] = 6, [8] = 5, [6] = 4, [5] = 3, [4] = 2, [12] = 1 }; RoleRec *rr = recs;
        [pen sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *c) { const RoleRec *p = &rr[a.intValue], *q = &rr[c.intValue]; int i = rank[p->bp_role] * 10 + (p->bp_usage == 3 ? -1 : p->bp_usage), j = rank[q->bp_role] * 10 + (q->bp_usage == 3 ? -1 : q->bp_usage); return i > j ? NSOrderedAscending : i < j ? NSOrderedDescending : NSOrderedSame; }];
        [rot sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *c) { return rr[a.intValue].order < rr[c.intValue].order ? NSOrderedAscending : NSOrderedDescending; }]; int k = 0;
        for (NSNumber *q in pen) {
            const RoleRec *r = &recs[q.intValue]; const HubArm *a = [self arm:r->id]; if (!a) continue; int role = r->bp_role, use = r->bp_usage, two = r->bp_role2;
            k++;
            NSString *why = role == 8 ? [NSString stringWithFormat:@"%@(RP %d · 구위 %d / 무브 %d)", closerPlan ? @"9회 전담 마무리" : @"최강 마무리", a->rp, a->stuff, a->movement] : role == 7 ? [NSString stringWithFormat:@"최강 불펜을 승부처에 먼저 투입 (RP %d)", a->rp] : role == 6 ? [NSString stringWithFormat:@"%@ 셋업맨(%@ 필승조%@ · RP %d)", k == 2 ? @"제1" : @"제2", use == 2 ? @"8회" : @"7~8회", two == 8 ? @" + 마무리 백업" : @"", a->rp] : role == 4 ? @"선발 조기 강판·대량 실점 이닝 흡수 (필승조 체력 보호)" : [NSString stringWithFormat:@"중간 계투 연결 (RP %d · 체력 %d)", a->rp, a->stamina];
            [rows addObject:@[ @[@"name", N(a->id), S(a->name), @[], [hand(a->hand) stringByAppendingString:@"투"]], @[@"box", pen_role(role), role_color(role)], @[@"box", pen_use(role, use), C_SLATE], @[@"box", pen_role(two), two ? role_color(two) : C_MUTED], @[@"pair", N(a->rp), N(a->rpp), [NSString stringWithFormat:@"체력 %d", a->stamina]], why ]];
        }
        CGFloat side = 400, h = fmax(46 + 30 + 33 * rows.count + 12, 330); [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"📋 인게임 %@ 불펜 보직 & 5선발 로테이션 그대로 입력표", top_league()] note:nil];
        [b menu:@[ @"🔒 전통 마무리 + 셋업 체제", @"👑 더블 스토퍼 체제 (승부처 우선 투입)" ] chosen:closerPlan in:NSMakeRect(w - 300, y + 9, 288, 28) pick:^(NSInteger i) { [me setCloser:(int)i]; }];
        if (!rows.count) text(@"보직을 계산하지 못했어요. 역할 추천 기능 상태를 확인해 주세요.", NSMakeRect(14, y + 50, 600, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
        else [b table:@[ @[@"투수", @150], @[@"1차 역할", @100], @[@"사용 옵션", @100], @[@"보조 역할", @100], @[@"RP OVR/POT · 체력", @160], @[@"선정 근거", @260] ] rows:rows at:NSMakePoint(12, y + 44) width:w - side - 36 line:33 mine:nil];
        CGFloat sx = w - side - 12, sy = y + 44; pill(NSMakeRect(sx, sy, side, 168), 8, C_CALLOUT, C_HAIR); text(@"⚾️ 5선발 로테이션 (1~5선발)", NSMakeRect(sx + 12, sy + 9, side - 24, 17), 12, NSFontWeightBold, C_SELECT, NSTextAlignmentLeft); int line = 0;
        for (NSNumber *q in rot) { const RoleRec *r = &recs[q.intValue]; const HubArm *a = [self arm:r->id]; if (!a || line > 4) continue; CGFloat ly = sy + 34 + line * 26; text([NSString stringWithFormat:@"%d선발. %@", line + 1, hand(a->hand)], NSMakeRect(sx + 12, ly, 62, 17), 12, NSFontWeightBold, C_INK, NSTextAlignmentLeft); [b name:a->id text:S(a->name) at:NSMakePoint(sx + 72, ly) size:12 width:160]; [b pair:a->sp of:a->spp at:NSMakePoint(sx + side - 148, ly - 2)]; text([NSString stringWithFormat:@"체력 %d", a->stamina], NSMakeRect(sx + side - 72, ly, 62, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); line++; }
        sy += 178; pill(NSMakeRect(sx, sy, side, 92), 8, C_CALLOUT, C_HAIR); text(@"⚙️ 로테이션 인게임 설정", NSMakeRect(sx + 12, sy + 9, side - 24, 17), 12, NSFontWeightBold, C_SELECT, NSTextAlignmentLeft);
        NSString *const set[3][2] = { { @"로테이션 규모: ", @"5인 로테이션 (포스트시즌 진입 시 4인)" }, { @"로테이션 모드: ", @"순서를 지키되 체력 감안 (에이스 여유 시 빠른 투입)" }, { @"선발투수의 구원등판 허용: ", @"중요한 상황에서만" } };
        for (int i = 0; i < 3; i++) [b parts:@[ @[set[i][0], C_SELECT], @[set[i][1], C_INK, @0] ] at:NSMakePoint(sx + 12, sy + 32 + i * 18) size:11 width:side - 24];
        y += h + 12;
    }
    if (staffView == 0 || staffView == 3) {
        NSMutableArray *rows = [NSMutableArray array]; enum { BETTER = 8 };
        for (int pass = 0; pass < 2; pass++) for (int i = 0; i < narms; i++) {
            const HubArm *a = &arms[i]; bool starts = a->slot > 0 || (a->role == 11 && !a->active), ready = starter_eligible(a->stamina);
            if (!pass ? !(starts && (a->rp >= a->sp + BETTER || !ready)) : !(!starts && ready && a->sp >= a->rp - 2 && a->sp >= 45)) continue;
            [rows addObject:@[ @[@"tag", pass ? @"불펜 → 선발" : @"선발 → 불펜", pass ? N_GOOD : AMBER], @[@"name", N(a->id), S(a->name), @[ @[S(a->lvl), level_color(S(a->lvl))] ]], @[@"pair", N(a->sp), N(a->spp)], @[@"pair", N(a->rp), N(a->rpp)], N(a->stamina).stringValue,
                               !pass ? (!ready ? [NSString stringWithFormat:@"체력 %d로 선발 기준 %d에 못 미쳐요", a->stamina, STARTER_STAMINA] : [NSString stringWithFormat:@"불펜일 때 %d 더 높아요 — 짧게 던질 때 위력이 커요", a->rp - a->sp]) : [NSString stringWithFormat:@"체력 %d · 선발 평가가 불펜과 비슷해요 — 이닝을 더 맡길 만해요", a->stamina] ]];
        }
        CGFloat h = 46 + (rows.count ? 30 + 33 * rows.count : 24) + 12; [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"🔄 보직 전환 후보 (%lu명)", (unsigned long)rows.count] note:@"1군과 AAA 투수 기준"];
        if (rows.count) [b table:@[ @[@"전환", @100], @[@"선수", @200], @[@"선발 OVR/POT", @100], @[@"불펜 OVR/POT", @100], @[@"체력", @50], @[@"근거", @380] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:33 mine:nil]; else text(@"지금 보직을 바꾸면 좋아질 투수가 없어요.", NSMakeRect(14, y + 42, 500, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
        y += h + 12;
    }
    return y;
}
- (void)setStaffView:(int)i { staffView = i; [self.staff changed]; }
- (void)setCloser:(int)i { closerPlan = i; [self keep]; [self load:@"투수진"]; }

// ---- 마이너 ------------------------------------------------------------------------------------------------
static bool kbo_farm(void) { return [top_league() isEqual:@"KBO"]; }
static NSString *const spot_label[FARM_SLOTS] = { @"SP", @"RP", @"C", @"1B", @"2B", @"3B", @"SS", @"LF", @"CF", @"RF" };
typedef struct { int n, clubs, up, down, out, lead, seat, after, slot[FARM_SLOTS]; char name[12]; } Tier;   // after: on the active lists once every move is made
- (int)size:(int)level { int all = 0, n = 0; for (int k = 0; k < nfarms; k++) if (farms[k].rung == level) { all += farms[k].size; n++; } return farm_size(n ? (all + n / 2) / n : 0, kbo_farm()); }   // places at a club of a level, by its league
- (int)farmOf:(int)team { for (int k = 0; k < nfarms; k++) if (farms[k].team == team) return k; return -1; }
static NSString *rule_text(const HubClub *c) {   // "28명 · 23세 이하 · 프로 3년 이하"
    NSMutableArray *a = [NSMutableArray arrayWithObject:c->limit ? [NSString stringWithFormat:@"정원 %d명", c->limit] : @"정원 제한 없음"];
    if (c->age_min && c->age_max) [a addObject:[NSString stringWithFormat:@"%d~%d세", c->age_min, c->age_max]]; else if (c->age_max) [a addObject:[NSString stringWithFormat:@"%d세 이하", c->age_max]]; else if (c->age_min) [a addObject:[NSString stringWithFormat:@"%d세 이상", c->age_min]];
    if (c->service > 0) [a addObject:[NSString stringWithFormat:@"프로 %d년 이하", c->service]]; else if (c->service < 0) [a addObject:@"빅리그 경력 불가"];
    return [a componentsJoinedByString:@" · "];
}
- (void)tiers:(Tier *)t verdicts:(FarmVerdict *)v {
    memset(t, 0, sizeof *t * 11); int team[11][8] = { { 0 } };
    for (int i = 0; i < nmen; i++) {
        const ListRow *r = &men[i].r; int k = r->rung; if (k < 2 || k > 10) continue;
        t[k].n++; strlcpy(t[k].name, r->lvl, sizeof t[k].name); if (r->traits & 1) t[k].lead++; if (!men[i].seated || men[i].rehab) goto club; t[k].seat++; int s = hub_slot(r); if (s >= 0) t[k].slot[s]++;
        club:;
        int j = 0; while (j < t[k].clubs && team[k][j] != r->team) j++; if (j == t[k].clubs && j < 8) team[k][t[k].clubs++] = r->team;
    }
    hub_plan(men, nmen, farms, nfarms, kbo_farm(), v, moves);
    for (int i = 0; i < nmen; i++) {
        int k = men[i].r.rung; if (k < 2 || k > 10) continue; if (men[i].seated && !men[i].rehab) t[k].after += moves[i].to < 0; if (moves[i].to >= 0) t[farms[moves[i].to].rung].after++;
        if (v[i] == FARM_UP) t[k].up++; else if (v[i] == FARM_OUT) t[k].out++; else if (v[i] == FARM_DOWN || v[i] == FARM_DOWN_POS) t[k].down++;
    }
}
// ---- the one button ----
- (int)farmGo:(FarmGo *)go { return hub_plan_moves(men, nmen, farms, moves, go); }
- (void)askFarm {
    int n = [self farmGo:NULL], first = 0, up = 0, down = 0, across = 0, on = 0; if (!n) return; NSMutableString *what = [NSMutableString string];
    for (int i = 0; i < nmen; i++) { const FarmMove *q = &moves[i]; first += q->to == FARM_FIRST; if (q->to < 0) continue; if (q->to == q->club) on++; else if (q->does == FARM_UP) up++; else if (q->does == FARM_ACROSS) across++; else down++; }
    [what appendFormat:@"승격 %d명 · 강등 %d명", up, down]; if (across) [what appendFormat:@" · 같은 단계 이동 %d명", across]; if (on) [what appendFormat:@" · 출전 명단 등록 %d명", on]; [what appendString:@"\n\n"];
    for (int k = 0; k < nfarms; k++) { int in = 0, out = 0; for (int i = 0; i < nmen; i++) if (moves[i].to >= 0) { in += moves[i].to == k; out += moves[i].club == k && men[i].seated; } if (in || out) [what appendFormat:@"%@ %@: %d명 → %d명\n", S(farms[k].lvl), S(farms[k].name), farms[k].active, farms[k].active + in - out]; }
    [what appendString:@"\n산하 팀끼리만 옮겨요. 방출"]; [what appendString:first ? [NSString stringWithFormat:@"과 1군 콜업(추천 %d명)은 직접 해 주세요.", first] : @"은 하지 않아요."];
    if (farmAI) [what appendString:@"\n\n⚠️ 게임 설정에서 산하 로스터 관리를 AI에게 맡겨 두었어요. 날짜를 넘기면 게임이 다시 옮길 수 있어요."];
    [what appendString:@"\n\n되돌리려면 저장하지 않고 세이브를 다시 불러와야 해요."];
    NSAlert *a = [NSAlert new]; a.messageText = [NSString stringWithFormat:@"산하 선수 %d명을 한 번에 배치할까요?", n]; a.informativeText = what; [a addButtonWithTitle:@"배치하기"]; [a addButtonWithTitle:@"취소"];
    __weak HubPages *me = self; [a beginSheetModalForWindow:self.farm.window completionHandler:^(NSModalResponse r) { if (r == NSAlertFirstButtonReturn) [me placeFarm]; }];
}
- (void)placeFarm {
    if (!g_solo_db()) return; static FarmGo go[HUB_FARM]; int n = [self farmGo:go]; if (!n) return; char msg[400] = "";
    hub_farm_apply(go, n, msg, sizeof msg); [self load:@"마이너 관제"]; farmSaid = msg[0] ? S(msg) : @"게임에서 답을 받지 못했어요. 게임의 로스터를 확인해 주세요."; [self.farm changed];
}
- (NSString *)goal:(int)i { int to = moves[i].to; return to == FARM_FIRST ? top_league() : to >= 0 ? S(farms[to].lvl) : @""; }
// Call-up timing of the men grown out of the level under the first team: his free agency when he comes up today and when he waits.
static CtlRow calls[R5_MAX]; static CtlSummary callSum; static int ncalls;   // ncalls -1: not read
static bool grown_below_top(const HubFarm *f) { return f->top && f->own >= FARM_GROWN; }
static NSString *day_after(int days) {   // "8월 14일"
    int y, m, d; g_date(&y, &m, &d); time_t t = (days_from_civil(y, m, d) + days) * 86400L; struct tm g; gmtime_r(&t, &g); return [NSString stringWithFormat:@"%d월 %d일", g.tm_mon + 1, g.tm_mday];
}
- (void)loadCalls {
    ncalls = -1; bool any = false; for (int i = 0; i < nmen; i++) any |= grown_below_top(&men[i]);
    if (any && self.editor.leagueEditor == LEAGUE_EDITOR_MLB && feature_state(F_ROSTER)->ok) ncalls = roster_control(calls, R5_MAX, &callSum);
}
- (CGFloat)paintCalls:(Board *)b at:(CGFloat)y width:(CGFloat)w verdicts:(const FarmVerdict *)v {
    if (ncalls < 0 || callSum.fa_at <= 0) return y;   // no free agency: nothing to time
    int this_year = shell_rules.season, mm, dd; if (this_year <= 0) g_date(&this_year, &mm, &dd);
    NSMutableArray *rows = [NSMutableArray array]; NSString *(^years)(int, int) = ^(int fa, int arb) { return [NSString stringWithFormat:@"FA %d 시즌 뒤 · %@", fa, arb ? [NSString stringWithFormat:@"조정 %d 시즌 뒤", arb] : callSum.arb_at > 0 ? @"조정 대상" : @"조정 없음"]; };
    for (int pass = 0; pass < 2; pass++) for (int i = 0; i < nmen; i++) {
        const HubFarm *f = &men[i]; if (!grown_below_top(f) || f->r.rung != rung || v[i] != (pass ? FARM_WAIT : FARM_UP)) continue;
        const CtlRow *x = NULL; for (int k = 0; k < ncalls && !x; k++) if (calls[k].id == f->r.id) x = &calls[k]; if (!x || x->active || !x->ctl.to_fa) continue;
        CallupTiming c = callup_timing(this_year, x->svc_years, x->super2 ? 0 : callSum.arb_at, callSum.fa_at, x->callup_full, x->callup_wait, x->fraction > 0 ? x->callup_gain / x->fraction : 0, x->wait_cost);
        NSString *say = pass ? @"1군 자리부터" : callSum.days_left <= 0 ? @"다음 시즌에 다시 보기" : !c.matters ? @"언제 올려도 같음" : !x->evaluated ? @"부상·웨이버로 보류" : c.hold ? [NSString stringWithFormat:@"%d일 기다리기", c.wait] : @"지금 올리기";
        NSColor *tint = pass || !x->evaluated ? C_MUTED : c.hold ? AMBER : N_GOOD;
        NSString *why = pass ? @"뛸 자리가 없으면 서비스 타임만 쌓여요" : callSum.days_left <= 0 ? @"남은 정규시즌이 없어요" : !c.matters ? @"올해 남은 날로는 1년이 차지 않아 FA 시점이 그대로예요" : x->needs_space ? @"올리려면 40인 명단 한 자리를 먼저 비워야 해요" : c.hold ? @"FA가 한 해 늦어지는 이득이 그동안의 손실보다 커요" : @"지금의 전력 손실이 한 해 더 보유하는 이득보다 커요"; if (!pass && c.matters && !x->evaluated) why = @"다쳤거나 웨이버 중이라 손실을 계산하지 않았어요";
        [rows addObject:@[ @[@"tag", say, tint], @[@"name", N(x->id), S(x->name)], [NSString stringWithFormat:@"%d년 %d일", x->svc_years, x->svc_days], years(c.fa_now, c.arb_now),
                           c.matters ? [NSString stringWithFormat:@"%@부터 · %@", day_after(c.wait), years(c.fa_later, c.arb_later)] : @"차이 없음", c.matters && x->evaluated ? [NSString stringWithFormat:@"%.2f WAR", fmax(0, x->wait_cost)] : @"–", why ]];
    }
    if (!rows.count) return y;
    CGFloat h = 46 + 30 + 32 * rows.count + 12; [b panel:NSMakeRect(0, y, w, h) title:@"⏱ 콜업 시점 — 오늘 올릴 때와 기다릴 때" note:[NSString stringWithFormat:@"정규시즌 %d일 남음 · 서비스 %d일이 1년", callSum.days_left, callSum.per_year]];
    [b table:@[ @[@"판단", @150], @[@"선수", @130], @[@"서비스", @80], @[@"오늘 올리면", @200], @[@"기다리면", @270], @[@"그동안 손실", @80], @[@"이유", @300] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:32 mine:nil]; return y + h + 12;
}
- (CGFloat)paintFarm:(Board *)b width:(CGFloat)w {
    if (!nmen) { [b panel:NSMakeRect(0, 0, w, 70) title:@"하부 리그 선수를 읽지 못했어요. 세이브를 열고 새로고침해 주세요." note:nil]; return 70; }
    static FarmVerdict v[HUB_FARM]; Tier t[11]; [self tiers:t verdicts:v]; __weak HubPages *me = self; int ups = 0, tired = 0, top = -1; for (int i = 0; i < nmen; i++) { ups += v[i] == FARM_UP; tired += v[i] == FARM_DOWN; if (top < 0 || men[i].r.pot > men[top].r.pot) top = i; }
    if (!t[rung].n) for (int k = 2; k < 11; k++) if (t[k].n) { rung = k; break; }
    pill(NSMakeRect(0, 0, w, 104), 9, mix(C_CARD, N_GOOD, .08), [N_GOOD colorWithAlphaComponent:.3]); text(@"🌱 마이너 · 유망주 육성 관제 허브", NSMakeRect(14, 9, 400, 18), 13, NSFontWeightBold, C_INK, NSTextAlignmentLeft); text(@"1군 승리 운영과 분리된 순수 육성·정리 전용 공간 · 카드를 누르면 해당 메뉴로 바로 이동합니다", NSMakeRect(w - 560, 11, 546, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentRight);
    NSArray *const cards = @[ @[@"📋 산하 마이너 총원", [NSString stringWithFormat:@"%d명", nmen], C_SELECT, me.editor.leagueEditor == LEAGUE_EDITOR_KBO ? @"퓨처스리그 선수단" : @"AAA~루키 유망주 풀", @"마이너 선수단"], @[@"🟢 승격·콜업 신호", [NSString stringWithFormat:@"승격 적격 %d명", ups], N_GOOD, [NSString stringWithFormat:@"🔴 과부하 %d명 주의", tired], @""], me.editor.leagueEditor == LEAGUE_EDITOR_MLB ? @[@"🛡 40인·룰5·옵션", @"가드 점검하기", N_GOOD, @"옵션 소진 · 룰5 보호 체크", @"40인 가드"] : @[@"🔮 TCR 예측", @"5년 변화 보기", N_GOOD, @"오를 선수 · 떨어질 선수", @"TCR 예측"],
                              @[@"🧪 최고 유망주", S(men[top].r.name), C_INK, [NSString stringWithFormat:@"POT %d · %@", men[top].r.pot, S(men[top].r.lvl)], @"유망주"], @[@"🧑‍🏫 육성 관리", @"육성캠프 관리 →", C_SELECT, @"프로그램 추천 · 성장 규칙", @"육성캠프"] ];
    CGFloat cw = (w - 28 - 4 * 8) / 5; for (NSUInteger i = 0; i < 5; i++) { NSRect r = NSMakeRect(14 + i * (cw + 8), 32, cw, 66); NSArray *c = cards[i]; [b card:r title:c[0] value:c[1] color:c[2] note:c[3]]; NSString *go = c[4]; if (go.length) [b area:r tap:^{ [me.editor openPage:go]; }]; }
    CGFloat y = 114; [b banner:NSMakeRect(0, y, w, 36) color:C_SELECT parts:@[ @"⚾️ 단계별 마이너 관제탑: ", @[@"리그 규정과 포지션 인원을 기준으로 ⬆️ 콜업 · ⬇️ 콜다운(강등) · ✂️ 방출을 한눈에 관리하세요.", C_SLATE, @0] ]];
    if (nfarms > 1) { int n = [self farmGo:NULL]; NSString *say = n ? [NSString stringWithFormat:@"⚡️ 산하 전체 한 번에 배치 (%d명 이동)", n] : @"✅ 산하 전체가 이미 최적 배치예요"; [b pill:say at:NSMakePoint(w - text_width(say, 12, NSFontWeightSemibold) - 34, y + 6) on:n > 0 tap:^{ [me askFarm]; }]; }
    y += 46; if (farmSaid) { [b banner:NSMakeRect(0, y, w, 36) color:N_GOOD parts:@[ @"⚡️ 한 번에 배치: ", @[farmSaid, C_SLATE, @0] ]]; y += 46; }
    NSMutableArray *over = [NSMutableArray array]; for (int k = 2; k < 11; k++) if (t[k].seat > [self size:k] * t[k].clubs) [over addObject:[NSString stringWithFormat:@"%@ 인원 초과 (팀당 %.1f명 > %d명) — 콜다운 %d명 · 방출 %d명 검토", S(t[k].name), (double)t[k].seat / t[k].clubs, [self size:k], t[k].down, t[k].out]];
    if (over.count) { pill(NSMakeRect(0, y, w, 34), 8, [N_BAD colorWithAlphaComponent:.12], [N_BAD colorWithAlphaComponent:.4]); text([@"🚨 마이너 운영 경보: " stringByAppendingString:[over componentsJoinedByString:@"  |  "]], NSMakeRect(14, y + 9, w - 28, 17), 11.5, NSFontWeightSemibold, mix(N_BAD, C_INK, .5), NSTextAlignmentLeft); y += 44; }
    int kinds = 0; for (int k = 2; k < 11; k++) kinds += t[k].n > 0; CGFloat x = 0, tw = (w - 8 * (kinds - 1)) / MAX(1, kinds);
    for (int k = 2; k < 11; k++) {
        if (!t[k].n) continue; NSRect r = NSMakeRect(x, y, tw, 96); bool on = k == rung, many = t[k].seat > [self size:k] * t[k].clubs; const HubClub *fc = NULL; for (int i = 0; i < nfarms && !fc; i++) if (farms[i].rung == k) fc = &farms[i]; pill(r, 9, on ? C_ACTIVE : C_CARD, on ? C_SELECT : C_HAIR); if (many) pill(NSMakeRect(x, y + 4, 3, 88), 1.5, N_BAD, nil);
        text(S(t[k].name), NSMakeRect(x + 12, y + 9, tw - 80, 18), 13, NSFontWeightBold, C_INK, NSTextAlignmentLeft); text([NSString stringWithFormat:@"이동 뒤 %d명", t[k].after], NSMakeRect(x + tw - 84, y + 11, 74, 15), 10.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentRight);
        CGFloat e = x + 12 + text([NSString stringWithFormat:@"%d명", t[k].seat], NSMakeRect(x + 12, y + 31, 70, 22), 16, NSFontWeightBold, many ? N_BAD : C_INK, NSTextAlignmentLeft); text([NSString stringWithFormat:@"(팀당 %d / 권장 %d)", t[k].seat / MAX(1, t[k].clubs), [self size:k]], NSMakeRect(e + 5, y + 36, x + tw - e - 8, 15), 10.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
        [b parts:@[ @[[NSString stringWithFormat:@"승급 %d", t[k].up], N_GOOD], @[@" · ", C_MUTED], @[[NSString stringWithFormat:@"콜다운 %d", t[k].down], C_SELECT], @[@" · ", C_MUTED], @[[NSString stringWithFormat:@"방출 %d", t[k].out], N_BAD], @[@" · ", C_MUTED], @[[NSString stringWithFormat:@"캡틴 %d", t[k].lead], AMBER] ] at:NSMakePoint(x + 12, y + 58) size:11 width:tw - 18];
        NSString *club = fc ? rule_text(fc) : @""; text(club, NSMakeRect(x + 12, y + 76, tw - 20, 14), 10.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); [b area:r tap:^{ [me setRung:k]; }]; x += tw + 8;
    }
    y += 106; const Tier *T = &t[rung]; int per = MAX(1, T->clubs), pit = T->slot[0] + T->slot[1], size = [self size:rung] * per; NSMutableArray *less = [NSMutableArray array], *more = [NSMutableArray array]; NSString *here = S(T->name);
    for (int s = 0; s < FARM_SLOTS; s++) { int d = T->slot[s] - farm_target([self size:rung], s) * per; if (d < 0) [less addObject:[NSString stringWithFormat:@"%@(%d)", spot_label[s], d]]; if (d > 0) [more addObject:[NSString stringWithFormat:@"%@(+%d)", spot_label[s], d]]; }
    [b panel:NSMakeRect(0, y, w, 104) title:[NSString stringWithFormat:@"📊 [%@] 포지션별 현재 / 권장 인원 (클릭 시 필터)   전체 %d/%d명 · 투수 %d · 야수 %d", here, T->seat, size, pit, T->seat - pit] note:nil];
    [b parts:@[ @[less.count ? [@"🔴 부족: " stringByAppendingString:[less componentsJoinedByString:@", "]] : @"", N_BAD], @[more.count ? [@"   🟡 과밀: " stringByAppendingString:[more componentsJoinedByString:@", "]] : @"", AMBER] ] at:NSMakePoint(w - 14 - fmin(w * .45, text_width([NSString stringWithFormat:@"🔴 부족: %@   🟡 과밀: %@", [less componentsJoinedByString:@", "], [more componentsJoinedByString:@", "]], 11, NSFontWeightSemibold)), y + 14) size:11 width:w * .45];
    CGFloat pw = (w - 28 - 9 * 6) / 10; for (int s = 0; s < FARM_SLOTS; s++) { int want = farm_target([self size:rung], s) * per, d = T->slot[s] - want; NSColor *c = d < 0 ? N_BAD : d > 0 ? AMBER : N_GOOD; NSRect r = NSMakeRect(14 + s * (pw + 6), y + 38, pw, 56); pill(r, 7, [c colorWithAlphaComponent:slotFilter == s + 1 ? .3 : .12], [c colorWithAlphaComponent:.6]);
        text(spot_label[s], NSMakeRect(r.origin.x, r.origin.y + 5, pw, 15), 11.5, NSFontWeightBold, C_INK, NSTextAlignmentCenter); text([NSString stringWithFormat:@"%d/%d", T->slot[s], want], NSMakeRect(r.origin.x, r.origin.y + 20, pw, 17), 13, NSFontWeightBold, c, NSTextAlignmentCenter); text(d < 0 ? [NSString stringWithFormat:@"부족 %d", d] : d > 0 ? [NSString stringWithFormat:@"과밀 +%d", d] : @"적정", NSMakeRect(r.origin.x, r.origin.y + 38, pw, 14), 10, NSFontWeightSemibold, c, NSTextAlignmentCenter); [b area:r tap:^{ [me setSlot:s + 1]; }]; }
    y += 114; int below = 0, above = 0; for (int k = rung + 1; k < 11 && !below; k++) if (t[k].n) below = k; for (int k = rung - 1; k > 1 && !above; k--) if (t[k].n) above = k;
    NSString *low = below ? S(t[below].name) : @"", *high = above ? S(t[above].name) : top_league(); CGFloat half = (w - 12) / 2; enum { SHOW = 4 }; int up[SHOW], down[SHOW], nu = 0, nd = 0, tu = 0, td = 0;
    for (int i = 0; i < nmen; i++) if (men[i].r.rung == rung && v[i] == FARM_UP) { tu++; int at = nu < SHOW ? nu++ : SHOW; while (at > 0 && men[up[at - 1]].own < men[i].own) { if (at < SHOW) up[at] = up[at - 1]; at--; } if (at < SHOW) up[at] = i; }
    for (int i = 0; i < nmen; i++) { if (men[i].r.rung == rung && (v[i] == FARM_DOWN || v[i] == FARM_DOWN_POS)) { td++; if (nd < SHOW) down[nd++] = i; } }
    CGFloat ph = 46 + fmax(1, MAX(nu, nd)) * 46 + 8; [b panel:NSMakeRect(0, y, half, ph) title:[NSString stringWithFormat:@"⬆️ %@ → %@ 콜업 추천 (%d명)", here, high, tu] note:[NSString stringWithFormat:above ? @"%@ 기준 종합 %d 이상이 기본 · 빈 포지션은 그 아래도" : @"%@ 기준 종합 %d 이상 · 1군에 뛸 자리가 있는 선수, 종합 순", here, FARM_GROWN]]; [b panel:NSMakeRect(half + 12, y, half, ph) title:below ? [NSString stringWithFormat:@"⬇️ %@ → %@ 콜다운(강등) 권장 (%d명)", here, low, td] : @"⬇️ 더 내릴 단계가 없어요" note:@"기량 과부하 · 포지션 균형과 출장 기회"];
    for (int side = 0; side < 2; side++) for (int i = 0; i < (side ? nd : nu); i++) {
        int m = side ? down[i] : up[i]; const HubFarm *f = &men[m]; CGFloat px = side * (half + 12) + 12, py = y + 42 + i * 46; pill(NSMakeRect(px, py, half - 24, 40), 6, C_CALLOUT, C_HAIR);
        int swap = moves[m].swap; NSString *to = [self goal:m], *note = [self because:m];
        NSString *tag = side ? [NSString stringWithFormat:@"⬇️ %@ %@", to, moves[m].why == FARM_SWAP ? @"맞교환" : v[m] == FARM_DOWN_POS ? @"포지션 콜다운" : @"콜다운 권장"] : swap >= 0 ? [NSString stringWithFormat:@"🔄 1:1 교체 (%@ 콜다운)", S(men[swap].r.name)] : !side && f->over[0] ? [NSString stringWithFormat:@"🔄 1군 %@ 자리", S(f->over)] : [@"⬆️ 콜업 → " stringByAppendingString:to]; CGFloat tw2 = fmin(text_width(tag, 11, NSFontWeightSemibold) + 14, half * .45);
        pill(NSMakeRect(px + 8, py + 5, tw2, 18), 9, [C_SELECT colorWithAlphaComponent:.2], nil); text(tag, NSMakeRect(px + 14, py + 6, tw2 - 10, 15), 11, NSFontWeightSemibold, C_SELECT, NSTextAlignmentLeft);
        CGFloat nx = px + 16 + tw2, ne = nx + [b name:f->r.id text:S(f->r.name) at:NSMakePoint(nx, py + 4) size:12 width:half * .3] + 5; text([NSString stringWithFormat:@"(%@ · %d세)", spot_short(f->r.pos, f->r.role), f->r.age], NSMakeRect(ne, py + 5, 110, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
        text(note.length ? note : [self verdict:v[m] of:f up:to down:to], NSMakeRect(px + 10, py + 23, half - 150, 15), 10.5, NSFontWeightRegular, C_SLATE, NSTextAlignmentLeft); [b pair:f->r.ovr of:f->r.pot at:NSMakePoint(px + half - 24 - 80, py + 10)];
    }
    if (!nu) text(@"지금 올릴 만한 선수가 없어요.", NSMakeRect(14, y + 46, 400, 17), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    if (!nd) text(@"지금 내릴 선수가 없어요.", NSMakeRect(half + 26, y + 46, 400, 17), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    y = [self paintCalls:b at:y + ph + 12 width:w verdicts:v]; NSMutableArray *rows = [NSMutableArray array];
    for (int pass = 0; pass < 7; pass++) for (int i = 0; i < nmen; i++) {   // the ones to act on first
        static const FarmVerdict first[7] = { FARM_DOWN, FARM_DOWN_POS, FARM_UP, FARM_ACROSS, FARM_WAIT, FARM_OUT, FARM_KEEP }; const HubFarm *f = &men[i]; const ListRow *r = &f->r; if (r->rung != rung || v[i] != first[pass]) continue;
        if ((verdictFilter && (verdictFilter == 1 ? v[i] != FARM_UP : verdictFilter == 2 ? v[i] != FARM_DOWN && v[i] != FARM_DOWN_POS : v[i] != FARM_OUT)) || (slotFilter && hub_slot(r) != slotFilter - 1) || (kindFilter && (r->pos == 1) != (kindFilter == 2))) continue;
        NSString *to = [self goal:i], *note = [self because:i], *tag = v[i] == FARM_UP ? [NSString stringWithFormat:@"🟡 %@ 배치 적격", to] : v[i] == FARM_OUT ? @"✂️ 방출 검토 (경쟁력 도태)" : v[i] == FARM_WAIT ? (f->top ? @"⏳ 승격 대기 (1군 자리 없음)" : @"⏳ 승격 대기 (위 단계 조건)") : v[i] == FARM_KEEP ? (moves[i].why == FARM_BROKEN ? @"⚠️ 리그 규정 위반" : f->rehab ? @"재활 경기" : f->hurt ? @"부상" : @"유지 · 육성") : v[i] == FARM_ACROSS ? (moves[i].to == moves[i].club ? @"↔️ 출전 명단 등록" : [NSString stringWithFormat:@"↔️ %@로", S(farms[moves[i].to].name)]) : [NSString stringWithFormat:@"⬇️ %@ %@", to, v[i] == FARM_DOWN ? @"콜다운 권장" : @"포지션 콜다운"];
        const int *q = f->tool; bool p = r->pos == 1; NSString *line = season_text(r);
        [rows addObject:@[ @[@"tag", tag, v[i] == FARM_UP || v[i] == FARM_WAIT ? AMBER : v[i] == FARM_OUT ? N_BAD : v[i] == FARM_KEEP ? C_MUTED : C_SELECT], @[@"name", N(r->id), S(r->name)], @[@"text", S(f->team), C_MUTED], spot_short(r->pos, r->role), N(r->age).stringValue, @[@"grade", N(r->ovr), @"", C_INK], @[@"grade", N(r->pot), @"", C_INK],
                           @[@"parts", @[ @[[NSString stringWithFormat:p ? @"구%d/무%d/제%d " : @"컨%d/파%d/선%d ", q[0], q[1], q[2]], C_INK, @0], @[[NSString stringWithFormat:@"(%d)", f->now2], f->now2 < 95 ? N_BAD : N_GOOD] ]], @[@"text", N(f->own).stringValue, f->own >= FARM_GROWN ? N_GOOD : C_SLATE, @1], [line isEqual:@"-"] ? @"기록 없음" : line, note.length ? note : [self verdict:v[i] of:f up:to down:to] ]];
    }
    y = [self paintCoaches:b at:y width:w];
    CGFloat h = 46 + 30 + 32 * rows.count + 12; [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"[%@] 마이너 로스터 승강·콜다운·방출 판독 (%lu명)", here, (unsigned long)rows.count] note:nil];
    [b menu:@[@"전체 보기", @"승격 적격만", @"콜다운만", @"방출 검토만"] chosen:verdictFilter in:NSMakeRect(w - 372, y + 8, 130, 27) pick:^(NSInteger i) { [me setVerdict:(int)i]; }]; NSMutableArray *sn = [NSMutableArray arrayWithObject:@"전체 포지션"]; for (int s = 0; s < FARM_SLOTS; s++) [sn addObject:spot_label[s]];
    [b menu:sn chosen:slotFilter in:NSMakeRect(w - 236, y + 8, 112, 27) pick:^(NSInteger i) { [me setSlot:(int)i]; }]; [b menu:@[@"타자 + 투수", @"타자만", @"투수만"] chosen:kindFilter in:NSMakeRect(w - 118, y + 8, 106, 27) pick:^(NSInteger i) { [me setKind:(int)i]; }];
    [b table:@[ @[@"판정", @150], @[@"선수", @130], @[@"소속팀", @130], @[@"포지션", @46], @[@"나이", @36], @[[top_league() stringByAppendingString:@" OVR"], @54], @[[top_league() stringByAppendingString:@" POT"], @54], @[@"현 레벨 3툴 (2합)", @146], @[[here stringByAppendingString:@" OVR"], @74], @[@"시즌 성적", @200], @[@"판정 근거", @330] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:32 mine:nil];
    return y + h;
}
static NSString *coach_job(int j) { switch (j) { case 2: return @"감독"; case 3: return @"벤치 코치"; case 4: return @"투수 코치"; case 5: return @"타격 코치"; case 12: return @"트레이너"; case 14: return @"1루 코치"; case 15: return @"3루 코치"; case 6: return @"스카우팅 디렉터"; default: return @"-"; } }
- (CGFloat)paintCoaches:(Board *)b at:(CGFloat)y width:(CGFloat)w {   // my first club and the level on screen
    NSMutableArray *rows = [NSMutableArray array]; NSArray *(^g)(int) = ^NSArray *(int raw) { return @[ @"grade", N((int)lround(20 + raw * .3)), @"", C_INK ]; };   // 0-200 on the 20-80 scale
    for (int i = 0; i < ncoach; i++) {
        const HubCoach *c = &coaches[i]; if (c->rung != 1 && c->rung != rung) continue; NSArray *none = @[ @"text", @"", C_MUTED ]; bool trainer = c->job == 12;
        [rows addObject:@[ @[@"tag", S(c->lvl), level_color(S(c->lvl))], @[@"text", S(c->club), C_MUTED], @[@"text", coach_job(c->job), C_INK, @1], S(c->name), N(c->age).stringValue, trainer ? none : g(c->hit), trainer ? none : g(c->pitch), trainer ? none : g(c->run), trainer ? none : g(c->young), trainer ? none : g(c->old), trainer ? none : g(c->people),
                           trainer ? none : g(c->catching), trainer ? none : g(c->infield), trainer ? none : g(c->outfield), trainer ? g(c->heal) : none, trainer ? g(c->prevent) : none ]];
    }
    if (!rows.count) return y;
    CGFloat h = 46 + 30 + 30 * rows.count + 12; [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"🧑‍🏫 코치진 실제 능력치 — %@%@ (%lu명)", top_league(), [self levelName:rung].length ? [@" · " stringByAppendingString:[self levelName:rung]] : @"", (unsigned long)rows.count] note:@"게임 내부 값 0~200을 20–80으로 옮겼어요 · 위에서 단계를 누르면 그 팀 코치진이 나와요"];
    [b table:@[ @[@"단계", @56], @[@"팀", @170], @[@"보직", @80], @[@"이름", @130], @[@"나이", @40], @[@"타격 지도", @62], @[@"투수 지도", @62], @[@"주루", @50], @[@"유망주 육성", @72], @[@"베테랑 관리", @72], @[@"선수 소통", @62], @[@"포수", @50], @[@"내야", @50], @[@"외야", @50], @[@"부상 회복", @62], @[@"부상 예방", @62] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:30 mine:nil];
    return y + h + 12;
}
// ---- 직원 교체 ----
static NSString *hire_why(const HubSeat *s) {   // the skills the seat asks for in which he is better, the widest first
    const HubCoach *a = &s->now, *b = &s->next; const struct { NSString *name; int was, is; bool counts; } k[] = {
        { @"타격 지도", a->hit, b->hit, s->job == 5 || s->job == 2 }, { @"투수 지도", a->pitch, b->pitch, s->job == 4 || s->job == 2 }, { @"유망주 육성", a->young, b->young, s->job < 6 }, { @"베테랑 관리", a->old, b->old, s->job < 6 }, { @"선수 소통", a->people, b->people, s->job != 6 && s->job != 12 },
        { @"주루", a->run, b->run, s->job == 3 || s->job > 13 }, { @"포수", a->catching, b->catching, s->job == 3 || s->job > 13 }, { @"내야", a->infield, b->infield, s->job == 3 || s->job > 13 }, { @"외야", a->outfield, b->outfield, s->job == 3 || s->job > 13 },
        { @"부상 회복", a->heal, b->heal, s->job == 12 }, { @"부상 예방", a->prevent, b->prevent, s->job == 12 }, { @"스카우팅", a->scout, b->scout, s->job == 6 } };
    if (!a->id) return @"지금은 빈자리예요";
    enum { N = sizeof k / sizeof *k }; bool used[N] = { false }; NSMutableArray *say = [NSMutableArray array];
    for (int pass = 0; pass < 3; pass++) { int at = -1; for (int i = 0; i < N; i++) if (k[i].counts && !used[i] && k[i].is > k[i].was && (at < 0 || k[i].is - k[i].was > k[at].is - k[at].was)) at = i; if (at < 0) break; used[at] = true; int x = (int)lround(20 + k[at].was * .3), y = (int)lround(20 + k[at].is * .3); if (y > x) [say addObject:[NSString stringWithFormat:@"%@ %d→%d", k[at].name, x, y]]; }
    return say.count ? [say componentsJoinedByString:@" · "] : @"선수·코치진과의 관계와 전체 역량이 더 좋아요";
}
static NSString *terms(int pay, int years) { return pay > 0 ? [NSString stringWithFormat:@"%@ × %d년", money_m(pay), MAX(1, years)] : years > 0 ? [NSString stringWithFormat:@"%d년", years] : @"–"; }
- (CGFloat)paintHires:(Board *)b width:(CGFloat)w {
    if (njobs <= 0) { [b panel:NSMakeRect(0, 0, w, 70) title:njobs < 0 ? @"이 세이브는 코치·스카우트 기능을 꺼 둔 채로 만들어졌어요." : @"직원 정보를 읽지 못했어요. 세이브를 열고 새로고침해 주세요." note:nil]; return 70; }
    NSMutableArray *rows = [NSMutableArray array], *stay = [NSMutableArray array]; int mine = 0, farm = 0; long long pay = 0, old = 0, fire = 0; bool money = false; for (int i = 0; i < njobs; i++) money |= jobs[i].usual > 0;
    for (int i = 0; i < njobs; i++) {
        const HubSeat *s = &jobs[i]; bool swap = s->next.id > 0, empty = !s->now.id; NSArray *lvl = @[@"tag", S(s->lvl), level_color(S(s->lvl))], *club = @[@"text", S(s->club), C_MUTED], *seat = @[@"text", coach_job(s->job), C_INK, @1], *who = @[@"text", empty ? @"(빈자리)" : [NSString stringWithFormat:@"%@ · %d세", S(s->now.name), s->now.age], empty ? N_BAD : C_SLATE];
        if (!swap) { [stay addObject:@[ lvl, club, seat, who, empty ? @"–" : N(s->score).stringValue, empty ? @"–" : terms(s->salary, s->years), s->willing ? [NSString stringWithFormat:@"올 수 있는 FA %d명 중 연봉까지 따져 더 나은 사람이 없어요", s->willing] : @"이 자리에 오겠다는 FA가 없어요" ]]; continue; }
        if (s->rung == 1) mine++; else farm++; pay += s->demand; old += s->salary; fire += s->fire;
        [rows addObject:@[ lvl, club, seat, who, empty ? @"–" : terms(s->salary, s->years), @[@"text", [NSString stringWithFormat:@"%@ · %d세", S(s->next.name), s->next.age], N_GOOD, @1], @[@"parts", @[ @[[NSString stringWithFormat:@"%d → ", s->score], C_MUTED, @0], @[N(s->next_score).stringValue, N_GOOD] ]], terms(s->demand, s->demand_years), s->fire > 0 ? @[@"text", money_m(s->fire), N_BAD] : @"–", hire_why(s) ]];
    }
    NSArray *const cards = @[ @[@"🧑‍💼 시장에 나온 직원", [NSString stringWithFormat:@"%d명", market], C_SELECT, @"은퇴·계약 중인 사람 제외"], @[@"🔁 교체 추천", [NSString stringWithFormat:@"%lu자리", (unsigned long)rows.count], N_GOOD, [NSString stringWithFormat:@"%@ %d · 산하 %d", top_league(), mine, farm]],
                              @[@"💵 연봉 변화", money ? [NSString stringWithFormat:@"%@%@", pay >= old ? @"+" : @"-", money_m(llabs(pay - old))] : @"–", C_INK, @"모두 바꿨을 때 한 해"], @[@"✂️ 해임 비용", money ? money_m(fire) : @"–", fire ? N_BAD : C_INK, @"지금 직원의 남은 계약, 한 번만 나가요"] ];
    CGFloat cw = (w - 3 * 8) / 4; for (NSUInteger i = 0; i < 4; i++) { NSArray *c = cards[i]; [b card:NSMakeRect(i * (cw + 8), 0, cw, 66) title:c[0] value:c[1] color:c[2] note:c[3]]; }
    CGFloat y = 76; [b banner:NSMakeRect(0, y, w, 36) color:C_SELECT parts:@[ @"🧮 기준: ", @[@"게임의 AI 구단이 코치를 뽑을 때 쓰는 점수 — 자리별 능력 + 선수들과의 관계 + 코치진 성격 궁합, 그리고 요구 연봉", C_SLATE, @0] ]]; y += 46;
    CGFloat h = 46 + 30 + 32 * MAX((NSUInteger)1, rows.count) + 12; [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"🔁 교체 추천 (%lu자리)", (unsigned long)rows.count] note:@"한 사람은 가장 도움이 되는 한 자리에만 추천해요 · 우리 팀에 오겠다는 사람만"];
    if (!rows.count) text(@"지금 직원보다 나은 FA 직원이 없어요.", NSMakeRect(14, y + 52, 500, 17), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    else [b table:@[ @[@"단계", @56], @[@"팀", @140], @[@"자리", @96], @[@"지금 직원", @150], @[@"지금 계약", @110], @[@"바꿀 FA 직원", @150], @[@"점수", @84], @[@"요구 조건", @110], @[@"해임 비용", @74], @[@"나아지는 점", @300] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:32 mine:nil];
    y += h + 12; if (!stay.count) return y; h = 46 + 30 + 30 * stay.count + 12; [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"✅ 그대로 두기 (%lu자리)", (unsigned long)stay.count] note:@"단장은 바꿀 자리에서 뺐고, 보조 단장은 게임에 평가 점수가 없어 비교하지 않아요"];
    [b table:@[ @[@"단계", @56], @[@"팀", @150], @[@"자리", @110], @[@"지금 직원", @170], @[@"점수", @60], @[@"지금 계약", @130], @[@"이유", @380] ] rows:stay at:NSMakePoint(12, y + 42) width:w - 24 line:30 mine:nil];
    return y + h;
}
- (NSString *)levelName:(int)k { for (int i = 0; i < ncoach; i++) if (coaches[i].rung == k) return S(coaches[i].lvl); return @""; }
- (NSString *)because:(int)i {   // what the leagues' rules or places change about his move, "" nothing
    const FarmMove *p = &moves[i]; const HubFarm *f = &men[i]; if (f->rehab) return @"1군 선수의 재활 경기 · 판정에서 제외"; if (f->hurt) return p->does == FARM_OUT ? @"" : @"부상자 명단 · 회복한 뒤에 다시 보기"; if (p->club < 0) return @"";
    NSString *here = S(f->r.lvl), *with = p->swap >= 0 ? S(men[p->swap].r.name) : @"";
    if (p->why == FARM_BROKEN) return p->to >= 0 ? [NSString stringWithFormat:@"%@ 리그 규정(%@)을 벗어나 %@로 옮겨야 해요", here, rule_text(&farms[p->club]), [self goal:i]] : [NSString stringWithFormat:@"%@ 리그 규정(%@)을 벗어났는데 받아 줄 산하 리그가 없어요", here, rule_text(&farms[p->club])];
    NSString *spot = p->slot >= 0 ? spot_label[p->slot] : @"-", *last = p->to >= 0 && p->want == FARM_OUT ? @" (방출 검토 대상)" : @"";
    if (p->to >= 0 && p->to == p->club) return [@"출전 명단 밖에 있어요 → 등록해서 뛰게 하기" stringByAppendingString:last];
    if (p->why == FARM_FILL) return [NSString stringWithFormat:@"%@에 %@가 부족해요 → 옮겨서 매일 뛰게 하기 (지금 단계 종합 %d)%@", [self goal:i], spot, f->own, last];
    if (p->why == FARM_SWAP) return p->does == FARM_UP ? [NSString stringWithFormat:@"%@의 %@와(과) 자리를 바꾸면 둘 다 수준에 더 맞아요 (지금 단계 종합 %d)%@", [self goal:i], with, f->own, last] : [NSString stringWithFormat:@"같은 포지션의 %@에게 자리를 내주고 %@에서 매일 뛰기%@", with, [self goal:i], last];
    if (p->why == FARM_CROWD) return [NSString stringWithFormat:@"%@에 인원이나 %@가 많아요 → %@에서 출장 기회 확보%@", here, spot, [self goal:i], last];
    if (p->does == FARM_WAIT && !f->top) {
        NSString *head = [NSString stringWithFormat:@"%@ 기준 종합 %d", here, f->own];
        if (p->why == FARM_RULE) return [head stringByAppendingString:@" · 위 리그들의 규정에 맞지 않아 대기"];
        if (p->why == FARM_FULL) return [head stringByAppendingString:@" · 위 구단 정원이 찼고 맞바꿀 선수가 없어 대기"];
        if (p->why == FARM_UNDONE) return [head stringByAppendingString:@"이지만 위 단계에선 아직 벅차요 → 여기서 더 뛰기"];
        return [NSString stringWithFormat:@"%@ · 위 단계엔 %@가 충분해 여기서 매일 뛰는 편이 나아요", head, spot];
    }
    if (p->does == FARM_KEEP && p->want == FARM_DOWN) {
        NSString *head = [NSString stringWithFormat:@"%@에선 벅차지만(2툴 합 %d)", here, f->now2];
        if (p->why == FARM_RULE) return [head stringByAppendingString:@" 아래 리그들의 나이·연차 규정에 걸려 내릴 수 없어요"];
        if (p->why == FARM_FULL) return [head stringByAppendingString:@" 아래 구단 정원이 찼어요"];
        if (p->why == FARM_UNDONE) return [head stringByAppendingString:@" 아래에선 너무 앞서요 → 여기 두기"];
        return [NSString stringWithFormat:@"%@ 아래엔 %@가 충분하고 여기에 필요해요 → 여기 두기", head, spot];
    }
    if (p->to == FARM_FIRST && f->over_id) for (int k = 0; k < ncalls; k++) if (calls[k].id == f->over_id && calls[k].out_of_options) return [NSString stringWithFormat:@"%@ 기준 종합 %d · %@ 대신 기용 (마이너 옵션이 없어 웨이버를 거쳐야 해요)", here, f->own, S(f->over)];
    return @"";
}
- (NSString *)verdict:(FarmVerdict)k of:(const HubFarm *)f up:(NSString *)up down:(NSString *)down {
    int from, to; farm_ages(f->r.rung, &from, &to); NSString *here = S(f->r.lvl);
    if (k == FARM_UP || k == FARM_WAIT || k == FARM_KEEP) {   // by his overall at his level, with how he plays
        const ProfileSeason *n = &f->r.now; double form = n->pitching ? f->r.erap : f->r.wrc; bool played = (n->pitching ? n->pit.outs > 0 : n->pa > 0) && !isnan(form);
        NSString *line = !played ? @"성적 기록 없음" : [NSString stringWithFormat:@"%@ %.0f(%@)", n->pitching ? @"ERA+" : @"wRC+", form, form >= 100 ? @"평균 이상" : @"평균 이하"];
        if (k == FARM_UP && !f->top) return [NSString stringWithFormat:@"%@ 기준 종합 %d · %@ · 성장이 느려져요 → %@로 올리기", here, f->own, line, up];
        if (k == FARM_UP) return [NSString stringWithFormat:@"%@ 기준 종합 %d · %@ · 성장이 느려져요 → %@에서 %@", here, f->own, line, up, f->over[0] ? [S(f->over) stringByAppendingString:@" 대신 기용"] : @"빈자리 기용"];
        if (k == FARM_WAIT) return [NSString stringWithFormat:@"%@ 기준 종합 %d · %@ · 1군에 뛸 자리가 없어 매일 뛰는 편이 나아요", here, f->own, line];
        return [NSString stringWithFormat:@"%@ 기준 종합 %d (승격 %d) · %@ → 계속 뛰게 하기", here, f->own, FARM_GROWN, line];
    }
    if (k == FARM_DOWN) return [NSString stringWithFormat:@"%@ 기량 과부하(현 레벨 2툴 합 %d) → %@로 내려 육성·자신감 보호", here, f->now2, down];
    if (k == FARM_OUT) return [NSString stringWithFormat:@"권장 연령(%d~%d세) 초과(%d세) · POT %d — 유망주 타석/이닝 보호 위해 정리 검토", from, to, f->r.age, f->r.pot];
    return [NSString stringWithFormat:@"%@ 수준에 맞아요 (2합 %d)", here, f->now2];
}
- (void)setRung:(int)k { rung = k; slotFilter = 0; [self.farm changed]; }
- (void)setSlot:(int)s { slotFilter = slotFilter == s ? 0 : s; [self.farm changed]; }
- (void)setVerdict:(int)i { verdictFilter = i; [self.farm changed]; }
- (void)setKind:(int)i { kindFilter = i; [self.farm changed]; }

// ---- 룰5 · DFA --------------------------------------------------------------------------------------------
- (const HubGuard *)guardOf:(int)id { for (int i = 0; i < n40; i++) if (g40[i].id == id) return &g40[i]; return NULL; }
- (CGFloat)paintGuard:(Board *)b width:(CGFloat)w {
    [b banner:NSMakeRect(0, 0, w, 38) color:C_SELECT parts:@[ @"🌐 MLB 뉴비 사고방지 경보기 (40인 로스터 · 룰5 드래프트 · 마이너 옵션 · 서비스 타임): ", @[@"40인 로스터에 안 넣어 유망주를 룰5로 뺏기거나, 옵션이 끝난 선수를 마이너로 내리다 웨이버로 날리는 대형 사고를 사전에 차단합니다.", C_SLATE, @0] ]];
    CGFloat y = 50; if (!n40) { [b panel:NSMakeRect(0, y, w, 70) title:@"40인 로스터를 읽지 못했어요. MLB 세이브의 1군 구단일 때 쓸 수 있어요." note:nil]; return y + 70; }
    int must = 0, spent = 0, act = 0; for (int i = 0; i < ncand; i++) must += cand[i].pick;
    for (int i = 0; i < n40; i++) { spent += g40[i].forty && g40[i].options && g40[i].used >= g40[i].options; act += g40[i].active; } int need = MAX(0, must - open);
    CGFloat cw = (w - 36) / 4; [b card:NSMakeRect(0, y, cw, 70) title:@"40인 로스터 현황" value:[NSString stringWithFormat:@"%d / %d", forty, limit] color:forty >= limit ? N_BAD : N_GOOD note:[NSString stringWithFormat:@"빈 자리 %d석 (MLB %d + 마이너 40인 %d)", open, act, forty - act]];
    [b card:NSMakeRect(cw + 12, y, cw, 70) title:@"🚨 올해 룰5 보호 필수" value:[NSString stringWithFormat:@"%d명", must] color:N_BAD note:@"40인 미등록 시 타 팀 강탈 위험"]; [b card:NSMakeRect(2 * (cw + 12), y, cw, 70) title:@"⚠️ 옵션 소진 선수" value:[NSString stringWithFormat:@"%d명", spent] color:AMBER note:@"마이너 강등 시 웨이버/DFA 필수"]; [b card:NSMakeRect(3 * (cw + 12), y, cw, 70) title:@"40인 DFA 정리 후보" value:[NSString stringWithFormat:@"%d명", nweak] color:C_INK note:@"40인 자리 확보용 저가량 선수"]; y += 82;
    NSMutableArray *rows = [NSMutableArray array]; int spot = open, next = 0, k = 0;
    int ord[R5_MAX], no = 0; for (int i = 0; i < ncand; i++) if (cand[i].pick) { int j = no++; while (j > 0 && cand[ord[j - 1]].priority < cand[i].priority) { ord[j] = ord[j - 1]; j--; } ord[j] = i; }
    for (int q = 0; q < no; q++) {
        const R5Row *r = &cand[ord[q]]; const HubGuard *g = [self guardOf:r->id]; NSMutableArray *tags = [NSMutableArray array]; if (g && g->hurt) [tags addObject:@[@"부상", N_BAD]]; if (g) [tags addObject:@[S(g->lvl), VIOLET]]; const R5Row *d = NULL; if (spot > 0) spot--; else { while (next < nweak && !weak[next].pick) next++; if (next < nweak) d = &weak[next++]; }
        [rows addObject:@[ @[@"text", [NSString stringWithFormat:@"#%d", ++k], C_INK, @1], @[@"name", N(r->id), S(r->name), tags, [NSString stringWithFormat:@"%@ (%d세)", spot_short(r->pos, g ? g->role : 0), r->age]], @[@"pair", N(r->ovr), N(r->pot)], d ? @[@"tag", @"🔄 DFA 1:1 교체 추천", AMBER] : @[@"tag", spot >= 0 && !d && need < no ? @"🟢 빈자리 등록" : @"자리 필요", N_GOOD],
                           d ? @[@"name", N(d->id), S(d->name), @[], [NSString stringWithFormat:@"(%@ · %d / %d)", spot_short(d->pos, 0), d->ovr, d->pot]] : (id)@"-", d ? [NSString stringWithFormat:@"%@(OVR %d/POT %d) DFA 정리 → %@ 40인 등록", S(d->name), d->ovr, d->pot, S(r->name)] : [NSString stringWithFormat:@"%@ 40인 등록", S(r->name)] ]];
    }
    CGFloat h = 46 + (rows.count ? 30 + 34 * rows.count : 24) + 12; [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"🔄 룰5 보호 ↔ 40인 자리 자동 1:1 매칭 (필수 보호 %d명 · 빈 자리 %d석 · DFA 필요 %d명)", must, open, need] note:need ? [NSString stringWithFormat:@"⚠️ 40인 자리 %d석 부족 → 하위 정리 후보 자동 1:1 매칭", need] : @"40인 자리가 충분해요"];
    if (rows.count) [b table:@[ @[@"#", @30], @[@"40인 등록 (보호 대상)", @260], @[@"OVR/POT", @100], @[@"배정 방식", @150], @[@"40인 정리 (DFA 1:1 교체)", @210], @[@"실행 가이드", @380] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:34 mine:nil]; else text(@"지금 꼭 보호해야 할 선수가 없어요.", NSMakeRect(14, y + 42, 500, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    y += h + 12; CGFloat half = (w - 12) / 2; NSMutableArray *left = [NSMutableArray array], *right = [NSMutableArray array]; enum { NEXT_POT = 40, ROWS = 40 };
    for (int pass = 0; pass < 3; pass++) for (int i = 0; i < n40; i++) {
        const HubGuard *g = &g40[i]; if (g->forty || left.count >= ROWS) continue; bool is = false, pick = false; for (int j = 0; j < ncand; j++) if (cand[j].id == g->id) { is = true; pick = cand[j].pick; }
        if (pass == 0 ? !pick : pass == 1 ? !is || pick || g->pot < NEXT_POT : is || g->years != 1 || g->pot < NEXT_POT) continue;
        [left addObject:@[ @[@"tag", pass == 0 ? @"🚨 올해 룰5 노출 — 40인 보호 필수!" : pass == 1 ? @"🟡 올해 룰5 노출 (선택 보호)" : @"⏳ 내년 룰5 예정 (사전 체크)", pass == 0 ? N_BAD : pass == 1 ? AMBER : VIOLET], @[@"name", N(g->id), S(g->name), g->hurt ? @[ @[@"부상", N_BAD] ] : @[]], @[@"tag", S(g->lvl), VIOLET], spot_short(g->pos, g->role), N(g->age).stringValue, @[@"pair", N(g->ovr), N(g->pot)], [NSString stringWithFormat:@"%d년", g->years] ]];
    }
    if (!guardTab) for (int pass = 0; pass < 2; pass++) for (int i = 0; i < n40; i++) { const HubGuard *g = &g40[i]; int l = g->options - g->used; if (!g->forty || !g->options || (pass ? l != 1 : l > 0) || right.count >= ROWS) continue; [right addObject:@[ @[@"tag", pass ? @"⚠️ 옵션 1회 남음 (주의)" : @"🚨 옵션 소진 (강등 시 웨이버/DFA)", pass ? AMBER : N_BAD], @[@"name", N(g->id), S(g->name), g->hurt ? @[ @[@"부상", N_BAD] ] : @[]], S(g->lvl), spot_short(g->pos, g->role), @[@"pair", N(g->ovr), N(g->pot)], [NSString stringWithFormat:@"%d / %d", MIN(g->used, g->options), g->options] ]]; }
    else for (int i = 0; i < nweak && right.count < ROWS; i++) { const HubGuard *g = [self guardOf:weak[i].id]; if (g) [right addObject:@[ @[@"tag", weak[i].pick ? @"✂️ DFA 정리 1순위" : @"정리 후보", weak[i].pick ? N_BAD : C_MUTED], @[@"name", N(g->id), S(g->name)], S(g->lvl), spot_short(g->pos, g->role), @[@"pair", N(g->ovr), N(g->pot)], [NSString stringWithFormat:@"%d / %d", MIN(g->used, g->options), g->options] ]]; }
    h = 46 + 30 + 32 * MAX(left.count, right.count) + 12; [b panel:NSMakeRect(0, y, half, h) title:@"🚨 룰5 드래프트 보호 경보 (비40인 유망주)" note:@"보호 잔여 0년 = 올해 오프시즌 40인 미등록 시 타 팀 강탈 가능!"]; [b panel:NSMakeRect(half + 12, y, half, h) title:@"⚠️ 마이너 옵션 소진 & 40인 자리 정리(DFA) 경보" note:nil];
    __weak HubPages *me = self; CGFloat px = w - 262; px += [b pill:@"옵션 소진 주의" at:NSMakePoint(px, y + 8) on:!guardTab tap:^{ [me setGuardTab:0]; }] + 6; [b pill:@"40인 DFA 정리 1순위" at:NSMakePoint(px, y + 8) on:guardTab tap:^{ [me setGuardTab:1]; }];
    [b table:@[ @[@"경보", @200], @[@"선수", @150], @[@"레벨", @50], @[@"포지션", @48], @[@"나이", @36], @[@"MLB OVR/POT", @92], @[@"보호 잔여", @56] ] rows:left at:NSMakePoint(12, y + 42) width:half - 24 line:32 mine:nil];
    [b table:@[ @[@"경보", @200], @[@"선수", @150], @[@"위치", @56], @[@"포지션", @48], @[@"OVR/POT", @92], @[@"사용 옵션", @60] ] rows:right at:NSMakePoint(half + 24, y + 42) width:half - 24 line:32 mine:nil];
    return y + h;
}
- (void)setGuardTab:(int)i { guardTab = i; [self.guard changed]; }

// ---- 어워드 ------------------------------------------------------------------------------------------------
enum { AW_MVP, AW_CY, AW_ROY, AW_PEN, AW_GLOVE, AW_BAT, AWARDS };
static NSString *const award_name[AWARDS] = { @"🏆 MVP", @"🔥 사이영상", @"🌟 신인왕 (ROY)", @"🔒 구원투수상", @"🧤 골든글러브 (9포지션)", @"🏏 실버슬러거 (9포지션)" }, *const award_short[AWARDS] = { @"MVP", @"사이영상", @"신인왕", @"구원투수상", @"골든글러브", @"실버슬러거" };
- (int)halfOf:(int)team { for (int i = 0; i < nclubs; i++) if (clubs[i].id == team) return clubs[i].sub; return -1; }
- (double)points:(int)a of:(const ListRow *)r {
    const ProfileSeason *s = &r->now; BatRate q = bat_rate(&s->bat); PitRate p = pit_rate(&s->pit); double pct = .5; for (int i = 0; i < nclubs; i++) if (clubs[i].id == r->team && !isnan(clubs[i].pct)) pct = clubs[i].pct;
    AwardFact f = { .pitcher = r->pos == 1, .war = isnan(r->war) ? 0 : r->war, .ops = isnan(q.obp) ? 0 : q.obp + q.slg, .era = isnan(p.era) ? 9 : p.era, .ip = s->pit.outs / 3.0, .pct = pct, .hr = s->bat.hr, .rbi = s->rbi, .r = s->r, .w = s->w, .s = s->s, .k = s->pit.k };
    if (a == AW_CY) return f.pitcher && r->role == 11 ? award_cy(&f) : NAN;
    if (a == AW_PEN) return f.pitcher && r->role != 11 && s->pit.outs ? award_relief(&f) : NAN;
    if (a == AW_GLOVE) return isnan(r->raa) ? NAN : 60 + 3 * r->raa;
    if (a == AW_BAT) return f.pitcher || s->pa < 150 ? NAN : 40 + .5 * (isnan(r->wrc) ? 80 : r->wrc) * fmin(1, s->pa / 450.0) + .25 * f.hr;
    return (f.pitcher ? s->pit.outs : s->pa) ? award_mvp(&f) : NAN;
}
- (int)race:(int)a pos:(int)pos into:(int *)who points:(double *)pts share:(double *)share cap:(int)cap {
    if (nvotes) {   // the game's own vote
        const VoteRace *v = [self voteOn:a pos:pos]; int k = 0;
        for (int i = 0; v && i < v->n && k < cap; i++) for (int j = 0; j < nleague; j++) if (league[j].id == v->id[i]) { who[k] = j; pts[k] = a >= AW_GLOVE ? v->firsts[i] : v->points[i]; share[k++] = v->chance[i]; break; }
        return k;
    }
    enum { TOP = 12 }; int n = 0; double all[TOP];
    for (int i = 0; i < nleague; i++) {
        const ListRow *r = &league[i]; if ([self halfOf:r->team] != subLeague || (pos && r->pos != pos)) continue; double p = [self points:a of:r]; if (isnan(p) || (a == AW_ROY && !rookie[i])) continue;
        int j = n < TOP ? n++ : p > all[TOP - 1] ? TOP - 1 : -1; if (j < 0) continue; while (j > 0 && all[j - 1] < p) { all[j] = all[j - 1]; if (j < cap) who[j] = who[j - 1]; j--; } all[j] = p; if (j < cap) who[j] = i;
    }
    double sh[TOP]; if (n) award_shares(all, n, sh); if (n > cap) n = cap; for (int i = 0; i < n; i++) { pts[i] = all[i]; share[i] = sh[i]; } return n;
}
static const int game_award[AWARDS] = { VOTE_MVP, VOTE_CY, VOTE_ROOKIE, VOTE_RELIEF, VOTE_GLOVE, VOTE_BAT };
- (const VoteRace *)voteOn:(int)a pos:(int)pos { for (int i = 0; i < nvotes; i++) if (votes[i].award == game_award[a] && votes[i].pos == pos) return &votes[i]; return NULL; }
- (CGFloat)paintAwards:(Board *)b width:(CGFloat)w {
    __weak HubPages *me = self; int games = 0; for (int i = 0; i < nclubs; i++) games = MAX(games, clubs[i].g);
    [b banner:NSMakeRect(0, 0, w, 44) color:C_SELECT parts:@[ @"🏆 OOTP 실시간 어워드 레이스 — ", @[games ? [NSString stringWithFormat:@"🔴 %d 시즌 실시간 성적 레이스", season] : [NSString stringWithFormat:@"🧊 프리시즌 유력 후보 프리뷰 (%d 시즌 성적)", season], N_BAD], @[games ? @"   경기가 끝날 때마다 성적으로 다시 계산돼요." : @"   개막 후 경기가 쌓이면 자동으로 실시간 성적 레이스로 전환됩니다.", C_SLATE, @0] ]];
    if (!nleague) { [b panel:NSMakeRect(0, 56, w, 70) title:@"리그 기록을 읽지 못했어요. 세이브를 열고 새로고침해 주세요." note:nil]; return 126; }
    NSMutableArray *subs = [NSMutableArray array]; NSMutableArray<NSNumber *> *key = [NSMutableArray array]; NSInteger at = 0; int mySub = 0; for (int i = 0; i < nclubs; i++) if (clubs[i].mine) mySub = clubs[i].sub;
    for (int i = 0; i < nclubs; i++) { if ([key containsObject:@(clubs[i].sub)]) continue; if (clubs[i].sub == subLeague) at = (NSInteger)key.count; [key addObject:@(clubs[i].sub)]; NSString *g = [S(clubs[i].group) componentsSeparatedByString:@" "].firstObject; [subs addObject:[NSString stringWithFormat:@"%@ — %@%@", top_league(), [g isEqual:@"AL"] ? @"아메리칸 리그 (AL)" : [g isEqual:@"NL"] ? @"내셔널 리그 (NL)" : g, clubs[i].sub == mySub ? @" ★ 우리 리그" : @""]]; }
    if (!subs.count) return empty_sheet(b, w, @"구단 목록을");
    [b menu:subs chosen:at in:NSMakeRect(w - 350, 9, 246, 27) pick:^(NSInteger i) { [me setHalf:key[(NSUInteger)i].intValue]; }]; [b tick:@"⭐️ 우리 팀만" on:mineOnly at:NSMakePoint(w - 96, 13) tap:^{ [me toggleMine]; }];
    int who[12]; double pts[12], share[12]; NSMutableArray *mine = [NSMutableArray array];
    for (int a = 0; a < AWARDS; a++) for (int pos = a < AW_GLOVE ? 0 : 1; pos <= (a < AW_GLOVE ? 0 : 10); pos++) {
        if ((a == AW_GLOVE && pos == 10) || (a == AW_BAT && pos == 1)) continue; int top = a < AW_GLOVE ? 5 : 2, n = [self race:a pos:pos into:who points:pts share:share cap:top];
        for (int i = 0; i < n; i++) if (league[who[i]].flags & PR_MINE) [mine addObject:@[ @(i * 100 + a), [NSString stringWithFormat:@"%@%@ %d위", award_short[a], pos ? [NSString stringWithFormat:@"(%@)", spot_short(pos, 0)] : @"", i + 1], @(who[i]), @(share[i]) ]];
    }
    [mine sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *c) { return [a[0] compare:c[0]]; }]; CGFloat x = 14, y = 56, ly = y + 38;
    for (int measure = 1; measure >= 0; measure--) {   // first how many lines the candidates need, then the panel, then the candidates
        x = 14; ly = y + 38; if (!measure) { CGFloat h = 78; CGFloat xx = 14; for (NSArray *q in mine) { const ListRow *r = &league[[q[2] intValue]]; CGFloat cw = text_width(q[1], 11, NSFontWeightSemibold) + text_width(S(r->name), 12, NSFontWeightSemibold) + 110; if (xx + cw > w - 14) { xx = 14; h += 34; } xx += cw + 8; } [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"⭐️ 우리 구단 수상 유력 후보 (%lu건)", (unsigned long)mine.count] note:@"선택 리그 내 TOP 5 / 포지션 TOP 2 진입 선수"];
            for (NSArray *q in mine) { const ListRow *r = &league[[q[2] intValue]]; CGFloat tw = text_width(q[1], 11, NSFontWeightSemibold) + 14, nw = text_width(S(r->name), 12, NSFontWeightSemibold), cw = tw + nw + 96; if (x + cw > w - 14) { x = 14; ly += 34; } pill(NSMakeRect(x, ly, cw, 28), 7, C_ACTIVE, [C_SELECT colorWithAlphaComponent:.45]); pill(NSMakeRect(x + 6, ly + 5, tw, 18), 9, [N_GOOD colorWithAlphaComponent:.2], nil); text(q[1], NSMakeRect(x + 6, ly + 6, tw, 15), 11, NSFontWeightSemibold, N_GOOD, NSTextAlignmentCenter); [b name:r->id text:S(r->name) at:NSMakePoint(x + tw + 12, ly + 5) size:12 width:nw + 2]; text([NSString stringWithFormat:@"(%@ · %.1f%%)", spot_short(r->pos, r->role), 100 * [q[3] doubleValue]], NSMakeRect(x + tw + nw + 18, ly + 6, 78, 16), 11, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); x += cw + 8; }
            if (!mine.count) text(@"아직 상위 후보에 든 우리 선수가 없어요.", NSMakeRect(14, ly, 500, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
            y += h + 12; }
    }
    x = 0; for (int a = 0; a < AWARDS; a++) x += [b pill:award_name[a] at:NSMakePoint(x, y) on:award == a tap:^{ [me setAward:a]; }] + 6; y += 38;
    NSMutableArray *rows = [NSMutableArray array]; NSMutableIndexSet *lit = [NSMutableIndexSet indexSet]; bool nine = award >= AW_GLOVE;
    for (int pos = nine ? 1 : 0; pos <= (nine ? 10 : 0); pos++) {
        if ((award == AW_GLOVE && pos == 10) || (award == AW_BAT && pos == 1)) continue; int n = [self race:award pos:pos into:who points:pts share:share cap:nine ? 2 : 12];
        for (int i = 0; i < n; i++) {
            const ListRow *r = &league[who[i]]; bool us = r->flags & PR_MINE; if (mineOnly && !us) continue; if (us) [lit addIndex:rows.count]; const ProfileSeason *s = &r->now; static NSString *const medal[3] = { @"🥇 ", @"🥈 ", @"🥉 " };
            NSString *line = award == AW_GLOVE ? [NSString stringWithFormat:@"%02d' 수비 RAA %+.1f", s->year % 100, r->raa] : s->pitching ? [NSString stringWithFormat:@"%02d' %d승 %d패 %dS %dK · ERA %@ %+.1fWAR", s->year % 100, s->w, s->l, s->s, s->pit.k, num(pit_rate(&s->pit).era, @"%.2f"), r->war] : [NSString stringWithFormat:@"%02d' %@ %dHR %d타점 · wRC+ %@ %+.1fWAR", s->year % 100, rate3(bat_rate(&s->bat).avg), s->bat.hr, s->rbi, num(r->wrc, @"%.0f"), r->war];
            [rows addObject:@[ [NSString stringWithFormat:@"%@%d위", i < 3 ? medal[i] : @"", i + 1], @[@"name", N(r->id), S(r->name), us ? @[ @[@"⭐️ 우리 팀", N_GOOD] ] : @[]], @[@"text", S(r->abbr), C_INK, @1], spot_short(r->pos, r->role), [NSString stringWithFormat:@"%d세", r->age], @[@"pair", N(r->ovr), N(r->pot)], @[@"text", num(r->war, @"%.1f"), C_INK, @1], line, @[@"text", [NSString stringWithFormat:@"%.1f", pts[i]], C_INK, @1], @[@"bar", @(share[i]), [NSString stringWithFormat:@"%.1f%%", 100 * share[i]]] ]];
        }
    }
    CGFloat h = 46 + 30 + 34 * rows.count + 12; [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"%@ — %@", subs[(NSUInteger)at], award_name[award]] note:nvotes ? (nine ? @"게임의 평가 점수로 투표를 모의한 예상 득표와 수상 확률" : @"게임의 평가 점수·투표 배점 그대로, 구단 수만큼의 투표자로 모의한 예상 총점") : award == AW_MVP || award == AW_ROY ? @"에디터 추정 점수: WAR + 클래식(HR/타점/득점/OPS) + 팀 승률 (투수 0.68배 보정)" : award == AW_GLOVE ? @"에디터 추정 점수: 이번 시즌 수비 RAA" : award == AW_BAT ? @"에디터 추정 점수: wRC+ + 홈런" : @"에디터 추정 점수: WAR + 성적"];
    [b table:@[ @[@"순위", @60], @[@"선수", @220], @[@"소속", @70], @[@"포지션", @60], @[@"나이", @50], @[@"OVR/POT", @100], @[@"WAR", @56], @[@"핵심 지표", @270], @[nvotes && nine ? @"예상 득표" : @"투표 점수", @80], @[@"예상 수상 확률", @250] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:34 mine:lit]; return y + h;
}
- (void)setHalf:(int)h {
    subLeague = h; nvotes = g_solo_db() ? vote_races(subLeague, votes, VOTE_RACES) : 0;
    if (!nvotes && rookiesDue) { rookiesDue = false; for (int i = 0; i < nleague; i++) rookie[i] = league[i].service <= 1 && hub_rookie(league[i].id, season); }   // the game's own vote knows its rookies
    [self.awards changed];
}
- (void)setAward:(int)a { award = a; [self.awards changed]; }
- (void)toggleMine { mineOnly = !mineOnly; [self.awards changed]; }

// ---- 마일스톤 ----------------------------------------------------------------------------------------------
static NSString *const mile_name[MS_KINDS] = { @"안타", @"홈런", @"득점", @"타점", @"도루", @"볼넷", @"승리", @"세이브", @"탈삼진" };
static NSString *comma(int v) { return [NSNumberFormatter localizedStringFromNumber:@(v) numberStyle:NSNumberFormatterDecimalStyle]; }
enum { MILE_ALL, MILE_NEAR, MILE_SOON, MILE_BIG, MILE_VIEWS };
static bool mile_in(const HubMile *m, int view) { return view == MILE_ALL || (view == MILE_NEAR ? m->next.near : view == MILE_SOON ? m->soon : m->next.big); }
- (CGFloat)paintMiles:(Board *)b width:(CGFloat)w {
    __weak HubPages *me = self; static NSString *const view[MILE_VIEWS] = { @"전체", @"🔥 임박", @"📅 시즌 안 달성 예상", @"🏛 리그 대기록" };
    if (!nmile) { [b panel:NSMakeRect(0, 0, w, 70) title:@"통산 기록을 읽지 못했어요. 세이브를 열고 새로고침해 주세요." note:nil]; return 70; }
    int soon = nmile; for (int i = 0; i < nmile; i++) if (mile[i].soon) { soon = i; break; }
    [b banner:NSMakeRect(0, 0, w, 44) color:C_SELECT parts:@[ @"🎖 1군 현역 선수 마일스톤 — ", soon < nmile ? @[[NSString stringWithFormat:@"%d 시즌에 가장 먼저: %@ %@ %@", mile[soon].season, S(mile[soon].name), comma(mile[soon].next.next), mile_name[mile[soon].kind]], N_GOOD] : @[@"시즌 안에 달성할 선수가 없어요", C_SLATE], @[@"   예상 시기는 최근 3년 속도 기준이에요.", C_SLATE, @0] ]];
    [b tick:@"⭐️ 우리 팀만" on:mileMine at:NSMakePoint(w - 96, 13) tap:^{ [me toggleMileMine]; }];
    int tally[MILE_VIEWS] = { 0 }; for (int i = 0; i < nmile; i++) for (int v = 0; v < MILE_VIEWS; v++) tally[v] += mile_in(&mile[i], v) && (!mileMine || mile[i].mine) && (mileKind < 0 || mile[i].kind == mileKind);
    CGFloat x = 0, y = 56, cw = (w - 36) / 4; NSString *const note[4] = { @"아래 조건에 드는 기록 모두", @"게임의 마일스톤 목록 기준만큼 가까워요", @"지금 시즌, 비시즌이면 다음 시즌", @"리그 설정 기준 이상, 3시즌 안 예상" };
    for (int v = 0; v < MILE_VIEWS; v++) { NSRect r = NSMakeRect(v * (cw + 12), y, cw, 66); [b card:r title:view[v] value:[NSString stringWithFormat:@"%d건", tally[v]] color:v == mileView ? C_SELECT : nil note:note[v]]; [b area:r tap:^{ [me setMileView:v]; }]; }
    y += 78; x += [b pill:@"모든 부문" at:NSMakePoint(x, y) on:mileKind < 0 tap:^{ [me setMileKind:-1]; }] + 6;
    for (int k = 0; k < MS_KINDS; k++) x += [b pill:mile_name[k] at:NSMakePoint(x, y) on:mileKind == k tap:^{ [me setMileKind:k]; }] + 6;
    y += 38; enum { SHOWN = 150 }; NSMutableArray *rows = [NSMutableArray array]; NSMutableIndexSet *lit = [NSMutableIndexSet indexSet]; int fit = 0;
    for (int i = 0; i < nmile; i++) {
        const HubMile *m = &mile[i]; if (!mile_in(m, mileView) || (mileMine && !m->mine) || (mileKind >= 0 && m->kind != mileKind)) continue; if (++fit > SHOWN) continue; if (m->mine) [lit addIndex:rows.count];
        NSMutableArray *tags = [NSMutableArray array]; if (m->next.big) [tags addObject:@[@"대기록", AMBER]]; if (m->next.near) [tags addObject:@[@"임박", N_BAD]]; if (m->mine) [tags addObject:@[@"⭐️ 우리 팀", N_GOOD]];
        double done = 1 - (double)m->next.left / m->next.step; NSString *when = !m->when ? @"최근 3년 기록 없음" : [NSString stringWithFormat:@"%d 시즌 %@", m->season, m->soon ? [NSString stringWithFormat:@"약 %d경기째", m->game] : @""];
        [rows addObject:@[ @[@"name", N(m->id), S(m->name), tags], @[@"text", S(m->abbr), C_INK, @1], spot_short(m->pos, m->role), [NSString stringWithFormat:@"%d세", m->age], @[@"text", [NSString stringWithFormat:@"%@ %@", comma(m->next.next), mile_name[m->kind]], m->next.big ? AMBER : C_INK, @1], comma(m->career), @[@"text", comma(m->next.left), m->next.near ? N_BAD : C_INK, @1], @[@"bar", @(done), [NSString stringWithFormat:@"%.0f%%", floor(100 * done)]], [NSString stringWithFormat:@"%d · %.0f", m->now, m->pace], @[@"text", when, m->soon ? N_GOOD : C_SLATE] ]];
    }
    CGFloat h = 46 + 30 + 34 * fmax(1, rows.count) + 12; [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"%@ — %@", view[mileView], mileKind < 0 ? @"모든 부문" : mile_name[mileKind]] note:fit > SHOWN ? [NSString stringWithFormat:@"%d건 중 빠른 순 %d건 · 부문을 고르면 더 좁혀져요", fit, SHOWN] : @"예상 달성이 빠른 순 · 선수를 누르면 프로필"];
    if (!rows.count) text(@"조건에 맞는 선수가 없어요.", NSMakeRect(22, y + 82, 400, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    [b table:@[ @[@"선수", @290], @[@"소속", @60], @[@"포지션", @56], @[@"나이", @50], @[@"다음 기록", @120], @[@"통산", @70], @[@"남은 수", @66], @[@"진행도", @190], @[@"올해 · 시즌 평균", @110], @[@"예상 시기", @170] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:34 mine:lit]; return y + h;
}
- (void)setMileView:(int)v { mileView = v; [self.miles changed]; }
- (void)setMileKind:(int)k { mileKind = k; [self.miles changed]; }
- (void)toggleMileMine { mileMine = !mileMine; [self.miles changed]; }

// ---- reading ------------------------------------------------------------------------------------------------
- (void)load:(NSString *)page {
    bool on = g_solo_db() != NULL; if (on) [self choices];
    if ([page isEqual:@"타순"]) { nbats = on ? hub_bats(0, bats, HUB_BATS, withFarm) : 0; [self.orders changed]; }
    else if ([page isEqual:@"투수진"]) { static TeamPlan plan; narms = on ? hub_arms(0, arms, HUB_ARMS) : 0; nrecs = on && feature_state(F_ROLES)->ok ? roles_analyze(recs, REC_MAX, &plan) : 0; [self.staff changed]; }
    else if ([page isEqual:@"마일스톤"]) { nmile = on ? hub_milestones(mile, HUB_MILES) : 0; [self.miles changed]; }
    else if ([page isEqual:@"직원 교체"]) { market = 0; njobs = on ? hub_staff(jobs, HUB_COACHES, &market) : 0; [self.hires changed]; }
    else if ([page isEqual:@"마이너 관제"]) { nfarms = on ? hub_farm_clubs(farms, FARM_CLUBS) : 0; nmen = on ? hub_farm(men, HUB_FARM) : 0; farmAI = on && nfarms > 1 && hub_farm_ai(); farmSaid = nil; [self loadCalls]; ncoach = on ? hub_coaches(coaches, HUB_COACHES) : 0; [self.farm changed]; }
    else if ([page isEqual:@"40인 가드"]) {
        n40 = ncand = nweak = open = 0; static CtlRow ctl[R5_MAX]; CtlSummary sum; int nc = on && feature_state(F_ROSTER)->ok ? roster_control(ctl, R5_MAX, &sum) : -1;
        if (nc >= 0) { n40 = hub_guard(g40, HUB_GUARD, &forty, &limit); limit = sum.forty_max; ncand = roster_rule5(cand, R5_MAX, weak, R5_MAX, &nweak, &open); if (ncand < 0) ncand = 0;
            int years = 0; for (int i = 0; i < nc; i++) if (ctl[i].options_left > 0) { const HubGuard *g = [self guardOf:ctl[i].id]; if (g) { years = ctl[i].options_left + g->used; break; } } for (int i = 0; i < n40; i++) g40[i].options = years;
            for (int i = 1; i < nweak; i++) { R5Row r = weak[i]; int j = i; while (j > 0 && weak[j - 1].priority > r.priority) { weak[j] = weak[j - 1]; j--; } weak[j] = r; } }
        [self.guard changed];
    } else { int all; nclubs = on ? club_lines(clubs, CLUB_MAX) : 0; season = on ? club_viewed() : 2027; nleague = on ? club_list(LIST_LEAGUE, league, LEAGUE_MAX, &all) : 0; for (int i = 0; i < nclubs; i++) if (clubs[i].mine) subLeague = clubs[i].sub; rookiesDue = on; [self setHalf:subLeague]; }
}
- (void)preview:(const ListRow *)r count:(int)n clubs:(const ClubLine *)c count:(int)nc {   // made-up players for the preflight snapshot
    static const char *const nm[] = { "예시 선수 하나", "예시 선수 둘", "예시 선수 셋", "예시 선수 넷", "예시 선수 다섯", "예시 선수 여섯" };
    nbats = 13; for (int i = 0; i < nbats; i++) { HubBat *b = &bats[i]; *b = (HubBat){ .id = i + 1, .pos = 2 + i % 9, .hand = 1 + i % 3, .ovr = 66 - 2 * i, .known = { true, true }, .con = 62 - i, .pow = 70 - 3 * i, .eye = 45 + i, .spd = 40 + 7 * (i % 5) }; snprintf(b->name, sizeof b->name, "%s", nm[i % 6]); for (int k = 0; k < 2; k++) { b->obp[k] = .390 - .007 * i - .01 * k; b->slg[k] = .560 - .016 * i; b->woba[k] = .400 - .009 * i - .006 * k; } for (int s = 2; s <= 10; s++) { b->xp[s] = b->can[s] = s == b->pos || s == 10 || (i + s) % 4 == 0; b->glove[s] = s < 10 ? 45 + (i * 7 + s * 3) % 30 : 0; b->field[s] = b->glove[s]; b->at[s] = b->ovr - (s != b->pos) * 5; b->raa[s] = s == b->pos ? 12.5 - 3 * i : NAN; } }
    narms = 16; nrecs = 13; for (int i = 0; i < narms; i++) { HubArm *a = &arms[i]; *a = (HubArm){ .id = i + 1, .age = 24 + i, .hand = 1 + i % 2, .role = i < 6 ? 11 : 12, .slot = i < 5 ? i + 1 : 0, .sp = 74 - 3 * i, .spp = 76 - 3 * i, .rp = 72 - 2 * i, .rpp = 73 - 2 * i, .stuff = 62 - i, .control = 55, .movement = 58 - i, .homers = 60 - i, .babip = 50, .stamina = i < 7 || i > 12 ? 61 - i : 30, .kinds = 4, .salary = 12000000, .traits = i % 3 == 0 ? 2 : i % 4 == 1 ? 32 : 0, .outs = 540 - 30 * i, .era = 2.6 + .2 * i, .fip = 2.9 + .15 * i, .active = i < 13, .hurt = i == 13 }; snprintf(a->name, sizeof a->name, "%s", nm[i % 6]); strlcpy(a->lvl, i < 13 ? "MLB" : "AAA", sizeof a->lvl); strlcpy(a->arm, "스리쿼터", sizeof a->arm); strlcpy(a->pitches, "FB·SL·CB·CH", sizeof a->pitches); }
    for (int i = 0; i < nrecs; i++) { RoleRec *q = &recs[i]; *q = (RoleRec){ .id = i + 1, .pitcher = true, .starter = i < 5, .order = i < 5 ? i + 1 : 0, .bp_role = i < 5 ? 0 : i == 5 ? 8 : i < 8 ? 6 : i == 12 ? 4 : 5, .bp_usage = i == 5 ? 2 : i == 6 ? 2 : i == 7 ? 1 : i % 3, .bp_role2 = i == 6 ? 8 : i == 7 ? 7 : 0 }; }
    nmen = 120; for (int i = 0; i < nmen; i++) { HubFarm *f = &men[i]; f->r = r[i % n]; f->r.id = i + 1; f->r.rung = 2 + i % 4; strlcpy(f->r.lvl, (const char *[]){ "AAA", "AA", "A+", "A" }[i % 4], sizeof f->r.lvl); f->r.pos = 1 + i * 7 % 9; f->r.role = i % 3 ? 12 : 11; f->r.age = 18 + i % 9; f->r.ovr = 25 + i % 20; f->r.pot = 34 + i * 5 % 30; f->tool[0] = 38 + i * 3 % 25; f->tool[1] = 35 + i * 5 % 30; f->tool[2] = 40 + i * 7 % 22; f->now2 = f->tool[0] + MAX(f->tool[1], f->tool[2]); f->own = 50 + i % 24; f->top = kbo_farm() || f->r.rung == 2; f->room = !f->top || i % 3; f->over[0] = 0; if (f->top && i % 3 == 1) strlcpy(f->over, "예시 주전", sizeof f->over); if (kbo_farm()) { f->r.rung = 2; strlcpy(f->r.lvl, "2군", sizeof f->r.lvl); } strlcpy(f->team, "예시 산하팀", sizeof f->team); }
    nfarms = kbo_farm() ? 1 : 4; for (int k = 0; k < nfarms; k++) { static const int most[4] = { 28, 28, 30, 30 }, age[4] = { 0, 0, 25, 23 }, yrs[4] = { 0, 0, 0, 6 }; HubClub *c = &farms[k]; *c = (HubClub){ .team = 50 + k, .rung = 2 + k, .limit = kbo_farm() ? 0 : most[k], .active = kbo_farm() ? 120 : most[k] - (k == 2), .size = 28, .age_max = kbo_farm() ? 0 : age[k], .service = kbo_farm() ? 0 : yrs[k] }; strlcpy(c->lvl, kbo_farm() ? "2군" : (const char *[]){ "AAA", "AA", "A+", "A" }[k], sizeof c->lvl); strlcpy(c->name, "예시 산하팀", sizeof c->name); }
    for (int i = 0; i < nmen; i++) { HubFarm *f = &men[i]; f->r.team = 48 + f->r.rung; f->seated = true; f->hurt = i % 31 == 9; f->rehab = false; f->takes = 0; if (!kbo_farm() && i % 5) f->own = 45 + i % 17; for (int k = 0; k < nfarms; k++) if (!farms[k].age_max || f->r.age <= farms[k].age_max) f->takes |= 1u << k; for (int k = 0; k < nfarms; k++) { int v = f->own + 5 * (k - (f->r.rung - 2)); f->own_at[k] = (unsigned char)v; f->now2_at[k] = (unsigned char)(2 * v); } }
    rung = 2; ncalls = 0; callSum = (CtlSummary){ .days_left = 186, .per_year = 172, .arb_at = 3, .fa_at = 6 };
    for (int i = 0; i < nmen && !kbo_farm(); i++) if (grown_below_top(&men[i]) && ncalls < R5_MAX) { int k = ncalls; CtlRow *x = &calls[ncalls++]; *x = (CtlRow){ .id = men[i].r.id, .svc_years = k % 4, .svc_days = k % 4 * 30, .ctl = { 3, 6 }, .evaluated = k != 4, .needs_space = k == 3, .callup_full = k % 5 != 2, .callup_wait = k == 1 ? 160 : 15, .callup_gain = 1.2, .fraction = 1, .wait_cost = k == 1 ? 1.03 : .1 }; strlcpy(x->name, men[i].r.name, sizeof x->name); }
    static const int seat[7] = { 2, 3, 5, 4, 14, 15, 12 }; ncoach = 14; for (int i = 0; i < ncoach; i++) { coaches[i] = (HubCoach){ .id = i + 1, .job = seat[i % 7], .age = 44 + i, .rung = 1 + i / 7, .hit = 60 + i * 9, .pitch = 180 - i * 8, .run = 90, .old = 110, .young = 150, .people = 130, .catching = 70, .infield = 120, .outfield = 95, .heal = 140, .prevent = 125 }; strlcpy(coaches[i].name, "예시 코치", sizeof coaches[i].name); strlcpy(coaches[i].lvl, i < 7 ? "MLB" : "AAA", sizeof coaches[i].lvl); strlcpy(coaches[i].club, "예시 구단", sizeof coaches[i].club); }
    njobs = 16; market = 143; for (int i = 0; i < njobs; i++) { HubSeat *q = &jobs[i]; *q = (HubSeat){ .team = 1 + i / 8, .rung = 1 + i / 8, .job = i % 8 == 7 ? 6 : seat[i % 8], .score = 210 + 9 * i, .salary = 600000 - 30000 * i, .years = 1 + i % 3, .usual = 500000, .willing = 12 - i / 2 }; strlcpy(q->lvl, i < 8 ? "MLB" : "AAA", sizeof q->lvl); strlcpy(q->club, i < 8 ? "예시 구단" : "예시 산하팀", sizeof q->club); if (i != 5) { q->now = coaches[i % 14]; q->now.job = q->job; q->fire = q->salary * q->years * 3 / 4; } else q->score = q->salary = q->years = 0; if (i % 3 == 2 || i == 0) { q->next = q->now; q->next.id = 100 + i; q->next.age = 51; strlcpy(q->next.name, "예시 새 코치", sizeof q->next.name); q->next.hit += 40; q->next.pitch += 30; q->next.young += 20; q->next.heal += 30; q->next.run += 40; q->next.scout += 50; q->next_score = q->score + 60; q->demand = 720000; q->demand_years = 2; q->gain = 40; } }
    nmile = 24; for (int i = 0; i < nmile; i++) {
        static const int mark[MS_KINDS] = { 2000, 300, 1000, 1000, 500, 1000, 200, 200, 2000 }, had[MS_KINDS] = { 1960, 489, 985, 1440, 238, 902, 196, 283, 2890 }, year[MS_KINDS] = { 160, 34, 92, 101, 25, 70, 14, 31, 205 };
        HubMile *m = &mile[i]; int k = i % MS_KINDS; *m = (HubMile){ .id = i + 1, .pos = k < MS_WINS ? 2 + i % 8 : 1, .role = k < MS_WINS ? 0 : k == MS_SAVES ? 12 : 11, .age = 27 + i % 12, .kind = k, .career = had[k] - i * 2, .now = year[k] - i % 7, .mark = mark[k], .mine = i % 6 == 1, .when = i != 23, .soon = i < 14, .season = 2027 + (i >= 14) * (i / 5), .game = 6 + 11 * i, .pace = year[k] }; milestone_next((MilestoneKind)k, m->mark, m->career, &m->next);
        snprintf(m->name, sizeof m->name, "%s", nm[i % 6]); strlcpy(m->abbr, i % 6 == 1 ? "SD" : "SEA", sizeof m->abbr);
    }
    nvotes = 1; votes[0] = (VoteRace){ .award = VOTE_MVP, .n = 5 }; for (int i = 0; i < 5; i++) { votes[0].id[i] = i + 1; votes[0].points[i] = 310 - 60 * i; votes[0].firsts[i] = i ? 4 - i : 22; votes[0].chance[i] = i ? .05 : .8; }
    n40 = 30; forty = 41; limit = 40; open = 0; ncand = 8; nweak = 6; for (int i = 0; i < n40; i++) { g40[i] = (HubGuard){ .id = i + 1, .pos = 1 + i % 9, .role = 12, .age = 21 + i % 11, .ovr = 55 - i, .pot = 62 - i % 20, .years = i < 8 ? 0 : 1, .used = i % 4, .options = 3, .forty = i > 13, .active = i > 18, .hurt = i == 0 }; snprintf(g40[i].name, sizeof g40[i].name, "%s", nm[i % 6]); strlcpy(g40[i].lvl, i > 18 ? "MLB" : i % 2 ? "AAA" : "AA", sizeof g40[i].lvl); }
    for (int i = 0; i < ncand; i++) { cand[i] = (R5Row){ .id = i + 1, .pos = g40[i].pos, .age = g40[i].age, .ovr = g40[i].ovr, .pot = g40[i].pot, .priority = 9 - i, .pick = i < 2 }; strlcpy(cand[i].name, g40[i].name, sizeof cand[i].name); } for (int i = 0; i < nweak; i++) { weak[i] = (R5Row){ .id = 15 + i, .pos = g40[14 + i].pos, .age = 29, .ovr = 36 + i, .pot = 36 + i, .priority = i, .pick = i < 2 }; strlcpy(weak[i].name, g40[14 + i].name, sizeof weak[i].name); }
    nclubs = nc; memcpy(clubs, c, sizeof *c * (size_t)nc); nleague = n; memcpy(league, r, sizeof *r * (size_t)n); season = 2027; subLeague = 0; for (int i = 0; i < n; i++) { league[i].team = 1 + i % 10; if (i % 4) league[i].flags &= ~PR_MINE; rookie[i] = i % 5 == 0; }
}
@end
@implementation Editor (Hub)
- (void)buildHub {
    HubPages *h = self.hub = [HubPages new]; h.editor = self; __weak HubPages *w = h;
    h.orders = [Board boardIn:[self flexTab:@"타순"] paint:^CGFloat(Board *b, CGFloat x) { return [w paintOrders:b width:x]; }]; h.staff = [Board boardIn:[self flexTab:@"투수진"] paint:^CGFloat(Board *b, CGFloat x) { return [w paintStaff:b width:x]; }];
    h.farm = [Board boardIn:[self flexTab:@"마이너 관제"] paint:^CGFloat(Board *b, CGFloat x) { return [w paintFarm:b width:x]; }]; if (self.leagueEditor == LEAGUE_EDITOR_MLB) h.guard = [Board boardIn:[self flexTab:@"40인 가드"] paint:^CGFloat(Board *b, CGFloat x) { return [w paintGuard:b width:x]; }];
    h.hires = [Board boardIn:[self flexTab:@"직원 교체"] paint:^CGFloat(Board *b, CGFloat x) { return [w paintHires:b width:x]; }];
    h.awards = [Board boardIn:[self flexTab:@"어워드 레이스"] paint:^CGFloat(Board *b, CGFloat x) { return [w paintAwards:b width:x]; }];
    h.miles = [Board boardIn:[self flexTab:@"마일스톤"] paint:^CGFloat(Board *b, CGFloat x) { return [w paintMiles:b width:x]; }];
}
- (void)refreshHub:(NSString *)page { [self.hub load:page]; }
- (void)hubPreview:(const void *)r count:(int)n clubs:(const void *)c count:(int)nc { [self.hub preview:r count:n clubs:c count:nc]; }
@end
