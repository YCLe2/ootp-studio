// The clubhouse: how the men feel and why, who leads it and who strains it.
#import "Sheet.h"
#include "office.h"
enum { KINDS = 10, CAPTAIN = 1, DISRUPTIVE = 2, FAIR = 3 };   // the game's personality classes; FAIR: the middle of its seven morale steps
static NSString *const kind_name[KINDS] = { @"보통", @"캡틴", @"분란 유발", @"이기적", @"겸손", @"팬 인기", @"활력소", @"직설적", @"장난꾸러기", @"의욕 부족" };
static NSString *const mood_name[7] = { @"최악", @"매우 나쁨", @"나쁨", @"보통", @"좋음", @"매우 좋음", @"최고" };
static NSString *const part_name[5] = { @"팀 성적", @"개인 성적", @"구단의 영입·이적", @"맡은 역할", @"팀 케미" };
static int kind_sign(int k) { return k == CAPTAIN || k == 4 || k == 5 || k == 6 ? 1 : k == DISRUPTIVE || k == 3 || k == 9 ? -1 : 0; }
static NSColor *kind_color_of(int k) { return kind_sign(k) > 0 ? N_GOOD : kind_sign(k) < 0 ? N_BAD : C_MUTED; }
static NSColor *mood_color(int m) { return m > FAIR ? N_GOOD : m < FAIR ? N_BAD : C_SLATE; }
static NSString *mood(int m) { return m >= 0 && m < 7 ? mood_name[m] : @"-"; }
static NSString *kind(int k) { return k >= 0 && k < KINDS ? kind_name[k] : @"-"; }
@implementation RoomSheet { OfficeRoom *men; int n; }
- (instancetype)init { if ((self = [super init])) men = calloc(OFFICE_ROOM, sizeof *men); return self; }
- (void)load { n = g_solo_db() ? office_room(men, OFFICE_ROOM) : 0; [self changed]; }
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc {
    n = MIN(c, 34); for (int i = 0; i < n; i++) { men[i] = (OfficeRoom){ .id = r[i].id, .pos = r[i].pos, .role = r[i].role, .age = r[i].age, .ovr = r[i].ovr, .kind = i % 4 ? 0 : i / 4 % KINDS, .morale = 1 + i / 5, .mine = i < 26, .salary = r[i].salary }; if (men[i].morale > 6) men[i].morale = 6; for (int k = 0; k < 5; k++) men[i].part[k] = 1 + (i + k) % 6; if (i >= 26) men[i].kind = CAPTAIN; memcpy(men[i].name, r[i].name, sizeof men[i].name); }
}
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    int mine = 0, low = 0, plus = 0, minus = 0, captains = 0, part[5] = { 0 }; double sum = 0;
    for (int i = 0; i < n && men[i].mine; i++) { mine++; sum += men[i].morale; low += men[i].morale < FAIR; int s = kind_sign(men[i].kind); plus += s > 0; minus += s < 0; captains += men[i].kind == CAPTAIN; for (int k = 0; k < 5; k++) part[k] += men[i].part[k]; }
    if (!mine) return empty_sheet(b, w, @"클럽하우스를");
    int worst = 0; for (int k = 1; k < 5; k++) if (part[k] < part[worst]) worst = k;
    CGFloat cw = (w - 36) / 4, y = 0; double mean = sum / mine; int step = (int)lround(mean);
    [b card:NSMakeRect(0, y, cw, 70) title:@"팀 사기" value:mood(step) color:mood_color(step) note:[NSString stringWithFormat:@"%d명 평균 %.1f / 6", mine, mean]];
    [b card:NSMakeRect(cw + 12, y, cw, 70) title:@"사기가 낮은 선수" value:[NSString stringWithFormat:@"%d명", low] color:low ? N_BAD : N_GOOD note:low ? @"아래 표 맨 위부터 살펴보세요" : @"불만이 있는 선수가 없어요"];
    [b card:NSMakeRect(2 * (cw + 12), y, cw, 70) title:@"캡틴" value:[NSString stringWithFormat:@"%d명", captains] color:captains ? N_GOOD : N_POT note:captains ? [NSString stringWithFormat:@"좋은 영향 %d명 · 나쁜 영향 %d명", plus, minus] : @"아래 자유계약 캡틴을 참고하세요"];
    [b card:NSMakeRect(3 * (cw + 12), y, cw, 70) title:@"가장 낮은 항목" value:part_name[worst] color:mood_color((int)lround((double)part[worst] / mine)) note:[NSString stringWithFormat:@"평균 %.1f / 6", (double)part[worst] / mine]];
    y += 82; int fa = n - mine; 
    for (int side = 0; side < 2; side++) {
        int from = side ? mine : 0, count = side ? MIN(fa, 15) : mine; if (side && !fa) break;
        CGFloat h = 44 + 30 + 31 * count + 12; [b panel:NSMakeRect(0, y, w, h) title:side ? @"지금 계약할 수 있는 캡틴" : @"선수별 사기와 성격" note:side ? @"게임이 캡틴 성격으로 보는 자유계약 선수, 능력치 순" : @"사기가 낮은 순 · 게임이 실제로 쓰는 값"]; NSMutableArray *rows = [NSMutableArray array];
        for (int i = from; i < from + count; i++) {
            const OfficeRoom *p = &men[i]; NSMutableArray *row = [@[ @[ @"name", N(p->id), S(p->name) ], @[ @"tag", spot_short(p->pos, p->role), C_SELECT ], [NSString stringWithFormat:@"%d", p->age], [NSString stringWithFormat:@"%d", p->ovr], @[ @"tag", kind(p->kind), kind_color_of(p->kind) ] ] mutableCopy];
            if (!side) { [row addObject:@[ @"text", mood(p->morale), mood_color(p->morale), @1 ]]; for (int k = 0; k < 5; k++) [row addObject:@[ @"text", mood(p->part[k]), mood_color(p->part[k]) ]]; }
            [rows addObject:row];
        }
        NSMutableArray *cols = [@[ @[ @"선수", @170 ], @[ @"포지션", @56 ], @[ @"나이", @40 ], @[ @"OVR", @44 ], @[ @"성격", @92 ] ] mutableCopy]; if (!side) { [cols addObject:@[ @"사기", @80 ]]; for (int k = 0; k < 5; k++) [cols addObject:@[ part_name[k], @96 ]]; }
        [b table:cols rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:31 mine:nil]; y += h + 12;
    }
    return y;
}
@end
