#import "Editor.h"

@implementation Editor (Team)
// ---- 팀 규칙 ---------------------------------------------------------------
- (void)buildTeam {
    NSView *v = [self tab:@"팀 규칙"];
    NSView *l = box(v, NSMakeRect(20, 280, 856, 280));
    self.teamTitle = heading(l, @"팀 규칙", NSMakeRect(16, 246, 600, 22));
    note(l, @"내 팀과 산하 마이너 팀 선수 전체에 적용돼요. 개별 규칙이 있는 선수는 개별 규칙이 우선이에요.", NSMakeRect(16, 224, 824, 18));
    self.teamRule = [RuleEditor editorIn:l top:212 width:856];
    [self.teamRule addSelectAllAt:NSMakeRect(148, 186, 130, 22) in:l];
    primary(button(l, @"팀 규칙 저장", NSMakeRect(704, 14, 136, 30), self, @selector(saveTeam:)));
    button(l, @"팀 규칙 지우기", NSMakeRect(560, 14, 136, 30), self, @selector(removeTeam:));
}

- (void)refreshTeam {
    int team = g_my_team();
    self.teamTitle.stringValue = team ? [NSString stringWithFormat:@"팀 규칙 · %@", team_label(team)] : @"팀 규칙";
    TeamSetting t[64]; int n = team ? store_team_rules(g_save_raw(), t, 64) : 0;
    GrowthRule r = { 0, 14, 50, .drop_cut = 50 };
    for (int i = 0; i < n; i++) if (t[i].team == team) r = t[i].rule;
    [self.teamRule set:r];
}
- (void)saveTeam:(id)s {
    if (![self checkSave]) return;
    TeamSetting t = { g_my_team(), [self.teamRule get] };
    store_set_team(g_save_raw(), &t);
    self.teamTitle.stringValue = [NSString stringWithFormat:@"팀 규칙 · %@ — 저장했어요", team_label(t.team)];
}
- (void)removeTeam:(id)s {
    if (![self checkSave]) return;
    store_remove_team(g_save_raw(), g_my_team()); [self refreshTeam];
}

@end
