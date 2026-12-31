#pragma once
#import <Foundation/Foundation.h>
#include <stdint.h>
#include <stdbool.h>
enum { RECOMMEND_FA, RECOMMEND_TRADE, RECOMMEND_DAYS=90 };
void recommendations_show(int route,const int *ids,int count);
bool recommendations_match(NSMutableDictionary *records,int id,int birth,int route,long day);
NSString *recommendations_history(NSDictionary *records,int year);
