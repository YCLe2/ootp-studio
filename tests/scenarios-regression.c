#include "../src/evaluation/scenarios.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
int main(void) {
    LineupModel model={.hit={.b=.2,.repl=40},.games=162};
    Cand roster[1]={0};
    roster[0].v[SL_SS][0]=50;
    roster[0].sd[0]=5;
    Cand before[1]; memcpy(before,roster,sizeof before);
    Path p={.n=1,.sign=1,.inside={true},.wt={1e6},.ws=model.hit,.v={50},.sd={5}};
    uint8_t side[]={2}; int stay[]={1}; float vs[1][SL_N][HY];
    double w[]={1,0,0,0,0};
    TradeAssets a={.seed=42,.reopt_s=-1};
    TradeEval x={0},y={0};
    trade_scenarios(&model,&a,&x,roster,side,stay,1,vs,&p,1,NULL,0,w,1e6,1e6,1,.5);
    trade_scenarios(&model,&a,&y,roster,side,stay,1,vs,&p,1,NULL,0,w,1e6,1e6,1,.5);
    assert(x.nsc==TA_SC && x.gain_sd>0 && !memcmp(x.sc,y.sc,sizeof x.sc));
    p.q=1; a.reopt_s=5;
    y=(TradeEval){0};
    trade_scenarios(&model,&a,&y,roster,side,stay,1,vs,&p,1,NULL,0,w,1e6,1e6,1,.5);
    assert(y.inj_mean<0 && y.nfull>0 && !memcmp(before,roster,sizeof before));
    // a lost season that also takes talent: the season itself costs the same, the ones after it cost more
    Path two={.n=2,.sign=1,.inside={true,true},.k={0,1},.wt={1e6,1e6},.ws=model.hit,.v={50,50},.sd={5,5}};
    uint8_t first[16]={1,0},last[16]={0,1};
    double plain=path_val(&two,0,first,.5,false),late=path_val(&two,0,last,.5,false);
    two.drop=4;
    assert(path_val(&two,0,first,.5,false)<plain-1 && fabs(path_val(&two,0,last,.5,false)-late)<1e-6);
    assert(fabs(path_val(&two,0,first,.5,false)-(plain-1e6*(war_of(model.hit,50)-war_of(model.hit,46))))<1e-6);
    roster[0].v[SL_SS][1]=50; roster[0].sd[1]=5; w[1]=1; stay[0]=2; two.q=1; memcpy(before,roster,sizeof before);
    TradeEval kept={0},fell={0};   // the re-optimised rosters must see the fall too, or the residual takes it back
    trade_scenarios(&model,&a,&fell,roster,side,stay,1,vs,&two,1,NULL,0,w,1e6,1e6,1,.5);
    two.drop=0; trade_scenarios(&model,&a,&kept,roster,side,stay,1,vs,&two,1,NULL,0,w,1e6,1e6,1,.5);
    assert(fell.inj_mean<kept.inj_mean && fabs(fell.resid_mean-kept.resid_mean)<(kept.inj_mean-fell.inj_mean)/2 && !memcmp(before,roster,sizeof before));
    puts("PASS talent lost to injuries, trade draws, injury loss and roster restoration");
}
