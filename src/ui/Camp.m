#include "evaluation/outcomes.h"
#import "Editor.h"

@implementation Editor (Camp)
// ---- 육성캠프 -------------------------------------------------------------------------
static CampRec camp_recs[CAMP_MAX]; static int camp_n; static LabMan lab_men[LAB_MAX]; static int lab_n;
static NSString *const program_name[27] = {   // the game's own names
    @"-", @"Baserunning Fundamentals", @"Base-stealing Technique", @"-", @"Learn New Position", @"Bunting Drills", @"-", @"Secondary Pitch Improvement", @"Running Mechanics", @"Plate Discipline",
    @"Gap Power", @"Improve Control", @"Increase Pitch Movement", @"-", @"Strength and Conditioning", @"Improve Infield Defense", @"Improve Outfield Defense", @"Improve Defense at Catcher", @"Improve Pitch Arsenal",
    @"Increase Velocity", @"Quality of Contact", @"Two-strike Approach", @"Generate Batspeed", @"Endurance Training", @"-", @"Add Pitch to Arsenal", @"Endurance Training" };
static NSString *percent(double v) { return [NSString stringWithFormat:@"%.0f%%", 100 * v]; }
static NSString *odds_text(LabOdds o) { return o.great >= 1 ? @"항상 대성공 (에디터 설정)" : [NSString stringWithFormat:@"성공 %@ (대성공 %@) · 부분 %@ · 실패 %@", percent(lab_reach(o)), percent(o.great), percent(o.partial), percent(o.fail)]; }
- (void)buildCamp {
    NSView *v = [self tab:@"육성캠프"];
    NSString *intro = @"액티브 로스터에서 프로그램별 능력치가 잠재력에 도달할 때의 5시즌 WAR 증가량을 비교합니다. 순위는 여기에 게임 계산식으로 구한 성공 확률을 곱해 정합니다. 계약 종료 후에는 리그의 연장 및 FA 이탈 기록을 반영합니다.";
    note(v, intro, NSMakeRect(22, 528, 726, 34));
    self.campTable = [Table tableIn:v frame:NSMakeRect(20, 218, 600, 302)
                            columns:@[ @[@"#", @24], @[@"선수", @112], @[@"포지션", @44], @[@"나이", @32], @[@"계약", @34], @[@"추천 프로그램", @138], @[@"올릴 능력치", @76], @[@"WAR", @44], @[@"기간", @40], @[@"성공", @42] ]];
    self.labTitle = heading(v, @"지금 육성센터에 있는 선수", NSMakeRect(22, 190, 596, 20));
    self.labTable = [Table tableIn:v frame:NSMakeRect(20, 46, 600, 140) columns:@[ @[@"선수", @112], @[@"프로그램", @168], @[@"남은 기간", @70], @[@"진행 / 목표", @80], @[@"성공", @48], @[@"대성공", @52], @[@"실패", @48] ]];
    __weak Editor *weak = self;
    self.campTable.onSelect = ^(NSInteger row) { [weak showCamp:row]; };
    NSView *d = box(v, NSMakeRect(632, 46, 244, 474));
    heading(d, @"다른 프로그램", NSMakeRect(14, 442, 216, 22));
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(12,14,220,422)];
    scroll.hasVerticalScroller=YES; scroll.drawsBackground=NO;
    NSTextView *detail=[[NSTextView alloc] initWithFrame:NSMakeRect(0,0,204,404)];
    detail.editable=NO; detail.selectable=YES; detail.drawsBackground=NO;
    detail.font=font(12); detail.textColor=C_INK;
    detail.verticallyResizable=YES; detail.horizontallyResizable=NO;
    detail.autoresizingMask=NSViewWidthSizable; detail.textContainer.widthTracksTextView=YES;
    detail.string=@"선수를 고르면 가능한 프로그램과 효과가 나와요.";
    scroll.documentView=detail; [d addSubview:scroll]; self.campDetail=detail;
    primary(button(v, @"다시 분석", NSMakeRect(766, 530, 110, 30), self, @selector(reanalyzeCamp:)));
    self.campNote = note(v, @"", NSMakeRect(22, 6, 850, 34));
}
- (void)reanalyzeCamp:(id)s { [self refreshCamp:YES]; }
- (void)refreshCamp:(BOOL)force {
    if (!g_solo_db()) { camp_n = 0; self.campTable.rows = @[]; self.campNote.stringValue = S(g_context_problem()); return; }
    NSString *save = S(g_save_raw());
    if (!force && self.campTable.rows.count && [save isEqual:self.campSave]) return;
    if (!feature_state(F_STOVE)->ok) { self.campTable.rows = @[]; self.campNote.stringValue = @"스토브리그 모델이 꺼져 있어 계산할 수 없어요."; return; }
    camp_n = stove_camp(camp_recs, CAMP_MAX); int slots = 0; lab_n = stove_lab(lab_men, LAB_MAX, &slots); [self showLab:slots];
    int picks = slots > 0 ? MAX(0, slots - lab_n) : CAMP_SLOTS, out = 0;   // as many as the lab has room for
    for (int i = 0; i < camp_n; i++) { BOOL in = NO; for (int k = 0; k < lab_n; k++) in |= lab_men[k].id == camp_recs[i].id; if (!in) camp_recs[out++] = camp_recs[i]; }
    camp_n = out;
    self.campSave = save;
    NSMutableArray *rows = [NSMutableArray array], *tags = [NSMutableArray array], *colors = [NSMutableArray array];
    for (int i = 0; i < camp_n; i++) {
        CampRec *r = &camp_recs[i]; CampOpt *o = &r->opt[0]; bool pick = i < picks;
        [rows addObject:@[ pick ? [NSString stringWithFormat:@"%d", i + 1] : @"–", S(r->name), S(r->pos), [NSString stringWithFormat:@"%d", r->age],
                           r->years > 0 ? [NSString stringWithFormat:@"%d년", r->years] : @"-", S(o->name), S(o->stat),
                           [NSString stringWithFormat:@"+%.2f", o->gain], o->days ? [NSString stringWithFormat:@"%d일", o->days] : @"-", o->days ? percent(lab_reach(o->odds)) : @"-" ]];
        [tags addObject:@(i)];
        [colors addObject:pick ? @{} : @{ @1: C_MUTED, @5: C_MUTED, @7: C_MUTED }];
    }
    { NSMutableArray *ids = [NSMutableArray array]; for (int i = 0; i < camp_n; i++) [ids addObject:@(camp_recs[i].id)]; self.campTable.nameColumn = 1; self.campTable.ids = ids; }
    self.campTable.tags = tags; self.campTable.colors = colors; self.campTable.rows = rows;
    self.campDetail.string = @"선수를 고르면 그 선수에게 가능한 프로그램과 효과가 나와요.";
    self.campNote.stringValue = camp_n && !picks ? @"육성센터 자리가 꽉 찼어요. 자리가 나면 위에서부터 넣으면 돼요. WAR 효과는 그 능력치가 잠재력까지 오를 때의 최대치예요." : camp_n ? [NSString stringWithFormat:@"번호가 붙은 %d명이 WAR 효과 × 성공 확률 기준 후보예요. WAR 효과는 그 능력치가 잠재력까지 오를 때의 최대치라, "
                                                                     "실제로는 이보다 적게 오르고 실패하면 떨어질 수도 있어요. 수비·주루·구속·체력·구종 프로그램은 오를 폭을 잴 기준이 없어 빼요.",
                                                                     camp_n < picks ? camp_n : picks]
                                  : @"잠재력까지 여유가 있는 선수가 없어요 (또는 육성센터에 보낼 수 없는 상태예요).";
}
- (void)showLab:(int)slots {
    NSMutableArray *rows = [NSMutableArray array], *ids = [NSMutableArray array];
    for (int i = 0; i < lab_n; i++) {
        const LabMan *m = &lab_men[i]; BOOL known = m->goal > 0; [ids addObject:@(m->id)];
        [rows addObject:@[ S(m->name), program_name[m->plan > 0 && m->plan < 27 ? m->plan : 0], [NSString stringWithFormat:@"%d / %d일", m->days, m->length], known ? [NSString stringWithFormat:@"%d / %d", m->progress, m->goal] : @"-",
                           known ? percent(lab_reach(m->odds)) : @"-", known ? percent(m->odds.great) : @"-", known ? percent(m->odds.fail) : @"-" ]];
    }
    self.labTable.nameColumn = 0; self.labTable.ids = ids; self.labTable.rows = rows;
    self.labTitle.stringValue = lab_n ? [NSString stringWithFormat:@"지금 육성센터에 있는 선수 (%d명%@)", lab_n, slots > 0 ? [NSString stringWithFormat:@" / 자리 %d", slots] : @""] : [NSString stringWithFormat:@"지금 육성센터에 있는 선수가 없어요%@", slots > 0 ? [NSString stringWithFormat:@" (자리 %d)", slots] : @""];
}
- (void)showCamp:(NSInteger)row {
    NSNumber *n = [self.campTable selectedTag];
    if (!n || n.intValue < 0 || n.intValue >= camp_n) return;
    CampRec *r = &camp_recs[n.intValue];
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@ (%@, %d세, 계약 %d년 남음)\n", S(r->name), S(r->pos), r->age, r->years];
    [s appendFormat:@"5시즌 WAR %.1f · 계약 후 가중치 %.0f%% (관측 %d건, 연장·이탈 각 1건 추가)\n\n", r->base,100*r->keep,r->keep_sample];
    for (int k = 0; k < r->nopt; k++) {
        CampOpt *option = &r->opt[k];
        [s appendFormat:@"%d. %@\n    %@ · WAR +%.2f\n", k + 1, S(option->name), S(option->stat), option->gain];
        if (option->days) [s appendFormat:@"    %d일 · %@\n", option->days, odds_text(option->odds)]; else [s appendString:@"    기간·확률을 읽지 못했어요\n"];
        Observations obs = lab_observations(option->plan); if (obs.count) [s appendFormat:@"    내 구단 실제 기록 %d/%d 성공\n", obs.positive, obs.count];
        [s appendString:@"\n"];
    }
    self.campDetail.string = s;
    [self.campDetail scrollRangeToVisible:NSMakeRange(0,0)];
}

@end
