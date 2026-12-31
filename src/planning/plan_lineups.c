#include "optimizer.h"

static void project(const PlanView *v,const uint8_t *sel,int year,Lineup *out) {
    int ids[MAXU+MAXI],count=0;
    for (int i=0;i<v->count;i++) if (v->players[i].stay>year) ids[count++]=i;
    for (int i=0;i<v->options;i++) {
        const Item *item=&v->items[i];
        if (sel[i] && item->from<=year && year<item->stay) ids[count++]=item->u;
    }
    lineup_assign(v->model,v->players,ids,count,year,out);
}

// Only roster indices cross the queue. Display names are resolved after
// the main thread verifies the original club and market revisions.
void plan_lineups(PlanJob *j) {
    for (int year=0;year<HY;year++) project(&j->view,j->selected,year,&j->future[year]);
    project(&j->view,j->no_fa,0,&j->own);
    for (int i=0;i<j->view.options;i++) if (j->selected[i]) {
        int g=j->items[i].group;
        project(&j->view,j->without[g],0,&j->replacement[g]);
    }
}
