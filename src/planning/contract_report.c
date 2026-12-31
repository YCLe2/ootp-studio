#include "contract_report.h"
#include "../finance/dollars.h"
#include "../game.h"
#include "../decision.h"
#include <stdio.h>
#include <string.h>

const char *plan_constraint(const PlanView *v,const uint8_t *sel) {
    long long cost[HY] = {0};
    int used=0;
    for (int i=0;i<v->options;i++) if (sel[i]) {
        if (v->items[i].cost[0] >= 1000000000000LL) return "협상 불가";
        for (int k=0;k<HY;k++) cost[k] += v->items[i].cost[k];
        used += v->items[i].from == 0 && v->items[i].stay > 0 && !v->players[v->items[i].u].stay;
    }
    if (!plan_seats(v,sel)) return "외인 한도 초과";
    if (used > 0 && used > v->funds->slots) return "40인 정리 필요";
    long long offered=plan_offers(v,sel);
    if (offered>0 && offered>v->funds->room0) return "지금 제안 불가";
    for (int k=0;k<HY;k++) if (!plan_fits(v->funds->budget,v->funds->reserve,v->funds->committed[k],cost[k]))
        return k ? "향후 예산 초과" : "계획 예산 초과";
    return "계약 조건 확인 필요";
}

// Freeze the full contract changes and all shared limits before the scratch
// roster is released. No player pointers cross into the comparison screen.
void save_contract_set(const PlanView *v,StoveReport *r,const uint8_t *best,const uint8_t *sel,
                              double baseline,double score,const long long cost[HY]) {
    if (r->nsets>=CONTRACT_SETS || !isfinite(score)) return;
    Signings *signings=&r->signings[r->nsets];
    signings->count=0;
    ContractSet set={.delta=score-baseline};
    set.room.cash=v->funds->room0-plan_offers(v,sel);
    set.room.open_plan=v->funds->slots;
    for (int k=0;k<HY;k++) set.room.remaining[k]=v->funds->budget-v->funds->reserve-v->funds->committed[k]-cost[k];
    for (int i=0;i<v->options;i++) {
        const Item *it=&v->items[i];
        const Cand *c=&v->players[it->u];
        if (sel[i]) {
            if (!it->from && it->stay>0 && !c->stay) set.room.open_plan--;
            // A player committed by an internal decision cannot be sent
            // away or added again through a separate acquisition route.
            if (set.signed_count==CONTRACT_IDS) return;
            set.signed_ids[set.signed_count++]=c->id;
            if (it->stay>it->from) {
                Signing *x=&signings->players[signings->count++];
                x->id=c->id; x->from=it->from; x->stay=it->stay; x->pitcher=c->pitcher;
                memcpy(x->ratings,c->v,sizeof x->ratings);
                memcpy(x->sd,c->sd,sizeof x->sd);
            }
        }
        if (sel[i]==best[i]) continue;
        char name[96]={0};
        if (!g_player_name(c->p,name,sizeof name)) snprintf(name,sizeof name,"#%d",c->id);
        char line[256];
        snprintf(line,sizeof line,"\n%s %s %s · %d년 · 첫해 반영액 %s",
                 sel[i] ? "추가" : "제외",it->type==IT_SIGN ? "외부" : "내부",name,it->years,money_text(it->cost[0], 2));
        if (strlen(set.changes)+strlen(line)>=sizeof set.changes) return;
        strlcat(set.changes,line,sizeof set.changes);
    }
    r->sets[r->nsets++]=set;
}
