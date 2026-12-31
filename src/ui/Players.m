#import "Editor.h"
#import "Sheet.h"
#import "Shell.h"

@implementation Editor (Players)
// ---- 선수 성장 ----------------------------------------------------------------
- (void)buildPlayers {
    NSView *v = [self tab:@"선수 성장"];
    self.scope = [Choice choiceOf:@[@"1군", @"하부리그", @"설정한 선수"] target:self action:@selector(scopeChanged:)];
    self.scope.frame = NSMakeRect(20, 534, 356, 26);
    self.scope.selectedSegment = 0; [v addSubview:self.scope];
    self.search = [[NSSearchField alloc] initWithFrame:NSMakeRect(20, 500, 356, 26)];
    self.search.placeholderString = @"이름 또는 ID"; self.search.delegate = self; self.search.target = self; self.search.action = @selector(reloadPlayers);
    [v addSubview:self.search];
    self.playerCount = note(v, @"", NSMakeRect(20, 4, 356, 16));
    self.players = [Table tableIn:v frame:NSMakeRect(20, 24, 356, 468)
                          columns:@[@[@"이름", @118], @[@"나이", @36], @[@"포지션", @54], @[@"소속", @80], @[@"설정", @50]]];
    __weak Editor *w = self;
    self.players.onSelect = ^(NSInteger row) { [w selectPlayer]; };

    NSView *b = tall_box(v, NSMakeRect(392, 24, 484, 536));
    self.playerTitle = heading(b, @"왼쪽에서 선수를 고르세요", NSMakeRect(16, 504, 450, 24));
    self.playerInfo = note(b, @"", NSMakeRect(16, 484, 450, 18));
    self.playerRule = [RuleEditor editorIn:b top:476 width:460];
    heading(b, @"성장 곡선", NSMakeRect(16, 214, 200, 20));
    note(b, @"‘게임 기본값’이면 게임이 정한 값을 그대로 써요.", NSMakeRect(110, 214, 360, 18));
    NSMutableArray *dev = [@[@"게임 기본값"] mutableCopy], *speed = [dev mutableCopy], *aging = [dev mutableCopy];
    [dev addObjectsFromArray:age_items(18, 35)];
    for (int i = 1; i <= 15; i++) [speed addObject:[NSString stringWithFormat:@"%d", i]];
    [aging addObjectsFromArray:age_items(22, 39)];
    label(b, @"성장 지속 나이", NSMakeRect(16, 182, 110, 20), font(13), nil);
    self.devAge = popup(b, dev, NSMakeRect(130, 178, 130, 26), nil, nil);
    label(b, @"성장 속도", NSMakeRect(268, 182, 66, 20), font(13), nil);
    self.devSpeed = popup(b, speed, NSMakeRect(338, 178, 120, 26), nil, nil);
    label(b, @"노화 시작 나이", NSMakeRect(16, 148, 110, 20), font(13), nil);
    self.agingAge = popup(b, aging, NSMakeRect(130, 144, 130, 26), nil, nil);
    note(b, @"선수 개별 규칙이 켜져 있으면 팀 규칙보다 먼저 적용돼요. 저장하면 바로 반영되고, 게임을 다시 켜도 유지돼요.",
         NSMakeRect(16, 96, 452, 36));
    self.savePlayer = primary(button(b, @"저장", NSMakeRect(352, 14, 116, 30), self, @selector(savePlayerSetting:)));
    self.savePlayer.keyEquivalent = @"\r";
    self.removePlayer = button(b, @"설정 지우기", NSMakeRect(226, 14, 120, 30), self, @selector(removePlayerSetting:));
    self.historyButton = button(b, @"성장 기록 보기", NSMakeRect(16, 14, 140, 30), self, @selector(showHistory:));
    [self setPlayerEditing:NO];
}

- (void)setPlayerEditing:(BOOL)on {
    for (NSControl *c in @[self.playerRule.enabled, self.devAge, self.devSpeed, self.agingAge, self.savePlayer, self.removePlayer, self.historyButton]) c.enabled = on;
    if (!on) { self.playerRule.enabled.state = NSControlStateValueOff; }
    [self.playerRule refreshEnabled];
    if (!on) for (NSControl *c in @[self.playerRule.from, self.playerRule.to, self.playerRule.noDrop, self.playerRule.noPot, self.playerRule.def,
                                    self.playerRule.run, self.playerRule.injury, self.playerRule.gain, self.playerRule.raise]) c.enabled = NO;
}

- (void)scopeChanged:(id)s { [self.players.view deselectAll:nil]; [self reloadPlayers]; }

- (void)controlTextDidChange:(NSNotification *)n {
    if (n.object == self.historySearch) [self reloadHistoryPlayers];
    if (n.object == self.search) [self reloadPlayers];
}

