#import "Shell.h"
#import "Lists.h"

typedef struct { NSString *__unsafe_unretained page; ListKind kind; int cap; } ListDef;
static const ListDef defs[] = {
    { @"1군 로스터", LIST_ORG, 800 }, { @"유망주", LIST_PROSPECTS, 400 }, { @"마이너 선수단", LIST_FARM, 600 }, { @"지명할당", LIST_MOVES, 200 }, { @"FA 시장", LIST_FREE, 600 },
    { @"트레이드 블록", LIST_BLOCK, 300 }, { @"전체 선수", LIST_LEAGUE, 2400 }, { @"부상자 명단", LIST_INJURED, 600 },
};
enum { NDEF = sizeof defs / sizeof *defs };
static NSString *const what[LIST_KINDS] = { @"등록 로스터", @"마이너 선수단", @"리그 전체 선수", @"유망주 (신인 자격, 게임의 유망주 랭킹 순)", @"자유계약 선수", @"지명할당·웨이버 선수", @"트레이드 블록", @"부상자", @"등록 로스터" };
static NSString *const none[LIST_KINDS] = { @"선수가 없어요.", @"하부 리그 선수가 없어요.", @"선수가 없어요.", @"유망주가 없어요.", @"지금 계약할 수 있는 선수가 없어요.", @"지금 지명할당되거나 웨이버에 오른 선수가 없어요.", @"지금 트레이드 블록에 오른 선수가 없어요.", @"다친 선수가 없어요.", @"선수가 없어요." };
// columns: the same in every list; some are hidden where they say nothing, WAR is only there to sort by
enum { COL_NAME, COL_TEAM, COL_HAND, COL_AGE, COL_SERVICE, COL_NOTE, COL_DAYS, COL_OVR, COL_POT, COL_BAR, COL_RAA = COL_BAR + 4, COL_RAA3, COL_SEASON, COL_PAY, COL_WAR, COL_RANK, COLS };
NSString *season_text(const ListRow *r) {   // [27' MLB] avg/obp/slg · wRC+
    const ProfileSeason *s = &r->now; NSString *at = [NSString stringWithFormat:@"[%02d' %@]", s->year % 100, S(r->lvl)];
    if (s->pitching ? !s->pit.outs : !s->pa) return @"-";
    if (s->pitching) { PitRate q = pit_rate(&s->pit); return [NSString stringWithFormat:@"%@ %d-%d · ERA %@ · ERA+ %@", at, s->w, s->l, num(q.era, @"%.2f"), num(r->erap, @"%.0f")]; }
    BatRate q = bat_rate(&s->bat); return [NSString stringWithFormat:@"%@ %@/%@/%@ · wRC+ %@", at, rate3(q.avg), rate3(q.obp), rate3(q.slg), num(r->wrc, @"%.0f")];
}

NSArray<NSNumber *> *list_names(const ListRow *r, int n, NSString *query, int cap) {
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < n && (int)a.count < cap; i++) if (!query.length || [S(r[i].name) localizedCaseInsensitiveContainsString:query]) [a addObject:@(i)];
    return a;
}

