// What a man's ratings do not say of him, learned from what the league's players really did as the save is played. A neural network is shown every
// player's season (WAR for his playing time) against what his rating promises, and answers with the rating points he will play above or below it;
// a second one is shown how much of each season the players lost to injuries, and answers with how much of the next one a man will be there for.
// What they are shown comes in groups (the ratings, his sides and pitches, his body and character, last season's batted balls, park and defence): a group
// is used only if players the network has not seen are foretold better with it, and a network only if it beats the ratings alone by more than luck would.
#pragma once
#include <stdbool.h>
enum { PLAY_RATED = 14, PLAY_SIDES = 9, PLAY_BODY = PLAY_RATED + PLAY_SIDES, PLAY_PARTS = PLAY_BODY + 12, PLAY_DID = 10, PLAY_ROUND = 4 };
// part: what he is, each kind of player his own, on any scale: PLAY_RATED ratings, then PLAY_SIDES of left against right and his pitches, then from PLAY_BODY on
// body, character and contract. did: how he hit, threw and fielded that season, told of the next. round: the park he played it in, the fielders behind him.
// missed: the share of that season lost to injuries, of the one before and the one before that. NAN: not known.
typedef struct { int season, id, pos, age, ovr, pot; float time, war, part[PLAY_PARTS], did[PLAY_DID], round[PLAY_ROUND], missed[3]; } PlayLine;   // pos: 2-10, 11 starter, 12 reliever; time: plate appearances or innings, 0 for a season lost whole
enum { PLAY_USES_RATED = 1, PLAY_USES_SIDES = 2, PLAY_USES_BODY = 4, PLAY_USES_DID = 8, PLAY_USES_ROUND = 16, PLAY_USES_MISSED = 32 };
enum { PLAY_ALWAYS = 10, PLAY_IN = PLAY_ALWAYS + 2 * (PLAY_PARTS + PLAY_DID + PLAY_ROUND) + 2, PLAY_H = 16, PLAY_NETS = 2, PLAY_KINDS = 3, PLAY_YEARS = 80, PLAY_LEAST = 400 };   // PLAY_LEAST: seasons of players below which nothing is learned
typedef struct { float a[PLAY_IN][PLAY_H], ab[PLAY_H], b[PLAY_H], bb; } PlayNet;
typedef struct { int uses; float scale, share, plain, taught; PlayNet net[PLAY_NETS]; } PlayMind;   // uses: the groups it looks at; scale: of its answers; share: how much of its word is taken (0-1); the error on players it had not seen, without and with it
typedef struct { int season, players; float plain, taught, plain_well, taught_well; } PlayYear;   // a season foretold before it was learned from: the error in rating points of the ratings alone and with the network; the same of the share of the season lost
typedef struct { int season; float at[PLAY_KINDS + 10]; } PlayBase;                   // what a man rated 0 would make in that season, by position
typedef struct {
    float slope[PLAY_KINDS]; PlayBase base[PLAY_YEARS]; int nbase;   // WAR of a rating point over an average man's playing time (0: not known); this save's seasons
    float noise[PLAY_KINDS], low[PLAY_KINDS];        // luck in an average man's season against what sets men apart; the rating under which too few were seen
    float mean[PLAY_KINDS][PLAY_IN], sd[PLAY_KINDS][PLAY_IN];   // of what it is shown, by its place there
    float regular[PLAY_KINDS];               // the playing time of an average man (hitters, starters, relievers): half trust in a season
    float lost[PLAY_KINDS];                  // the share of a season an average man loses to injuries
    int own, other, seasons;                 // players' seasons learned from: this save's, other saves'; this save's seasons
    union { PlayMind edge; struct { int uses; float scale, share, plain, taught; }; }; PlayMind well;   // rating points above his rating; the share of a season lost
} PlayModel;
bool play_learn(const PlayLine *own, int n, const PlayLine *other, int m, PlayModel *out);   // false: too little to learn from (*out says how much there is). Any order; a man's number stands for him alone, so other saves' men need numbers of their own.
double play_edge(const PlayModel *, const PlayLine *lines, int n, const PlayLine *man);      // man: his season to come, time, war, did and missed[0] unused; lines: his among them, of the seasons before; 0 for a man unlike those it has seen
double play_health(const PlayModel *, const PlayLine *lines, int n, const PlayLine *man);    // how much of that season he is there for, 1: as much as an average man of his kind
bool play_judge(const PlayModel *, const PlayLine *lines, int n, int season, PlayYear *out);   // how that season's players came out against what was foretold of them
