// What another club would take for one of its players: the cheapest of my men (not on the active roster) its own verdict accepts (asks.c).
#ifndef OOTP_ASKS_H
#define OOTP_ASKS_H
#include <stdbool.h>
#include "evaluation/asking.h"
enum { ASK_UNKNOWN, ASK_FOUND, ASK_NONE, ASK_CLOSED };   // closed: the game would not allow a trade for him now
typedef struct { int id, state, n, men[ASK_MEN]; double value; char names[200]; } TradeAsk;   // value: what the men are worth to me ($)
void asks_init(void);
const char *asks_self_test(void);
// Main thread. ids set by the caller; those not asked within the time allowed stay ASK_UNKNOWN. Returns how many were answered.
int trade_asks(TradeAsk *asks, int n, double seconds);
bool trade_ask(int player, TradeAsk *out);
// A trade the user puts together: the other club's own verdict, and what it does for mine (stove.h). Main thread.
enum { DEAL_MEN = 10 };   // a side; the game's own page holds no more
typedef struct { int club, nout, nin, out[DEAL_MEN], in[DEAL_MEN]; } Deal;   // out: my men who go
typedef struct {
    bool asked, allowed, yes; double ratio, need;                    // asked: the game gave a verdict; allowed: its rules permit the trade; ratio against what it takes for a yes, NAN when it does not say
    bool weighed, over; double gain, gain_war, chance, value_in, value_out, wins_now[2], wins_next[2], pay[2][5];   // mine: $ over the seasons ahead, chance the gain is real; before and after
    char stop[400];                                                   // not allowed: the game's reason
    char why[1600], notes[700];
} DealAnswer;
bool trade_deal(const Deal *deal, DealAnswer *out);
// The best trades I could propose to a club: those it says yes to now, by what they do for my club (stove_trade_eval), the best first. Not offered: men protected in the
// trade settings and men with a no-trade clause.
typedef struct { int id, pos, role, age, ovr, pot, salary; char name[64]; } IdeaMan;
typedef struct { Deal deal; IdeaMan out[ASK_MEN], in[SWAP_IN]; double gain, gain_war, chance, value_in, value_out, wins_now[2], wins_next[2], pay[2]; bool over; } TradeIdea;   // pay: my payroll the first season, before and after
typedef struct { int mine, theirs, tried; bool closed; double seconds; } IdeaInfo;   // men weighed on each side; deals put to the club; closed: the deadline has passed
int trade_ideas(int club, TradeIdea *out, int cap, IdeaInfo *info);
unsigned char *trade_lay(const Deal *deal);   // the deal as a trade of the game's, for trade_send (malloc)
typedef struct { bool done; char said[400]; } TradeSent;
bool trade_send(const Deal *deal, TradeSent *out);   // trade.m: makes the trade in the game
#endif
