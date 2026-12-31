#import "Shell.h"
#import "Editor.h"

@implementation Editor (Roles)
// ---- 역할 추천 -------------------------------------------------------------------------
- (void)buildRoles {
    NSView *v = [self tab:@"역할 추천"];
    NSView *l = box(v, NSMakeRect(20, 20, 548, 540));
    self.roleTitle = heading(l, @"선수 역할", NSMakeRect(16, 506, 516, 22));
    note(l, @"액티브 로스터만 분석해요. 선수를 고르면 근거와 추천 선수 전략이 아래에 나와요.", NSMakeRect(16, 486, 516, 18));
    self.roleTable = [Table tableIn:l frame:NSMakeRect(12, 206, 524, 274)
                            columns:@[ @[@"선수", @118], @[@"포지션", @58], @[@"추천 역할", @150], @[@"근거", @180] ]];
    __weak Editor *weak = self;
    self.roleTable.onSelect = ^(NSInteger row) { [weak showRole:row]; };
    self.lockLabel = label(l, @"포지션 고정", NSMakeRect(126, 178, 76, 20), font(12), C_MUTED);
    self.lockPopup = popup(l, @[@"고정 안 함", @"포수", @"1루수", @"2루수", @"3루수", @"유격수", @"좌익수", @"중견수", @"우익수", @"지명타자"],
                           NSMakeRect(202, 174, 130, 26), self, @selector(changeLock:));
    self.spotLabel = label(l, @"타순 고정", NSMakeRect(346, 178, 62, 20), font(12), C_MUTED);
    self.spotPopup = popup(l, @[@"고정 안 함", @"1번", @"2번", @"3번", @"4번", @"5번", @"6번", @"7번", @"8번", @"9번"],
                           NSMakeRect(408, 174, 126, 26), self, @selector(changeSpot:));
    self.lockLabel.hidden = self.lockPopup.hidden = self.spotLabel.hidden = self.spotPopup.hidden = YES;
    self.roleDetail = label(l, @"", NSMakeRect(16, 54, 516, 118), font(11.5), nil);
    self.roleResult = note(l, @"", NSMakeRect(16, 14, 160, 40));
    button(l, @"다시 분석", NSMakeRect(180, 14, 76, 30), self, @selector(reanalyzeRoles:));
    button(l, @"선수 전략 적용", NSMakeRect(262, 14, 108, 30), self, @selector(applyRolePlayers:));
    NSButton *club = primary(button(l, @"타순·뎁스·투수진 적용", NSMakeRect(376, 14, 158, 30), self, @selector(applyClub:)));
    club.toolTip = @"승리타순·플래툰과 투수 관리 화면에 보이는 그대로 게임에 넣어요: 라인업 4개, 뎁스 차트, 로테이션, 불펜 보직";

    NSView *r = box(v, NSMakeRect(580, 20, 296, 540));
    self.planTitle = heading(r, @"팀 전략", NSMakeRect(16, 506, 264, 22));
    self.planLock = note(r, @"", NSMakeRect(16, 470, 264, 34));
    self.teamPlanTable = [Table tableIn:r frame:NSMakeRect(12, 238, 272, 226)
                                columns:@[ @[@"항목", @120], @[@"추천", @54], @[@"현재", @54] ]];
    self.teamPlanTable.onSelect = ^(NSInteger row) { [weak showPlanWhy:row]; };
    self.planWhy = label(r, @"항목을 고르면 상황별 값과 근거가 나와요.", NSMakeRect(16, 92, 264, 136), font(11), C_MUTED);
    self.planResult = note(r, @"", NSMakeRect(16, 54, 264, 34));
    primary(button(r, @"팀 전략 적용", NSMakeRect(150, 14, 132, 30), self, @selector(applyRoleTeam:)));
}

- (RoleRec *)recs { return (RoleRec *)self.roleRecs.mutableBytes; }

