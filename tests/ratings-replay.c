#include "../src/evaluation/ratings.h"
#include <stdlib.h>
#include <limits.h>
#include <time.h>

// Read-only, rolling one-season forecasts. Historic snapshots contain
// neither retirement dates nor the full player-specific development clock.
int main(int argc,char **argv) {
    if (argc!=4) return 1;
    FILE *f=fopen(argv[1],"r");
    Ratings h;
    if (!f || !ratings_read(f,3000,INT_MAX,&h)) return 2;
    fclose(f);
    for (int year=atoi(argv[2]);year<=atoi(argv[3]);year++) {
        if (ratings_start(&h,year+1)>year) { fprintf(stderr,"skip discontinuity %d\n",year+1); continue; }
        DevFit fit;
        clock_t start=clock();
        ratings_fit(&fit,&h,year,NULL);
        fprintf(stderr,"%d %.3fs\n",year,(double)(clock()-start)/CLOCKS_PER_SEC);
        if (!fit.ok) continue;
        int n=0;
        double error=0,flat=0;
        for (int i=1;i<h.count;i++) {
            const Snap *a=h.rows+i-1,*b=a+1;
            double t;
            if (a->season!=year || a->age<18 || a->age>35 || a->ovr<40 ||
                !ratings_interval(a,b,&t)) continue;
            Dev dv={29,a->aging,a->spd,0,a->known!=0};
            double pred=proj_d(&fit,a->ovr,a->pot,a->age,t,&dv);
            if (!isfinite(pred)) return 3;
            error+=fabs(pred-b->ovr); flat+=abs(a->ovr-b->ovr); n++;
        }
        if (n) printf("%d %d %d %.8f %.8f\n",year+1,fit.pairs,n,error/n,flat/n);
    }
    free(h.rows);
}
