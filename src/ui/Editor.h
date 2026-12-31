#pragma once
#import <Cocoa/Cocoa.h>
#include "rules.h"
#include "finance/dollars.h"
#include "features.h"
#include "core.h"
#include "game.h"
#include "lookup.h"
#include "tabutil.h"
#include "roster.h"
#include "store.h"
#include "ui.h"
#include "roles.h"
#include "trade.h"
#include "asks.h"
#include "stove.h"
#include "record.h"
#import "Controls.h"
@interface Table : NSObject <NSTableViewDataSource, NSTableViewDelegate>
+ (instancetype)tableIn:(NSView *)v frame:(NSRect)r columns:(NSArray<NSArray *> *)cols;
@property(nonatomic, strong) NSTableView *view;
@property(nonatomic, strong) NSScrollView *scroll;
@property(nonatomic, strong) NSArray<NSArray<NSString *> *> *rows;
@property(nonatomic, strong) NSArray *tags; // parallel to rows
@property(nonatomic, copy) void (^onSelect)(NSInteger row);
@property(nonatomic, strong) NSArray<NSNumber *> *ids;           // parallel to rows: player ids (0 none). His name shows the hover card and opens the profile
@property(nonatomic, copy) void (^onName)(NSInteger row);       // a click on the first column of a table without ids (index in rows)
@property(nonatomic) NSInteger nameColumn;                       // the column with the name, 0 unless set
@property(nonatomic, strong) NSArray<NSArray<NSArray *> *> *marks;   // parallel to rows: small tags after the name, [text, colour]
@property(nonatomic, strong) NSSet<NSNumber *> *badges, *labels; // columns drawn as rating badges ("62/58") or as a coloured tag
@property(nonatomic, strong) NSArray<NSDictionary<NSNumber *, NSColor *> *> *colors; // parallel to rows: column -> colour
@property(nonatomic, strong) NSArray<NSNumber *> *order;   // shown row -> index in rows (a header click sorts the view only)
@property(nonatomic, copy) NSString *empty;                     // said in place of rows
@property(nonatomic, strong) NSArray<NSNumber *> *widths;        // of the columns as built
@property(nonatomic) BOOL sideways;                             // scrolls sideways when the columns do not fit
@property(nonatomic) BOOL wraps;                                // long text goes on to more lines in taller rows, and the columns share the width of the table
- (NSInteger)selectedIndex;              // index in rows of the selected line, -1 for none
- (void)selectIndex:(NSInteger)i;        // select (and show) the line of rows[i]
- (void)resort;
- (NSInteger)dataRow:(NSInteger)shown;
- (void)setRows:(NSArray<NSArray<NSString *> *> *)rows;
- (void)tableView:(NSTableView *)tv sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)old;
- (id)selectedTag;
- (int)playerAt:(NSInteger)i;             // id of rows[i], 0 none
@end
void rebuild_frame(NSView *v, NSRect f);   // moves a view of a fixed-size page for good: later resizes start from there
@interface RuleEditor : NSObject
+ (instancetype)editorIn:(NSView *)v top:(CGFloat)y width:(CGFloat)w;
@property(nonatomic, strong) NSButton *enabled, *noDrop, *noPot, *def, *run, *injury, *raise, *all;
@property(nonatomic, strong) NSPopUpButton *from, *to, *gain, *cut;
- (NSArray<NSButton *> *)options;
- (void)addSelectAllAt:(NSRect)r in:(NSView *)v;
- (void)allChanged:(id)s;
- (void)optionChanged:(id)s;
- (void)syncAll;
- (void)changed:(id)s;
- (void)refreshEnabled;
- (void)set:(GrowthRule)r;
- (GrowthRule)get;
@end
@class TopBar, SideMenu, TabRow, CardStrip, PlayerList, HubPages, ComparePage, ReportPage, LeaguePages, SheetPage;
@interface Editor : NSObject <NSWindowDelegate, NSTabViewDelegate, NSSearchFieldDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSTabView *tabs;
// the frame around the pages (Shell.m)
@property(nonatomic, strong) TopBar *bar;
@property(nonatomic, strong) SideMenu *side;
@property(nonatomic, strong) TabRow *pageTabs;
@property(nonatomic, strong) CardStrip *strip;
@property(nonatomic, strong) NSTextField *about;
@property(nonatomic, strong) NSButton *themeButton;
@property(nonatomic, copy) NSArray<NSButton *> *barButtons;   // right to left
@property(nonatomic, strong) NSPopUpButton *seasonMenu, *scaleMenu, *sizeMenu;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *lastPages;   // group -> page last shown
@property(nonatomic) int movesCount, seasonGames;
- (void)zoomBy:(CGFloat)k;              // text size: everything is drawn k times as large
@property(nonatomic) BOOL ready;   // built: page changes refresh from now on
// list, league, comparison and finance pages
@property(nonatomic, strong) NSDictionary<NSString *, PlayerList *> *lists;            // page -> list
@property(nonatomic, strong) ComparePage *compare;
@property(nonatomic, strong) ReportPage *report;
@property(nonatomic, strong) LeaguePages *league;
@property(nonatomic, copy) NSDictionary<NSString *, SheetPage *> *sheets;             // page -> drawn sheet (Sheet.h)
@property(nonatomic, strong) HubPages *hub;
@property(nonatomic, strong) Table *news;
@property(nonatomic) LeagueEditor leagueEditor;
@property(nonatomic) uint64_t openPages;
@property(nonatomic) const void *saveDb;
@property(nonatomic) int saveTeam;
@property(nonatomic, copy) NSString *saveName;
// status
@property(nonatomic, strong) NSTextField *context, *contextTitle, *features, *features2, *stats;
@property(nonatomic, strong) NSSwitch *unlock;
// players
@property(nonatomic, strong) NSSearchField *search;
@property(nonatomic, strong) Choice *scope;
@property(nonatomic, strong) Table *players;
@property(nonatomic, strong) NSTextField *playerTitle, *playerInfo;
@property(nonatomic, strong) RuleEditor *playerRule;
@property(nonatomic, strong) NSPopUpButton *devAge, *devSpeed, *agingAge;
@property(nonatomic, strong) NSButton *savePlayer, *removePlayer, *historyButton;
@property(nonatomic) PlayerRow selected, historyPlayer;
@property(nonatomic, strong) NSTextField *playerCount;
@property(nonatomic, strong) NSSearchField *historySearch;
@property(nonatomic, strong) Choice *historyScope;
@property(nonatomic, strong) Table *historyPlayers;
// team
@property(nonatomic, strong) NSTextField *teamTitle;
@property(nonatomic, strong) RuleEditor *teamRule;
// contracts
@property(nonatomic, strong) NSSwitch *fa, *arb, *demotion, *lab, *waiver, *draftAuto, *iafaSwitch, *ilAuto, *focusAuto;
@property(nonatomic, strong) NSTextField *contractNote;
// history
@property(nonatomic, strong) NSTextField *historyTitle, *historySummary;
@property(nonatomic, strong) Table *history;
// roles
@property(nonatomic, strong) Table *roleTable, *teamPlanTable, *campTable, *labTable, *gapTable, *homeTable;
@property(nonatomic, strong) NSTextField *homeNote;
@property(nonatomic, strong) Choice *rosterView;
@property(nonatomic, strong) NSArray<Table *> *rosterTables;   // control, Rule 5, next FA, deadline buys
@property(nonatomic, strong) NSTextField *rosterNote;
@property(nonatomic, strong) NSButton *rosterProtect;
@property(nonatomic, strong) NSTextField *gapNote, *gapDetail;
@property(nonatomic, strong) NSTextField *campNote, *labTitle;
@property(nonatomic, strong) NSTextView *campDetail;
@property(nonatomic, copy) NSString *campSave;
@property(nonatomic, strong) NSTextField *roleTitle, *roleDetail, *planTitle, *planLock, *planWhy, *roleResult, *planResult;
@property(nonatomic, strong) NSMutableData *roleRecs;
@property(nonatomic) int roleCount;
@property(nonatomic, strong) NSPopUpButton *lockPopup, *spotPopup;
@property(nonatomic, strong) NSTextField *lockLabel, *spotLabel;
@property(nonatomic) TeamPlan plan;
@property(nonatomic, strong) NSSwitch *tradeAuto;
@property(nonatomic, strong) NSTextField *protName, *protNote, *tradeVersion;
@property(nonatomic, strong) NSButton *tradeResume;
@property(nonatomic, strong) NSButton *tradeClose;
@property(nonatomic, strong) Table *protTable;
@property(nonatomic, strong) NSTextField *tradeStance, *tradeNote, *tradeTitle;
@property(nonatomic, strong) NSTextView *tradeDetail;
@property(nonatomic, strong) Table *tradeLog;
@property(nonatomic, strong) NSArray *tradeRecs;
@property(nonatomic, strong) NSTextField *tradeBacktest;
// stove league
@property(nonatomic, strong) NSTextField *stoveNote, *stoveTitle;
@property(nonatomic, copy) NSString *stoveSummary;
@property(nonatomic, strong) NSArray<NSTextField *> *stoveCards;   // value and caption of each summary card
@property(nonatomic, strong) NSTextView *stoveDetail;
@property(nonatomic, strong) NSButton *forecastButton;
@property(nonatomic) BOOL showingForecast;
@property(nonatomic, strong) Choice *stoveSeg;
@property(nonatomic, strong) Table *stoveIn, *stoveNeed, *stoveFA, *stoveIafa;
@property(nonatomic, strong) NSMutableData *stoveData, *iafaData;
@property(nonatomic) NSUInteger compareGeneration;
@property(nonatomic,strong) NSData *compareInput;
@property(nonatomic,copy) NSString *compareText;
@property(nonatomic) BOOL stoveReady, iafaReady, stoveBusy, projectionPending, comparePending, comparingAdditions;
@property(nonatomic) uint64_t stoveRevision, marketRevision;
@property(nonatomic) NSInteger pollCount;
@property(nonatomic, strong) NSButton *haltButton;
@property(nonatomic, strong) NSPopUpButton *stoveStance;
- (instancetype)initWithLeague:(LeagueEditor)league db:(const void *)db team:(int)team save:(NSString *)save;
- (void)windowDidResize:(NSNotification *)n;
- (NSView *)tab:(NSString *)title;
- (void)tabView:(NSTabView *)tv didSelectTabViewItem:(NSTabViewItem *)item;
- (void)refreshTab;
- (void)refreshPage:(NSString *)t;
- (void)show:(NSString *)tab;
@end
NSFont *font(CGFloat s);
NSFont *boldf(CGFloat s);
NSTextField *label(NSView *v, NSString *text, NSRect r, NSFont *f, NSColor *c);
NSTextField *note(NSView *v, NSString *text, NSRect r);
NSTextField *heading(NSView *v, NSString *text, NSRect r);
NSButton *check(NSView *v, NSString *title, NSRect r, id target, SEL action);
NSButton *button(NSView *v, NSString *title, NSRect r, id target, SEL action);
NSPopUpButton *popup(NSView *v, NSArray<NSString *> *items, NSRect r, id target, SEL action);
NSView *box(NSView *v, NSRect r);
NSView *tall_box(NSView *v, NSRect r);   // a card that takes the height the page has, as the tables do
NSButton *primary(NSButton *b);
NSSwitch *toggle(NSView *v, NSRect r, id target, SEL action);
NSString *S(const char *s);
void profile_show(NSArray<NSNumber *> *ids, NSInteger at);   // the profile window on ids[at]; arrows walk the list
bool profile_close(NSWindow *w);   // esc: false when it is not the profile window
NSWindow *profile_preview(int tab, int second, bool pitcher);
NSArray<NSString *> *age_items(int from, int to);
int rating_kind(int group);
NSColor *kind_color(int kind);
NSString *position_name(int pos);
NSArray<NSValue *> *collect_players(Scope scope, NSString *query, NSSet<NSNumber *> *include_ids);
NSString *team_short(int team);
NSString *team_label(int team);
NSString *money_m(long long v);
enum { CAMP_SLOTS = 8, CAMP_MAX = 200, LAB_MAX = 60 };

