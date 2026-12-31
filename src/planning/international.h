#pragma once
#include "../stove.h"

// Called synchronously while the main thread holds the calibration lock.
typedef struct { double dpw; int min_sal; } IafaPrices;
typedef struct {
    bool (*prices)(int,int,IafaPrices *);
    bool (*player)(Cand *,uint8_t *,int,double);
    int (*control)(const Cand *,int,int);
    WarScale (*scale)(int);
    double (*war)(const Cand *,double);
    void (*position)(const Cand *,char *,size_t);
} IafaModel;
bool iafa_check(void);
bool org_in_league(const uint8_t *,int);
bool iafa_analyze(IafaReport *,const IafaModel *);
