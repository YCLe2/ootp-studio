// Free agents for my club in a league that keeps its own men and foreigners apart ("국내 FA", "외인 FA"), and how my organization's ratings
// should move ("TCR 예측"). Main thread.
#pragma once
#include "core.h"
#include "evaluation/fa.h"
#include "game.h"
#include <stdbool.h>
enum { FA_MEN = 1000, FA_YEARS = 3 };
typedef struct {
    int id, pos, role, age, ovr, pot, spot; char name[96], nation[48];   // spot: 2-10, 11 starter, 12 reliever
    float at[FA_YEARS]; double war, gain, surplus;                       // rating at his spot in the seasons he would play for me; the first season's wins past a free replacement, wins for my lineup (NAN unknown), $
    int out; bool out_pitches; char out_name[96];                                          // my places for foreigners are full: gain is what he brings in place of this one of mine (0: beside them all)
    int years, ask; bool open; FaPlace place;                            // his ask ($ a season, 0: not asked); open: the game lets him sign with my club
} FaMan;
enum { SHUT_RULES, SHUT_LEAGUE, SHUT_CLUB, SHUT_MONEY, SHUTS };          // why a foreigner will not come: may not sign here, turns this league down, turns my club down, asks past what the league lets a foreigner have
typedef struct {
    int first, all, shut[SHUTS];                                         // the season he would start; free agents of this kind; foreigners left out
    int pitchers, hitters, pitcher_limit, hitter_limit, limit;           // foreigners on my active roster, the most of foreign_limits (0: no limit)
    int salary_cap, years_cap, minimum, hurt; bool out; double price;                    // the most a foreigner may be paid; what a win costs
    ClubFunds funds; float level[2][13];
} FaInfo;
bool foreigner_here(void *player);                                    // he takes one of my league's places for foreigners
void foreigners_seated(bool pitchers, int *all, int *same);            // how many such men there are, and how many of them pitch (or do not)
bool foreigner_fits(const void *team, void *player, const void *leaving);   // may he be on this club's active roster by its league's own limits, once `leaving` (NULL nobody) is off it; a countryman always may
bool foreigner_seated(void *player);                                  // one of mine who has such a place now: with the first team or on the injured list
void foreign_limits(int most[3]);                                     // such places in all, for pitchers, for hitters (0 no limit, below 0 none); in the KBO never more than foreign_mix
bool foreigner_open(void *player);                                    // a free agent who takes such a place and would come to my club
bool foreign_terms(void *player, int pay, int years);               // false: a foreigner my league lets nobody pay so much, or sign for so long
int fa_market(bool foreign, FaMan *out, int cap, FaInfo *info);          // best first
// One of my foreigners out for six weeks or more and on the injured list: how long still, the day he is back, and the part of a season he misses from here.
typedef struct { int id, pos, spot, ovr, length, left, back[3]; bool career, seat; double share; char name[96]; } HurtMan;   // seat: his place is still free for a stand-in; career: he will not be back
enum { HURT_MEN = 8 };
typedef struct { int n; HurtMan man[HURT_MEN]; ClubFunds funds; int salary_cap; bool rated; } StandIns;
int fa_stand_ins(FaMan *out, int cap, StandIns *o);                     // healthy foreign free agents of their kind who would come and add wins now, most first; war and gain are a full season's
enum { TCR_MEN = 700, TCR_YEARS = 5 };
typedef struct { int id, pos, role, age, ovr, pot, rung, spot; char name[96], lvl[12]; float at[TCR_YEARS + 1], sd[TCR_YEARS + 1]; } TcrMan;   // at[0] today; then so many seasons on, sd one spread of it
typedef struct { int season, randomness; bool learned; float level[2][13]; } TcrInfo;   // randomness: the save's own setting, 100 is the game's default; learned: the curves are this save's
int tcr_men(TcrMan *out, int cap, TcrInfo *info);                        // my organization
void fa_init(void);                                                      // before the symbol table is released
const char *fa_self_test(void);                                          // preflight