- (void)refreshRoles {
    self.roleResult.stringValue = @""; self.planResult.stringValue = @"";
    if (!feature_state(F_ROLES)->ok) {
        self.roleTitle.stringValue = @"선수 역할"; self.roleTable.rows = @[]; self.teamPlanTable.rows = @[];
        self.roleDetail.stringValue = S(feature_state(F_ROLES)->why); return;
    }
    if (!g_solo_db()) {
        self.roleTitle.stringValue = @"선수 역할"; self.roleTable.rows = @[]; self.teamPlanTable.rows = @[];
        self.roleDetail.stringValue = S(g_context_problem()); self.planLock.stringValue = @""; return;
    }
    if (!self.roleRecs) self.roleRecs = [NSMutableData dataWithLength:sizeof(RoleRec) * 200];
    TeamPlan plan;
    self.roleCount = roles_analyze([self recs], 200, &plan);
    self.plan = plan;
    RoleRec *rec = [self recs];
    // order: lineup, bench, rotation, bullpen
    NSMutableArray *idx = [NSMutableArray array];
    for (int pass = 0; pass < 4; pass++)
        for (int i = 0; i < self.roleCount; i++) {
            bool ok = pass == 0 ? (!rec[i].pitcher && rec[i].starter) : pass == 1 ? (!rec[i].pitcher && !rec[i].starter)
                    : pass == 2 ? (rec[i].pitcher && rec[i].starter) : (rec[i].pitcher && !rec[i].starter);
            if (ok) [idx addObject:@(i)];
        }
    [idx sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        RoleRec *x = &rec[a.intValue], *y = &rec[b.intValue];
        int gx = x->pitcher * 2 + !x->starter, gy = y->pitcher * 2 + !y->starter;
        if (gx != gy) return gx < gy ? NSOrderedAscending : NSOrderedDescending;
        if (x->starter && x->order != y->order) return x->order < y->order ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
    NSMutableArray *rows = [NSMutableArray array], *colors = [NSMutableArray array];
    for (NSNumber *n in idx) {
        RoleRec *r = &rec[n.intValue];
        [rows addObject:@[ S(r->name), position_name(r->field ? r->field : r->pos), S(r->role), S(r->why) ]];
        [colors addObject:@{ @2: r->starter ? (r->pitcher ? C_BAD : C_SELECT) : C_MUTED }];
    }
    self.roleTable.colors = colors; self.roleTable.tags = idx; self.roleTable.rows = rows;
    self.roleTitle.stringValue = [NSString stringWithFormat:@"선수 역할 · %@ 액티브 %d명", team_label(g_my_team()), self.roleCount];
    int starters=0;
    for (int i=0;i<self.roleCount;i++) starters+=rec[i].pitcher && rec[i].starter;
    self.roleDetail.stringValue = !self.roleCount ? @"액티브 로스터를 읽지 못했어요." : starters<5 ?
        [NSString stringWithFormat:@"체력 %d 이상 선발 %d명 · 공석 %d개. 산하 선발 콜업을 먼저 검토하세요.",STARTER_STAMINA,starters,5-starters] : @"선수를 고르면 근거와 추천 선수 전략이 나와요.";

    NSMutableArray *prow = [NSMutableArray array], *pcol = [NSMutableArray array];
    for (int i = 0; i < TS_COUNT; i++) {
        [prow addObject:@[ S(team_strategy_names[i]), [NSString stringWithFormat:@"%d", plan.value[i]], [NSString stringWithFormat:@"%d", plan.current[i]] ]];
        [pcol addObject:plan.differs[i] ? @{ @1: C_ORANGE } : @{}];
    }
    self.teamPlanTable.colors = pcol; self.teamPlanTable.rows = prow;
    self.planTitle.stringValue = @"팀 전략 · 상황별";
    self.planLock.stringValue = @"지금 로스터로 매번 다시 계산해요. 표는 1~6회 접전 칸이고, 주황색은 게임 값과 다른 상황이 있는 항목이에요.";
}

- (void)showRole:(NSInteger)row {
    NSNumber *n = [self.roleTable selectedTag];
    if (!n || n.intValue >= self.roleCount) return;
    RoleRec *r = &[self recs][n.intValue];
    self.lockLabel.hidden = self.lockPopup.hidden = self.spotLabel.hidden = self.spotPopup.hidden = r->pitcher;
    if (!r->pitcher) {
        int lk = roles_lock_get(r->id), sp = roles_spot_get(r->id);
        [self.lockPopup selectItemAtIndex:lk >= 2 && lk <= 10 ? lk - 1 : 0];
        [self.spotPopup selectItemAtIndex:sp >= 1 && sp <= 9 ? sp : 0];
    }
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@ · %@ — %@\n근거: %@\n\n", S(r->name), position_name(r->field ? r->field : r->pos), S(r->role), S(r->why)];
    [s appendString:@"타격 전략  "];
    for (int k = 0; k < RB_COUNT; k++) [s appendFormat:@"%@ %+d%@", S(bat_strategy_names[k]), r->bat[k] - 5, k + 1 < RB_COUNT ? @" · " : @"\n"];
    if (r->pitcher) {
        [s appendString:@"투구 전략  "];
        for (int k = 0; k < RP_COUNT; k++) [s appendFormat:@"%@ %+d%@", S(pit_strategy_names[k]), r->pit[k] - 5, k + 1 < RP_COUNT ? @" · " : @"\n"];
    } else [s appendString:@"수비 관련 전략은 팀 전략의 상황별 값을 그대로 써요.\n"];
    [s appendString:@"선수 전략은 팀 전략에 더하는 조정값이에요 (0 = 팀과 같음). 게임이 상황별 팀 값에 더해 써요."];
    self.roleDetail.stringValue = s;
}

- (void)showPlanWhy:(NSInteger)row {
    if (row < 0 || row >= TS_COUNT) return;
    TeamPlan p = self.plan;
    static NSString *const inn[TS_INN] = { @"1~6회", @"7~8회", @"9회~" };
    NSMutableString *g = [NSMutableString stringWithFormat:@"%@ (0~10, 5 = 보통)\n        4+↓ 2-3↓ 접전 2-3↑ 4+↑\n", S(team_strategy_names[row])];
    for (int a = 0; a < TS_INN; a++) {
        [g appendFormat:@"%@", inn[a]];
        for (int b = 0; b < TS_SCORE; b++) [g appendFormat:@"%@%d", b ? @"   " : @"   ", p.grid[a][b][row]];
        [g appendString:@"\n"];
    }
    [g appendString:S(p.why[row])];
    self.planWhy.stringValue = g;
}

- (void)changeLock:(id)s {
    NSNumber *n = [self.roleTable selectedTag];
    if (!n || n.intValue >= self.roleCount || ![self checkSave]) return;
    RoleRec *r = &[self recs][n.intValue];
    if (r->pitcher) return;
    NSInteger i = self.lockPopup.indexOfSelectedItem;
    int id = r->id, pos = i > 0 ? (int)i + 1 : 0;
    char name[96]; snprintf(name, sizeof name, "%s", r->name);
    roles_lock_set(id, pos);
    [self refreshRoles];
    self.roleResult.stringValue = pos ? [NSString stringWithFormat:@"%@: %@ 고정", S(name), position_name(pos)] : [NSString stringWithFormat:@"%@: 고정 해제", S(name)];
}

- (void)changeSpot:(id)s {
    NSNumber *n = [self.roleTable selectedTag];
    if (!n || n.intValue >= self.roleCount || ![self checkSave]) return;
    RoleRec *r = &[self recs][n.intValue];
    if (r->pitcher) return;
    int id = r->id, spot = (int)self.spotPopup.indexOfSelectedItem;
    char name[96]; snprintf(name, sizeof name, "%s", r->name);
    roles_spot_set(id, spot);
    [self refreshRoles];
    self.roleResult.stringValue = spot > 0 ? [NSString stringWithFormat:@"%@: %d번 타순 고정", S(name), spot] : [NSString stringWithFormat:@"%@: 타순 고정 해제", S(name)];
}

- (void)applyClub:(id)s {
    if (![self checkSave]) return;
    char rep[2000] = "";
    int n = roles_apply_club(rep, sizeof rep);
    [self refreshRoles];
    self.roleResult.stringValue = n < 0 ? @"게임에 넣지 못했어요." : n ? [NSString stringWithFormat:@"게임에 넣었어요 (%d곳 변경).", n] : @"이미 추천과 같아요.";
    self.roleDetail.stringValue = S(rep);
}

- (void)reanalyzeRoles:(id)s { [self refreshRoles]; self.roleResult.stringValue = @"지금 로스터로 다시 분석했어요."; }

- (void)applyRolePlayers:(id)s {
    if (![self checkSave] || !self.roleCount) return;
    int n = roles_apply_players([self recs], self.roleCount);
    self.roleResult.stringValue = [NSString stringWithFormat:@"%d명에게 적용했어요. 선수 전략은 ‘팀 전략에 맞춤’ 모드의 조정값으로 들어가요.", n];
}

- (void)applyRoleTeam:(id)s {
    if (![self checkSave]) return;
    TeamPlan p = self.plan;
    BOOL ok = roles_apply_team(&p);
    [self refreshRoles];
    self.planResult.stringValue = ok ? @"팀 전략에 적용했어요. 이닝 3 × 점수 5, 15개 상황에 각각 다른 값이 들어가요." : @"팀을 찾지 못해 적용하지 못했어요.";
}

@end
