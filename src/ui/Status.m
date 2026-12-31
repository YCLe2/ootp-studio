#import "Editor.h"

@implementation Editor (Status)
// ---- 상태 -------------------------------------------------------------------
- (void)buildStatus {
    NSView *v = [self tab:@"상태"];
    NSView *b1 = box(v, NSMakeRect(20, 440, 856, 120));
    note(b1, @"지금 세이브", NSMakeRect(16, 88, 300, 18));
    self.contextTitle = label(b1, @"", NSMakeRect(16, 58, 816, 28), [NSFont systemFontOfSize:20 weight:NSFontWeightSemibold], nil);
    self.context = label(b1, @"", NSMakeRect(16, 12, 816, 42), font(13), C_MUTED);

    NSView *b2 = box(v, NSMakeRect(20, 176, 856, 248));
    heading(b2, @"기능 상태", NSMakeRect(16, 212, 300, 22));
    self.features = label(b2, @"", NSMakeRect(16, 12, 400, 196), font(13), nil);
    self.features2 = label(b2, @"", NSMakeRect(436, 12, 400, 196), font(13), nil);

    NSView *b3 = box(v, NSMakeRect(20, 90, 856, 70));
    heading(b3, @"챌린지 모드 해제", NSMakeRect(16, 38, 600, 20));
    note(b3, @"챌린지 세이브에서도 커미셔너 편집 메뉴를 쓸 수 있어요. 게임을 다시 켜면 적용돼요.", NSMakeRect(16, 12, 700, 18));
    self.unlock = toggle(b3, NSMakeRect(790, 22, 44, 24), self, @selector(globalChanged:));
    self.stats = note(v, @"", NSMakeRect(24, 30, 850, 44));
}

- (void)refreshStatus {
    uint8_t *db = g_solo_db();
    if (db) {
        char save[512]; g_decode(g_save_raw(), save, sizeof save);
        int team = g_my_team(), y, m, d; g_date(&y, &m, &d);
        char league[160];
        self.contextTitle.stringValue = g_league_name(club_league(team), league, sizeof league)
            ? [NSString stringWithFormat:@"%@  ·  %@", team_label(team), S(league)] : team_label(team);
        self.context.stringValue = [NSString stringWithFormat:@"%@   ·   %@ 모드   ·   %d년 %d월 %d일",
                                    S(save), g_mode() == MODE_CHALLENGE ? @"챌린지" : g_mode() == MODE_DRIVE ? @"드라이브" : @"일반", y, m, d];
        ClubStatus health;
        if (roster_status(&health)) {
            ClubFunds f=team_funds(team);
            NSString *limit=health.limit>0 ? [NSString stringWithFormat:@"/%d",health.limit] : @"";
            NSString *room=f.valid ? [NSString stringWithFormat:@"제안 후 여유 %@",@(money_text(f.room, 2))] : @"재정 미확인";
            if (health.schedule_known) {
                int games=0;
                for (int j=0;j<7;j++) games+=health.games[j];
                room=[room stringByAppendingFormat:@" · 7일간 %d경기",games];
            }
            self.context.stringValue=[self.context.stringValue stringByAppendingFormat:@"\n액티브 %d명 · 40인 %d%@ · 적격 로테이션 %d명 · 피로 불펜 %d명 · %@",
                health.active,health.forty,limit,health.rotation,health.tired,room];
        }
        self.contextTitle.textColor = C_INK;
    } else {
        self.contextTitle.stringValue = @"세이브가 열려 있지 않아요";
        self.contextTitle.textColor = C_ORANGE;
        self.context.stringValue = S(g_context_problem());
    }
    NSMutableAttributedString *cols[2] = { [NSMutableAttributedString new], [NSMutableAttributedString new] };
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.paragraphSpacing = 3;
    for (int i = 0; i < F_COUNT; i++) {
        if (self.leagueEditor != LEAGUE_EDITOR_MLB &&
            (i == F_TRADE || i == F_DRAFT || i == F_ROSTER || (self.leagueEditor == LEAGUE_EDITOR_GENERAL && (i == F_FA || i == F_STOVE || i == F_IL)))) continue;
        const FeatureState *st = feature_state(i);
        NSColor *dot = st->ok ? C_GOOD
                      : st->skipped ? C_FAINT : C_BAD;
        NSMutableAttributedString *line = [[NSMutableAttributedString alloc] initWithString:@"●  "
            attributes:@{ NSForegroundColorAttributeName: dot, NSFontAttributeName: font(11), NSParagraphStyleAttributeName: ps }];
        [line appendAttributedString:[[NSAttributedString alloc] initWithString:S(st->name)
            attributes:@{ NSForegroundColorAttributeName: C_INK, NSFontAttributeName: font(13), NSParagraphStyleAttributeName: ps }]];
        if (!st->ok) [line appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"  %@", S(st->why)]
            attributes:@{ NSForegroundColorAttributeName: C_MUTED, NSFontAttributeName: font(11.5), NSParagraphStyleAttributeName: ps }]];
        [line appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
        [cols[i < (F_COUNT + 1) / 2 ? 0 : 1] appendAttributedString:line];
    }
    self.features.attributedStringValue = cols[0]; self.features2.attributedStringValue = cols[1];
    GlobalOptions g = store_global();
    self.unlock.state = g.challenge_unlock;
    char uuid[37]; core_uuid(uuid);
    self.stats.stringValue = [NSString stringWithFormat:@"초록 사용 가능 · 회색 꺼 둠 · 빨강 이 버전에서 못 찾음 (그 기능만 꺼짐)\n설정 폴더 %@ · 게임 빌드 %@",
                              S(store_directory()), S(uuid)];
}

- (void)globalChanged:(id)s {
    GlobalOptions g = store_global();
    g.challenge_unlock = self.unlock.state == NSControlStateValueOn;
    store_set_global(g);
}

@end
