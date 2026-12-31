// Who should move between the farm clubs (tests/hub-regression.c). Tools are 20-80 against the league of a level.
#pragma once
#include <stdbool.h>
enum { FARM_GROWN = 65 };   // DEVELOP_PERSON: on a farm club, from this overall against his own league on, the game halves what good stats add to his growth and slows it
typedef struct { int level, age, own, now2, pot; bool lowest, room; } FarmFact;   // own, now2: his overall and his best two tools added up, against his own league; room: he would play one level up; lowest: no club below
typedef enum { FARM_KEEP, FARM_UP, FARM_DOWN, FARM_DOWN_POS, FARM_OUT, FARM_WAIT, FARM_ACROSS } FarmVerdict;   // the plan's own: DOWN_POS down though he could cope, ACROSS to another club of the level
enum { FARM_SP, FARM_RP, FARM_C, FARM_1B, FARM_2B, FARM_3B, FARM_SS, FARM_LF, FARM_CF, FARM_RF, FARM_SLOTS };
FarmVerdict farm_verdict(const FarmFact *f);             // FARM_WAIT: grown out of the club, but he would only sit in the first team
bool farm_room(int his, const int *men, int n, int places, int *over);   // is he better than one of the `places` who play; over: which of the men that is, -1 an empty place
int farm_target(int size, int slot);                    // how many of a position a club of `size` wants
int farm_size(int carries, bool kbo);                  // how many players a club should carry: its league's number (HubClub.size); the KBO's one second team forty
void farm_ages(int level, int *from, int *to);          // the usual ages there
// The plan: every affiliate's men placed at once, at the least total cost. FARM_GROWN and being overmatched count against a club as so many points, not as orders: so do a position left
// short or crowded, a club above its number, years above the usual age and every move. A league's own rules (who may play, how many) are kept. Carried out, it asks for nothing more.
enum { FARM_CLUBS = 32, FARM_FIRST = -2 };             // FARM_FIRST: up to the first team
typedef struct { int level, limit, active, size; } FarmClub;   // limit: places on its active list, 0 no limit; size: how many it should carry
typedef enum { FARM_FREE, FARM_RULE, FARM_FULL, FARM_SWAP, FARM_BROKEN, FARM_CROWD, FARM_UNDONE, FARM_FILL, FARM_SEATS } FarmWhy;   // his level says so; no league that way takes him; those that do are full; he changes places with a man of his position; his own league no longer has him; too many at his position or in the club; he would be as wrong there; his position is short there; it is well manned there
typedef struct {
    int club, slot, age, pot; unsigned char own[FARM_CLUBS], now2[FARM_CLUBS]; unsigned takes; bool seated, top; FarmVerdict want;   // own, now2: as in FarmFact, at every club; takes: a bit for every club whose league would have him; seated: on the active list; top: up is the first team; want: farm_verdict of him where he is
    FarmVerdict does; int to, swap; FarmWhy why;                                           // to: a club (his own: from its reserve onto the active list, ACROSS), FARM_FIRST, -1 stays; swap: the man he changes places with, -1 none
} FarmMove;
void farm_plan(const FarmClub *club, int nclubs, FarmMove *m, int n);
