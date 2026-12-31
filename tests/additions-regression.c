#include "../src/evaluation/asking.h"
#include "../src/planning/additions.h"
#include <assert.h>
#include <stdio.h>
#include "../src/planning/packages.h"
typedef struct { double gone, pull[5]; int never, calls; } Club;   // never: a man (from 1) the rules keep out
static bool club_takes(void *ctx,const int *pick,int n,double *ratio) {
    Club *c=ctx; c->calls++; *ratio=1+c->gone;
    for (int i=0;i<n;i++) { if (pick[i]+1==c->never) { *ratio=NAN; return false; } *ratio+=c->pull[pick[i]]; }
    return *ratio>1.001-1e-9;
}
// A club with no room for man 2: next to anyone he moves nothing, though alone he looked as good as the others.
static bool no_room(void *ctx,const int *pick,int n,double *ratio) {
    (void)ctx; double r=.997; for (int i=0;i<n;i++) if (pick[i]!=2) r+=pick[i]==3 ? .006 : .002;
    *ratio=r; return r>=1.001-1e-9;
}
static bool pair_up(void *ctx,const int *pick,int n,double *ratio) {   // the last two fill two places at once
    (void)ctx; static const double pull[]={.0005,.005,.0015,.002}; double r=.997; bool two=false,three=false;
    for (int i=0;i<n;i++) { r+=pull[pick[i]]; two|=pick[i]==2; three|=pick[i]==3; } if (two && three) r+=.0007;
    *ratio=r; return r>=1.001-1e-9;
}
int main(void) {
    Package offer={.assets={.nout=1,.npout=1,.cash_out=300}};
    TradeEval ev={.value_in=1000,.value_out=800,.gain=200,.coverage=1};
    assert(package_status(&offer,&ev)==PACKAGE_ESTIMATE);
    ev.r40[1]=41; ev.r40[2]=40;
    assert(package_status(&offer,&ev)==PACKAGE_ROSTER);
    ev.over_budget=true;
    assert(package_status(&offer,&ev)==PACKAGE_BUDGET);
    ev.coverage=.9;
    assert(package_status(&offer,&ev)==PACKAGE_UNKNOWN);
    ev.coverage=1; ev.gain=500;
    assert(package_status(&offer,&ev)==PACKAGE_UNKNOWN);
    ev.gain=200; offer.international=true;
    assert(package_status(&offer,&ev)==PACKAGE_UNKNOWN);
    ContractSet plans[]={
        {.room={.cash=3,.remaining={3},.open_now=1,.open_plan=0}},
        {.room={.cash=10,.remaining={6},.open_now=1,.open_plan=1},.delta=-4}
    };
    Addition a[]={
        {.id=11,.position=2,.due=10,.pay={6},.slot=true,.value=10},
        {.id=12,.position=2,.due=2,.value=4},
        {.id=13,.position=3,.due=8,.pay={6},.slot=true,.value=9}
    };
    AdditionPlan p;
    assert(additions_solve(plans,2,a,3,&p));
    assert(p.contract==1 && p.count==2 && p.value==9 && !p.room.cash && !p.room.remaining[0]);
    assert(additions_ceiling(plans,2,a,3,NULL,&p,1)==3);
    plans[1].room.remaining[0]=5;
    assert(additions_solve(plans,2,a,3,&p) && p.contract==0 && p.value==4);
    plans[1].room.remaining[0]=6;
    plans[1].room.open_now=0;
    assert(additions_solve(plans,2,a,3,&p) && p.contract==0);
    plans[1].room.open_now=1;
    a[2].id=12;
    assert(additions_solve(plans,2,a,3,&p) && p.count==1 && p.value==6);
    plans[1].signed_ids[0]=11; plans[1].signed_count=1;
    assert(additions_solve(plans,2,a,3,&p) && p.value==5);
    // For small markets enumerate every subset as an independent reference.
    Addition offers[]={
        {.id=1,.position=2,.due=3,.pay={1,0,0,0,2},.slot=true,.value=5},
        {.id=2,.position=2,.due=1,.value=2},
        {.id=3,.position=4,.due=2,.pay={1,0,0,0,1},.slot=true,.value=4},
        {.id=4,.position=11,.due=1,.pay={2},.slot=true,.value=3},
        {.id=5,.position=12,.due=1,.value=1}
    };
    for(int cash=0;cash<=8;cash++) for(int y=0;y<=4;y++)
    for(int last=0;last<=3;last++) for(int slots=0;slots<=3;slots++) {
        ContractSet set={.room={.cash=cash,.remaining={y,0,0,0,last},.open_now=slots,.open_plan=3}};
        int optimum=0;
        for(int m=0;m<32;m++) {
            if ((m&3)==3) continue;
            int due=0,first=0,fifth=0,used=0,value=0;
            for(int i=0;i<5;i++) if(m&(1<<i)) {
                due+=offers[i].due; first+=offers[i].pay[0]; fifth+=offers[i].pay[4];
                used+=offers[i].slot; value+=offers[i].value;
            }
            if(due<=cash && first<=y && fifth<=last && used<=slots && value>optimum) optimum=value;
        }
        assert(additions_solve(&set,1,offers,5,&p) && p.value==optimum);
    }
    Addition quoted={.id=99,.position=4,.due=10,.value=100};
    ContractSet cashset={.room.cash=39};
    addition_quote(&quoted,-1);
    assert(additions_solve(&cashset,1,&quoted,1,&p) && !p.count);
    addition_quote(&quoted,50);
    addition_quote(&quoted,30);
    addition_quote(&quoted,-1);
    assert(quoted.due==40 && quoted.value==70);
    assert(additions_solve(&cashset,1,&quoted,1,&p) && !p.count);
    cashset.room.cash=40;
    assert(additions_solve(&cashset,1,&quoted,1,&p) && p.count==1 && !p.room.cash);
    // Both additions compete for the same batting slot. Do not buy both.
    static AdditionRoster roster;
    roster.active=1; roster.count=2; roster.price=100; roster.fraction=.5;
    roster.model.hit=(WarScale){.repl=40,.b=.1};
    roster.model.games=162;
    for(int i=0;i<3;i++) for(int j=0;j<SL_N;j++) roster.players[i].v[j][0]=-1;
    roster.players[0].v[SL_SS][0]=40;
    roster.players[1].v[SL_SS][0]=60;
    roster.players[2].v[SL_SS][0]=55;
    Addition overlap[]={{.position=6,.id=1,.value=90,.due=10},{.position=4,.id=2,.value=65,.due=10}};
    ContractSet set={.room.cash=100};
    assert(additions_joint(&set,1,overlap,2,&roster,&p));
    assert(p.count==1 && p.picks[0]==0 && p.team_war==1);
    assert(fabs(additions_ceiling(&set,1,overlap,2,&roster,&p,0)-25)<1e-6);
    roster.enforce_active=true;
    assert(additions_joint(&set,1,overlap,2,&roster,&p) && !p.count);
    roster.vacancies=1;
    assert(additions_joint(&set,1,overlap,2,&roster,&p) && p.count==1 && !p.drops);
    roster.vacancies=0;
    roster.can_option[0]=true;
    roster.players[0].v[SL_SS][0]=-1;
    roster.players[0].v[SL_2B][0]=50;
    roster.players[1].v[SL_2B][0]=41;
    assert(additions_joint(&set,1,overlap,2,&roster,&p) && p.drops==1 && p.down[0]==0);
    assert(fabs(p.lost_war-.5)<1e-6 && fabs(p.value-40)<1e-6);
    roster.players[0].v[SL_2B][0]=65;
    assert(additions_joint(&set,1,overlap,2,&roster,&p) && !p.count);
    roster.players[0].v[SL_2B][0]=40;
    roster.players[0].pos=2;
    assert(additions_joint(&set,1,overlap,2,&roster,&p) && !p.count);
    // A package exchanges the incumbent for a market player. Its value
    // already includes that exchange. Only the incremental call-up counts.
    roster.players[0].pos=6; roster.players[0].id=3;
    roster.players[1].id=1; roster.players[2].id=2;
    roster.players[1].v[SL_2B][0]=60; roster.players[1].v[SL_SS][0]=-1;
    roster.can_option[0]=false;
    Package deal={.id=44,.assets={.nin=1,.in_ids={2},.nout=1,.out_ids={3},.cash_out=20}};
    TradeEval result={.gain=50,.value_in=80,.value_out=30,.coverage=1,.season_share=.5,
                      .r40={40,40,40},.pay={{0},{20,5}}};
    ContractSet choices[2]={{.room={.cash=100,.remaining={4}}},
        {.delta=-5,.room={.cash=40,.remaining={5}}}};
    Package other={.id=45,.assets={.nin=1,.in_ids={4},.in_keep={35},.cash_out=10}},pair;
    assert(package_pair(&deal,&other,&pair) && pair.assets.nin==2 &&
           pair.assets.cash_out==30 && pair.assets.in_keep[1]==35);
    other.assets.in_ids[0]=3;
    assert(!package_pair(&deal,&other,&pair));
    other.assets.in_ids[0]=4;
    other.assets.npout=deal.assets.npout=1;
    other.assets.pout[0]=deal.assets.pout[0]=(TradePick){2,7};
    assert(!package_pair(&deal,&other,&pair));
    other.assets.pout[0].team=8;
    assert(package_pair(&deal,&other,&pair) && pair.assets.npout==2);
    static Packages market;
    market.count=6;
    double scores[PACKAGE_LIMIT]={100,90,80,70,60,50};
    for (int i=0;i<6;i++) market.items[i]=(Package){.id=i+1,
        .assets={.nin=1,.in_ids={100+i},.nout=1,.out_ids={i<4 ? 1 : i}}};
    int eligible=0;
    PackagePair shortlist[PAIR_LIMIT];
    assert(package_shortlist(&market,scores,shortlist,&eligible)==PAIR_LIMIT);
    assert(eligible==9 && shortlist[0].left==0 && shortlist[0].right==4);
    scores[4]=scores[5]=-INFINITY;
    assert(!package_shortlist(&market,scores,shortlist,&eligible) && !eligible);
    for (int i=0;i<6;i++) {
        scores[i]=100-i;
        market.items[i].assets.out_ids[0]=20+i;
    }
    assert(package_shortlist(&market,scores,shortlist,&eligible)==8 && eligible==15);
    for (int i=0;i<6;i++) assert(shortlist[i].right<4);
    PackagePlan joint;
    assert(package_plan(&deal,&result,choices,2,overlap,1,&roster,&joint));
    assert(joint.plan.contract==1 && joint.plan.count==0 && joint.plan.value==45);
    // The first contract cannot pay year two. The joint estimate must
    // not rely on two offers funding one another before either closes.
    assert(joint.feasible==2u);
    ContractSet order[2]={choices[0],choices[1]};
    assert(package_order(order,2,joint.feasible,0)==2u);
    assert(!isfinite(order[0].delta) && order[1].delta==-5);
    assert(!package_order(order,2,0,0));
    order[1]=choices[1];
    assert(package_order(order,2,0,2u)==2u);
    roster.vacancies=1;
    assert(package_plan(&deal,&result,choices,2,overlap,1,&roster,&joint));
    assert(joint.plan.count==1 && joint.plan.picks[0]==0 && joint.plan.room.cash==0);
    assert(joint.plan.value==135 && joint.plan.room.remaining[0]==0);
    choices[1].signed_count=1; choices[1].signed_ids[0]=3;
    assert(!package_plan(&deal,&result,choices,2,overlap,1,&roster,&joint));
    choices[1].signed_count=0;
    deal.assets.out_ids[0]=1;
    assert(package_plan(&deal,&result,choices,2,overlap,1,&roster,&joint) && !joint.plan.count);
    deal.need_registration=1;
    assert(!package_plan(&deal,&result,choices,2,overlap,1,&roster,&joint));
    deal.need_registration=0;
    roster.vacancies=0;
    assert(!package_plan(&deal,&result,choices,2,overlap,1,&roster,&joint));
    roster.can_option[0]=true;
    assert(package_plan(&deal,&result,choices,2,overlap,1,&roster,&joint));
    assert(joint.ndrops==1 && joint.original[0]==0 && joint.plan.count==0);
    overlap[1].pay[4]=1;
    assert(!package_plan(&deal,&result,choices,2,overlap,1,&roster,&joint));
    overlap[1].pay[4]=0;
    result.r40[1]=41;
    assert(!package_plan(&deal,&result,choices,2,overlap,1,&roster,&joint));
    assert(roster.players[0].id==3 && choices[1].room.cash==40);
    static TradeProjection projection;
    projection.model=roster.model;
    projection.count=1; projection.side[0]=2; projection.stay[0]=3;
    projection.players[0].id=77;
    Signings sign={.count=1,.players={{.id=88,.stay=1}}};
    for (int k=0;k<SL_N;k++) {
        projection.players[0].v[k][1]=-1;
        sign.players[0].ratings[k][0]=-1;
    }
    projection.players[0].v[SL_SS][1]=60;
    sign.players[0].ratings[SL_SS][0]=65;
    projection.original[1]=2; projection.price[1]=100;
    assert(fabs(lineup_overlap(&projection,&sign)+200)<1e-6);
    sign.players[0].ratings[SL_SS][0]=-1;
    sign.players[0].ratings[SL_2B][0]=65;
    assert(fabs(lineup_overlap(&projection,&sign))<1e-6);
    {   // a price: my cheapest package the club takes. Its verdict is a ratio, 1 when nothing changes for it
        AskChip chips[]={ {100,.010}, {10,.004}, {15,.005}, {60,.0085}, {1,.0001} };
        Club club={.gone=-.0075,.pull={.010,.004,.005,.0085,.0001}};
        Asking x=ask_search(chips,5,.9925,1.001,club_takes,&club,40);
        assert(x.n==2 && x.pick[0]+x.pick[1]==3 && x.value==25);                  // two lesser men before the one it likes
        club.gone=-.0095; x=ask_search(chips,5,.9905,1.001,club_takes,&club,40);   // 10.5 needed: the best man and a throw-in
        assert(x.n==2 && x.value==70);
        club.gone=-.5; x=ask_search(chips,5,.5,1.001,club_takes,&club,40);
        assert(x.n==0 && club.calls<200);                                         // nothing I have is enough
        club=(Club){.gone=-.0075,.pull={.010,.004,.0005,.0085,.0001}};            // the second man helps less next to the first: it asks again
        x=ask_search(chips,5,.9925,1.001,club_takes,&club,40);
        assert(x.n==1 && x.pick[0]==3 && x.value==60);
        club=(Club){.gone=-.0075,.pull={.010,.004,.005,.0085,.0001},.never=2};    // a man the rules keep out of the deal
        x=ask_search(chips,5,.9925,1.001,club_takes,&club,40);
        assert(x.n==1 && x.value==60);
    }
    {   // men count for more once they make up for a loss: a club that takes my best three is not written off for what each moved it alone
        AskChip chips[]={ {100,.004}, {10,.001}, {60,.003} };
        Club club={.gone=-.0075,.pull={.008,.002,.006}};
        Asking x=ask_search(chips,3,.9925,1.001,club_takes,&club,40);
        assert(x.n==2 && x.value==110);
    }
    {   // a package refused because of one man does not count against the man beside him
        AskChip chips[]={ {10,.002}, {10.5,.002}, {1,.002}, {100,.006} };
        Asking x=ask_search(chips,4,.997,1.001,no_room,NULL,40);
        assert(x.n==2 && x.value==20.5);
    }
    {   // a man worth more in this very trade than he looked by himself is found; so are two who do more together
        AskChip chips[]={ {5,.001}, {50,.005}, {3,.0015}, {4,.002} };
        Club club={.gone=-.004,.pull={.006,.005,.0015,.002}};
        Asking x=ask_search(chips,4,.996,1.001,club_takes,&club,60);
        assert(x.n==1 && x.pick[0]==0 && x.value==5);
        x=ask_search(chips,4,.997,1.001,pair_up,NULL,60);
        assert(x.n==2 && x.value==7);
    }
    {   // whom to go for: the most left after the cheapest men the club would take for him
        AskChip mine[]={ {100,.010}, {10,.004}, {15,.005}, {0,.0005} };
        SwapMan his[]={ {120,.0095}, {60,.0040}, {30,.0080}, {5,.0001} };
        Swap s[8]; int n=swap_plan(mine,4,his,4,.0010,s,8);
        assert(n>0 && s[0].n==2 && s[0].in[0]+s[0].in[1]==1 && s[0].in[0]!=s[0].in[1]);      // both good ones for my best and the next: 180 less 115 is more than either alone
        for (int i=1;i<n;i++) assert(s[i].net<=s[i-1].net && s[i].net>0);
        n=swap_plan(mine,4,his+1,1,.0010,s,8); assert(n==1 && s[0].n==1 && s[0].in[0]==0 && s[0].net==45);
        his[0].push=.5; n=swap_plan(mine,4,his,1,.0010,s,8); assert(!n);                       // out of reach whatever I offer
    }
    {   // next to a loss my men move it more than alone, and a third man may be what makes it
        AskChip mine[]={ {100,.010}, {10,.004}, {15,.005}, {2,.001} };
        SwapMan one={60,.0095,0}; Swap s[8];
        assert(swap_plan(mine,4,&one,1,.0010,s,8)==0);                                        // 10.5 needed: 102 at least for a man worth 60
        one.lift=2; assert(swap_plan(mine,4,&one,1,.0010,s,8)==1 && s[0].net==43);            // 5.25 needed: the third and the last
        AskChip three[]={ {5,.003}, {6,.003}, {7,.003} }; one=(SwapMan){60,.0075,1};
        assert(swap_plan(three,3,&one,1,.0010,s,8)==1 && s[0].net==42);                       // all three
    }
    {   // what I give up counts in the plan, and a cash price on the table replaces it
        Addition p={.id=9,.value=100}; addition_package(&p,30); assert(p.priced && p.value==70 && p.give==30);
        addition_quote(&p,-1); assert(p.ask==0 && p.priced);
        addition_quote(&p,50); assert(p.ask==50 && !p.priced && p.give==0 && p.value==50 && p.due==50);
        Addition none={.id=9,.value=100}; addition_package(&none,-1); assert(none.ask==-1 && none.value==100);
    }
    puts("PASS FA portfolio substitution, shared cash, salaries, slots and duplicate players");
}
