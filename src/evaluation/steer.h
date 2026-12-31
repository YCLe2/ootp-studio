// How a club should lean between this season and the ones after it, learned from what became of every club of the league. Each winter each club is
// written down as it stands (how strong the men it holds make it in each of the next five seasons, what is already owed, its money, farm and age);
// once those seasons are played the model learns how such clubs ended up, first by a line for each season ahead, then by a small network for what the line
// misses. Asked about a club, it answers how much one more win's worth of players is worth to it in each season: what that does to its chances
// of October and of the title. No club is called a contender or a rebuilder. It answers only once it foretells clubs it has not seen.
#pragma once
#include <stdbool.h>
enum { STEER_YEARS = 5, STEER_IN = 2 * STEER_YEARS + 5 + STEER_YEARS, STEER_H = 8, STEER_NETS = 2 };
typedef struct { int season, club; float strong[STEER_YEARS], owed[STEER_YEARS], money, farm, age, was[2]; } ClubYear;   // season: the coming one. strong: the winning rate the men it holds stand for, 0 the league's average; owed: of its budget; money: its budget against the average club's; farm: its prospects against the average farm; was: its winning rates of the last season and the one before, 0 an even one. NAN: not known
typedef struct { int season, club, reached; float rate; } ClubEnd;   // reached: 0 nothing, 1 the postseason, 2 the title; rate: wins over games
typedef struct { float a[STEER_IN][STEER_H], ab[STEER_H], b[STEER_H], bb; } SteerNet;
typedef struct {
    int clubs, seasons, far; bool ready, proven;               // club-seasons with an end to learn from; the seasons they are of; those whose last year ahead is played. ready: it can be asked; proven: and is better for certain than last season's record alone
    float line[STEER_YEARS][3], off[STEER_YEARS];        // rate = the first + the second x strong + the third x was[0]; off: how far off that is, one spread
    float mean[STEER_IN], sd[STEER_IN], share, scale;    // the network's; share: how much of its word is taken
    float plain, lined, taught;                          // the error on clubs it had not seen, in rate: knowing only last season, with the line, with the network
    float october[2], title[2], worth[2];                // chances by rate (logistic); what each is worth: the rarer the more
    SteerNet net[STEER_NETS];
} SteerModel;
bool steer_learn(const ClubYear *, int n, const ClubEnd *, int m, SteerModel *out);   // false: not proven yet
void steer_expect(const SteerModel *, const ClubYear *, float rate[STEER_YEARS]);      // the seasons it foresees for the club
// The weight of each season for this club, 1 on average. games > 0: its season is under way, `won` of `played`.
bool steer_weights(const SteerModel *, const ClubYear *, int won, int played, int games, double w[STEER_YEARS]);
