#include "overlap.h"
#include <string.h>

// Trade year 0 is the deadline season. FA year 0 starts next season.
// Replace only the marginal WAR already priced in the trade, leaving
// payroll, picks, cash and past-horizon valuations untouched.
double lineup_overlap(TradeProjection *t,const Signings *s) {
    if (!t || !s || (unsigned)t->count>TRADE_POOL || (unsigned)s->count>CONTRACT_IDS) return NAN;
    if (!s->count) return 0;
    int ids[TRADE_POOL+CONTRACT_IDS];
    double adjust=0;
    for (int year=1;year<HY;year++) {
        if (!t->price[year]) continue;
        int extra=0;
        for (int i=0;i<s->count;i++) {
            const Signing *x=&s->players[i];
            if (x->from>year-1 || x->stay<=year-1) continue;
            bool present=false;
            for (int k=0;k<t->count;k++)
                if (t->players[k].id==x->id && t->stay[k]>year) { present=true; break; }
            if (present) continue;
            Cand *p=&t->players[t->count+extra++];
            memset(p,0,sizeof *p); p->id=x->id; p->pitcher=x->pitcher;
            p->sd[year]=x->sd[year-1];
            for (int slot=0;slot<SL_N;slot++) p->v[slot][year]=x->ratings[slot][year-1];
        }
        if (!extra) continue;
        double war[2];
        for (int after=0;after<=1;after++) {
            int n=0;
            for (int k=0;k<t->count;k++)
                if (t->stay[k]>year && t->side[k]!=(after ? 1 : 2)) ids[n++]=k;
            for (int k=0;k<extra;k++) ids[n++]=t->count+k;
            war[after]=lineup_assign(&t->model,t->players,ids,n,year,NULL);
        }
        adjust+=(war[1]-war[0]-t->original[year])*t->price[year];
    }
    return adjust;
}
