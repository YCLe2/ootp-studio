// What a man's fielding is worth beyond what the game's overall at a position counts of it, in points of that overall.
#pragma once
#include "runs.h"
typedef struct { double mean[10], sd[10]; } ToolScale;   // the league's hitters: each fielding tool as the game keeps it, in field_tools' order
double tools_field(const ToolScale *, int pos, const float raw[10]);   // field_tools of tools as the game keeps them; 0: no such position
double glove_points(const LeagueRuns *, int pos, double field);        // against the usual fielder there (field: tools_field); 0 for pitchers, the DH, field 0
typedef struct { ToolScale tools; LeagueRuns runs; } Gloves;           // both, as measured on one day
double gloves_add(const Gloves *, int pos, const float raw[10]);       // glove_points of tools as the game keeps them
int gloves_kept(const Gloves *, int pos, const float kept[4]);         // the same, whole points, of the tools a season's line keeps (PlayLine.part from 8 on): a catcher's framing, blocking, arm; an infielder's range, error, arm, double play; an outfielder's range, error, arm
// Runs a plate appearance per point of bat over hitters (pa, bat: their overall, runs: a plate appearance), beside the usual worth.
double bat_point_of(const double *pa, const double *bat, const double *runs, int n, double usual);
// Overall there = a + b bat + counts * field, over men who know the position. false: too few of them, or all alike.
bool overall_counts(const double *bat, const double *field, const double *overall, int n, double *counts, double *usual);
