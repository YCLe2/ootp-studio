#include "ratings.h"
#include "../core/calendar.h"
#include <stdlib.h>
#include <limits.h>

static int compare(const void *a,const void *b) {
    const Snap *x=a,*y=b;
    if (x->id!=y->id) return x->id<y->id ? -1 : 1;
    if (x->season!=y->season) return x->season-y->season;
    return x->day-y->day;
}

// Legacy files use both 1970 and 1850 origins. Resolve per row using
// the season, and keep dates in Unix days in memory only.
bool ratings_read(FILE *f,int season,int today,Ratings *h) {
    *h=(Ratings){.next_day=INT_MAX};
    int capacity=0;
    char line[512];
    while (fgets(line,sizeof line,f)) {
        Snap x;
        if (sscanf(line,"%d %d %d %d %d %d %f %f %d",&x.season,&x.day,&x.id,&x.age,
                   &x.ovr,&x.pot,&x.aging,&x.spd,&x.known)!=9) continue;
        if (x.season<1800 || x.season>season || x.id<=0 || x.age<10 || x.age>120 ||
            x.ovr<1 || x.ovr>100 || x.pot<x.ovr || x.pot>100 ||
            !isfinite(x.aging) || !isfinite(x.spd) || fabs(x.aging)>150 || fabs(x.spd)>100) continue;
        long jan=days_from_civil(x.season,1,1),day=x.day;
        if (labs(day-jan)>730) day+=days_from_civil(1850,1,1);
        if (labs(day-jan)>730) continue;
        x.day=(int)day;
        if (x.season==season) h->current=true;
        if (x.day>today) { if (x.day<h->next_day) h->next_day=x.day; continue; }
        if (h->count==capacity) {
            if (capacity>INT_MAX/2) goto fail;
            capacity=capacity ? capacity*2 : 4096;
            Snap *rows=realloc(h->rows,(size_t)capacity*sizeof *rows);
            if (!rows) goto fail;
            h->rows=rows;
        }
        h->rows[h->count++]=x;
    }
    if (ferror(f)) goto fail;
    if (h->count) qsort(h->rows,h->count,sizeof(Snap),compare);
    int kept=0;
    for (int i=0;i<h->count;i++) {
        Snap x=h->rows[i];
        if (kept && h->rows[kept-1].id==x.id && h->rows[kept-1].season==x.season) continue;
        h->rows[kept++]=x;
    }
    h->count=kept;
    return true;
fail:
    free(h->rows); *h=(Ratings){0}; return false;
}

bool ratings_interval(const Snap *a,const Snap *b,double *years) {
    if (a->id!=b->id || b->season!=a->season+1 || b->age<a->age || b->age>a->age+2) return false;
    *years=(b->day-a->day)/365.25;
    return *years>=.5 && *years<=1.5;
}

// Large discontinuities in ID/age continuity indicate incompatible
// snapshots. Start a new series rather than matching players across it.
int ratings_start(const Ratings *h,int season) {
    int shared[1201]={0},consistent[1201]={0};
    int start=1800;
    for (int i=1;i<h->count;i++) {
        const Snap *x=h->rows+i-1,*y=x+1;
        if (y->season>season || y->season>3000 || y->season<1801 ||
            x->id!=y->id || y->season!=x->season+1) continue;
        int k=y->season-1800;
        shared[k]++;
        consistent[k]+=y->age>=x->age && y->age<=x->age+2;
    }
    for (int k=1;k<=1200;k++)
        if (shared[k]>=100 && consistent[k]<shared[k]/2.0) start=k+1800;
    return start;
}

int ratings_fit(DevFit *fit,const Ratings *h,int season,int (*retired)(int)) {
    *fit=(DevFit){0};
    const Snap *s=h->rows;
    int start=ratings_start(h,season),first=season,known=0;
    for (int i=0;i<h->count;i++) {
        if (s[i].season<start) continue;
        if (s[i].season<first) first=s[i].season;
        if (s[i].season==season && s[i].known) {
            fit->aging_mean+=s[i].aging; fit->spd_mean+=s[i].spd; known++;
        }
    }
    if (known) { fit->aging_mean/=known; fit->spd_mean/=known; }
    DevPair *pairs=calloc(h->count,sizeof *pairs);
    bool *entry=calloc(h->count,sizeof *entry);
    int n=0,excluded=0,last=0,ry=0;
    for (int i=0;pairs && entry && i+1<h->count;i++) {
        const Snap *x=s+i,*y=x+1;
        double t;
        if (x->season<start || y->season>season || !ratings_interval(x,y,&t)) continue;
        if (retired && last!=x->id) { last=x->id; ry=retired(last); }
        if (ry && ry<=y->season) { excluded++; continue; }
        Dev dv={0,x->aging,x->spd,0,x->known!=0};
        double gap=x->pot-x->ovr;
        entry[n]=(!i || s[i-1].id!=x->id || s[i-1].season<start) && x->season>first;
        pairs[n++]=(DevPair){dev_age_ix(fit,x->age,&dv),gap,dev_speed(fit,&dv)*gap,
            (y->ovr-x->ovr)/t,(y->pot-x->pot)/t,t,x->ovr};
    }
    if (n) dev_fit(fit,pairs,n);
    if (fit->ok) ent_fit(fit,pairs,entry,n);
    free(pairs); free(entry);
    return excluded;
}
