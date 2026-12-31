#pragma once
#include <stddef.h>
#include "lineup.h"
#include "winter.h"

enum { TEAM_IDS = 512 };
typedef struct { double x, n, r, r2; int sp, i; double ra; } Obs;   // ra: pitchers' earned runs per 9   // value, sample (PA / IP), rating, slot rating, starter, stat line
typedef struct { double rpw, x, r, gp, runs; bool now, saved; } RunEnv;
int cmp_obs_n(const void *a, const void *b);
void moments(const Obs *o, int n, double *xm, double *xsd, double *rm, double *rsd, double *inv_n);
void save_file(const char *ext, char *out, size_t cap);
void ratings_file(char *out, size_t cap);   // the yearly rating notes; ones against the KBO are kept apart from those against the majors
bool env_get(int season, EnvRec *out);
void env_put(EnvRec e);
void run_env(bool results_layout,int league, double er9, RunEnv *E);
bool fit_rating(const Obs *o, const double *y, int n, double *b, double *c);
double mean_n(const Obs *o, int n);
double mean_r(const Obs *o, int n);
double fill_in(const Obs *o, int n, int from);
void pt_fit(const Obs *o, int n, WarScale *w);
