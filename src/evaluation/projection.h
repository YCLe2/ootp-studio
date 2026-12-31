#pragma once
#include "lineup.h"
// League development curves from this save's own rating snapshots, one per player per season
// (dev_setup): for each age and rating band (how far a rating falls with age depends on how high it
// is: most of the league sits at the scale's floor and cannot fall), the yearly change of a player's
// rating (a + r x his gap to potential),
// of his potential (b + q x gap), and the spread around it (variance u + v x gap). A player's own
// clock shifts his age (aging age against the league's) and scales his growth (speed against the
// league's). Until the save has a season-to-season pair: the default curve below.
enum { DA_LO = 15, DA_HI = 45, DL_N = 13, DEV_MIN = 30 };   // rating bands DL_W wide from the floor; DEV_MIN pairs per cell
#define DL_W 5.0
typedef struct { double a, r, b, q, u, v; } DevC;
typedef struct { bool ok; int pairs; double lo; DevC c[DA_HI + 1][DL_N];
                 double aging_mean, spd_mean;
                 bool ent_ok; int ent_n; double ent[DA_HI + 1][2];
                 const struct DevNet *net; float wide[6]; } DevFit;   // ent: an amateur's first year, potential beyond the curve (e0 + e1 x gap); net: what the curves miss (learn.h), NULL without; wide: by years ahead, how much wider than the curves' own spread the misses are (0: not measured)
typedef struct { int age; double gap, xg, dg, dp, t, o; } DevPair;   // a year of change from rating o (dev_setup)
DevC dev_c(const DevFit *fit, int ai, double g);
int dev_age_ix(const DevFit *fit, int a, const Dev *dv);
double dev_speed(const DevFit *fit, const Dev *dv);
double proj_d(const DevFit *fit, double o, double pot, int age, double steps, const Dev *dv);
double sd_at(const DevFit *fit, const Cand *c, double steps);
void dev_fit(DevFit *fit, const DevPair *P, int n);
void ent_fit(DevFit *fit, const DevPair *P, const bool *entry, int n);