@interface Editor (Status)
- (void)buildStatus;
- (void)refreshStatus;
- (void)globalChanged:(id)s;
@end

@interface Editor (Players)
- (void)buildPlayers;
- (void)setPlayerEditing:(BOOL)on;
- (void)scopeChanged:(id)s;
- (void)controlTextDidChange:(NSNotification *)n;
- (void)reloadPlayers;
- (void)selectPlayer;
- (BOOL)checkSave;
- (void)savePlayerSetting:(id)s;
- (void)removePlayerSetting:(id)s;
- (void)showHistory:(id)s;
@end

@interface Editor (Team)
- (void)buildTeam;
- (void)refreshTeam;
- (void)saveTeam:(id)s;
- (void)removeTeam:(id)s;
@end

@interface Editor (Contracts)
- (void)buildContracts;
- (void)refreshContracts;
- (void)contractChanged:(id)s;
@end

@interface Editor (History)
- (void)buildHistory;
- (void)reloadHistoryPlayers;
- (void)reloadHistory;
@end

@interface Editor (Roles)
- (void)buildRoles;
- (RoleRec *)recs;
- (void)refreshRoles;
- (void)showRole:(NSInteger)row;
- (void)showPlanWhy:(NSInteger)row;
- (void)changeLock:(id)s;
- (void)changeSpot:(id)s;
- (void)applyClub:(id)s;
- (void)reanalyzeRoles:(id)s;
- (void)applyRolePlayers:(id)s;
- (void)applyRoleTeam:(id)s;
@end

