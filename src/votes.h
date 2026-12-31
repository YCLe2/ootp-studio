// The season's awards as the game would vote them today: its own score for every man, its voters and its points. Main thread.
#pragma once
enum { VOTE_MEN = 12, VOTE_RACES = 24 };
enum { VOTE_MVP, VOTE_CY, VOTE_RELIEF, VOTE_ROOKIE, VOTE_BAT = 5, VOTE_GLOVE };   // the game's AW_AWARDS
typedef struct { int award, pos, n, id[VOTE_MEN]; double score[VOTE_MEN], points[VOTE_MEN], firsts[VOTE_MEN], chance[VOTE_MEN]; } VoteRace;   // best first; pos: 0 whole league; chance of winning
void votes_init(void);                                   // resolve game functions (before the symbol table is released)
int vote_races(int sub, VoteRace *out, int cap);         // one half of my league; 0: no game played this season, or the game's functions are missing
