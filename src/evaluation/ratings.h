#pragma once
#include "projection.h"
#include <stdio.h>
typedef struct { int season, day, id, age, ovr, pot; float aging, spd; int known; } Snap;
typedef struct { Snap *rows; int count; bool current; int next_day; } Ratings;
bool ratings_read(FILE *file,int season,int today,Ratings *history);
int ratings_start(const Ratings *,int season);
int ratings_fit(DevFit *fit,const Ratings *history,int season,int (*retired)(int));
bool ratings_interval(const Snap *a,const Snap *b,double *years);
