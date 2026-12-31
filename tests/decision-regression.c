#include "../src/evaluation/outcomes.h"
#include "../src/core/calendar.h"
#include "../src/evaluation/forecast.h"
#include "../src/planning/additions.h"
#include "../src/decision.h"
#include "../src/planning/club_policy.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    const ClubField usual=club_field(NULL,0,NULL,0,0,0,0);
    assert(usual.rich==.25 && usual.weak==.4 && usual.strong==.6 && usual.favourite==.20);
    {   // the same 20% of room is plenty where nobody has any, and little where everybody has more
        double poor[6]={0,.01,.02,.02,.03,.04},wealthy[6]={.2,.3,.4,.5,.5,.6},rate[6]={.45,.47,.49,.51,.53,.55};
        ClubField a=club_field(poor,6,rate,6,162,86,.02),b=club_field(wealthy,6,rate,6,162,86,.02);
        assert(a.rich<.05 && b.rich>.4 && a.weak==.45 && a.strong==.55 && a.favourite>0 && a.favourite<.5);
        assert(club_policy(&a,100e6,20e6,162,86,85,.4).flexibility==1 && club_policy(&b,100e6,20e6,162,86,85,.4).flexibility<.5);
        // the best club of an even league is as strong as they come there
        assert(club_policy(&a,100e6,20e6,162,86,.55*162,.6).strength>.999 && club_policy(&usual,100e6,20e6,162,86,.55*162,.6).strength<.8);
        assert(club_field(poor,6,rate,6,162,86,.10).rich==.10);   // never less than a win costs
    }
    ClubPolicy rich=club_policy(&usual,300e6,95e6,162,88,100,.97);
    ClubPolicy tight=club_policy(&usual,300e6,3e6,162,88,100,.97);
    ClubPolicy weak=club_policy(&usual,300e6,95e6,162,88,70,.03);
    assert(rich.reserve_rate>=.02 && tight.reserve_rate>rich.reserve_rate && weak.reserve_rate>rich.reserve_rate);
    assert(rich.downside>=.15 && tight.downside>rich.downside && weak.downside>rich.downside);
    ClubPolicy low=club_policy(&usual,100e6,0,162,88,60,0);
    assert(fabs(low.reserve_rate-.08)<1e-9 && fabs(low.downside-.4)<1e-9);
    assert(gap_value(rich,2,8e6,.5,10e6)>0);
    assert(gap_value(tight,2,8e6,.5,10e6)<0 && gap_value(weak,2,8e6,.5,10e6)<0);
    assert(gap_value(rich,2,8e6,.1,10e6)<0 && gap_value(rich,0,8e6,.5,1e6)<0);
    assert(list_rental(weak,.03,.02,.1,3e6,8e6));
    assert(!list_rental(weak,.03,.01,2,3e6,8e6));
    assert(!list_rental(rich,.97,.96,.1,3e6,8e6));
    assert(!list_rental(weak,-1,0,0,3e6,8e6));
    assert(trade_title_value(.10,.13,1,2)==1);
    assert(trade_title_value(.10,.13,0,2)==0);
    assert(trade_title_value(.13,.10,0,-2)==-1);
    puts("PASS club cash, contention, reserve, downside, rental and short-term value");
    assert(fabs(forecast_team(101,162)-97)<1e-9);
    assert(fabs(forecast_team(61,162)-65)<1e-9);
    assert(forecast_team(50,100)==50);
    assert(isnan(forecast_team(NAN,162)) && isnan(forecast_team(170,162)));
    Observations all={100,50};
    assert(observed_range((Observations){0}).high==1);
    assert(fabs(observed_range((Observations){10,0}).high-.27754)<.001);
    assert(observed_factor((Observations){20,12},all)==1);
    assert(observed_factor((Observations){20,20},(Observations){21,20})==1);
    assert(observed_factor((Observations){19,19},all)==1);
    assert(observed_factor((Observations){20,20},all)==1.10);
    assert(observed_factor((Observations){20,0},all)==.90);
    assert(observed_factor(all,all)==1);
    assert(days_from_civil(2032,3,1)-days_from_civil(2032,2,28)==2);
    assert(draft_remaining(500,501)==0 && draft_remaining(-1,0)==0);
    assert(draft_remaining(500,400)==100);
    assert(!rotation_role(true,49) && rotation_role(true,50) && !rotation_role(false,80));
    assert(camp_retention(0,0)==.5 && camp_retention(1,0)<1 && camp_retention(0,1)>0);
    AdditionRoom room={.open_now=1,.open_plan=1,.cash=100,.remaining={200,50,0,-1,100}};
    int pay[5]={200,50};
    assert(addition_fits(&room,100,pay,true));
    assert(!addition_fits(&room,101,pay,true));
    pay[1]=51; assert(!addition_fits(&room,99,pay,true)); pay[1]=0;
    room.open_plan=0; assert(!addition_fits(&room,0,pay,true));
    room.open_plan=1; room.open_now=0; assert(!addition_fits(&room,0,pay,true));
    ForecastErrors errors={0};
    forecast_observe(&errors,2031,2031,162,162,80,100);
    forecast_observe(&errors,2029,2031,162,161,80,100);
    assert(!errors.n);
    forecast_observe(&errors,2028,2031,100,100,50,54);
    forecast_observe(&errors,2029,2031,150,150,75,81);
    assert(forecast_adjust(errors,80,150)==80);
    forecast_observe(&errors,2030,2031,100,100,50,54);
    assert(forecast_adjust(errors,80,150)==83);
    assert(forecast_adjust(errors,149,150)==150);
    assert(!starter_eligible(49) && starter_eligible(50) && !starter_eligible(0));
    assert(stamina_rating(90, 100, 20) == 45);
    assert(stamina_rating(88, 100, 20) == 44);
    assert(!starter_eligible(stamina_rating(0, 100, 20)));
    // $12M available after reserve. Cannot simultaneously retain SS and sign SP.
    assert(!plan_fits(17000000, 5000000, 0, 17000000));
    assert(plan_fits(17000000, 5000000, 0, 9000000));
    assert(plan_fits(22000000, 5000000, 0, 17000000));
    assert(!plan_fits(22000000, 5000000, 1, 17000000));
    assert(season_value(2, 8000000, 1, 8000000, 0) > season_value(1.2, 8000000, 1, 9000000, 0));
    assert(season_value(.3, 8000000, 1, 8000000, 0) < 0);
    assert(season_value(1, 8000000, 1, 4000000, 0) > season_value(1.5, 8000000, 1, 9000000, 0));
    assert(!starter_ready(68, 0) && !starter_ready(49, 51) && starter_ready(50, 51));
    assert(contract_case(false, false, 41, 42));    // Park Jin: on the second team, below a replacement, but on a major-league deal
    assert(!contract_case(false, true, 41, 42));    // a minor-league deal of no use just ends
    assert(contract_case(false, true, 43, 42) && contract_case(true, true, 30, 42));
    ClubFunds f=club_funds(272657123,37056714,-7648286);
    assert(f.budget==309713837 && f.reserved==44705000 && f.room==-7648286);
    assert(f.budget-f.budget/20-271264323==22963823);
    assert(club_funds(100,20,20).reserved==0);
    assert(!club_funds(100,10,20).valid);
    assert(continuity_credit(0,3,0,50,8)==0 && continuity_credit(3,0,0,50,8)==0);
    assert(continuity_credit(.5,1,0,50,8)>0 && continuity_credit(2,2,3,50,8)==0);
    assert(bridge_credit(162,75,77,0)==.25 && bridge_credit(162,75,77,-1)==0);
    assert(bridge_credit(162,82,84,2)==0);
    assert(late_room(10,100,.05,1)==5 && late_room(10,100,.05,.25)>5);
    assert(late_room(1,100,.05,.25)==0 && late_room(10,100,.05,0)==0);
    assert(roster_window(162,66,70,0,90,8,0)>0);
    assert(roster_window(162,88,90,0,30,8,1)==0);
    assert(roster_window(162,88,90,0,180,8,.9)>roster_window(162,88,90,0,180,8,.2));
    assert(roster_window(162,78,85,1,180,8,.5)==roster_window(162,78,81,1,180,8,.5));
    assert(roster_window(162,85,86,2,180,8,.9)==0);
    assert(succession_gain(0,45,80,22)==0 && succession_gain(1,45,80,22)==1.25);
    assert(succession_gain(1,45,80,32)==1);
    assert(trade_opportunity(rich,.1,.1,.96,.961,1)>.1);
    assert(investment_rate(150,20,8,1)==0 && investment_rate(150,150,8,1)==.35);
    assert(trade_opportunity(rich,.1,.1,.4,.45,1)>0);
    assert(trade_opportunity(rich,.1,.1,.4,.4,1)==0);
    assert(trade_opportunity(rich,.1,.1,1,1,1)>0);
    assert(trade_opportunity(rich,.1,.1,1,.99,1)==0);
    assert(gap_limit(rich,2,8,.25)>0 && gap_limit(rich,0,8,.25)==0);
    assert(bid_step(10,2,100,1,300,90,8,0,.25)==1);
    assert(bid_step(10,2,100,0,300,90,8,0,.25)==0);
    puts("PASS decision policy");
}
