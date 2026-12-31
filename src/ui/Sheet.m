#import "Sheet.h"
#import "Shell.h"
@implementation SheetPage
- (CGFloat)paint:(Board *)b width:(CGFloat)w { return 0; }
- (void)load {}
- (void)preview:(const ListRow *)r count:(int)n clubs:(const ClubLine *)c count:(int)nc {}
- (void)changed { [self.board changed]; }
@end
CGFloat empty_sheet(Board *b, CGFloat w, NSString *what) { [b panel:NSMakeRect(0, 0, w, 48) title:[what stringByAppendingString:@" 읽지 못했어요. 세이브를 열고 새로고침해 주세요."] note:nil]; return 48; }
NSString *spot_name(int s) { return s > 10 ? s == 11 ? @"SP" : @"RP" : spot_short(s, 0); }
@implementation Editor (Sheets)
- (void)buildSheets {
    NSDictionary<NSString *, Class> *all = @{ @"재정": MoneySheet.class, @"전력 지도": OutlookSheet.class, @"국내 FA": HomeMarketSheet.class, @"외인 FA": AwayMarketSheet.class, @"대체 외인": StandInSheet.class, @"TCR 예측": TcrSheet.class, @"리그 규칙": RulesSheet.class, @"클럽하우스": RoomSheet.class, @"저점·고점": LuckSheet.class, @"선수 찾기": FinderSheet.class, @"트레이드 계산기": DealSheet.class, @"트레이드 찾기": IdeaSheet.class, @"매치업": SeriesSheet.class, @"시즌 결산": RecapSheet.class, @"시즌 진행": RunSheet.class };
    NSMutableDictionary *made = [NSMutableDictionary dictionary];
    for (int i = 0; i < page_def_count; i++) { NSString *page = page_defs[i].page; if (!all[page] || !page_open(self.leagueEditor, i)) continue; SheetPage *s = made[page] = [all[page] new]; s.editor = self; __weak SheetPage *w = s; s.board = [Board boardIn:[self flexTab:page] paint:^CGFloat(Board *b, CGFloat x) { return [w paint:b width:x]; }]; }
    self.sheets = made;
}
- (void)sheetPreview:(const void *)r count:(int)n clubs:(const void *)c count:(int)nc { for (SheetPage *s in self.sheets.allValues) { [s preview:r count:n clubs:c count:nc]; [s changed]; } }
@end