@interface Editor (StovePreview)
- (void)stovePreview;   // made-up rows for the preflight snapshot
@end

@interface Editor (Trade)
- (void)buildTrades;
- (void)refreshTrades;
- (void)showDecisions:(NSArray *)recs;
- (void)tradePreview;
- (void)closeTrade:(id)s;
- (void)layoutDecisions:(BOOL)card;
- (void)showTrade:(NSInteger)row;
- (void)tradeChanged:(id)sender;
- (void)tradeResume:(id)sender;
- (void)protAdd:(id)sender;
- (void)protRemove:(id)sender;
@end

@interface Editor (Depth)
- (void)buildStopgap;
- (void)refreshStopgap:(id)s;
- (void)showStopgap:(NSInteger)row;
- (void)buildHome;
- (void)refreshHome:(id)s;
@end

@interface Editor (Roster)
- (void)buildRoster;
- (void)rosterProtect:(id)s;
- (void)refreshRoster:(id)s;
@end

@interface Editor (Camp)
- (void)buildCamp;
- (void)reanalyzeCamp:(id)s;
- (void)refreshCamp:(BOOL)force;
- (void)showCamp:(NSInteger)row;
- (void)showLab:(int)slots;
@end

@interface Editor (Additions)
- (void)compareAdditions:(id)sender;
@end

