// Whom to buy low and sell high, and players by where they stand in the league.
#import "Sheet.h"
#include "evaluation/office.h"
#include "office.h"
static NSString *m1(double v) { return v > 0 ? [NSString stringWithFormat:@"%@", @(money_text(v, 1))] : @"-"; }
static NSString *innings(int outs) { return [NSString stringWithFormat:@"%d.%d이닝", outs / 3, outs % 3]; }

@implementation LuckSheet { OfficeLuck *men; int n; BOOL arms; }
- (instancetype)init { if ((self = [super init])) men = calloc(OFFICE_LUCK, sizeof *men); return self; }
- (void)load { n = g_solo_db() ? office_luck(men, OFFICE_LUCK) : 0; [self changed]; }
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc {
    n = c; for (int i = 0; i < n; i++) { bool pit = r[i].pos == 1; double z = 2.4 - .13 * i; men[i] = (OfficeLuck){ .id = r[i].id, .pos = r[i].pos, .role = r[i].role, .age = r[i].age, .ovr = r[i].ovr, .pot = r[i].pot, .pa = pit ? 0 : 500, .outs = pit ? 420 : 0, .salary = r[i].salary, .years_left = r[i].years_left, .mine = i % 2 == 0, .block = i % 5 == 1, .due = pit ? 3.6 : .340, .luck = z, .got = pit ? 3.6 - z * .4 : .340 + z * .02 }; memcpy(men[i].name, r[i].name, sizeof men[i].name); memcpy(men[i].abbr, i % 2 ? "LAD" : "SD", 4); }
}
- (void)side:(BOOL)a { arms = a; [self changed]; }
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    if (!n) return empty_sheet(b, w, @"이번 시즌 성적을");
    __weak LuckSheet *me = self; double sum = 0, time = 0; for (int i = 0; i < n; i++) if ((men[i].pos == 1) == arms) { double t = arms ? men[i].outs : men[i].pa; sum += men[i].due * t; time += t; }
    double usual = time > 0 ? sum / time : 0;
    [b banner:NSMakeRect(0, 0, w, 44) color:C_SELECT parts:@[ @"🎯 성적은 실력과 운이 섞여 있어요: ", @[ arms ? @"투수는 평균자책점과 게임의 FIP를 견줘요" : @"타자는 실제 wOBA와 진짜 능력치로 게임이 기대하는 wOBA를 견줘요", C_SLATE, @0 ] ]];
    [b pill:@"타자" at:NSMakePoint(w - 146, 9) on:!arms tap:^{ [me side:NO]; }]; [b pill:@"투수" at:NSMakePoint(w - 76, 9) on:arms tap:^{ [me side:YES]; }];
    CGFloat y = 56;
    for (int side = 0; side < 2; side++) {   // others' men who did worse than they are, then mine who did better
        int idx[OFFICE_LUCK], m = 0; for (int i = 0; i < n; i++) { const OfficeLuck *p = &men[i]; if ((p->pos == 1) != arms || p->mine != (side == 1) || (side ? p->luck <= 0 : p->luck >= 0 || (arms ? p->due > usual : p->due < usual))) continue; idx[m++] = i; }
        const OfficeLuck *all = men; qsort_b(idx, (size_t)m, sizeof *idx, ^int(const void *p, const void *q) { double x = all[*(const int *)p].luck, z = all[*(const int *)q].luck; return x == z ? *(const int *)p - *(const int *)q : (side ? x > z : x < z) ? -1 : 1; });
        int show = MIN(m, side ? 15 : 25); CGFloat h = 44 + 30 + 32 * fmax(1, show) + 12; [b panel:NSMakeRect(0, y, w, h) title:side ? @"📈 고점 매도 후보 — 실력보다 성적이 좋았던 우리 선수" : @"📉 저점 영입 후보 — 실력보다 성적이 나빴던 다른 팀 선수" note:side ? nil : [NSString stringWithFormat:@"기대 성적이 리그 평균(%@)보다 좋은 선수만", arms ? num(usual, @"%.2f") : rate3(usual)]];
        NSMutableArray *rows = [NSMutableArray array];
        for (int r = 0; r < show; r++) {
            const OfficeLuck *p = &men[idx[r]]; double z = fabs(p->luck); NSColor *c = z >= 2 ? (side ? N_BAD : N_GOOD) : z >= 1 ? N_POT : C_MUTED;
            [rows addObject:@[ @[ @"name", N(p->id), S(p->name), p->block ? @[ @[ @"트레이드 블록", N_POT ] ] : @[] ], S(p->abbr), @[ @"tag", spot_short(p->pos, p->role), C_SELECT ], [NSString stringWithFormat:@"%d", p->age], @[ @"pair", N(p->ovr), N(p->pot) ], arms ? innings(p->outs) : [NSString stringWithFormat:@"%d타석", p->pa],
                               arms ? num(p->got, @"%.2f") : rate3(p->got), arms ? num(p->due, @"%.2f") : rate3(p->due), @[ @"text", [NSString stringWithFormat:@"%.1f배%@", z, z >= 2 ? @" · 드묾" : z >= 1 ? @" · 뚜렷" : @""], c, @1 ], m1(p->salary), p->years_left > 0 ? [NSString stringWithFormat:@"%d년", p->years_left] : @"-" ]];
        }
        [b table:@[ @[ @"선수", @210 ], @[ @"소속", @56 ], @[ @"포지션", @56 ], @[ @"나이", @40 ], @[ @"현재/잠재", @84 ], @[ @"출전", @76 ], @[ arms ? @"실제 ERA" : @"실제 wOBA", @70 ], @[ arms ? @"FIP" : @"기대 wOBA", @70 ], @[ side ? @"행운의 크기" : @"불운의 크기", @100 ], @[ @"연봉", @64 ], @[ @"남은 계약", @60 ] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:32 mine:nil];
        if (!show) text(@"조건에 맞는 선수가 없어요.", NSMakeRect(24, y + 80, 300, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
        y += h + 12;
    }
    text(@"크기 1배는 그 출전 기회에서 흔히 생기는 운의 폭이에요. 2배가 넘는 일은 스무 번에 한 번쯤이라, 다음 시즌에는 기대 성적 쪽으로 돌아올 가능성이 커요.", NSMakeRect(4, y, w - 8, 16), 11.5, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft); return y + 20;
}
@end

// ---- 선수 찾기 -----------------------------------------------------------------------------------------------
enum { FINDER = 2400, METRICS = 13, CONDS = 5 };
static NSString *const metric_name[2][METRICS] = { { @"WAR", @"wRC+", @"출루율", @"장타율", @"홈런", @"도루", @"삼진 억제", @"수비 득점", @"현재 능력", @"잠재력", @"젊은 나이", @"낮은 연봉", @"최근 3년 WAR" }, { @"WAR", @"ERA+", @"탈삼진/9", @"볼넷 억제", @"WHIP", @"이닝", @"피홈런 억제", @"세이브", @"현재 능력", @"잠재력", @"젊은 나이", @"낮은 연봉", @"최근 3년 WAR" } };
static bool metric_more(bool pit, int k) { return !(k == 10 || k == 11 || (pit ? k == 3 || k == 4 || k == 6 : k == 6)); }
static double metric(const ListRow *r, int k) {
    const ProfileSeason *s = &r->now; bool pit = r->pos == 1; double ip = s->pit.outs / 3.0;
    if (k == 0) return r->war; if (k == 8) return r->ovr; if (k == 9) return r->pot; if (k == 10) return r->age; if (k == 11) return r->salary; if (k == 12) return r->war3;
    if (pit) { PitRate p = pit_rate(&s->pit); return k == 1 ? r->erap : k == 2 ? p.k9 : k == 3 ? p.bb9 : k == 4 ? p.whip : k == 5 ? ip : k == 6 ? (ip > 0 ? 9 * s->hr / ip : NAN) : s->s; }
    BatRate q = bat_rate(&s->bat); return k == 1 ? r->wrc : k == 2 ? q.obp : k == 3 ? q.slg : k == 4 ? s->bat.hr : k == 5 ? s->sb : k == 6 ? (s->pa > 0 ? (double)s->bat.k / s->pa : NAN) : r->raa;
}
static NSString *metric_text(const ListRow *r, int k) {
    double v = metric(r, k); bool pit = r->pos == 1; if (isnan(v)) return @"-";
    if (k == 11) return m1(v); if (k == 0 || k == 12) return num(v, @"%.1f"); if (pit) return k == 2 || k == 3 || k == 5 || k == 6 ? num(v, @"%.1f") : k == 4 ? num(v, @"%.2f") : num(v, @"%.0f");
    return k == 2 || k == 3 ? rate3(v) : k == 6 ? num(v * 100, @"%.1f%%") : k == 7 ? num(v, @"%+.1f") : num(v, @"%.0f");
}
typedef struct { NSString *__unsafe_unretained name; bool pit; int n, m[CONDS], least[CONDS]; } Preset;
static const Preset presets[] = {
    { @"🔥 강타자", false, 2, { 1, 3 }, { 80, 80 } }, { @"👁 출루형 1번", false, 3, { 2, 6, 5 }, { 75, 50, 50 } }, { @"💣 거포", false, 2, { 4, 3 }, { 85, 75 } }, { @"🧤 수비 전문", false, 2, { 7, 0 }, { 85, 50 } }, { @"💎 싼값의 주전", false, 2, { 0, 11 }, { 70, 50 } },
    { @"⚡️ 삼진형 투수", true, 2, { 2, 1 }, { 80, 60 } }, { @"🎯 제구형 투수", true, 2, { 3, 4 }, { 80, 60 } }, { @"🐎 이닝 이터", true, 2, { 5, 1 }, { 85, 50 } }, { @"💎 싼값의 투수", true, 2, { 0, 11 }, { 70, 50 } },
};
enum { PRESETS = sizeof presets / sizeof *presets }; static const int steps[] = { 50, 60, 70, 75, 80, 85, 90, 95 }; enum { STEPS = sizeof steps / sizeof *steps };
static NSString *const pool_name[] = { @"리그 전체", @"다른 팀만", @"우리 팀만", @"자유계약" }; enum { POOLS = 4 };
@implementation FinderSheet { ListRow *men, *free_; int n, nfree, pool, preset, slot; Preset want; double *sorted[2][METRICS]; int nsorted[2][METRICS]; int least_pa, least_outs[2]; }
- (instancetype)init { if ((self = [super init])) { men = calloc(FINDER, sizeof *men); free_ = calloc(FINDER, sizeof *free_); for (int p = 0; p < 2; p++) for (int k = 0; k < METRICS; k++) sorted[p][k] = calloc(FINDER, sizeof(double)); want = presets[0]; } return self; }
static void sort_up(double *v, int n) { qsort_b(v, (size_t)n, sizeof *v, ^int(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return (x > y) - (x < y); }); }
static int median(double *v, int n) { if (!n) return 0; sort_up(v, n); return (int)v[n / 2]; }
- (int)group:(const ListRow *)r { return r->role == 11; }   // relievers, starters
- (bool)played:(const ListRow *)r { return r->pos == 1 ? r->now.pit.outs >= least_outs[[self group:r]] && r->now.pit.outs > 0 : r->now.pa >= least_pa && r->now.pa > 0; }
// The league the percentiles are measured against: those who played at least as much as the middle man of their kind.
- (void)measure {
    double *v = sorted[0][0]; int m = 0; for (int i = 0; i < n; i++) if (men[i].pos != 1 && men[i].now.pa > 0) v[m++] = men[i].now.pa; least_pa = median(v, m);
    for (int g = 0; g < 2; g++) { m = 0; for (int i = 0; i < n; i++) if (men[i].pos == 1 && men[i].now.pit.outs > 0 && [self group:&men[i]] == g) v[m++] = men[i].now.pit.outs; least_outs[g] = median(v, m); }
    for (int p = 0; p < 2; p++) for (int k = 0; k < METRICS; k++) { m = 0; for (int i = 0; i < n; i++) if ((men[i].pos == 1) == p && [self played:&men[i]]) { double x = metric(&men[i], k); if (!isnan(x)) sorted[p][k][m++] = x; } nsorted[p][k] = m; sort_up(sorted[p][k], m); }
}
- (void)load { int all; bool on = g_solo_db() != NULL; n = on ? club_list(LIST_LEAGUE, men, FINDER, &all) : 0; nfree = on ? club_list(LIST_FREE, free_, FINDER, &all) : 0; [self measure]; [self changed]; }
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc { n = nfree = MIN(c, FINDER); memcpy(men, r, sizeof *r * (size_t)n); memcpy(free_, r, sizeof *r * (size_t)n); for (int i = 0; i < n; i++) { men[i].now.bat.hr += (n - i) / 2; men[i].now.bat.d += (n - i) / 3; if (i % 3) men[i].flags &= ~PR_MINE; } [self measure]; }
- (void)use:(int)i { preset = i; want = presets[i]; [self changed]; }
- (void)pool:(int)i { pool = i; [self changed]; }
- (void)slot:(int)i { slot = i; [self changed]; }
- (void)arms:(BOOL)a { if (a != want.pit) { want.pit = a; preset = -1; [self changed]; } }
- (void)cond:(int)c metric:(int)k { if (k < 0) { for (int i = c; i < want.n - 1; i++) { want.m[i] = want.m[i + 1]; want.least[i] = want.least[i + 1]; } want.n--; } else if (c == want.n) { want.m[c] = k; want.least[c] = 70; want.n++; } else want.m[c] = k; preset = -1; [self changed]; }
- (void)add:(int)k { [self cond:want.n metric:k]; }
- (void)cond:(int)c least:(int)v { want.least[c] = v; preset = -1; [self changed]; }
- (int)place:(const ListRow *)r metric:(int)k { bool p = r->pos == 1; return percentile_of(sorted[p][k], nsorted[p][k], metric(r, k), metric_more(p, k)); }
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    if (!n) return empty_sheet(b, w, @"리그 선수를");
    __weak FinderSheet *me = self; bool pit = want.pit; CGFloat x = 0, y = 0;
    for (int i = 0; i < PRESETS; i++) x += [b pill:presets[i].name at:NSMakePoint(x, y) on:preset == i tap:^{ [me use:i]; }] + 6;
    y += 38; [b panel:NSMakeRect(0, y, w, 126) title:@"조건 — 모두 만족하는 선수만" note:@"숫자는 리그에서의 위치예요. 80이면 리그 선수 100명 중 20등 안"];
    x = 14; x += [b pill:@"타자" at:NSMakePoint(x, y + 42) on:!pit tap:^{ [me arms:NO]; }] + 6; x += [b pill:@"투수" at:NSMakePoint(x, y + 42) on:pit tap:^{ [me arms:YES]; }] + 16;
    for (int i = 0; i < POOLS; i++) x += [b pill:pool_name[i] at:NSMakePoint(x, y + 42) on:pool == i tap:^{ [me pool:i]; }] + 6;
    NSMutableArray *where = [NSMutableArray arrayWithObject:pit ? @"선발·불펜" : @"모든 포지션"]; for (int s = 2; s <= (pit ? 3 : 10); s++) [where addObject:pit ? s == 2 ? @"선발" : @"불펜" : spot_short(s, 0)];
    int at = MIN(slot, (int)where.count - 1); [b menu:where chosen:at in:NSMakeRect(x + 10, y + 41, 130, 28) pick:^(NSInteger i) { [me slot:(int)i]; }];
    NSMutableArray *names = [NSMutableArray array], *least = [NSMutableArray array]; for (int k = 0; k < METRICS; k++) [names addObject:metric_name[pit][k]]; for (int k = 0; k < STEPS; k++) [least addObject:[NSString stringWithFormat:@"%d 이상", steps[k]]];
    NSArray *drop = [names arrayByAddingObject:@"조건 지우기"]; x = 14;
    for (int c = 0; c < want.n; c++) { int si = 0; for (int k = 0; k < STEPS; k++) if (steps[k] == want.least[c]) si = k;
        [b menu:drop chosen:want.m[c] in:NSMakeRect(x, y + 82, 124, 28) pick:^(NSInteger i) { [me cond:c metric:i < METRICS ? (int)i : -1]; }]; [b menu:least chosen:si in:NSMakeRect(x + 128, y + 82, 88, 28) pick:^(NSInteger i) { [me cond:c least:steps[i]]; }]; x += 230; }
    if (want.n < CONDS) [b menu:names chosen:-1 in:NSMakeRect(x, y + 82, 112, 28) pick:^(NSInteger i) { [me add:(int)i]; }], text(@"＋ 조건", NSMakeRect(x + 10, y + 88, 80, 17), 12, NSFontWeightSemibold, C_MUTED, NSTextAlignmentLeft);
    y += 138; const ListRow *all = pool == 3 ? free_ : men; int count = pool == 3 ? nfree : n, *idx = calloc((size_t)count + 1, sizeof *idx), m = 0; double *score = calloc((size_t)count + 1, sizeof *score);
    for (int i = 0; i < count; i++) {
        const ListRow *r = &all[i]; if ((r->pos == 1) != pit || (pool == 1 && r->flags & PR_MINE) || (pool == 2 && !(r->flags & PR_MINE)) || ![self played:r] || (at && (pit ? (r->role == 11) != (at == 1) : r->pos != at + 1))) continue;
        bool in = true; for (int c = 0; c < want.n && in; c++) { int p = [self place:r metric:want.m[c]]; in = p >= want.least[c]; score[i] += p; }
        if (in) idx[m++] = i;
    }
    qsort_b(idx, (size_t)m, sizeof *idx, ^int(const void *p, const void *q) { double a = score[*(const int *)p], z = score[*(const int *)q]; return a != z ? a < z ? 1 : -1 : *(const int *)p - *(const int *)q; });
    enum { SHOWN = 60 }; int show = MIN(m, SHOWN); CGFloat h = 44 + 30 + 34 * fmax(1, show) + 12;
    [b panel:NSMakeRect(0, y, w, h) title:[NSString stringWithFormat:@"조건에 맞는 선수 %d명", m] note:[NSString stringWithFormat:@"%@ 이상 뛴 선수만%@", pit ? [NSString stringWithFormat:@"선발 %@, 불펜 %@", innings(least_outs[1]), innings(least_outs[0])] : [NSString stringWithFormat:@"%d타석", least_pa], m > SHOWN ? [NSString stringWithFormat:@" · 위에서부터 %d명", SHOWN] : @""]];
    NSMutableArray *cols = [@[ @[ @"선수", @170 ], @[ @"소속", @54 ], @[ @"포지션", @54 ], @[ @"나이", @40 ], @[ @"현재/잠재", @84 ] ] mutableCopy], *rows = [NSMutableArray array]; NSMutableIndexSet *lit = [NSMutableIndexSet indexSet];
    for (int c = 0; c < want.n; c++) [cols addObject:@[ metric_name[pit][want.m[c]], @130 ]];
    [cols addObject:@[ @"연봉", @60 ]]; [cols addObject:@[ @"남은 계약", @58 ]];
    for (int i = 0; i < show; i++) {
        const ListRow *r = &all[idx[i]]; if (r->flags & PR_MINE) [lit addIndex:(NSUInteger)i];
        NSMutableArray *row = [@[ @[ @"name", N(r->id), S(r->name) ], S(r->abbr), @[ @"tag", spot_short(r->pos, r->role), C_SELECT ], [NSString stringWithFormat:@"%d", r->age], @[ @"pair", N(r->ovr), N(r->pot) ] ] mutableCopy];
        for (int c = 0; c < want.n; c++) { int p = [self place:r metric:want.m[c]]; [row addObject:@[ @"parts", @[ metric_text(r, want.m[c]), @[ [NSString stringWithFormat:@"   %d", p], tier(20 + p * 6 / 10) ] ] ]]; }
        [row addObject:m1(r->salary)]; [row addObject:r->years_left > 0 ? [NSString stringWithFormat:@"%d년", r->years_left] : @"-"]; [rows addObject:row];
    }
    [b table:cols rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:34 mine:lit]; free(idx); free(score);
    if (!show) text(@"맞는 선수가 없어요. 조건을 낮추거나 하나 지워 보세요.", NSMakeRect(24, y + 82, 400, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    return y + h;
}
@end
