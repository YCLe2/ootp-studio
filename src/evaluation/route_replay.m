#import "acquisitions.h"
#import "outcomes.h"
#include <stdlib.h>

typedef struct { Observations actual[2][2],available[2][2]; } Season;

// At signing year Y, only outcomes finalized by Y were available.
// Compare the direction of the weights with the positive-WAR rates
// in Y+1. A unit here is a player type and arrival year, not a player.
RouteCheck acquisition_check(NSDictionary *records,int year) {
    RouteCheck result={0};
    if (year<=1801) return result;
    int last=year>3000 ? 3000 : year-1;
    Season *seasons=calloc(last-1801+1,sizeof *seasons);
    if (!seasons) return result;
    for (NSDictionary *e in [records[@"arrivals"] allValues]) {
        int target=[e[@"target"] intValue],end=[e[@"end"] intValue];
        int route=[e[@"route"] intValue],pit=[e[@"pitcher"] boolValue] ? 1 : 0;
        if ((unsigned)route>1 || !e[@"route"] || !acquisition_complete(e,year)) continue;
        double war=[e[@"war"] doubleValue];
        Observations *actual=&seasons[target-1801].actual[pit][route];
        actual->count++; actual->positive+=war>0;
        // First usable by the signing class of end, evaluated in end+1.
        if (end<last) {
            Observations *add=&seasons[end+1-1801].available[pit][route];
            add->count++; add->positive+=war>0;
        }
    }
    Observations history[2][2]={0};
    for (int t=1801;t<=last;t++) {
        Season *s=&seasons[t-1801];
        for (int i=0;i<2;i++) {
            Observations total={0};
            for (int r=0;r<2;r++) {
                history[i][r].count+=s->available[i][r].count;
                history[i][r].positive+=s->available[i][r].positive;
                total.count+=history[i][r].count;
                total.positive+=history[i][r].positive;
            }
            Observations fa=s->actual[i][0],trade=s->actual[i][1];
            double left=observed_factor(history[i][0],total);
            double right=observed_factor(history[i][1],total);
            if (!fa.count && !trade.count) continue;
            if (!fa.count || !trade.count || left==right) {
                result.insufficient++; continue;
            }
            long long diff=(long long)fa.positive*trade.count-(long long)trade.positive*fa.count;
            if (!diff) result.tied++;
            else if ((diff>0)==(left>right)) result.aligned++;
            else result.reversed++;
        }
    }
    free(seasons);
    return result;
}
