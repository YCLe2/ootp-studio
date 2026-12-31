#include <stddef.h>
#include "additions.h"

// Rank eligible incumbents once per search. Finalists are scored again
// with all removals together, since playing time is shared.
void active_costs(const AdditionRoster *r,double *cost) {
    int ids[JOINT_ACTIVE];
    for(int i=0;i<r->active;i++) {
        cost[i]=INFINITY;
        if(!r->can_option[i]) continue;
        int n=0;
        for(int j=0;j<r->active;j++) if(j!=i) ids[n++]=j;
        cost[i]=-lineup_assign(&r->model,r->players,ids,n,0,NULL);
    }
}

bool active_make_room(const AdditionRoster *r,const double *cost,AdditionPlan *p) {
    if(p->count<=r->vacancies) return true;
    const Cand *in=&r->players[r->active+p->picks[p->count-1]];
    int best=-1;
    for(int i=0;i<r->active;i++) {
        const Cand *out=&r->players[i];
        if(!isfinite(cost[i]) || out->pitcher!=in->pitcher) continue;
        if(out->pitcher && out->v[SL_SP][0]>=0 && in->v[SL_SP][0]<0) continue;
        if(!out->pitcher && out->pos==2 && in->v[SL_C][0]<0) continue;
        bool used=false;
        for(int j=0;j<p->drops;j++) if(p->down[j]==i) used=true;
        if(!used && (best<0 || cost[i]<cost[best])) best=i;
    }
    if(best<0) return false;
    p->down[p->drops++]=best;
    return true;
}

double active_after(const AdditionRoster *r,const AdditionPlan *p) {
    int ids[JOINT_ACTIVE+ADD_POSITIONS],n=0;
    for(int i=0;i<r->active;i++) {
        bool removed=false;
        for(int j=0;j<p->drops;j++) if(p->down[j]==i) removed=true;
        if(!removed) ids[n++]=i;
    }
    for(int j=0;j<p->count;j++) ids[n++]=r->active+p->picks[j];
    return lineup_assign(&r->model,r->players,ids,n,0,NULL);
}
