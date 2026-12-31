#include <stddef.h>
#include "optimizer.h"

// Market terms arrive in rating order, grouped by player. Score each
// term against the same roster before narrowing the full search.
bool plan_shortlist(PlanJob *j) {
    if (!j->funds.shortlist) return true;
    int order[MAXI],slot[MAXI],first[MAXI],n=0;
    double gain[MAXI];
    uint8_t trial[MAXI]={0};
    bool measured=j->funds.measured;
    j->funds.measured=false;
    double base=plan_evaluate(&j->view,trial,NULL,NULL);
    j->funds.baseline=base;
    for (int i=0;i<j->view.options;i++) {
        Item *it=&j->items[i];
        if (it->type!=IT_SIGN) continue;
        if (!n || it->group!=j->items[first[n-1]].group) {
            slot[n]=j->players[it->u].bslot;
            if ((unsigned)slot[n]>=SL_N) { j->funds.measured=measured; return false; }
            first[n]=i;
            order[n]=n;
            gain[n++]=-INFINITY;
        }
        trial[i]=1;
        gain[n-1]=fmax(gain[n-1],plan_evaluate(&j->view,trial,NULL,NULL)-base);
        trial[i]=0;
    }
    j->funds.measured=measured;
    if (!isfinite(base)) return false;
    // Prioritize scouting only. Never adjust the contract cash flows,
    // projected WAR, or a bid ceiling using historical route outcomes.
    for (int i=0;i<n;i++) {
        double f=j->funds.market_weight[j->players[j->items[first[i]].u].pitcher];
        if (isfinite(gain[i]) && f>=.9 && f<=1.1) gain[i]+=fabs(gain[i])*(f-1);
    }
    for (int i=1;i<n;i++) {
        int k=i;
        while (k>0 && gain[order[k-1]]<gain[i]) { order[k]=order[k-1]; k--; }
        order[k]=i;
    }
    bool covered[SL_N]={0},take[MAXI]={0};
    int selected=0;
    for (int pass=0;pass<3;pass++) {
        int limit=pass ? FA_SEARCH : FA_SEARCH-FA_TOP;
        for (int i=0;i<n && selected<limit;i++) {
            int r=pass==2 ? i : order[i],s=slot[r],group=j->items[first[r]].group;
            if (take[group]) continue;
            if (pass==1 && (covered[s] || !j->funds.need[s])) continue;
            take[group]=true; covered[s]=true; selected++;
        }
    }
    int kept=0;
    for (int i=0;i<j->view.options;i++)
        if (j->items[i].type!=IT_SIGN || take[j->items[i].group]) j->items[kept++]=j->items[i];
    j->view.options=kept;
    return true;
}
