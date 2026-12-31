#include "../src/planning/optimizer.h"
#include <assert.h>
#include <string.h>
#include "../src/planning/contract_report.h"
#include <stdio.h>
#include <stdlib.h>

bool g_player_name(uint8_t *player,char *out,size_t cap) { return false; }
// The league's places for foreigners: three pitchers and a hitter are up, every one worth his money.
static int chosen_foreigners(int all,int pitchers,int hitters,int seated,int *arms,double *worst) {
    static Cand men[5]; memset(men,0,sizeof men); Item deal[4]={0};
    for (int j=0;j<5;j++) for (int s=0;s<SL_N;s++) for (int y=0;y<HY;y++) men[j].v[s][y]=-1;
    for (int j=0;j<5;j++) { men[j].foreign=true; men[j].pitcher=j<3; men[j].v[j<3 ? SL_SP : j==3 ? SL_SS : SL_CF][0]=j==1 ? 55 : 65; }
    men[4].stay=seated; if (!seated) men[4].foreign=false;   // one more already under contract
    for (int j=0;j<4;j++) deal[j]=(Item){.u=j,.group=j,.type=IT_RESIGN,.years=1,.stay=1,.aav=1000000,.cost={1000000}};
    Ctx f={.G=162,.dpw=8e6,.wk={1,1,1,1,1},.slots=9,.budget=50e6,.room0=50e6,.foreigners={all,pitchers,hitters}};
    LineupModel m={.hit={.b=.2,.repl=38},.sp={.b=.17,.repl=38},.games=162};
    PlanView v={men,5,deal,4,&f,&m,NULL}; unsigned char sel[MAXI]; double score;
    assert(plan_optimize(&v,sel,&score,-1)); *arms=sel[0]+sel[1]+sel[2]; *worst=sel[1];
    unsigned char four[MAXI]={1,1,1,1}; if (all==3) assert(!isfinite(plan_evaluate(&v,four,NULL,NULL)) && !strcmp(plan_constraint(&v,four),"외인 한도 초과"));
    return *arms+sel[3];
}
static unsigned dice=7;
static int roll(int n) { dice=dice*1103515245u+12345u; return (int)(dice>>16)%n; }
int main(void) {
    int arms; double worst;
    assert(chosen_foreigners(0,0,0,0,&arms,&worst)==4 && chosen_foreigners(4,0,0,0,&arms,&worst)==4);   // no limit, or room for all
    assert(chosen_foreigners(3,2,2,0,&arms,&worst)==3 && arms==2 && !worst);   // two of the three arms, and not the weakest
    assert(chosen_foreigners(3,0,0,0,&arms,&worst)==3 && !worst && chosen_foreigners(4,2,0,0,&arms,&worst)==3 && arms==2);
    assert(chosen_foreigners(3,2,2,1,&arms,&worst)==2);   // the one under contract has a place already
    assert(chosen_foreigners(-1,0,0,0,&arms,&worst)==0 && chosen_foreigners(-1,0,0,1,&arms,&worst)==0);   // none allowed any more
    Cand roster[2]={0};
    for(int j=0;j<2;j++) for(int s=0;s<SL_N;s++) for(int y=0;y<HY;y++)
        roster[j].v[s][y]=-1;
    roster[0].v[SL_SS][0]=44;
    roster[1].pitcher=true;
    roster[1].v[SL_SP][0]=roster[1].v[SL_SP][1]=50;
    Item options[]={
        {.type=IT_RESIGN,.stay=1,.cost={9000000}},
        {.u=1,.group=1,.type=IT_SIGN,.stay=1,.cost={8000000}},
        {.u=1,.group=1,.type=IT_SIGN,.stay=2,.cost={7000000,7000000}}
    };
    Ctx funds={.G=162,.dpw=8e6,.wk={1,1,1,1,1},.slots=2,.budget=17e6,.reserve=5e6,.room0=17e6};
    LineupModel model={.hit={.b=.2,.repl=38},.sp={.b=.17,.repl=38},.games=162};
    PlanView plan={roster,2,options,3,&funds,&model,NULL};
    unsigned char pick[MAXI]; double score;
    assert(plan_optimize(&plan,pick,&score,-1) && !pick[0] && !pick[1] && pick[2]);
    PlanJob *saved=plan_copy(&plan);
    assert(saved);
    funds.committed[1]=12000000;
    assert(plan_solve(saved));
    assert(saved->selected[2] && !saved->selected[0] && !saved->selected[1]);
    assert(saved->without[1][0] && !saved->without[1][1] && !saved->without[1][2]);
    assert(saved->best.score==plan_evaluate(&saved->view,saved->selected,NULL,NULL));
    assert(saved->alternative[1].score==plan_evaluate(&saved->view,saved->without[1],NULL,NULL));
    assert(saved->ceiling[2]>=options[2].aav && saved->items[2].aav==options[2].aav);
    assert(!saved->no_fa[2] && saved->internal.score==saved->baseline.score);
    unsigned char trial[MAXI]={0,1,0};
    assert(saved->terms[1].score==plan_evaluate(&saved->view,trial,NULL,NULL));
    assert(saved->terms[2].score==saved->best.score);
    assert(!isfinite(saved->terms[0].score) && saved->terms[0].wins[0]>saved->best.wins[0]);
    assert(saved->terms[0].cost[0]==16000000);
    assert(saved->future[0].sp[0]==1 && saved->future[1].sp[0]==1);
    assert(saved->future[2].sp[0]==-1 && saved->own.sp[0]==-1);
    assert(saved->replacement[1].hit[SL_SS]==0 && saved->replacement[1].sp[0]==-1);
    static StoveReport report;
    save_contract_set(&saved->view,&report,saved->selected,saved->selected,
                      saved->best.score,saved->best.score,saved->best.cost);
    assert(report.nsets==1 && report.sets[0].room.open_plan==1);
    assert(report.sets[0].room.cash==10000000 && report.sets[0].room.remaining[0]==5000000);
    assert(report.signings[0].count==1 && report.signings[0].players[0].stay==2);
    assert(report.signings[0].players[0].ratings[SL_SP][0]==50);
    unsigned char over[MAXI]={1,0,1};
    assert(!strcmp(plan_constraint(&saved->view,over),"계획 예산 초과"));
    free(saved);
    funds.shortlist=true;
    Item pool[26]={0};
    for(int i=0;i<26;i++) pool[i]=(Item){.type=IT_SIGN,.group=i,.u=1,.stay=1,.cost={26000-i*1000}};
    plan.items=pool; plan.options=26;
    roster[1].bslot=SL_SP;
    saved=plan_copy(&plan);
    assert(saved && plan_shortlist(saved) && saved->view.options==FA_SEARCH);
    assert(saved->items[0].group==0 && saved->items[FA_SEARCH-1].group==25);
    free(saved);
    roster[1].bslot=SL_RP;
    saved=plan_copy(&plan);
    assert(saved && plan_shortlist(saved) && saved->view.options==FA_SEARCH && saved->items[FA_SEARCH-1].group==25);
    free(saved);
    funds.shortlist=false; roster[1].bslot=0; plan.items=options; plan.options=3;
    assert(plan_optimize(&plan,pick,&score,-1) && !pick[0] && pick[1] && !pick[2]);
    assert(plan_optimize(&plan,pick,&score,1) && pick[0] && !pick[1] && !pick[2]);
    funds.slots=0;
    assert(plan_optimize(&plan,pick,&score,-1) && !pick[0] && !pick[1] && !pick[2]);
    // Same $30M starter and same projection. Only the money available
    // and distance from the playoff line vary.
    funds=(Ctx){.G=162,.dpw=8e6,.wk={1,1,1,1,1},.slots=2,.budget=300e6,
                .reserve=15e6,.room0=100e6,.line=88,.committed={180000000}};
    Item star={.type=IT_SIGN,.u=1,.stay=1,.years=1,.aav=30000000,.cost={30000000}};
    plan.items=&star; plan.options=1;
    roster[1].bslot=SL_SP;
    roster[1].v[SL_SP][0]=58;
    assert(plan_title_chance(&funds,88)>plan_title_chance(&funds,81));
    assert(plan_optimize(&plan,pick,&score,-1) && pick[0]);
    saved=plan_copy(&plan);
    assert(saved && plan_solve(saved) && saved->ceiling[0]>30000000);
    // Hold the ceiling and advantage fixed to isolate the bidding policy.
    int win_now=plan_competing_bid(saved,0,100000,32000000);
    saved->funds.wk[0]=.6;
    int rebuild=plan_competing_bid(saved,0,100000,32000000);
    assert(win_now>rebuild && rebuild>=star.aav && win_now<=32000000);
    saved->items[0].st=1;
    assert(plan_competing_bid(saved,0,100000,32000000)==star.aav);
    free(saved);
    funds.room0=30e6;
    assert(plan_optimize(&plan,pick,&score,-1) && !pick[0]);
    funds.room0=100e6; funds.line=105;
    assert(plan_optimize(&plan,pick,&score,-1) && !pick[0]);
    funds.line=88; funds.tax_line=180e6; funds.tax_rate=.5;
    assert(plan_optimize(&plan,pick,&score,-1) && !pick[0]);
    funds.tax_rate=0;
    // A multi-year, above-minimum reliever fills a hole but has no
    // marginal value behind a stronger incumbent with all leverage.
    star=(Item){.type=IT_SIGN,.u=1,.stay=5,.years=5,.aav=15000000,
                .cost={15000000,15000000,15000000,15000000,15000000}};
    model.rp=(WarScale){.b=.1,.repl=38}; model.leverage[0]=1;
    roster[1].bslot=SL_RP;
    for (int k=0;k<HY;k++) {
        roster[1].v[SL_SP][k]=-1;
        roster[1].v[SL_RP][k]=60;
    }
    saved=plan_copy(&plan);
    assert(saved && plan_solve(saved) && saved->selected[0] && saved->ceiling[0]>star.aav);
    // A hard-to-replace starter/reliever can use more of the negotiated
    // range than a redundant player. The replacement plan sets the ceiling.
    int cap=saved->ceiling[0];
    double advantage=saved->best.score-saved->alternative[star.group].score;
    int urgent=plan_competing_bid(saved,0,advantage,cap);
    assert(urgent>star.aav && urgent<=cap);
    saved->items[0].type=IT_RESIGN;
    assert(plan_competing_bid(saved,0,advantage,cap)==urgent);
    saved->items[0].type=IT_SIGN;
    assert(plan_competing_bid(saved,0,0,cap)==star.aav);
    assert(plan_competing_bid(saved,0,100e6,15500000)==15500000);
    saved->funds.committed[4]=saved->funds.budget-saved->funds.reserve-star.aav;
    assert(plan_competing_bid(saved,0,100e6,15500000)==star.aav);
    free(saved);
    star.type=IT_RESIGN;
    assert(plan_optimize(&plan,pick,&score,-1) && pick[0]);
    star.type=IT_SIGN;
    funds.committed[4]=275000000;
    assert(plan_optimize(&plan,pick,&score,-1) && !pick[0]);
    funds.committed[4]=0; funds.room0=14999999;
    assert(plan_optimize(&plan,pick,&score,-1) && !pick[0]);
    funds.room0=100e6;
    roster[0].pitcher=true; roster[0].stay=HY;
    for (int k=0;k<HY;k++) roster[0].v[SL_RP][k]=65;
    assert(plan_optimize(&plan,pick,&score,-1) && !pick[0]);
    {   // one man wanted for two places: he fills one of them
        Item two[2]={star,star}; two[0].group=0; two[1].group=1;
        PlanView both=plan; both.items=two; both.options=2; both.cache=NULL; uint8_t sel[MAXI]={1,0};
        roster[0].pitcher=false; roster[0].stay=0;
        assert(isfinite(plan_evaluate(&both,sel,NULL,NULL)));
        sel[1]=1; assert(!isfinite(plan_evaluate(&both,sel,NULL,NULL)));
    }
    {   // a club with 27 men of its own to decide on, each worth keeping and nearly free: nobody is left out for want of steps
        enum { OWN=27 }; static Item own[OWN]; static LineupMemo memo; uint8_t kept[MAXI]; int n=0;
        for (int i=0;i<OWN;i++) own[i]=(Item){.u=1,.group=i,.type=IT_TENDER,.years=1,.beyond_value=1e6,.aav=40000,.cost={40000}};
        Ctx rich=funds; rich.slots=OWN; rich.budget=1000000000; rich.room0=1000000000; memset(rich.committed,0,sizeof rich.committed);
        PlanView club=plan; club.items=own; club.options=OWN; club.funds=&rich; club.cache=&memo;
        assert(plan_optimize(&club,kept,&score,-1)); for (int i=0;i<OWN;i++) n+=kept[i]; assert(n==OWN);
    }
    {   // what the memo remembers is what working each roster out anew gives, to the last bit
        enum { MEN=90, DEALS=80 }; static Cand men[MEN]; static Item deals[DEALS]; static LineupMemo memo; int fits=0;
        for (int i=0;i<MEN;i++) {
            men[i]=(Cand){.pitcher=roll(2),.foreign=!roll(8),.stay=roll(3) ? 0 : roll(HY+1)};
            for (int s=0;s<SL_N;s++) for (int k=0;k<HY;k++) men[i].v[s][k]=(s>=SL_SP)==men[i].pitcher && roll(3) ? 35+roll(300)/10.f : -1;
            for (int k=0;k<HY;k++) men[i].sd[k]=roll(60)/10.f;
        }
        for (int i=0;i<DEALS;i++) { deals[i]=(Item){.u=i,.group=i,.type=roll(4),.from=men[i].stay,.years=1+roll(HY),.beyond_value=roll(1000)}; deals[i].stay=deals[i].from+deals[i].years; for (int k=deals[i].from;k<HY && k<deals[i].stay;k++) deals[i].cost[k]=1000*roll(5000); }
        Ctx f={.G=144,.dpw=4e6,.line=80,.wk={1,.9,.8,.7,.6},.slots=5,.budget=400000000,.room0=400000000,.foreigners={4,3,3}};
        LineupModel m={.hit={.b=.2,.c=.001,.repl=38,.pt=.01,.pm=50},.sp={.b=.17,.repl=38},.rp={.b=.06,.repl=38},.games=144,.leverage={2,1.5,1,1,.8,.7,.6,.5},.relief={.3,.2},.bench={.4,.3,.2,.1},.starters={.3,.2}};
        PlanView with={men,MEN,deals,DEALS,&f,&m,&memo},anew=with; anew.cache=NULL;
        for (int t=0;t<4000;t++) {
            uint8_t sel[MAXI]={0}; double a[HY]={0},b[HY]={0}; for (int i=0,n=roll(14);i<n;i++) sel[roll(DEALS)]=1;
            double x=plan_evaluate(&with,sel,a,NULL),y=plan_evaluate(&anew,sel,b,NULL); assert(!memcmp(&x,&y,sizeof x) && !memcmp(a,b,sizeof a)); fits+=isfinite(x)!=0;
        }
        assert(fits>500 && fits<4000);
    }
    puts("PASS FA contention, payroll, tax, bid ceiling, five-year relief and roster overlap");
    puts("PASS joint market, term, budget, exclusion and registration");
}
