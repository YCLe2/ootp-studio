#pragma once
#import <Foundation/Foundation.h>
#include "../trade.h"
#include "../tradepolicy.h"
#include "../stove.h"
#include "../store.h"
enum { T_TEAM0=0x8, T_MAXP=10 };
typedef struct { int id, pos, age, ovr, pot, salary, years_left, keep; long long later; bool active, starter, ntc, on40, reliever; char name[64]; } PInfo;
typedef struct { int n, active, cash, iafa, npk; long long salary, later, pay_now, pay_later; PInfo p[T_MAXP]; TradePick pk[5]; } Side;
enum { MAXD = 10 };
typedef struct { char name[80]; int kind; int idx; double war; bool ok; TStats st; double cash_accept; int dec; } Driver;   // kind 0 in, 1 out, 2 pick in, 3 pick out, 4 cash
typedef struct {
    void *from, *to; uint8_t *t; int id, mine, other; char tname[96];
    Side give, get; bool readable, mailed; char problem[160]; uint64_t hash; int rev; int dy, dm, dd;
    TradeAssets A; TradeEval ev; bool evaluated; TStats st; double gap;
    unsigned codes; int econ, dec; bool force_hold, force_reject, in_best;
    long long delta, guar; int prospects_out; double secs;
    int nd; Driver drv[MAXD];
    char exec[16], action[120], reconcile[200];
    bool executed;   // the game made the trade
} Work;

int trade_decide_eval(const TradeEval *e, double shift, const TPolicy *P, bool in_best, unsigned *codes, TStats *out);
double trade_shift_to_accept(const TradeEval *e, const TPolicy *P, double top);
NSMutableDictionary *trade_record_of(Work *w, const TPolicy *P, const SaveOptions *opt, const TradePhilosophy *ph);
NSArray *trade_codes_json(unsigned c, bool kr);
