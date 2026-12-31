#pragma once
#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>

typedef enum { OFFER_UNKNOWN, OFFER_OPEN, OFFER_CHANGED, OFFER_MOVED, OFFER_CLOSED } OfferState;
typedef OfferState (*OfferLookup)(int id,int partner,uint64_t terms,NSArray *incoming,NSArray *outgoing);
void offer_watch(NSArray<NSDictionary *> *legs);
bool offer_update(NSMutableDictionary *records,long today,OfferLookup lookup);
NSString *offer_history(NSDictionary *records,long today);
OfferState trade_offer_lookup(int id,int partner,uint64_t terms,NSArray *incoming,NSArray *outgoing);
