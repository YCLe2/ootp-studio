// A page that is one drawn sheet (Board.h) with its own state. A page: its name in page_defs and a class; Editor (Sheets) opens, loads and previews them all.
#pragma once
#import "Board.h"
#include "club.h"
@interface SheetPage : NSObject
@property(nonatomic, weak) Editor *editor;
@property(nonatomic, strong) Board *board;
- (CGFloat)paint:(Board *)b width:(CGFloat)w;     // returns the height
- (void)load;                                     // read again from the running game
- (void)preview:(const ListRow *)r count:(int)n clubs:(const ClubLine *)c count:(int)nc;   // made-up players for the preflight snapshot
- (void)changed;
@end
@interface MoneySheet : SheetPage @end      // Money.m: payroll and luxury tax for five seasons
@interface OutlookSheet : SheetPage @end    // Money.m: who plays where in five seasons, and who comes to market
@interface RoomSheet : SheetPage @end       // Room.m: morale and personalities
@interface LuckSheet : SheetPage @end       // Market.m: results against ratings
@interface FinderSheet : SheetPage @end     // Market.m: players by where they stand in the league
#include "asks.h"
@interface DealSheet : SheetPage            // Deal.m: a trade put together by hand
- (void)take:(Deal)d;                       // this one, weighed at once
@end
@interface IdeaSheet : SheetPage @end       // Ideas.m: the best trades to propose, and making one
@interface SeriesSheet : SheetPage @end     // Season.m: my club against another in a series
@interface RecapSheet : SheetPage @end      // Season.m: the season so far, or as it ended
@interface FaSheet : SheetPage @end         // Fa.m: free agents ranked for my club, in two pages:
@interface HomeMarketSheet : FaSheet @end   // the free agents a KBO club may sign as its own countrymen
@interface AwayMarketSheet : FaSheet @end   // foreigners who would come to the KBO
@interface StandInSheet : SheetPage @end    // Fa.m: foreigners to use while one of mine is on the injured list for long
@interface RunSheet : SheetPage             // Run.m: my season played by one button
- (void)poll;                               // once a second while the page is open
@end
@interface RulesSheet : SheetPage @end      // Rules.m: the league's rules this season, and what changed from the last
@interface TcrSheet : SheetPage @end        // Fa.m: how my men's ratings should move
CGFloat empty_sheet(Board *b, CGFloat w, NSString *what);     // nothing read yet
NSString *spot_name(int spot);                                // 2-10 by position, 11 SP, 12 RP