- (void)reloadPlayers {
    if (!g_solo_db()) { self.players.rows = @[]; self.players.tags = @[]; return; }
    const char *save = g_save_raw();
    int cap = 20000; PlayerSetting *all = malloc(sizeof *all * cap);
    int n = store_players(save, all, cap);
    NSMutableSet *ids = [NSMutableSet set]; NSMutableDictionary *byId = [NSMutableDictionary dictionary];
    for (int i = 0; i < n; i++) { [ids addObject:@(all[i].id)]; byId[@(all[i].id)] = [NSValue valueWithBytes:&all[i] objCType:@encode(PlayerSetting)]; }
    free(all);
    Scope scope = self.scope.selectedSegment == 0 ? SCOPE_MAJOR : self.scope.selectedSegment == 1 ? SCOPE_MINOR : SCOPE_IDS;
    NSArray *list = collect_players(scope, self.search.stringValue, ids);
    NSMutableArray *rows = [NSMutableArray array], *tags = [NSMutableArray array];
    for (NSValue *val in list) {
        PlayerRow r; [val getValue:&r];
        NSString *mark = @"";
        NSValue *sv = byId[@(r.id)];
        if (sv) { PlayerSetting ps; [sv getValue:&ps]; mark = ps.rule.enabled ? @"규칙" : @"";
            if (ps.dev_age || ps.dev_speed || ps.aging_age) mark = mark.length ? @"규칙·곡선" : @"곡선"; }
        [rows addObject:@[S(r.name), [NSString stringWithFormat:@"%d", r.age], position_name(r.pos), team_short(r.team), mark]];
    }
    [tags addObjectsFromArray:list]; self.players.tags = tags; self.players.rows = rows;
    self.playerCount.stringValue = [NSString stringWithFormat:@"%lu명", (unsigned long)list.count];
}

- (void)selectPlayer {
    NSValue *val = [self.players selectedTag];
    if (!val) { [self setPlayerEditing:NO]; self.playerTitle.stringValue = @"왼쪽에서 선수를 고르세요"; self.playerInfo.stringValue = @""; return; }
    PlayerRow r; [val getValue:&r]; self.selected = r;
    self.playerTitle.stringValue = S(r.name);
    self.playerInfo.stringValue = [NSString stringWithFormat:@"ID %d  ·  %d세  ·  %@  ·  %@", r.id, r.age, position_name(r.pos), team_label(r.team)];
    PlayerSetting ps;
    if (!store_player(g_save_raw(), r.id, r.birth, &ps)) ps = (PlayerSetting){ .rule = { 0, r.age < 14 ? 14 : r.age > 50 ? 50 : r.age, 50 } };
    [self setPlayerEditing:YES];
    [self.playerRule set:ps.rule];
    [self.devAge selectItemAtIndex:ps.dev_age ? ps.dev_age - 17 : 0];
    [self.devSpeed selectItemAtIndex:ps.dev_speed];
    [self.agingAge selectItemAtIndex:ps.aging_age ? ps.aging_age - 21 : 0];
}

- (BOOL)checkSave {
    const void *db = g_solo_db();
    if (db && db == self.saveDb && g_my_team() == self.saveTeam && [self.saveName isEqual:S(g_save_raw())]) return YES;
    NSAlert *a = [NSAlert new]; a.messageText = @"지금은 저장할 수 없어요";
    a.informativeText = db ? @"세이브나 맡은 팀이 바뀌었어요. 에디터를 다시 열어 주세요." : S(g_context_problem());
    [a beginSheetModalForWindow:self.window completionHandler:nil];
    return NO;
}

- (void)savePlayerSetting:(id)s {
    if (![self checkSave] || !self.selected.id) return;
    PlayerRow r = self.selected;
    if (player_facts(r.id).birth != r.birth) { self.playerInfo.stringValue = @"선수 정보가 바뀌었어요. 목록을 다시 불러와 주세요."; return; }
    PlayerSetting ps = { .id = r.id, .birth = r.birth, .rule = [self.playerRule get] };
    NSInteger da = self.devAge.indexOfSelectedItem, ag = self.agingAge.indexOfSelectedItem;
    ps.dev_age = da ? (int)da + 17 : 0; ps.dev_speed = (int)self.devSpeed.indexOfSelectedItem; ps.aging_age = ag ? (int)ag + 21 : 0;
    if (ps.dev_age && ps.aging_age && ps.aging_age < ps.dev_age) {
        self.playerInfo.stringValue = @"노화 시작 나이가 성장 종료 나이보다 빨라요. 나이를 조정해 주세요."; return;
    }
    strlcpy(ps.name, r.name, sizeof ps.name);
    if (!ps.rule.enabled && !ps.dev_age && !ps.dev_speed && !ps.aging_age) store_remove_player(g_save_raw(), r.id);
    else store_set_player(g_save_raw(), &ps);
    NSInteger row = self.players.selectedIndex;
    [self reloadPlayers];
    if (row >= 0 && row < (NSInteger)self.players.rows.count) [self.players selectIndex:row];
    self.playerInfo.stringValue = @"저장했어요.";
}

- (void)removePlayerSetting:(id)s {
    if (![self checkSave]) return;
    if (!self.selected.id) return;
    store_remove_player(g_save_raw(), self.selected.id);
    [self reloadPlayers]; [self selectPlayer];
}

- (void)showHistory:(id)s {
    self.historyPlayer = self.selected;
    // Show the list the player belongs to, with the player selected.
    self.historyScope.selectedSegment = self.selected.team == g_my_team() ? 0 : 1;
    self.historySearch.stringValue = @"";
    [self.tabs selectTabViewItemWithIdentifier:@"성장 기록"];
}

@end
