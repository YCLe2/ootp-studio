#import "Editor.h"

@implementation Editor (History)
// ---- 성장 기록 -------------------------------------------------------------------------
- (void)buildHistory {
    NSView *v = [self tab:@"성장 기록"];
    self.historyScope = [Choice choiceOf:@[@"1군", @"하부리그", @"설정한 선수"] target:self action:@selector(reloadHistoryPlayers)];
    self.historyScope.frame = NSMakeRect(20, 534, 270, 26);
    self.historyScope.selectedSegment = 0; [v addSubview:self.historyScope];
    self.historySearch = [[NSSearchField alloc] initWithFrame:NSMakeRect(20, 500, 270, 26)];
    self.historySearch.placeholderString = @"이름 또는 ID"; self.historySearch.delegate = self;
    [v addSubview:self.historySearch];
    self.historyPlayers = [Table tableIn:v frame:NSMakeRect(20, 20, 270, 472) columns:@[@[@"이름", @130], @[@"나이", @36], @[@"포지션", @70]]];
    __weak Editor *w = self;
    self.historyPlayers.onSelect = ^(NSInteger row) {
        NSValue *val = [w.historyPlayers selectedTag];
        if (!val) return;
        PlayerRow r; [val getValue:&r]; w.historyPlayer = r; [w reloadHistory];
    };
    self.historyTitle = heading(v, @"선수를 고르세요", NSMakeRect(306, 532, 300, 26));
    self.historyTitle.maximumNumberOfLines = 1; self.historyTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    self.historySummary = note(v, @"", NSMakeRect(306, 462, 570, 62));
    NSMutableAttributedString *legend = [NSMutableAttributedString new];
    for (int k = 0; k < 4; k++) {
        static NSString *const names[] = { @"● 타격  ", @"● 투구  ", @"● 수비  ", @"● 주루" };
        [legend appendAttributedString:[[NSAttributedString alloc] initWithString:names[k]
            attributes:@{ NSForegroundColorAttributeName: kind_color(k), NSFontAttributeName: boldf(12) }]];
    }
    NSTextField *lg = label(v, @"", NSMakeRect(600, 536, 276, 18), boldf(12), nil);
    lg.attributedStringValue = legend; lg.alignment = NSTextAlignmentRight;
    self.history = [Table tableIn:v frame:NSMakeRect(306, 20, 570, 434)
                          columns:@[@[@"날짜", @82], @[@"나이", @34], @[@"능력치", @112], @[@"이전", @46], @[@"게임", @46], @[@"최종", @46], @[@"변화", @46], @[@"비고", @130]]];
}

- (void)reloadHistoryPlayers {
    if (!g_solo_db()) { self.historyPlayers.rows = @[]; self.historyPlayers.tags = @[]; return; }
    NSInteger k = self.historyScope.selectedSegment;
    NSMutableSet *ids = [NSMutableSet set];
    if (k == 2) {
        int cap = 20000; PlayerSetting *all = malloc(sizeof *all * cap);
        int n = store_players(g_save_raw(), all, cap);
        for (int i = 0; i < n; i++) [ids addObject:@(all[i].id)];
        free(all);
    }
    NSArray *list = collect_players(k == 0 ? SCOPE_MAJOR : k == 1 ? SCOPE_MINOR : SCOPE_IDS, self.historySearch.stringValue, ids);
    NSMutableArray *rows = [NSMutableArray array]; NSInteger sel = -1;
    for (NSUInteger i = 0; i < list.count; i++) {
        PlayerRow r; [list[i] getValue:&r];
        if (r.id == self.historyPlayer.id) sel = (NSInteger)i;
        [rows addObject:@[S(r.name), [NSString stringWithFormat:@"%d", r.age], position_name(r.pos)]];
    }
    self.historyPlayers.tags = list; self.historyPlayers.rows = rows;
    if (sel >= 0) {
        [self.historyPlayers selectIndex:sel];
    }
}

- (void)reloadHistory {
    PlayerRow r = self.historyPlayer;
    if (!r.id || !g_solo_db()) { self.history.colors = @[]; self.history.rows = @[]; self.historySummary.stringValue = @""; return; }
    self.historyTitle.stringValue = [NSString stringWithFormat:@"%@ 의 성장 기록", S(r.name)];
    char *json = store_history_json(g_save_raw(), r.id);
    NSArray *recs = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytesNoCopy:json length:strlen(json) freeWhenDone:YES] options:0 error:NULL];
    NSMutableArray *rows = [NSMutableArray array], *colors = [NSMutableArray array];
    NSMutableDictionary<NSNumber *, NSArray *> *span = [NSMutableDictionary dictionary]; // rating -> [first before, last after]
    int assisted = 0;
    for (NSDictionary *rec in [recs isKindOfClass:NSArray.class] ? recs : @[]) {
        if (![rec isKindOfClass:NSDictionary.class]) continue;
        NSString *date = [NSString stringWithFormat:@"%@.%02d.%02d", rec[@"y"], [rec[@"m"] intValue], [rec[@"d"] intValue]];
        for (NSArray *c in rec[@"c"]) {
            if (![c isKindOfClass:NSArray.class] || c.count < 4) continue;
            int idx = [c[0] intValue], before = [c[1] intValue], game = [c[2] intValue], after = [c[3] intValue];
            if (idx < 0 || idx >= rating_def_count || after == before) continue;   // only real changes
            NSString *delta = [NSString stringWithFormat:@"%+d", after - before];
            NSString *remark = game != after ? [NSString stringWithFormat:@"에디터 보정 (%+d)", after - game] : @"";
            if (game != after) assisted++;
            [rows addObject:@[date, [NSString stringWithFormat:@"%@", rec[@"age"]], S(rating_defs[idx].name),
                              @(before).stringValue, @(game).stringValue, @(after).stringValue, delta, remark]];
            [colors addObject:@{ @2: kind_color(rating_kind(rating_defs[idx].group)) }];
            NSArray *sp = span[@(idx)];
            span[@(idx)] = @[sp ? sp[0] : @(before), @(after)];
        }
    }
    self.history.colors = colors.reverseObjectEnumerator.allObjects;
    self.history.rows = rows.reverseObjectEnumerator.allObjects;
    if (!rows.count) {
        self.historySummary.stringValue = [recs isKindOfClass:NSArray.class] && [recs count]
            ? @"기록된 성장 처리에서 능력치가 바뀐 적이 없어요."
            : @"아직 기록이 없어요. 에디터를 켠 뒤 게임이 성장 처리를 하면 쌓여요 (내 조직 선수와 설정한 선수).";
        return;
    }
    NSMutableArray *parts = [NSMutableArray array];
    for (NSNumber *k in [span.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        int d = [span[k][1] intValue] - [span[k][0] intValue];
        if (d) [parts addObject:[NSString stringWithFormat:@"%@ %+d", S(rating_defs[k.intValue].name), d]];
    }
    self.historySummary.stringValue = [NSString stringWithFormat:@"변화 %lu건 · 에디터 보정 %d건 (능력치 값은 게임 내부 수치)\n누적 변화: %@",
                                       (unsigned long)rows.count, assisted, parts.count ? [parts componentsJoinedByString:@",  "] : @"없음"];
}

@end
