// "시즌 진행": the button that plays the seasons, how far it is, what happened on the way, and what the networks have learned from it.
#import "Sheet.h"
#import "Shell.h"
#include "season.h"
#include "evaluation/playlog.h"
#include "planning/season.h"
static NSString *const kind_name[] = { @"부상", @"승격·강등", @"트레이드", @"드래프트", @"육성", @"게임 AI", @"선수 이동", @"기타", @"계약" };
static const int kind_order[] = { EV_DEAL, EV_HURT, EV_FARM, EV_TRADE, EV_DRAFT, EV_FOCUS, EV_MOVED, EV_HANDED, EV_NOTE };
enum { KINDS = sizeof kind_order / sizeof *kind_order, SHOWN = 300 };
static NSString *phase_name(int p) { return p == SEASON_NEW ? @"새해" : p == SEASON_SPRING ? @"스프링 트레이닝" : p == SEASON_REGULAR ? @"정규 시즌" : p == SEASON_PLAYOFFS ? @"포스트시즌" : @"오프시즌"; }
static NSString *day_of(const int d[3]) { return [NSString stringWithFormat:@"%d년 %d월 %d일", d[0], d[1], d[2]]; }
@implementation RunSheet { SeasonRun run; PlayReport net; SeasonEvent *ev; int n, only, phase; bool save; NSString *said; }
- (instancetype)init { if ((self = [super init])) { ev = calloc(SEASON_EVENTS, sizeof *ev); only = -1; phase = -1; } return self; }
- (void)load { save = g_solo_db() != NULL; season_status(&run); n = season_events(ev, SEASON_EVENTS); if (save) play_report(&net); [self changed]; }
- (void)poll { if (run.state != RUN_PLAYING) return; [self load]; if (run.state != RUN_PLAYING) { [self.editor refreshShell]; [NSApp requestUserAttention:NSInformationalRequest]; } }
- (void)preview:(const ListRow *)r count:(int)c clubs:(const ClubLine *)cl count:(int)nc {
    save = true; run = (SeasonRun){ .state = RUN_STOPPED, .phase = SEASON_REGULAR, .from = { 2027, 3, 25 }, .day = { 2027, 8, 14 }, .days = 142, .handed = 2, .w = 71, .l = 48, .games = 162, .lineups = 20, .moves = 63, .declined = 4, .nevents = 7, .hurt = 9, .back = 7, .called = 8, .trades = 1, .offered = 11, .kept = 2, .joined = 3, .lost = 4, .spent = 84500000, .years = { { 2025, 81, 81, 3, false }, { 2026, 93, 69, 1, true } }, .nyears = 2, .seconds = 212 };
    net = (PlayReport){ .own = 1984, .other = 3120, .saves = 2, .seasons = 2, .share = .72f, .plain = 7.9f, .taught = 7.1f, .uses = PLAY_USES_RATED | PLAY_USES_SIDES | PLAY_USES_ROUND, .well_share = .9f, .well_plain = .213f, .well_taught = .196f, .years = { { 2025, 981, 8.1f, 7.6f }, { 2026, 1003, 7.8f, 7.0f } }, .nyears = 2, .growth = { .own = 8120, .other = 30200, .plain = 2.31, .blended = 2.2, .taught = 2.02, .share = .8 }, .grown = true, .steer = { .clubs = 300, .seasons = 10, .ready = true, .plain = .066f, .taught = .058f, .asked = 2027, .weight = { 1.4f, 1.2f, .9f, .8f, .7f } } };
    strlcpy(run.why, "직접 정해야 하는 일이 있어서 멈췄어요. 게임 알림: The league had its league structure altered, but a new schedule was not generated. This could cause problems.", sizeof run.why);
    static const char *const t[] = { ": 예상 결장 34일 → 15일 IL 등록", " 콜업: IL 등록으로 빈 자리(선발)", ": 재활 종료 (소속 팀 51)" }; n = 7;
    for (int i = 0; i < 3; i++) { ev[i] = (SeasonEvent){ 2027, 4 + i, 9, EV_HURT, "" }; snprintf(ev[i].text, sizeof ev[i].text, "%s%s", r[i].name, t[i]); }
    ev[3] = (SeasonEvent){ 2027, 7, 1, EV_FARM, "크리스토퍼 엔카나시온: 터코마 레이니어스 → 아칸소 트래블러스" }; ev[4] = (SeasonEvent){ 2027, 7, 20, EV_TRADE, "샌디에이고 파드리스 제안: 거절 · 거절함" }; ev[5] = (SeasonEvent){ 2027, 7, 22, EV_HANDED, "게임 AI에 하루 맡김: 지명할당 기한이 끝나는 선수" };
    ev[6] = (SeasonEvent){ 2026, 11, 24, EV_DEAL, "카일 터커: 4년 연 $28.0M에 영입했어요" };
}
- (void)ask {
    NSAlert *a = [NSAlert new]; a.messageText = @"멈출 때까지 자동으로 진행할까요?";
    a.informativeText = [NSString stringWithFormat:@"시즌이 끝나면 스토브리그를 거쳐 다음 시즌까지 계속 진행해요. 하루씩 넘기면서 부상자 등록·콜업·복귀, 타순과 투수진(매주), 산하 승격·강등(매달), 육성 포커스(매달), %@을 에디터가 처리해요.\n\n오프시즌에는 %@을 스토브리그 계획대로 처리해요. 이때 코치 계약과 해외 유망주는 게임의 구단 직원에게 맡겨요. 산하 팀에 모자란 선수를 채우는 마이너 FA 영입은 시즌 중에도 맡겨요.\n\n먼저 제안하는 트레이드는 하지 않아요. 방출은 지명할당 기한이 끝난 선수가 마이너행을 거부할 수 있고 1군에 자리도 없을 때만 해요. 직접 정해야 하는 알림이 뜨면 멈추고 이유를 알려요. 로스터 때문에 하루가 막히면 그날만 게임 AI에 맡겨요.\n\n저장은 자동으로 하지 않아요. 되돌리려면 저장하지 않고 세이브를 다시 불러오세요.", self.editor.leagueEditor == LEAGUE_EDITOR_MLB ? @"들어온 트레이드 제안의 답장, 드래프트 지명" : @"들어온 트레이드 제안 거절", self.editor.leagueEditor == LEAGUE_EDITOR_MLB ? @"재계약·연장·연봉조정·팀 옵션·퀄리파잉 오퍼·FA 영입" : @"재계약·연봉조정·외국인 선수 계약(국내 외부 FA는 제외)"];
    [a addButtonWithTitle:@"시작"]; [a addButtonWithTitle:@"취소"]; __weak RunSheet *me = self; [a beginSheetModalForWindow:self.board.window completionHandler:^(NSModalResponse r) { if (r == NSAlertFirstButtonReturn) [me go]; }];
}
- (void)go { char why[300] = ""; said = season_start(why, sizeof why) ? nil : why[0] ? S(why) : @"게임에서 답을 받지 못했어요."; [self load]; }
- (void)halt { season_stop(); said = @"오늘 경기까지 치르고 멈춰요."; [self changed]; }
- (void)show:(int)k { only = k; [self changed]; }
- (CGFloat)stopIn:(Board *)b {   // hard to miss, whatever else is on the page
    static NSString *const t = @"■ 자동 진행 중지"; __weak RunSheet *me = self; CGFloat w = text_width(t, 13, NSFontWeightBold) + 28; NSRect r = NSMakeRect(0, 0, w, 30);
    pill(r, 8, N_BAD, nil); text(t, NSMakeRect(0, 6, w, 18), 13, NSFontWeightHeavy, C_PAGE, NSTextAlignmentCenter); [b area:r tap:^{ [me halt]; }]; return w;
}
- (CGFloat)learned:(Board *)b at:(CGFloat)y width:(CGFloat)w {   // what the networks have learned, in the terms of their own errors
    enum { LINE = 30 }; NSMutableArray *rows = [NSMutableArray array];
    NSString *(^taken)(double) = ^(double share) { return share > 0 ? [NSString stringWithFormat:@"%.0f%% 반영", share * 100] : @"아직 반영 안 함"; };
    if (net.own) [rows addObject:@[ @"레이팅 대비 실제 활약", [NSString stringWithFormat:@"이 세이브 %d건 (%d시즌) · 다른 세이브 %d건", net.own, net.seasons, net.other], net.plain > 0 ? [NSString stringWithFormat:@"%.2f → %.2f", net.plain, net.taught] : @"–", net.busy ? @"학습 중" : net.plain > 0 ? taken(net.share) : @"기록이 더 필요해요" ]];
    if (net.own && net.plain > 0) [rows addObject:@[ @"부상으로 빠지는 기간", @"부상 이력·부상 성향·나이·체력", net.well_plain > 0 ? [NSString stringWithFormat:@"시즌의 %.1f%% → %.1f%%", net.well_plain * 100, net.well_taught * 100] : @"–", net.busy ? @"학습 중" : taken(net.well_share) ]];
    if (net.grown) [rows addObject:@[ @"선수의 성장과 노화", [NSString stringWithFormat:@"이 세이브 %d건 · 다른 세이브 %d건", net.growth.own, net.growth.other], net.growth.own ? [NSString stringWithFormat:@"%.2f → %.2f", net.growth.plain, net.growth.taught] : @"–", taken(net.growth.share) ]];
    const SteerReport *sr = &net.steer; if (sr->clubs) [rows addObject:@[ @"구단 운영 (올해와 앞날의 비중)", [NSString stringWithFormat:@"구단 시즌 %d건 (%d시즌)%@", sr->clubs, sr->seasons, sr->asked && sr->ready ? [NSString stringWithFormat:@" · 비중 %.1f/%.1f/%.1f/%.1f/%.1f", sr->weight[0], sr->weight[1], sr->weight[2], sr->weight[3], sr->weight[4]] : @""], sr->ready ? [NSString stringWithFormat:@"승률 %.3f → %.3f", sr->plain, sr->taught] : @"–", sr->ready ? @"반영" : @"기록 모으는 중" ]];
    if (!rows.count) [rows addObject:@[ @"아직 배운 기록이 없어요", @"한 시즌이 끝나면 선수들의 성적을 모아 배우기 시작해요", @"–", @"–" ]];
    CGFloat h = 46 + 30 + LINE * rows.count + 12; [b panel:NSMakeRect(0, y, w, h) title:@"🧠 신경망 학습 현황" note:@"시즌이 끝날 때마다 다시 배워 계약·FA·트레이드 평가에 써요"];
    [b table:@[ @[ @"배우는 것", @200 ], @[ @"배운 기록", @330 ], @[ @"처음 보는 선수의 오차", @220 ], @[ @"평가에", @140 ] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:LINE mine:nil]; y += h;
    if (net.share > 0) {   // each kind of data has to earn its place
        static const struct { int bit; __unsafe_unretained NSString *name; } kind[] = { { PLAY_USES_RATED, @"세부 능력치" }, { PLAY_USES_SIDES, @"좌우 상대·구종" }, { PLAY_USES_BODY, @"체격·성격·계약" }, { PLAY_USES_DID, @"지난 시즌 타구·투구" }, { PLAY_USES_ROUND, @"홈구장·팀 수비" }, { PLAY_USES_MISSED, @"부상 이력" } };
        NSMutableArray *in = [NSMutableArray array], *out = [NSMutableArray array]; for (unsigned i = 0; i < sizeof kind / sizeof *kind; i++) [net.uses & kind[i].bit ? in : out addObject:kind[i].name];
        NSString *t = [NSString stringWithFormat:@"활약 예측에 쓰는 정보: %@%@", [in componentsJoinedByString:@", "], out.count ? [NSString stringWithFormat:@"  ·  아직 도움이 안 돼 빼 둔 정보: %@", [out componentsJoinedByString:@", "]] : @""];
        y += 8; [b banner:NSMakeRect(0, y, w, 34) color:C_SELECT parts:@[ t ]]; y += 34;
    }
    if (!net.nyears) return y;
    NSMutableArray *years = [NSMutableArray array]; for (int i = net.nyears - 1; i >= 0; i--) { const PlayYear *q = &net.years[i]; double gain = q->plain > 0 ? 100 * (1 - q->taught / q->plain) : 0; [years addObject:@[ [NSString stringWithFormat:@"%d", q->season], [NSString stringWithFormat:@"%d명", q->players], [NSString stringWithFormat:@"%.2f", q->plain], [NSString stringWithFormat:@"%.2f", q->taught], @[ @"text", fabs(gain) < .05 ? @"차이 없음" : [NSString stringWithFormat:@"%.1f%% %@", fabs(gain), gain > 0 ? @"더 정확" : @"덜 정확"], gain > .05 ? N_GOOD : gain < -.05 ? N_BAD : C_MUTED, @YES ] ]]; }
    y += 12; h = 46 + 30 + LINE * years.count + 12; [b panel:NSMakeRect(0, y, w, h) title:@"시즌별 예측 성적" note:@"그 시즌 전까지 배운 것만으로 활약을 맞혀 본 오차 · 낮을수록 정확"];
    [b table:@[ @[ @"시즌", @120 ], @[ @"선수", @120 ], @[ @"레이팅만", @160 ], @[ @"신경망", @160 ], @[ @"차이", @200 ] ] rows:years at:NSMakePoint(12, y + 42) width:w - 24 line:LINE mine:nil]; return y + h;
}
- (CGFloat)paint:(Board *)b width:(CGFloat)w {
    if (!save) return empty_sheet(b, w, @"세이브를");
    __weak RunSheet *me = self; bool on = run.state == RUN_PLAYING, any = run.state != RUN_IDLE; enum { GAP = 12, LINE = 30 }; CGFloat y = 0;
    NSString *head = on ? [NSString stringWithFormat:@"⏩ 진행 중 · %@", day_of(run.day)] : run.state == RUN_STOPPED ? [NSString stringWithFormat:@"⏸ %@에 멈췄어요", day_of(run.day)] : @"버튼 하나로 시즌과 스토브리그를 계속 진행해요";
    CGFloat x = 14 + (on ? [self stopIn:b] : [b pill:any ? @"▶ 이어서 진행" : @"▶ 자동 진행 시작" at:NSMakePoint(0, 2) on:YES tap:^{ [me ask]; }]);
    text(head, NSMakeRect(x, 6, w - x, 20), 14, NSFontWeightBold, on ? C_SELECT : C_INK, NSTextAlignmentLeft); y = 40;
    NSString *line = said && (on || !any || run.state == RUN_IDLE) ? said : run.state != RUN_PLAYING && run.why[0] ? S(run.why) : nil; if (said && !on && any) line = [NSString stringWithFormat:@"%@\n%@", said, line ?: @""];
    if (line.length) { NSDictionary *at = @{ NSFontAttributeName: [NSFont systemFontOfSize:12.5], NSForegroundColorAttributeName: C_INK }; CGFloat h = ceil([line boundingRectWithSize:NSMakeSize(w - 28, 400) options:NSStringDrawingUsesLineFragmentOrigin attributes:at].size.height);
        [b banner:NSMakeRect(0, y, w, h + 20) color:C_SELECT parts:@[ @"" ]]; [line drawWithRect:NSMakeRect(14, y + 10, w - 28, h) options:NSStringDrawingUsesLineFragmentOrigin attributes:at]; y += h + 20 + GAP; }
    if (!any) {
        [b panel:NSMakeRect(0, y, w, 46 + 8 * LINE + 30) title:@"진행하면서 하는 일" note:@"자동 처리 설정이 꺼져 있어도 진행하는 동안에는 켜져요"]; bool mlb = self.editor.leagueEditor == LEAGUE_EDITOR_MLB;
        NSArray *rows = @[ @[ @"부상자 등록·콜업·복귀", @"매일" ], @[ @"타순·뎁스 차트·투수진", @"매주, 1군 명단이 바뀐 날" ], @[ @"산하 승격·강등", @"매달" ], @[ @"육성 포커스", @"매달" ], @[ @"들어온 트레이드 제안", mlb ? @"자동 판단" : @"모두 거절" ], @[ @"드래프트", mlb ? @"에디터가 지명" : @"게임 AI가 지명" ], @[ mlb ? @"재계약·연봉조정·옵션·퀄리파잉 오퍼·FA 영입" : @"재계약·연봉조정·외국인 선수 계약", @"오프시즌부터 개막 전까지 매주" ], @[ @"방출·먼저 거는 트레이드", @"하지 않아요" ] ];
        [b table:@[ @[ @"일", @300 ], @[ @"언제", @300 ] ] rows:rows at:NSMakePoint(12, y + 40) width:w - 24 line:LINE mine:nil]; return [self learned:b at:y + 46 + 8 * LINE + 30 + GAP width:w];
    }
    CGFloat cw = (w - 3 * GAP) / 4; int g = run.w + run.l; NSString *place = run.place ? [NSString stringWithFormat:@"지구 %d위", run.place] : phase_name(run.phase);
    [b card:NSMakeRect(0, y, cw, 70) title:@"성적" value:[NSString stringWithFormat:@"%d승 %d패", run.w, run.l] color:nil note:run.champion ? @"🏆 우승" : g ? [NSString stringWithFormat:@"%@ · 승률 %.3f", place, (double)run.w / g] : place];
    [b card:NSMakeRect(cw + GAP, y, cw, 70) title:@"진행" value:[NSString stringWithFormat:@"%d일", run.days] color:nil note:[NSString stringWithFormat:@"%@부터 · %d분 %d초", [NSString stringWithFormat:@"%d월 %d일", run.from[1], run.from[2]], (int)run.seconds / 60, (int)run.seconds % 60]];
    [b card:NSMakeRect(2 * (cw + GAP), y, cw, 70) title:@"부상" value:[NSString stringWithFormat:@"등록 %d명", run.hurt] color:nil note:[NSString stringWithFormat:@"콜업 %d명 · 복귀 %d명", run.called, run.back]];
    [b card:NSMakeRect(3 * (cw + GAP), y, cw, 70) title:@"에디터가 한 일" value:[NSString stringWithFormat:@"승격·강등 %d명", run.moves] color:nil note:[NSString stringWithFormat:@"타순·투수진 %d번 · 트레이드 %d건 · 게임 AI %d일", run.lineups, run.trades, run.handed]]; y += 70 + GAP;
    if (run.offered || run.nyears) {
        NSMutableArray *parts = [NSMutableArray arrayWithObject:run.offered ? [NSString stringWithFormat:@"계약: 제안 %d번 · 재계약 %d명 · 영입 %d명 · 놓침 %d명 · 맺은 계약 총액 %@", run.offered, run.kept, run.joined, run.lost, S(money_text((double)run.spent, 1))] : @"계약: 아직 제안이 없어요"];
        [b banner:NSMakeRect(0, y, w, 34) color:C_SELECT parts:parts]; y += 34 + GAP;
    }
    if (run.nyears) {
        NSMutableArray *past = [NSMutableArray array]; for (int i = run.nyears - 1; i >= 0; i--) { const SeasonYear *s = &run.years[i]; [past addObject:@[ [NSString stringWithFormat:@"%d", s->year], [NSString stringWithFormat:@"%d승 %d패", s->w, s->l], s->place ? [NSString stringWithFormat:@"%d위", s->place] : @"–", s->champion ? @"🏆 우승" : @"" ]]; }
        CGFloat h = 46 + 30 + LINE * past.count + 12; [b panel:NSMakeRect(0, y, w, h) title:@"자동으로 치른 시즌" note:@"진행을 시작한 날부터의 성적"]; [b table:@[ @[ @"시즌", @120 ], @[ @"성적", @200 ], @[ @"순위", @120 ], @[ @"포스트시즌", @300 ] ] rows:past at:NSMakePoint(12, y + 42) width:w - 24 line:LINE mine:nil]; y += h + GAP;
    }
    y = [self learned:b at:y width:w] + GAP;
    x = [b pill:@"전체" at:NSMakePoint(0, y) on:only < 0 tap:^{ [me show:-1]; }] + 6;
    for (int o = 0; o < KINDS; o++) { int k = kind_order[o], c = 0; for (int i = 0; i < n; i++) c += ev[i].kind == k; if (c) x += [b pill:[NSString stringWithFormat:@"%@ %d", kind_name[k], c] at:NSMakePoint(x, y) on:only == k tap:^{ [me show:k]; }] + 6; } y += 36;
    NSMutableArray *rows = [NSMutableArray array]; int left = 0;   // the latest first
    for (int i = n - 1; i >= 0; i--) { if (only >= 0 && ev[i].kind != only) continue; if (rows.count >= SHOWN) { left++; continue; } [rows addObject:@[ [NSString stringWithFormat:@"%d-%02d-%02d", ev[i].year, ev[i].month, ev[i].day], @[ @"tag", kind_name[ev[i].kind], ev[i].kind == EV_HURT ? N_BAD : ev[i].kind == EV_HANDED ? N_POT : C_SELECT ], S(ev[i].text) ]]; }
    CGFloat h = 46 + 30 + LINE * MAX((CGFloat)rows.count, 1) + 12; [b panel:NSMakeRect(0, y, w, h) title:@"그동안 있었던 일" note:left ? [NSString stringWithFormat:@"최근 %d건 · 앞의 %d건은 종류를 골라 보세요", SHOWN, left] : @"최근 순"];
    if (rows.count) [b table:@[ @[ @"날짜", @90 ], @[ @"구분", @90 ], @[ @"내용", @680 ] ] rows:rows at:NSMakePoint(12, y + 42) width:w - 24 line:LINE mine:nil]; else text(@"아직 기록이 없어요.", NSMakeRect(14, y + 50, w - 28, 18), 12, NSFontWeightRegular, C_MUTED, NSTextAlignmentLeft);
    return y + h;
}
@end
