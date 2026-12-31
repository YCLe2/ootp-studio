#include <string.h>
#include "../src/planning/optimizer.h"
#include <time.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
static uint32_t seed=881;
static unsigned draw(unsigned limit) {
    seed=seed*1664525u+1013904223u;
    return (seed>>8)%limit;
}
int main(void) {
    static Cand players[MAXU];
    static Item options[MAXI];
    static LineupMemo cache;
    LineupModel model={.games=162,.hit={.b=.15,.repl=40},.sp={.b=.15,.repl=40}};
    Ctx funds={.G=162,.dpw=8e6,.wk={1,1,1,1,1},.budget=120000000,.room0=120000000,.slots=12};
    clock_t start=clock();
    for (int test=0;test<32;test++) {
        int n=12+draw(37);
        for(int i=0;i<n;i++) {
            players[i]=(Cand){.pitcher=i%3==0};
            int slot=players[i].pitcher ? SL_SP : draw(9);
            for(int k=0;k<HY;k++) for(int s=0;s<SL_N;s++)
                players[i].v[s][k]=s==slot ? 40+(int)draw(25) : -1;
            for(int j=0;j<3;j++) {
                int cost=(1+draw(10))*1000000;
                Item t={.u=i,.type=i%2 ? IT_SIGN : IT_RESIGN,.group=i,.stay=j+1};
                for(int k=0;k<t.stay;k++) t.cost[k]=cost;
                options[i*3+j]=t;
            }
        }
        memset(&cache,0,sizeof cache);
        PlanView view={players,n,options,3*n,&funds,&model,&cache};
        uint8_t selected[MAXI]; double score;
        if (!plan_optimize(&view,selected,&score,test%4 ? -1 : 0)) return 1;
        printf("%d %.17g",test,score);
        for (int i=0;i<3*n;i++) if (selected[i]) printf(" %d",i);
        puts("");
    }
    fprintf(stderr,"32 portfolios %.3f CPU seconds\n",(double)(clock()-start)/CLOCKS_PER_SEC);
}
