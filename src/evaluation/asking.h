// What a club would want for a player: the cheapest of my men (by what they are worth to me) it says yes to (tests/additions-regression.c).
#pragma once
#include <stdbool.h>
enum { ASK_MEN = 3 };   // men in a package at most
typedef struct { double value, pull; } AskChip;                     // worth to me; how much his arrival alone moves the club's ratio
typedef struct { int n, pick[ASK_MEN], calls; double value; } Asking;   // n 0: nothing found
// The club's answer to a package; its ratio too (NAN: the deal is not allowed at all).
typedef bool (*AskClub)(void *ctx, const int *pick, int n, double *ratio);
// start: the ratio when it gets nothing; accept: the ratio it says yes at; calls: how many packages may be put to it.
// Whom to go for: every one or two of the club's men against the cheapest of mine that cover them, up to three, by the sums of what each moves its ratio alone.
enum { SWAP_IN = 2 };
typedef struct { double value, push, lift; } SwapMan;               // worth to me; how much his going lowers the club's ratio; how many times more my men move it when they make up for him (0: 1)
typedef struct { int n, in[SWAP_IN]; double net; } Swap;            // net: his worth less theirs, the best first, above 0 only
int swap_plan(const AskChip *mine, int n, const SwapMan *his, int m, double margin, Swap *out, int cap);   // margin: what the ratio must end above 1
Asking ask_search(const AskChip *chips, int n, double start, double accept, AskClub club, void *ctx, int calls);