@implementation PlayerList {
    ListKind kind; int cap, count, total, games; ListRow *rows; __weak Editor *editor;
    NSPopUpButton *range, *role, *age, *order, *item; NSTextField *from, *to, *title, *foot, *shown; NSButton *qualified; TabRow *chips; NSArray<NSButton *> *actions; NSMutableIndexSet *on;
}
enum { CH_ALL, CH_REGULAR, CH_LAST, CH_SP, CH_RP };
- (void)dealloc { free(rows); }
- (instancetype)initIn:(NSView *)v kind:(ListKind)k editor:(Editor *)e {
    if (!(self = [super init])) return nil;
    kind = k; editor = e; on = [NSMutableIndexSet indexSetWithIndex:CH_ALL]; for (int i = 0; i < NDEF; i++) if (defs[i].kind == k) cap = defs[i].cap;
    rows = calloc((size_t)cap, sizeof *rows);
    const CGFloat W = v.bounds.size.width, H = v.bounds.size.height; const NSAutoresizingMaskOptions top = NSViewMinYMargin;
    title = heading(v, what[k], NSMakeRect(20, H - 28, 470, 20)); title.maximumNumberOfLines = 1;
    NSTextField *rule = note(v, @"※ RAA = 평균 수비수보다 더 막은 점수 (0 = 리그 평균)", NSMakeRect(W - 384, H - 27, 370, 18)); rule.alignment = NSTextAlignmentRight; rule.maximumNumberOfLines = 1; rule.autoresizingMask = top | NSViewMinXMargin;
    __weak PlayerList *w = self; CGFloat x = 20, y = H - 62;
    self.search = [[NSSearchField alloc] initWithFrame:NSMakeRect(x, y, 138, 26)]; self.search.placeholderString = @"선수 이름"; self.search.delegate = self; [v addSubview:self.search]; x += 143;
    range = popup(v, @[k == LIST_ORG ? [top_league() stringByAppendingString:@"만"] : @"모든 구단"], NSMakeRect(x, y, 134, 26), self, @selector(changed:)); x += 138;
    role = popup(v, @[@"포지션: 전체", @"타자", @"투수", @"선발", @"불펜", @"내야수", @"외야수", @"포수", @"1루수", @"2루수", @"3루수", @"유격수", @"좌익수", @"중견수", @"우익수", @"지명타자"], NSMakeRect(x, y, 112, 26), self, @selector(changed:)); x += 116;
    order = popup(v, @[k == LIST_PROSPECTS ? @"정렬: 랭킹" : @"정렬: 종합", @"수비 RAA", @"WAR", @"잠재력", @"어린 순", @"연봉", @"이름"], NSMakeRect(x, y, 106, 26), self, @selector(sorted:)); x += 110;
    age = popup(v, @[@"전체 나이", @"25세 이하", @"26–30세", @"31세 이상"], NSMakeRect(x, y, 98, 26), self, @selector(changed:)); x += 104;
    label(v, @"나이", NSMakeRect(x, y + 4, 26, 18), font(12), C_MUTED).autoresizingMask = top; x += 28;
    for (int i = 0; i < 2; i++) {
        NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y + 1, 38, 23)]; f.placeholderString = i ? @"최대" : @"최소"; f.font = font(11.5); f.delegate = (id)self; f.autoresizingMask = top; [v addSubview:f]; x += 38;
        if (i) to = f; else { from = f; label(v, @"–", NSMakeRect(x + 1, y + 4, 10, 18), font(12), C_MUTED).autoresizingMask = top; x += 11; }
    }
    x += 6; item = popup(v, @[@"전체 항목", roster_list_name(), @"부상 제외", @"리더십 높음", @"성실성 높음", @"지능 높음", @"충성심 높음", @"승부욕 높음", @"탐욕 높음"], NSMakeRect(x, y, 108, 26), self, @selector(changed:)); x += 112;
    qualified = check(v, @"규정타석", NSMakeRect(x, y + 1, 80, 24), self, @selector(changed:)); qualified.contentTintColor = N_POT; x += 82;
    NSButton *reset = button(v, @"초기화", NSMakeRect(x, y, 56, 26), self, @selector(reset:));
    chips = [[TabRow alloc] initWithFrame:NSMakeRect(20, H - 97, 560, 32)]; chips.picked = on; chips.autoresizingMask = top;
    chips.items = @[ @[@"⚾️ 모든 선수", @""], @[@"⭐️ 주전만", @""], @[@"📝 계약 마지막 해", @""], @[@"🔥 선발(SP)만", @""], @[@"🧤 불펜(RP/CP)만", @""] ]; [v addSubview:chips]; chips.onPick = ^(NSInteger i) { [w toggle:(NSUInteger)i]; };
    shown = label(v, @"", NSMakeRect(W - 384, H - 90, 370, 18), boldf(12), C_SELECT); shown.alignment = NSTextAlignmentRight; shown.autoresizingMask = top | NSViewMinXMargin;
    NSMutableArray *cols = [NSMutableArray arrayWithObjects:@[@"선수", @212], @[@"소속", @48], @[@"투/타", @40], @[@"나이", @34], @[@"경력", @38], @[k == LIST_INJURED ? @"부상" : @"상태", k == LIST_INJURED ? @170 : @90], @[@"남은 일수", @60], @[@"OVR", @38], @[@"POT", @38],
        @[@"컨택·구위", @62], @[@"파워·제구", @62], @[@"선구·무브", @62], @[@"주루·체력", @56], @[@"수비/RAA", @58], @[@"최근 3년 RAA", @118], @[@"시즌 성적", @232], @[@"계약 / 연봉", @106], @[@"WAR", @42], @[@"랭킹", @40], nil];
    self.table = [Table tableIn:v frame:NSMakeRect(20, 44, W - 34, H - 146) columns:cols]; Table *t = self.table;
    t.badges = [NSSet setWithObjects:@(COL_OVR), @(COL_POT), @(COL_BAR), @(COL_BAR + 1), @(COL_BAR + 2), @(COL_BAR + 3), nil];
    t.labels = k == LIST_MOVES ? [NSSet setWithObjects:@(COL_TEAM), @(COL_NOTE), nil] : [NSSet setWithObject:@(COL_TEAM)];
    t.view.intercellSpacing = NSMakeSize(6, 0); t.view.rowHeight = 32; t.sideways = YES;
    t.scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    for (NSTableColumn *c in t.view.tableColumns) {
        NSInteger i = c.identifier.integerValue;
        c.hidden = i == COL_WAR || (i == COL_RANK && k != LIST_PROSPECTS) || ((i == COL_NOTE || i == COL_DAYS) && k != LIST_INJURED && k != LIST_MOVES) || (i == COL_PAY && (k == LIST_FREE || k == LIST_PROSPECTS));
    }
    if (k == LIST_PROSPECTS) [t.view moveColumn:COL_RANK toColumn:0];   // the ranking leads
    foot = note(v, @"", NSMakeRect(20, 14, 500, 18)); foot.maximumNumberOfLines = 1; foot.lineBreakMode = NSLineBreakByTruncatingTail; foot.autoresizingMask = NSViewWidthSizable;
    NSMutableArray *b = [NSMutableArray array]; CGFloat right = W - 14;
    for (NSArray *a in @[ @[@"스카우팅 리포트", @116, @"report:"], @[@"비교에 담기", @92, @"compare:"], @[@"프로필", @70, @"profile:"] ]) {
        CGFloat bw = [a[1] doubleValue]; NSButton *q = button(v, a[0], NSMakeRect(right - bw, 9, bw, 28), self, NSSelectorFromString(a[2])); right -= bw + 6; q.autoresizingMask = NSViewMinXMargin; q.enabled = NO; [b addObject:q];
    }
    actions = b; primary(b.lastObject);
    t.onSelect = ^(NSInteger row) { [w picked]; };
    for (NSView *s in @[title, self.search, range, role, age, order, item, qualified, reset]) s.autoresizingMask = top;
    return self;
}
- (int)chosen { return [self.table playerAt:self.table.selectedIndex]; }
- (void)picked { BOOL have = [self chosen] > 0; for (NSButton *b in actions) b.enabled = have; }
- (void)profile:(id)s { int id = [self chosen]; if (id) profile_show(@[@(id)], 0); }
- (void)compare:(id)s { int id = [self chosen]; if (id) [editor comparePlayer:id]; }
- (void)report:(id)s { int id = [self chosen]; if (id) [editor reportPlayer:id]; }
- (void)toggle:(NSUInteger)i {   // no choice left: everybody
    if (i == CH_ALL) [on removeAllIndexes]; else if ([on containsIndex:i]) [on removeIndex:i]; else { if (i == CH_SP) [on removeIndex:CH_RP]; if (i == CH_RP) [on removeIndex:CH_SP]; [on addIndex:i]; [on removeIndex:CH_ALL]; }
    if (!on.count) [on addIndex:CH_ALL];
    chips.picked = on; [self apply];
}
- (void)controlTextDidChange:(NSNotification *)n { [self apply]; }
- (void)changed:(id)s { [self apply]; }
- (void)sorted:(id)s {
    static const struct { int col; bool up; } by[] = { { -1, false }, { COL_RAA, false }, { COL_WAR, false }, { COL_POT, false }, { COL_AGE, true }, { COL_PAY, false }, { COL_NAME, true } };
    NSInteger i = order.indexOfSelectedItem; self.table.view.sortDescriptors = by[i].col < 0 ? @[] : @[ [NSSortDescriptor sortDescriptorWithKey:@(by[i].col).stringValue ascending:by[i].up] ];
}
- (void)reset:(id)s {
    self.search.stringValue = from.stringValue = to.stringValue = @""; for (NSPopUpButton *p in @[range, role, age, order, item]) [p selectItemAtIndex:0];
    qualified.state = NSControlStateValueOff; [on removeAllIndexes]; [on addIndex:CH_ALL]; chips.picked = on; [self sorted:nil]; [self apply];
}
- (void)searchEverybody {   // his whole organization, cursor in the search field
    if (kind == LIST_ORG) { [range selectItemAtIndex:range.numberOfItems - 1]; [self apply]; }
    [self.search.window makeFirstResponder:self.search];
}
- (void)ranges {   // my club's levels, or the clubs of the league
    NSInteger was = range.selectedItem.tag; bool any = range.numberOfItems > 1; [range removeAllItems];
    void (^add)(NSString *, int) = ^(NSString *t, int tag) { [self->range addItemWithTitle:t]; self->range.lastItem.tag = tag; };
    if (kind == LIST_ORG || kind == LIST_FARM) {
        int n[11] = { 0 }; NSString *name[11] = { nil }; for (int i = 0; i < count; i++) { int k = rows[i].rung; if (k < 1 || k > 10) k = 10; n[k]++; name[k] = S(rows[i].lvl); }
        if (kind == LIST_FARM) add([NSString stringWithFormat:@"마이너 전체 (%d명)", count], 0);
        for (int l = 1; l < 11; l++) if (n[l]) { add([NSString stringWithFormat:@"%@만 (%d명)", name[l], n[l]], l); self->range.lastItem.representedObject = name[l]; }
        if (kind == LIST_ORG) add([NSString stringWithFormat:@"전체 (%d명)", count], 0);
    } else {
        add(@"모든 구단", 0); if (kind == LIST_FREE) return;
        static ClubLine c[CLUB_MAX]; int k = g_solo_db() ? club_lines(c, CLUB_MAX) : 0; add(@"우리 구단", k ? g_my_team() : -1);
        for (int i = 0; i < k; i++) add([NSString stringWithFormat:@"%@ %@", S(c[i].abbr), S(c[i].name)], c[i].id);
    }
    if (any) [range selectItemWithTag:was];
    if (range.indexOfSelectedItem < 0) [range selectItemAtIndex:0];
}
- (void)reload {
    if (!g_solo_db()) { [self use:NULL count:0 total:0 games:0]; title.stringValue = S(g_context_problem()); return; }
    static ClubLine c[CLUB_MAX]; int n = club_lines(c, CLUB_MAX), g = 0; for (int i = 0; i < n; i++) if (c[i].mine) g = c[i].g;
    if (club_viewed() != club_season()) g = editor.seasonGames;   // a season already over: the whole schedule
    int all, k = club_list(kind, rows, cap, &all); [self use:NULL count:k total:all games:g];
}
- (void)use:(const ListRow *)r count:(int)n total:(int)all games:(int)g {
    if (r) memcpy(rows, r, sizeof *r * (size_t)(n < cap ? n : cap));
    count = n < cap ? n : cap; total = all; games = g; [self ranges]; [self apply];
}
- (NSArray *)marks:(const ListRow *)r {
    NSMutableArray *m = [NSMutableArray arrayWithObject:@[ spot_short(r->pos, r->role), r->pos == 1 ? tone(TONE_TIER20) : C_SELECT ]];
    if (r->flags & PR_IL) [m addObject:@[ r->flags & PR_IL60 ? @"IL 60일" : @"IL", N_BAD ]];
    static NSString *const traits[PF_PERSONA] = { @"리더십 높음", @"성실 높음", @"지능 높음", @"충성 높음", @"승부욕 높음", @"탐욕 높음" };
    static const int show[] = { 0, 1, 2, 5 };   // the ones that help or hurt a club most
    for (int i = 0; i < 4; i++) if (r->traits & 1 << show[i]) [m addObject:@[ traits[show[i]], show[i] == 5 ? N_BAD : N_GOOD ]];
    if (r->flags & PR_BLOCK && kind != LIST_BLOCK) [m addObject:@[ @"블록", N_POT ]];
    if (r->flags & PR_MINE && kind != LIST_ORG && kind != LIST_FARM) [m addObject:@[ @"우리", N_GOOD ]];
    return m;
}
static NSString *signed1(double v) { return num(v, @"%+.1f"); }
- (void)apply {
    static const int roles[] = { ROLE_ALL, ROLE_BATTERS, ROLE_PITCHERS, ROLE_STARTERS, ROLE_RELIEF, ROLE_INFIELD, ROLE_OUTFIELD };
    static NSString *const letter[] = { @"-", @"R", @"L", @"S" };
    NSInteger ri = role.indexOfSelectedItem, it = item.indexOfSelectedItem; bool levels = kind == LIST_ORG || kind == LIST_FARM;
    ListFilter f = { .role = ri < 7 ? roles[ri] : ROLE_POSITION + (int)ri - 5, .age = (int)age.indexOfSelectedItem, .team_games = games, .age_from = from.intValue, .age_to = to.intValue,
                     .last_year = [on containsIndex:CH_LAST], .regular = [on containsIndex:CH_REGULAR], .forty = it == 1, .healthy = it == 2, .trait = it > 2 ? 1 << (it - 3) : 0,
                     .qualified = qualified.state == NSControlStateValueOn, .level = levels ? (int)range.selectedItem.tag : 0 };
    int club = levels ? 0 : (int)range.selectedItem.tag, keep = [self chosen]; NSString *q = self.search.stringValue;
    NSMutableArray *out = [NSMutableArray array], *ids = [NSMutableArray array], *marks = [NSMutableArray array], *colors = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        const ListRow *r = &rows[i];
        ListFact a = { .pos = r->pos, .role = r->role, .age = r->age, .years_left = r->years_left, .pa = r->now.pa, .outs = r->now.pit.outs, .forty = (r->flags & PR_FORTY) != 0, .il = (r->flags & PR_IL) != 0,
                       .rotation = r->rotation, .level = r->rung, .traits = r->traits };
        if (!list_keeps(&f, &a) || ([on containsIndex:CH_SP] && !(r->pos == 1 && r->role == 11)) || ([on containsIndex:CH_RP] && !(r->pos == 1 && r->role != 11))) continue;
        if ((club && r->team != club && r->org != club) || (q.length && ![S(r->name) localizedCaseInsensitiveContainsString:q])) continue;
        NSString *state = kind == LIST_INJURED ? (r->note[0] ? [S(r->note) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"부상자 명단") : r->flags & PR_DFA ? @"지명할당" : r->flags & PR_WAIVER ? @"웨이버" : @"";
        NSMutableArray *row = [NSMutableArray arrayWithObjects:S(r->name), S(r->abbr), [NSString stringWithFormat:@"%@/%@", letter[r->throws_ > 0 && r->throws_ < 4 ? r->throws_ : 0], letter[r->bats > 0 && r->bats < 4 ? r->bats : 0]],
            @(r->age).stringValue, [NSString stringWithFormat:@"%d년", r->service], state, r->days > 0 ? @(r->days).stringValue : @"-", @(r->ovr).stringValue, @(r->pot).stringValue, nil];
        for (int k = 0; k < 4; k++) [row addObject:!r->bars.cur[k] ? @"-" : r->bars.pot[k] ? [NSString stringWithFormat:@"%d (%d)", r->bars.cur[k], r->bars.pot[k]] : @(r->bars.cur[k]).stringValue];
        [row addObjectsFromArray:@[ signed1(r->raa), [NSString stringWithFormat:@"%@ / %@ / %@", signed1(r->raa3[0]), signed1(r->raa3[1]), signed1(r->raa3[2])], season_text(r),
                                    r->salary ? [NSString stringWithFormat:@"%@%@", money_m(r->salary), r->years_left > 0 ? [NSString stringWithFormat:@" · %d년", r->years_left] : @""] : @"-", num(r->war, @"%.1f"), r->rank ? @(r->rank).stringValue : @"-" ]];
        [out addObject:row]; [ids addObject:@(r->id)]; [marks addObject:[self marks:r]];
        [colors addObject:@{ @(COL_NAME): C_INK, @(COL_TEAM): r->flags & PR_MINE ? C_SELECT : C_SLATE, @(COL_NOTE): r->flags & PR_DFA ? N_BAD : N_POT, @(COL_RAA): r->raa > .05 ? N_GOOD : r->raa < -.05 ? N_BAD : C_INK }];
    }
    Table *t = self.table; t.ids = ids; t.marks = marks; t.colors = colors; t.rows = out;
    NSUInteger again = keep ? [ids indexOfObject:@(keep)] : NSNotFound; if (again != NSNotFound) [t selectIndex:(NSInteger)again]; [self picked];
    title.stringValue = [NSString stringWithFormat:@"⚾️ %@%@ — %@ 기준 20–80 · 수비 RAA · 최근 3년", kind == LIST_ORG && range.selectedItem.tag ? [NSString stringWithFormat:@"%@ ", range.selectedItem.representedObject] : @"", what[kind], profile_scale_name()];
    shown.stringValue = [NSString stringWithFormat:@"%@표시: %lu명 / %d명", levels ? @"레벨별로 따로 집계 · " : @"", (unsigned long)out.count, total];
    foot.stringValue = !count ? none[kind] : total > count ? [NSString stringWithFormat:@"전체 %d명 중 위에서 %d명만 보여요. 괄호 안은 잠재력이에요.", total, count] : @"괄호 안은 잠재력이에요. 열 이름은 앞이 타자, 뒤가 투수예요.";
}
@end

@implementation Editor (Lists)
- (void)buildLists {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (int i = 0; i < NDEF; i++) {
        int at = 0; while (at < page_def_count && ![page_defs[at].page isEqual:defs[i].page]) at++;
        if (at < page_def_count && !page_open(self.leagueEditor, at)) continue;
        d[defs[i].page] = [[PlayerList alloc] initIn:[self flexTab:defs[i].page] kind:defs[i].kind editor:self];
    }
    self.lists = d;
}
- (void)refreshList:(NSString *)page { [self.lists[page] reload]; }
- (void)focusSearch { [self.lists[@"1군 로스터"] searchEverybody]; }
- (void)listPreview {   // made-up rows for the preflight snapshot
    static ListRow r[40]; static ClubLine c[30]; club_sample(r, 40, c, 30);
    for (PlayerList *l in self.lists.allValues) [l use:r count:40 total:40 games:162];
    [self hubPreview:r count:40 clubs:c count:30]; [self sheetPreview:r count:40 clubs:c count:30];
    [self showClubs:c count:30 park:@"예시 파크" seats:42000];
}
@end
