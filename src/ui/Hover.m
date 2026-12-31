// The card shown while the mouse rests on a player's name: photo, five ratings, and tabs with his season against
// right- and left-handers, career, contract and ratings. It stays while the mouse is on the name or on the card.
#import "Draw.h"
#include "club.h"

enum { HW = 500, HH = 478, TABS_Y = 190, BODY_Y = 226, HTABS = 5, SUBS = 5 };
static NSString *const tab_name[HTABS] = { @"🪪 선수 정보", @"⚾️ 시즌 기록", @"🗂 커리어", @"💰 계약", @"🔍 스카우트" };

@interface HoverCard : NSView
@property(nonatomic, strong) NSImage *photo;
@property(nonatomic) NSInteger tab, sub;   // sub: what the season tab shows
@property(nonatomic) ProfileBars bars;
@property(nonatomic, copy) NSString *club;
- (Profile *)profile;
@end
@implementation HoverCard { Profile P; }
- (Profile *)profile { return &P; }
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (NSRect)tabRect:(NSInteger)i { CGFloat w = (HW - 24 - 4 * 4) / (CGFloat)HTABS; return NSMakeRect(12 + i * (w + 4), TABS_Y, w, 24); }
- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    for (NSInteger i = 0; i < HTABS; i++) if (NSPointInRect(p, [self tabRect:i])) { self.tab = i; self.needsDisplay = YES; return; }
    if (self.tab == 1) for (NSInteger i = 0; i < SUBS; i++) if (NSPointInRect(p, [self subRect:i])) { self.sub = i; self.needsDisplay = YES; return; }
    if (p.y < TABS_Y && P.id > 0) { int id = P.id; hover_close(); profile_show(@[@(id)], 0); }
}
- (void)rows:(NSArray<NSArray *> *)rows { [self rows:rows from:BODY_Y]; }
- (void)rows:(NSArray<NSArray *> *)rows from:(CGFloat)top {   // two columns of caption and value
    CGFloat w = (HW - 24 - 14) / 2.0; NSUInteger half = (rows.count + 1) / 2;
    for (NSUInteger i = 0; i < rows.count; i++) {
        CGFloat x = 12 + (i / half) * (w + 14), y = top + 8 + (i % half) * 27;
        text(rows[i][0], NSMakeRect(x, y, 100, 17), 11.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
        text(rows[i][1], NSMakeRect(x + 72, y, w - 72, 17), 12, NSFontWeightSemibold, rows[i].count > 2 ? rows[i][2] : N_INK, NSTextAlignmentRight);
        [N_EDGE setFill]; NSRectFill(NSMakeRect(x, y + 21, w, 1));
    }
}
- (void)table:(NSArray<NSArray *> *)cols rows:(NSArray<NSArray<NSString *> *> *)rows at:(CGFloat)y line:(CGFloat)line empty:(NSString *)empty {
    CGFloat total = 0; for (NSArray *c in cols) total += [c[1] doubleValue];
    for (NSInteger i = -1; i < (NSInteger)rows.count; i++) {
        if (i % 2 == 0 && i >= 0) { [[N_TRACK colorWithAlphaComponent:.5] setFill]; NSRectFillUsingOperation(NSMakeRect(8, y - 1, HW - 16, line), NSCompositingOperationSourceOver); }
        CGFloat x = 14; NSUInteger j = 0;
        for (NSArray *c in cols) {
            CGFloat w = [c[1] doubleValue] * (HW - 28) / total; NSString *s = i < 0 ? c[0] : rows[(NSUInteger)i][j];
            text(s, NSMakeRect(x, y + (line - 17) / 2, w - 4, 16), i < 0 ? 10.5 : 11.5, i < 0 || !j ? NSFontWeightMedium : NSFontWeightSemibold, i < 0 && !j ? N_INK : i < 0 ? C_INK : !j ? N_MUTED : N_INK, j ? NSTextAlignmentRight : NSTextAlignmentLeft); x += w; j++;
        }
        y += line;
    }
    if (!rows.count) text(empty, NSMakeRect(14, y + 8, HW - 28, 17), 12, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
}
- (NSString *)subName:(NSInteger)i {
    const ProfileSeason *s = P.split; NSString *t[SUBS] = { s->year ? [NSString stringWithFormat:@"🔥 시즌 (%d)", s->year] : @"🔥 시즌", @"📅 최근 3년", @"↔️ 좌우 분할", @"🎯 구종·상세", @"🗓 최근 경기" }; return t[i];
}
- (NSRect)subRect:(NSInteger)i { CGFloat x = 12; for (NSInteger k = 0; k < i; k++) x += text_width([self subName:k], 11, NSFontWeightSemibold) + 24; return NSMakeRect(x, BODY_Y - 4, text_width([self subName:i], 11, NSFontWeightSemibold) + 18, 24); }
- (void)strip:(NSArray<NSArray *> *)six at:(CGFloat)y {   // two lines of three captions and values
    pill(NSMakeRect(12, y, HW - 24, 46), 7, N_CARD, N_EDGE); CGFloat w = (HW - 44) / 3.0;
    for (NSUInteger i = 0; i < six.count; i++) {
        CGFloat x = 22 + i % 3 * w, yy = y + 5 + i / 3 * 20; text(six[i][0], NSMakeRect(x, yy, 80, 16), 11, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
        text(six[i][1], NSMakeRect(x + 50, yy, w - 66, 16), 11.5, NSFontWeightBold, six[i].count > 2 ? six[i][2] : N_INK, NSTextAlignmentRight);
    }
}
- (void)splits:(CGFloat)y {   // all, against right, against left: a line each
    NSString *foe[3] = { @"전체", P.pitcher ? @"vs RHB" : @"vs RHP", P.pitcher ? @"vs LHB" : @"vs LHP" }; NSMutableArray *rows = [NSMutableArray array]; NSArray *cols;
    pill(NSMakeRect(8, y - 1, HW - 16, 20), 3, C_PRIMARY, nil); NSString *(^n)(int) = ^NSString *(int v) { return @(v).stringValue; };
    for (int i = 0; i < 3; i++) {
        const ProfileSeason *s = &P.split[i];
        if (P.pitcher) { PitRate r = pit_rate(&s->pit); [rows addObject:@[ foe[i], n(s->g), [NSString stringWithFormat:@"%d.%d", s->pit.outs / 3, s->pit.outs % 3], n(s->pit.h), n(s->hr), n(s->pit.bb), n(s->pit.k), i ? @"-" : num(r.era, @"%.2f"), num(r.whip, @"%.2f"), num(r.k9, @"%.1f"), num(r.bb9, @"%.1f") ]]; }
        else { const BatLine *b = &s->bat; BatRate r = bat_rate(b); [rows addObject:@[ foe[i], n(s->g), n(b->ab), n(b->h), n(b->d), n(b->t), n(b->hr), n(b->bb), n(b->k), rate3(r.avg), rate3(r.obp), rate3(r.slg), rate3(r.obp + r.slg) ]]; }
    }
    cols = P.pitcher ? @[ @[@"구분", @52], @[@"G", @30], @[@"이닝", @44], @[@"피안타", @42], @[@"피홈런", @42], @[@"볼넷", @34], @[@"삼진", @34], @[@"ERA", @38], @[@"WHIP", @40], @[@"K/9", @34], @[@"BB/9", @36] ]
                     : @[ @[@"구분", @52], @[@"G", @30], @[@"타수", @34], @[@"안타", @34], @[@"2루타", @36], @[@"3루타", @36], @[@"홈런", @34], @[@"볼넷", @34], @[@"삼진", @34], @[@"타율", @38], @[@"출루율", @42], @[@"장타율", @42], @[@"OPS", @42] ];
    [self table:cols rows:rows at:y line:20 empty:@""];
}
- (void)games:(CGFloat)y {   // his latest games, newest first, then all of them together
    NSMutableArray *rows = [NSMutableArray array]; NSString *(^n)(int) = ^NSString *(int v) { return @(v).stringValue; }; BatLine b = { 0 }; PitLine p = { 0 }; int w = 0, l = 0, sv = 0, rbi = 0, sb = 0;
    NSArray *(^bat)(const BatLine *, int, int, int) = ^NSArray *(const BatLine *q, int r, int steals, int homers) { return @[ n(q->ab), n(q->h), n(homers), n(r), n(q->bb), n(q->k), n(steals) ]; };
    for (int i = 0; i < P.ngame; i++) {
        const ProfileGame *g = &P.game[i]; const ProfileSeason *s = &g->line; NSString *day = [NSString stringWithFormat:@"%d/%d", g->month, g->day], *foe = [NSString stringWithFormat:@"%@%@", g->home ? @"vs " : @"@ ", S(g->foe)], *end = [NSString stringWithFormat:@"%@ %d-%d", g->us > g->them ? @"승" : g->us < g->them ? @"패" : @"무", g->us, g->them];
        if (P.pitcher) {
            const PitLine *q = &s->pit; p.outs += q->outs; p.er += q->er; p.h += q->h; p.bb += q->bb; p.k += q->k; w += s->w; l += s->l; sv += s->s;
            [rows addObject:@[ day, foe, end, [NSString stringWithFormat:@"%d.%d", q->outs / 3, q->outs % 3], n(q->h), n(q->er), n(q->bb), n(q->k), s->w ? @"승리" : s->l ? @"패전" : s->s ? @"세이브" : @"-" ]];
        } else {
            const BatLine *q = &s->bat; b.ab += q->ab; b.h += q->h; b.d += q->d; b.t += q->t; b.hr += q->hr; b.bb += q->bb; b.k += q->k; b.hp += q->hp; b.sf += q->sf; rbi += s->rbi; sb += s->sb;
            [rows addObject:[@[ day, foe, end ] arrayByAddingObjectsFromArray:bat(q, s->rbi, s->sb, q->hr)]];
        }
    }
    if (P.ngame) [rows addObject:P.pitcher ? @[ @"합계", [NSString stringWithFormat:@"ERA %@", num(pit_rate(&p).era, @"%.2f")], @"", [NSString stringWithFormat:@"%d.%d", p.outs / 3, p.outs % 3], n(p.h), n(p.er), n(p.bb), n(p.k), [NSString stringWithFormat:@"%d-%d-%d", w, l, sv] ]
                                           : [@[ @"합계", [NSString stringWithFormat:@"타율 %@", rate3(bat_rate(&b).avg)], [NSString stringWithFormat:@"OPS %@", rate3(bat_rate(&b).obp + bat_rate(&b).slg)] ] arrayByAddingObjectsFromArray:bat(&b, rbi, sb, b.hr)]];
    [self table:P.pitcher ? @[ @[@"날짜", @42], @[@"상대", @66], @[@"결과", @66], @[@"이닝", @40], @[@"피안타", @42], @[@"자책", @34], @[@"볼넷", @34], @[@"삼진", @34], @[@"판정", @44] ]
                          : @[ @[@"날짜", @42], @[@"상대", @66], @[@"결과", @70], @[@"타수", @34], @[@"안타", @34], @[@"홈런", @34], @[@"타점", @34], @[@"볼넷", @34], @[@"삼진", @34], @[@"도루", @34] ]
           rows:rows at:y line:15.5 empty:@"경기별 기록이 아직 없어요."];
}
- (void)season {
    for (NSInteger i = 0; i < SUBS; i++) { NSRect r = [self subRect:i]; BOOL on = i == self.sub; pill(r, 12, on ? [N_POT colorWithAlphaComponent:.18] : N_CARD, on ? N_POT : N_EDGE); text([self subName:i], NSMakeRect(r.origin.x, r.origin.y + 5, r.size.width, 15), 11, NSFontWeightSemibold, on ? N_POT : N_MUTED, NSTextAlignmentCenter); }
    const ProfileSeason *s = P.split; CGFloat y = BODY_Y + 28; if (self.sub == 4) { [self games:y - 2]; return; }
    if (s->pitching ? !s->pit.outs : !s->pa) { text(@"이 리그에서 뛴 기록이 아직 없어요.", NSMakeRect(14, y + 4, HW - 28, 17), 12, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft); return; }
    double war = 0; const ProfileSeason *line = NULL; for (int i = 0; i < P.nseason; i++) if (P.season[i].year == s->year && P.season[i].level == s->level) { war += isnan(P.season[i].war) ? 0 : P.season[i].war; if (!line) line = &P.season[i]; }
    BatRate b = bat_rate(&s->bat); PitRate p = pit_rate(&s->pit); NSString *(^n)(int) = ^NSString *(int v) { return @(v).stringValue; };
    if (self.sub == 1) {
        NSMutableArray *rows = [NSMutableArray array];
        for (int i = 0; i < P.nseason && rows.count < 8; i++) {
            const ProfileSeason *q = &P.season[i]; if (q->year <= s->year - 3) break; BatRate r = bat_rate(&q->bat); PitRate t = pit_rate(&q->pit);
            [rows addObject:P.pitcher ? @[ n(q->year), S(q->team), n(q->g), [NSString stringWithFormat:@"%d.%d", q->pit.outs / 3, q->pit.outs % 3], num(t.era, @"%.2f"), num(q->era_plus, @"%.0f"), num(q->fip, @"%.2f"), num(q->war, @"%.1f") ] : @[ n(q->year), S(q->team), n(q->g), rate3(r.avg), n(q->bat.hr), rate3(r.obp + r.slg), num(q->wrc_plus, @"%.0f"), num(q->war, @"%.1f") ]];
        }
        [self table:P.pitcher ? @[ @[@"시즌", @44], @[@"팀", @140], @[@"경기", @36], @[@"이닝", @46], @[@"ERA", @42], @[@"ERA+", @42], @[@"FIP", @42], @[@"WAR", @40] ] : @[ @[@"시즌", @44], @[@"팀", @140], @[@"경기", @36], @[@"타율", @42], @[@"홈런", @36], @[@"OPS", @44], @[@"wRC+", @42], @[@"WAR", @40] ] rows:rows at:y line:22 empty:@""];
        return;
    }
    if (self.sub == 2) {
        [self splits:y]; y += 92; CGFloat w = (HW - 34) / 2;
        for (int k = 0; k < 2; k++) {
            CGFloat x = 12 + k * (w + 10); int v = k ? P.vs_l : P.vs_r; pill(NSMakeRect(x, y, w, 62), 8, N_CARD, N_EDGE);
            text([NSString stringWithFormat:@"%@%@ 상대 능력치", k ? @"왼손" : @"오른손", P.pitcher ? @" 타자" : @" 투수"], NSMakeRect(x + 12, y + 8, w - 24, 15), 11, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft); chip(v, x + w - 42, y + 7);
            text(isnan(P.xobp[k]) ? @"" : [NSString stringWithFormat:@"예상 출루 %@ · 장타 %@", rate3(P.xobp[k]), rate3(P.xslg[k])], NSMakeRect(x + 12, y + 34, w - 24, 17), 12, NSFontWeightSemibold, N_INK, NSTextAlignmentLeft);
        }
        return;
    }
    if (self.sub == 3) {
        NSMutableArray *rows = [NSMutableArray array]; NSString *spd = P.kmh ? @"km/h" : @"mph", *(^pc)(double) = ^(double v) { return num(v, @"%.1f%%"); };
        if (P.nballs) { const ProfileBalls *q = P.balls; [rows addObjectsFromArray:@[ @[P.pitcher ? @"맞은 타구속도" : @"타구속도", [NSString stringWithFormat:@"%@ %@", num(q->ev, @"%.1f"), spd]], @[@"최고 타구속도", num(q->ev_max, @"%.1f")], @[@"발사각", num(q->la, @"%.1f°")], @[@"배럴", pc(q->barrel)], @[@"강한 타구", pc(q->hard)], @[@"xwOBA", rate3(q->xwoba)] ]]; }
        if (P.npitches) { const ProfilePitches *q = P.pitches; [rows addObjectsFromArray:@[ @[P.pitcher ? @"직구 구속" : @"본 공", P.pitcher ? [NSString stringWithFormat:@"%@ %@", num(q->velo, @"%.1f"), spd] : n(q->pitches)], @[@"존 안 비율", pc(q->zone)], @[@"헛스윙", pc(q->whiff)], @[@"존 밖 스윙", pc(q->chase)], @[@"직구 득점가치", num(q->rv_fast, @"%+.1f")], @[@"변화구 득점가치", num(q->rv_break, @"%+.1f")] ]]; }
        if (!rows.count) text(@"스탯캐스트 기록이 아직 없어요.", NSMakeRect(14, y + 4, HW - 28, 17), 12, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft); else [self rows:rows from:y];
        return;
    }
    double plus = line ? (P.pitcher ? line->era_plus : line->wrc_plus) : NAN;
    [self strip:P.pitcher ? @[ @[@"경기", n(s->g)], @[@"승-패", [NSString stringWithFormat:@"%d-%d", s->w, s->l], N_GOOD], @[@"탈삼진", n(s->pit.k), N_GOOD], @[@"이닝", [NSString stringWithFormat:@"%d.%d", s->pit.outs / 3, s->pit.outs % 3]], @[@"세이브", n(s->s), N_POT], @[@"볼넷", n(s->pit.bb), N_BAD] ]
                            : @[ @[@"경기", n(s->g)], @[@"홈런", n(s->bat.hr), N_GOOD], @[@"출루율", rate3(b.obp), N_GOOD], @[@"타석", n(s->pa)], @[@"도루", n(s->sb), N_POT], @[@"삼진", n(s->bat.k), N_BAD] ] at:y]; y += 52;
    pill(NSMakeRect(12, y, HW - 24, 24), 6, N_TRACK, nil);
    text([NSString stringWithFormat:@"WAR %.1f  ·  %@  (리그 평균 100)  /  수비 RAA %@", war, P.pitcher ? [NSString stringWithFormat:@"ERA %@ · ERA+ %@", num(p.era, @"%.2f"), num(plus, @"%.0f")] : [NSString stringWithFormat:@"OPS %@ · wRC+ %@", rate3(b.obp + b.slg), num(plus, @"%.0f")], num(P.raa, @"%+.1f")], NSMakeRect(12, y + 4, HW - 24, 17), 12, NSFontWeightBold, N_INK, NSTextAlignmentCenter); y += 32;
    [self splits:y];
}
- (void)career {
    NSMutableArray *rows = [NSMutableArray array];
    for (int i = 0; i < P.nseason && rows.count < 10; i++) {
        const ProfileSeason *s = &P.season[i]; NSString *y = [NSString stringWithFormat:@"%d %@", s->year, S(s->league)], *war = num(s->war, @"%.1f");
        if (P.pitcher) { PitRate r = pit_rate(&s->pit); [rows addObject:@[ y, S(s->team), @(s->g).stringValue, [NSString stringWithFormat:@"%d.%d", s->pit.outs / 3, s->pit.outs % 3], num(r.era, @"%.2f"), @(s->pit.k).stringValue, war ]]; }
        else { BatRate r = bat_rate(&s->bat); [rows addObject:@[ y, S(s->team), @(s->g).stringValue, rate3(r.avg), @(s->bat.hr).stringValue, rate3(r.obp + r.slg), war ]]; }
    }
    [self table:P.pitcher ? @[ @[@"시즌", @100], @[@"팀", @110], @[@"경기", @36], @[@"이닝", @48], @[@"ERA", @42], @[@"삼진", @38], @[@"WAR", @40] ] : @[ @[@"시즌", @100], @[@"팀", @110], @[@"경기", @36], @[@"타율", @44], @[@"홈런", @36], @[@"OPS", @44], @[@"WAR", @40] ]
           rows:rows at:BODY_Y + 2 line:20 empty:@"시즌 기록이 아직 없어요."];
}
- (void)contract {
    NSMutableArray *rows = [NSMutableArray array]; static NSString *const opt[] = { @"", @"선수 옵션", @"팀 옵션", @"베스팅 옵션" };
    for (int i = 0; i < P.npay && rows.count < 8; i++) { const ProfilePay *q = &P.pay[i]; [rows addObject:@[ @(q->year).stringValue, money_m(q->salary), q->current ? @"올해" : q->extension ? @"연장 계약" : @"", q->option >= 0 && q->option < 4 ? opt[q->option] : @"" ]]; }
    if (P.npay) text([NSString stringWithFormat:@"남은 %d년 · 서비스 %d년 · 마이너 옵션 %d회 사용 · 거부권 %@", P.years_left, P.service, P.options, P.no_trade ? @"있음" : @"없음"], NSMakeRect(14, BODY_Y, HW - 28, 17), 12, NSFontWeightSemibold, N_GOOD, NSTextAlignmentLeft);
    [self table:@[ @[@"시즌", @80], @[@"연봉", @100], @[@"구분", @100], @[@"옵션", @100] ] rows:rows at:BODY_Y + 24 line:21 empty:@"지금 맺은 계약이 없어요."];
}
- (void)scout {
    NSMutableArray *all = [NSMutableArray array];
    for (int i = 0; i < P.nmain; i++) [all addObject:[NSValue valueWithPointer:&P.main[i]]];
    for (int i = 0; i < P.nside && all.count < 20; i++) if (!P.side[i].idle) [all addObject:[NSValue valueWithPointer:&P.side[i]]];
    CGFloat w = (HW - 24 - 16) / 2.0; NSUInteger half = 10;
    for (NSUInteger i = 0; i < all.count; i++) {
        const ProfileGrade *g = [all[i] pointerValue]; CGFloat x = 12 + (i / half) * (w + 16), y = BODY_Y + 2 + (i % half) * 22;
        text(S(g->name), NSMakeRect(x, y + 1, w - 110, 17), 11.5, NSFontWeightMedium, N_INK, NSTextAlignmentLeft);
        if (g->top) text([NSString stringWithFormat:@"상위 %d%%", g->top], NSMakeRect(x + w - 126, y + 2, 56, 15), 10, NSFontWeightRegular, N_MUTED, NSTextAlignmentRight);
        chip(g->cur, x + w - 64, y); if (g->pot) chip(g->pot, x + w - 30, y);
    }
}
- (void)drawRect:(NSRect)dirty {
    pill(self.bounds, 12, C_SIDEBAR, C_FAINT);
    NSRect ph = NSMakeRect(12, 12, 116, 166); draw_photo(self.photo, ph, 9);
    CGFloat x = 140, w = HW - x - 12;
    CGFloat pw = text(short_pos(&P), NSMakeRect(x, 11, 34, 22), 16, NSFontWeightBold, N_NOW, NSTextAlignmentLeft) + 6;
    CGFloat fw = text(S(P.name), NSMakeRect(x + pw, 11, w - pw - 90, 22), 16, NSFontWeightBold, N_INK, NSTextAlignmentLeft);
    text([NSString stringWithFormat:@"%d세", P.age], NSMakeRect(x + pw + fmin(fw, w - pw - 90) + 6, 15, 40, 16), 11.5, NSFontWeightRegular, N_MUTED, NSTextAlignmentLeft);
    text(P.nation[0] ? S(P.nation) : @"", NSMakeRect(HW - 92, 14, 80, 16), 11.5, NSFontWeightSemibold, N_INK, NSTextAlignmentRight);
    pill(NSMakeRect(x, 38, w, 28), 7, N_CARD, N_EDGE);
    text(@"종합", NSMakeRect(x + 10, 44, 30, 16), 11.5, NSFontWeightMedium, N_MUTED, NSTextAlignmentLeft); text(@(P.ovr).stringValue, NSMakeRect(x + 38, 42, 30, 20), 15, NSFontWeightBold, tier(P.ovr), NSTextAlignmentLeft);
    text(@"잠재력", NSMakeRect(x + 78, 44, 40, 16), 11.5, NSFontWeightMedium, N_MUTED, NSTextAlignmentLeft); text(@(P.pot).stringValue, NSMakeRect(x + 117, 42, 30, 20), 15, NSFontWeightBold, tier(P.pot), NSTextAlignmentLeft);
    NSString *who = [NSString stringWithFormat:@"%@ · %@ · %@투%@타", self.club ?: @"-", short_pos(&P), hand(P.throws_), hand(P.bats)]; CGFloat tw = text_width(who, 11, NSFontWeightSemibold) + 16;
    pill(NSMakeRect(HW - 18 - tw, 42, tw, 20), 5, [N_NOW colorWithAlphaComponent:.14], [N_NOW colorWithAlphaComponent:.6]); text(who, NSMakeRect(HW - 18 - tw, 45, tw, 15), 11, NSFontWeightSemibold, N_NOW, NSTextAlignmentCenter);
    static NSString *const code[2][5] = { { @"CON", @"POW", @"EYE", @"SPD", @"DEF" }, { @"STU", @"CTL", @"MOV", @"STA", @"PIT" } };
    for (int i = 0; i < 5; i++) {
        CGFloat y = 74 + i * 21; int c = self.bars.cur[i], p = self.bars.pot[i];
        text(code[P.pitcher][i], NSMakeRect(x, y, 34, 16), 12, NSFontWeightBold, N_INK, NSTextAlignmentLeft);
        text(!c ? @"-" : p ? [NSString stringWithFormat:@"%d / %d", c, p] : @(c).stringValue, NSMakeRect(x + 34, y, 56, 16), 12, NSFontWeightBold, tier(c), NSTextAlignmentRight);
        NSRect b = NSMakeRect(x + 100, y + 4, w - 100, 9); bar(b, c && p > c ? scale20(p) : 0, [tier(p) colorWithAlphaComponent:.35]);
        if (c) pill(NSMakeRect(b.origin.x, b.origin.y, fmax(9, b.size.width * scale20(c)), 9), 4.5, tier(c), nil);
    }
    for (NSInteger i = 0; i < HTABS; i++) {
        NSRect r = [self tabRect:i]; BOOL on = i == self.tab; pill(r, 6, on ? [N_NOW colorWithAlphaComponent:.16] : N_CARD, on ? N_NOW : N_EDGE);
        text(tab_name[i], NSMakeRect(r.origin.x, r.origin.y + 4, r.size.width, 16), 11.5, NSFontWeightSemibold, on ? N_NOW : N_MUTED, NSTextAlignmentCenter);
    }
    if (self.tab == 1) [self season]; else if (self.tab == 2) [self career]; else if (self.tab == 3) [self contract]; else if (self.tab == 4) [self scout];
    else {
        [self rows:@[ @[@"소속", S(P.team)], @[@"나이", [NSString stringWithFormat:@"%d세", P.age]], @[@"투타", [NSString stringWithFormat:@"%@투 %@타", hand(P.throws_), hand(P.bats)]],
                      @[@"키 · 몸무게", P.height ? [NSString stringWithFormat:@"%dcm · %dkg", P.height, P.weight] : @"-"], @[@"국적", P.nation[0] ? S(P.nation) : @"-"], @[@"등번호", P.number ? [NSString stringWithFormat:@"#%d", P.number] : @"-"],
                      @[@"올해 연봉", P.salary ? money_m(P.salary) : @"-"], @[@"남은 계약", P.years_left > 0 ? [NSString stringWithFormat:@"%d년", P.years_left] : @"없음"], @[@"서비스", [NSString stringWithFormat:@"%d년", P.service]],
                      @[P.pitcher ? @"우타 상대" : @"우투 상대", P.vs_r ? @(P.vs_r).stringValue : @"-", tier(P.vs_r)], @[P.pitcher ? @"좌타 상대" : @"좌투 상대", P.vs_l ? @(P.vs_l).stringValue : @"-", tier(P.vs_l)], @[@"거부권", P.no_trade ? @"있음" : @"없음"] ]];
    }
    text(@"이름을 누르면 전체 프로필이 열려요", NSMakeRect(12, HH - 20, HW - 24, 14), 10, NSFontWeightRegular, N_MUTED, NSTextAlignmentCenter);
}
@end

static NSPanel *panel; static HoverCard *card_view; static NSRect anchor; static NSTimer *opening, *watching;
static int waiting; static NSTimeInterval left_at;
static const NSTimeInterval OPEN_AFTER = .25, CLOSE_AFTER = .3;

static void show_card(int id, NSWindow *parent) {
    static Profile p; if (!profile_brief(id, &p)) return;
    profile_records(&p);
    if (!panel) {
        panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, HW, HH) styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        panel.opaque = NO; panel.backgroundColor = NSColor.clearColor; panel.hasShadow = YES; panel.releasedWhenClosed = NO; panel.becomesKeyOnlyIfNeeded = YES;
        card_view = [[HoverCard alloc] initWithFrame:NSMakeRect(0, 0, HW, HH)]; card_view.tab = 1; panel.contentView = card_view;
    }
    *card_view.profile = p; ProfileBars b; player_bars(id, &b); card_view.bars = b;
    char ab[16]; int team = player_facts(id).team; club_abbr(team, ab, sizeof ab); card_view.club = team > 0 ? S(ab) : @"FA";
    BOOL large; card_view.photo = player_photo(&p, &large); card_view.needsDisplay = YES;
    NSRect area = (parent.screen ?: NSScreen.mainScreen).visibleFrame; CGFloat x = NSMinX(anchor) + fmin(anchor.size.width, 150) + 6, y = NSMaxY(anchor) - HH;
    if (x + HW > NSMaxX(area)) x = NSMinX(anchor) - HW - 6;
    x = fmax(NSMinX(area) + 4, fmin(x, NSMaxX(area) - HW - 4)); y = fmax(NSMinY(area) + 4, fmin(y, NSMaxY(area) - HH - 4));
    [panel setFrameOrigin:NSMakePoint(x, y)];
    if (panel.parentWindow != parent) { [panel.parentWindow removeChildWindow:panel]; [parent addChildWindow:panel ordered:NSWindowAbove]; }
    [panel orderFront:nil]; left_at = 0;
    if (!watching) {
        watching = [NSTimer timerWithTimeInterval:.1 repeats:YES block:^(NSTimer *t) {
            NSPoint m = NSEvent.mouseLocation; NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
            if (panel.parentWindow.visible && (NSPointInRect(m, NSInsetRect(panel.frame, -10, -10)) || NSPointInRect(m, anchor))) { left_at = 0; return; }
            if (!left_at) left_at = now; else if (now - left_at > CLOSE_AFTER) hover_close();
        }];
        [NSRunLoop.mainRunLoop addTimer:watching forMode:NSRunLoopCommonModes];
    }
}
void hover_close(void) {
    [opening invalidate]; opening = nil; waiting = 0; [watching invalidate]; watching = nil;
    if (panel.parentWindow) [panel.parentWindow removeChildWindow:panel];
    [panel orderOut:nil];
}
void hover_wait(int player, NSRect name, NSWindow *window) {
    if (panel.visible && NSPointInRect(NSEvent.mouseLocation, panel.frame)) return;   // names under the card do not count
    if (player == waiting && (player || !opening)) return;
    [opening invalidate]; opening = nil; waiting = player;
    if (!player || (panel.visible && card_view.profile->id == player)) { if (player) anchor = name; return; }
    __weak NSWindow *w = window;
    opening = [NSTimer timerWithTimeInterval:OPEN_AFTER repeats:NO block:^(NSTimer *t) {
        opening = nil; if (!w.visible || waiting != player || !g_solo_db()) return;
        anchor = name; show_card(player, w);
    }];
    [NSRunLoop.mainRunLoop addTimer:opening forMode:NSRunLoopCommonModes];
}
void hover_photo_ready(int player) {
    if (!panel.visible || card_view.profile->id != player) return;
    BOOL large; card_view.photo = player_photo(card_view.profile, &large); card_view.needsDisplay = YES;
}
NSView *hover_preview(bool pitcher, int tab) {
    HoverCard *c = [[HoverCard alloc] initWithFrame:NSMakeRect(0, 0, HW, HH)]; profile_sample(c.profile, pitcher); c.tab = tab;
    ProfileBars b = { { 65, 70, 55, 45, 60 }, { 70, 75, 60, 0, 0 } }; c.bars = b; c.club = @"SD"; if (tab >= HTABS) { c.tab = 1; c.sub = tab - HTABS + 1; } return c;
}