@interface Editor (Stove)
- (void)changeStoveStance:(NSPopUpButton *)sender;
- (void)buildStove;
- (StoveReport *)stove;
- (void)stoveSegChanged:(id)sender;
- (IafaReport *)iafa;
- (void)analyzeIafa;
- (void)showIafa;
- (void)clearStove;
- (BOOL)stoveChanged;

- (void)showProjection:(id)sender;
- (void)setForecastLayout:(BOOL)expanded;
- (void)saveProjection:(id)sender;
- (void)refreshStove;
- (void)pollStove;
- (void)analyzeStove:(id)sender;
- (void)buildStoveReport;
- (void)showStove:(NSInteger)row;
@end
// the card shown while the mouse rests on a player's name (Hover.m)
void hover_wait(int player, NSRect name, NSWindow *window);   // the mouse is over his name (screen rectangle); 0: over no name
void hover_close(void);
NSView *hover_preview(bool pitcher, int tab);                 // the made-up player, for the preflight snapshot
void profile_photo_ready(int player);                        // the large photo of him is on disk now
void hover_photo_ready(int player);
@interface Editor (Lists)
- (void)buildLists;
- (void)refreshList:(NSString *)page;
- (void)focusSearch;
- (void)listPreview;
@end
@interface Editor (League)
- (void)buildLeague;
- (void)refreshLeague:(NSString *)page;
@end
@interface Editor (Compare)
- (void)buildCompare;
- (void)refreshCompare:(NSString *)page;
- (void)comparePlayer:(int)id;     // add him and show the page
- (void)reportPlayer:(int)id;
- (void)comparePreview;
@end
@interface Editor (Sheets)
- (void)buildSheets;
- (void)sheetPreview:(const void *)rows count:(int)n clubs:(const void *)clubs count:(int)nc;   // ListRow, ClubLine: for the preflight snapshot
@end
@interface Editor (News)
- (void)buildNews;
- (void)refreshNews;
@end
NSString *profile_scale_name(void);                      // the league 20-80 is measured against
void profile_scale_fill(NSPopUpButton *menu);            // the same choices as the top bar's, the one in use selected
void profile_scale_pick(NSInteger i);                    // measure against choice i everywhere
@interface Editor (Hub)
- (void)buildHub;
- (void)refreshHub:(NSString *)page;
- (void)hubPreview:(const void *)rows count:(int)n clubs:(const void *)clubs count:(int)nc;   // ListRow, ClubLine: for the preflight snapshot
@end
