#pragma once
#include "ratings.h"
// How players grow, learned from the rating notes: this save's own, helped by those of the other saves on this Mac.
// Three layers, each kept only as far as it foretells players it has not seen better than the layers before it:
//   1. this save's curves by age and rating (dev_fit);  2. blended with the other saves' curves;
//   3. a small neural network (two of them, averaged) for what the curves miss, on the players who matter.
// The spread of a forecast is then set so that eight in ten of those unseen players fall inside the 80% range.
enum { NET_IN = 9, NET_H = 32, NET_OUT = 2, NETS = 2, WIDE_YEARS = 5 };
typedef struct { float a[NET_IN][NET_H], ab[NET_H], b[NET_H][NET_H], bb[NET_H], c[NET_H][NET_OUT], cb[NET_OUT]; } Net;
struct DevNet { Net net[NETS]; float share, cut_now, cut_pot; };   // share of the network's word taken (0-1); ratings from which it speaks

typedef struct {
    int own, other, unseen;                  // years of change learned from: this save's, the other saves'; players' years held back to judge
    double plain, blended, taught;           // root-mean-square error on those: this save's curve, with the other saves', with the network
    double blend, share;                     // how much of each was taken
} LearnNote;

typedef struct LearnPool LearnPool;          // what the other saves teach; built one save at a time, so only one is in memory
LearnPool *learn_pool(void);
bool learn_add(LearnPool *, const Ratings *other);   // false: fewer than two years of change; a single one is used only until longer notes come
void learn_free(LearnPool *);
// false: nothing to learn from, *fit unchanged but for the league's clock means. retired: as for ratings_fit.
bool learn_growth(DevFit *fit, struct DevNet *net, LearnNote *note, const LearnPool *, const Ratings *own, int season, int (*retired)(int));
// What the network adds to a year's change of rating and potential.
void net_year(const struct DevNet *, const DevFit *, double now, double pot, double age, const Dev *, double *dg, double *dp);
