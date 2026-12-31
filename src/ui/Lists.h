// One list of players with its filters: the club's roster, prospects, farm, free agents and so on (Lists.m).
#pragma once
#import "Shell.h"
#include "evaluation/listfilter.h"
@interface PlayerList : NSObject <NSSearchFieldDelegate>
- (instancetype)initIn:(NSView *)v kind:(ListKind)kind editor:(Editor *)e;
@property(nonatomic, strong) Table *table;
@property(nonatomic, strong) NSSearchField *search;
- (void)searchEverybody;
- (void)reload;                                             // read the players again
- (void)use:(const ListRow *)rows count:(int)n total:(int)total games:(int)games;
@end
NSArray<NSNumber *> *list_names(const ListRow *r, int n, NSString *query, int cap);   // indexes whose name contains the query
NSString *season_text(const ListRow *r);      // his season in one line
