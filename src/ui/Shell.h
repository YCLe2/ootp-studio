// The editor window around the pages: top bar, team card and page groups on the left, the group's pages above, summary cards.
#pragma once
#import "Draw.h"
#include "club.h"
// One page of the editor. Every page has one way in: its group in the side menu, then its tab.
typedef enum { IN_ANY, IN_MLB, IN_MAJORS, IN_KBO, NOT_KBO } PageLeague;   // MAJORS: MLB and the KBO
typedef struct { NSString *__unsafe_unretained group, *page, *title, *about, *badge; PageLeague where; } PageDef;
extern const PageDef page_defs[]; extern const int page_def_count;
bool page_open(LeagueEditor league, int page);
NSString *page_title(LeagueEditor league, int page);
NSString *roster_list_name(void);  // "40인 명단" in the majors: as many as the league protects
extern LeagueRules shell_rules, shell_rules_before;   // my league's, as last read (season 0: not read), and the season before's
uint64_t shell_pages(LeagueEditor league);            // a bit for each page that is open under these rules
NSString *top_league(void);         // what the pages call the league I play in: "KBO" in a KBO save, else "MLB"
enum { SIDE = 184, BAR_H = 66, TABS_H = 38, ABOUT_H = 22, STRIP_H = 82 };   // the pages keep the room they had

@interface TabRow : NSView   // a row of pill tabs
@property(nonatomic, copy) NSArray<NSArray<NSString *> *> *items;   // title, badge ("" none, "HOT", a count)
@property(nonatomic) NSInteger selected;
@property(nonatomic) BOOL lower;                 // the pages of a group: flat, the open one underlined
@property(nonatomic, copy) NSIndexSet *picked;   // set: a row of switches, these are on
@property(nonatomic, copy) void (^onPick)(NSInteger i);
@end
@interface CardStrip : NSView   // summary cards
@property(nonatomic, copy) NSArray<NSArray *> *cards;               // title, value, caption, colour of the value
@end
@interface TopBar : NSView
@property(nonatomic, copy) NSString *heading, *line;
@property(nonatomic, copy) NSArray<NSArray *> *chips;               // text, colour, filled (NSNumber): right to left before `room`
@property(nonatomic) CGFloat room;                                  // width kept for the buttons on the right
@property(nonatomic, copy) void (^onChip)(NSInteger i);
@end
@interface Canvas : NSView   // the window's root: paints the page colour and the panel behind the tabs
@property(nonatomic) NSRect panel;
@end
@interface SideMenu : NSView
@property(nonatomic, copy) NSString *abbr, *team, *record;
@property(nonatomic, strong) NSImage *logo;
@property(nonatomic, copy) NSArray<NSArray<NSString *> *> *items;   // title, icon, what onPick gets, what is in it
@property(nonatomic, copy) NSString *current;                       // group shown
@property(nonatomic, copy) void (^onPick)(NSString *item);
@end

@interface Editor (Shell)
- (void)buildShellIn:(NSView *)root;
- (void)layoutShell:(NSSize)size;      // canvas size
- (void)refreshShell;                  // top bar, team card, summary cards from the running game
- (void)watchRun;                      // once a second: the top bar's stop button while the seasons play themselves
- (void)syncTabs;                      // the tab rows follow the selected page
- (void)openPage:(NSString *)page;
- (void)restoreLayout;
- (void)nameTheme;                     // after the theme changed
- (NSView *)flexTab:(NSString *)page;   // a page whose children follow its size by their autoresizing masks
- (void)showClubs:(const ClubLine *)c count:(int)n park:(NSString *)park seats:(int)seats;
@end
