#include "../src/evaluation/ratings.h"
#include "../src/core/calendar.h"
#include <assert.h>
#include <stdlib.h>
#include <limits.h>

static int retired(int id) { return id==5 ? 2027 : 0; }

int main(void) {
    FILE *f=tmpfile();
    assert(f);
    int start=days_from_civil(2026,4,1),offset=-days_from_civil(1850,1,1);
    for (int id=1;id<=100;id++) {
        fprintf(f,"2026 %d %d 21 40 55 30 1 1\n",start,id);
        fprintf(f,"2027 %d %d 22 43 55 30 1 1\n",start+365+offset,id);
        fprintf(f,"2027 %d %d 22 80 85 30 1 1\n",start+370,id);
        fprintf(f,"2028 %d %d %d 44 55 30 1 1\n",start+730,id,id<50 ? 23 : 36);
        fprintf(f,"2029 %d %d %d 46 55 30 1 1\n",start+1095,id,id<50 ? 24 : 37);
    }
    fputs("invalid\n2027 21000 0 20 50 50 nan 1 0\n",f);
    rewind(f);
    Ratings h;
    DevFit fit;
    assert(ratings_read(f,2027,start+360,&h) && h.count==100 && h.next_day==start+365);
    ratings_fit(&fit,&h,2027,NULL);
    assert(!fit.ok);
    free(h.rows);
    rewind(f);
    assert(ratings_read(f,2029,INT_MAX,&h) && h.count==400);
    assert(h.rows[1].day==start+365 && h.rows[1].ovr==43);
    assert(ratings_start(&h,2027)==1800 && ratings_start(&h,2029)==2028);
    assert(ratings_fit(&fit,&h,2027,retired)==1 && fit.ok && fit.pairs==99);
    assert(fabs(dev_c(&fit,21,40).a-3*365.25/365)<1e-6);
    ratings_fit(&fit,&h,2028,NULL);
    assert(!fit.ok && fit.pairs==0);
    ratings_fit(&fit,&h,2029,NULL);
    assert(fit.ok && fit.pairs==100);
    free(h.rows); fclose(f);
    puts("PASS ratings date origins, rewinds, duplicates, retirement and ID discontinuity");
}
