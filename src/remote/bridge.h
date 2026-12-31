// What the app asks of the game besides the engine's own functions, and the few of those that cannot cross as they are.
#pragma once
#include "../core.h"
#include "../features.h"
#include "../hub.h"
#include "../league_now.h"
#include "../lookup.h"
#include "../photo.h"
#include "../record.h"
#include "../roles.h"
#include "../roster.h"
#include "../store.h"
#include "../stove.h"
#include "../trade.h"
#include "../votes.h"
#include "../asks.h"
#include "../office.h"
#include "../fa.h"
#include "../rules.h"
#include "../season.h"
#include "../evaluation/playlog.h"
#include "../evaluation/outcomes.h"
#include "../evaluation/recommendations.h"
#include "../evaluation/offer_history.h"
#include "../planning/packages.h"
#include "wire.h"

enum { PULSE_PHOTOS = 32 };
typedef struct { uint64_t db; int team, league, photos, photo[PULSE_PHOTOS]; } Pulse;   // the open save, and large photos drawn since the last one
Pulse bridge_pulse(void);
typedef struct { char name[64], why[160]; bool ok, skipped; } FeatureWire;
FeatureWire bridge_feature(int feature);
char *bridge_forecast_history(void);
void bridge_offer_watch(const char *plist, int len);
int bridge_stove_start(uint64_t revision);                                  // a job number
enum { JOB_GONE = -1, JOB_RUNNING, JOB_DONE, JOB_FAILED };
int bridge_stove_result(int job, StoveReport *out, bool *stale);            // the report is handed over once
