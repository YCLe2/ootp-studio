#pragma once
#include "../stove.h"
#include "optimizer.h"
const char *plan_constraint(const PlanView *,const uint8_t *);
void save_contract_set(const PlanView *,StoveReport *,const uint8_t *,const uint8_t *,
                       double,double,const long long [HY]);
