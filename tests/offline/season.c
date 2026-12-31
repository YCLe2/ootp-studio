// Adapter for the portable engine. All money passed to the adapter is in $M.
#include "planning/optimizer.h"
#include "planning/club_policy.h"
#include "decision.h"
#include "tradepolicy.h"
#include <stdlib.h>
#include <string.h>

static Cand players[MAXU];
static Item bids[MAXI];
static int count,options,ids[MAXU];
static LineupModel model={.games=162,.hit={.b=.149,.repl=40},.sp={.b=.14,.repl=40},
    .rp={.b=.062,.repl=40},.leverage={1.3,1.15,1,.9,.8,.7,.6,.5},.bench={.22,.17,.12,.08},
    .relief={.12,.07},.starters={.15,.1}};

void reset_team(void) {count=options=0;}
int add(int id,int pos,int stay,int price,int term,int own,double *grades) {
    if (count>=MAXU || pos<0 || pos>=SL_N || options>=MAXI || term>HY) return -1;
    int i=count++;
    ids[i]=i;
    Cand *p=players+i;
    *p=(Cand){.id=id,.bslot=pos,.pitcher=pos>=SL_SP,.stay=stay};
    for(int k=0;k<HY;k++) {
        for(int s=0;s<SL_N;s++) p->v[s][k]=-1;
        p->v[pos][k]=grades[k];
        if(pos<SL_DH) p->v[SL_DH][k]=grades[k]-4;
        if(pos==SL_SP) p->v[SL_RP][k]=grades[k]-2;
    }
    if(term) {
        Item *b=bids+options++;
        *b=(Item){.type=own?IT_RESIGN:IT_SIGN,.u=i,.group=i,.years=term,.stay=term,.aav=price};
        for(int k=0;k<term;k++) b->cost[k]=price;
    }
    return i;
}
double war(void) { return lineup_assign(&model,players,ids,count,0,NULL); }
int choose(double *money,double *result,int *chosen,double *premium) {
    Ctx f={.G=162,.line=money[7],.lgwar=money[6],.dpw=8e6,.budget=llround(money[0]*1e6),
        .wk={1.3,1.2,.9,.8,1},.measured=true,.shortlist=true,.slots=(int)money[8],
        .tax_line=llround(money[9]*1e6),.tax_rate=.30};
    for(int k=0;k<HY;k++) f.committed[k]=llround(money[k+1]*1e6);
    f.room0=f.budget-f.committed[0];
    double base=81+money[10]-f.lgwar;
    ClubPolicy c=club_policy(&USUAL,f.budget,f.room0,162,f.line,base,ncdf((base-f.line)/sqrt(40.5)));
    f.downside=c.downside; f.reserve=llround(f.budget*c.reserve_rate);
    for(int i=0;i<count;i++) for(int k=0;k<HY;k++)
        f.risk_sd[i][k]=(players[i].bslot==SL_RP?.23:.5)*(1+.15*k)*f.dpw;
    for(int i=0;i<SL_N;i++) f.need[i]=true;
    PlanView v={players,count,bids,options,&f,&model,NULL};
    PlanJob *j=plan_copy(&v);
    if(!j || !(money[11]?plan_solve(j):plan_shortlist(j))) {free(j);return -1;}
    double score,project[HY]; long long cost[HY];
    if(money[11]) score=j->best.score;
    if((!money[11] && !plan_optimize(&j->view,j->selected,&score,-1)) ||
       !isfinite(plan_evaluate(&j->view,j->selected,project,cost))) {free(j);return -1;}
    memcpy(j->best.cost,cost,sizeof cost);
    result[0]=c.reserve_rate; result[1]=c.downside;result[2]=project[0];
    result[3]=cost[0]/1e6;
    int n=0;
    for(int i=0;i<j->view.options;i++) if(j->selected[i]) {
        j->selected[i]=0;
        double without=money[11]?j->alternative[j->items[i].group].score:plan_evaluate(&j->view,j->selected,NULL,NULL);
        j->selected[i]=1;
        premium[n]=(score-without)/1e6;
        result[4+n]=plan_competing_bid(j,i,score-without,j->ceiling[i])/1e6;
        chosen[n++]=j->players[j->items[i].u].id;
    }
    free(j);
    return n;
}
int rental(double *x) {
    ClubPolicy c=club_policy(&USUAL,x[0],x[1],162,x[2],x[3],x[4]);
    return list_rental(c,x[4],x[5],x[6],x[7],8);
}
int trade(double *x,double *samples) {
    ClubPolicy c=club_policy(&USUAL,x[0],x[1],162,x[2],x[3],x[4]);
    TPolicy policy={.lambda=c.downside,.tail_share=.1,.loss_limit=1000,.max_gap=1000};
    TStats s=tp_stats(samples,NULL,512,.1,&policy);
    s.lo+=trade_opportunity(c,x[4]*october_series(162,x[2],x[3]),x[5]*october_series(162,x[2],x[3]+x[6]),x[4],x[5],x[6]);
    if (x[7]>0) s.lo+=bridge_credit(162,x[7],x[8],x[6]);
    return tp_decide(&s,&policy,1,.1,true,NULL)==TD_ACCEPT;
}
double gap(double *x) {
    ClubPolicy c=club_policy(&USUAL,x[0],x[1],162,x[2],x[3],x[4]);
    return gap_value(c,x[6],8,x[5],x[7]);
}
double late_gap(double *x) {
    ClubPolicy c=club_policy(&USUAL,x[0],x[1],162,x[2],x[3],x[4]);
    return gap_limit(c,x[6],8,x[5])-x[7]*x[5];
}
double succession(double *x) {
    return succession_gain(x[0],x[1],x[2],x[3]);
}

double late_cash(double *x) {
    return late_room(x[0],x[1],x[2],x[3]);
}
