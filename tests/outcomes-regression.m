#import "../src/evaluation/outcomes.h"
#import "../src/game.h"
#import "../src/core/calendar.h"
#include <assert.h>
#include <stdio.h>

#import "../src/evaluation/acquisitions.h"
#import "../src/evaluation/recommendations.h"
#import "../src/evaluation/forecast.h"
static double fixture_war(const uint8_t *p,int year,int level,int team) {
    assert(year==2032 && level==1 && team==1);
    return rd32(p,P_BIRTH)<=20 ? 2.5 : 0;
}
static NSMutableDictionary *db;
static uint8_t players[64][0x1200],club[0x3200];
static int year=2031,month=7,day=11;
void record_access(bool (^update)(NSMutableDictionary *)) { update(db); }
void g_date(int *y,int *m,int *d) { *y=year; *m=month; *d=day; }
uint8_t *g_player(int id) { return id>0 && id<64 ? players[id] : NULL; }
int g_my_team(void) { return 1; }
uint8_t *g_team(int id) { return id==1 ? club : NULL; }
#import "../src/evaluation/offer_history.h"
static OfferState fake_offer(int number,int partner,uint64_t terms,NSArray *in,NSArray *out) {
    assert(partner==3 && terms==42 && [in[0][1] intValue]>0 && out.count==1);
    return number==1 ? OFFER_OPEN : OFFER_MOVED;
}
int main(void) {
    @autoreleasepool {
        db=[NSMutableDictionary dictionary];
        NSMutableSet *members=[NSMutableSet set];
        for (int i=1;i<=40;i++) {
            observe_draft(i,i<=20 ? 5 : 2,100);
            observe_draft(i,1,500);
            if (i<=20) [members addObject:@(i).stringValue];
        }
        assert([db[@"draftOrganization"] count]==40);
        int ids[]={1,2};
        assert(!outcomes_tick(db,members,2031,10,8));
        assert(outcomes_tick(db,members,2031,10,9));
        assert(!outcomes_tick(db,members,2031,10,10));
        month=10; day=10;
        assert([outcomes_history(db) containsString:@"20/40"]);
        Observations o[6]; draft_observations(o);
        assert(!o[0].count);
        observe_lab(1,10,true); observe_lab(1,10,true);
        assert(lab_observations(10).count==1);
        players[1][P_POSITION]=1; players[2][P_POSITION]=6;
        observe_unprotected(ids,2);
        [members removeObject:@"1"]; wr16(players[1],0x1088,4);
        assert(outcomes_tick(db,members,2031,10,11));
        year++; month=1; day=1;
        assert(outcomes_tick(db,members,year,month,day));
        Observations r=rule5_observations();
        assert(r.count==2 && r.positive==1);
        draft_observations(o);
        assert(o[0].count==40 && o[5].positive==20 && !o[2].positive);
        assert(observed_factor(o[5],o[0])>1 && observed_factor(o[2],o[0])<1);
        Observations groups[3]; rule5_groups(groups);
        assert(groups[1].count==1 && groups[1].positive==1 && groups[2].count==1 && !groups[2].positive);
        for (int season=2032;season<=2035;season++) {
            year=season; month=10; day=10;
            for(int i=1;i<=5;i++) { observe_lab(i,10,true); observe_lab(i,20,false); }
        }
        year=2032;
        for (int i=1;i<=41;i++) {
            wr32(players[i],P_BIRTH,i);
            acquisition_add(db,i,i,i<=20 ? 0 : 1,2031,1);
            acquisition_add(db,i,i,1,2031,1);
        }
        wr32(players[41],P_BIRTH,77);
        assert([db[@"arrivals"] count]==41);
        assert(!acquisition_tick(db,2032,1,fixture_war));
        assert(acquisition_tick(db,2033,1,fixture_war));
        assert(!acquisition_tick(db,2034,1,fixture_war));
        double weights[2][2];
        acquisition_weights(db,2032,weights);
        assert(weights[1][0]==1 && weights[1][1]==1);
        acquisition_weights(db,2033,weights);
        assert(weights[1][0]==1.1 && weights[1][1]==.9 && weights[0][0]==1);
        NSString *history=acquisition_history(db,2033);
        assert([history containsString:@"확인 불가 1"] && [history containsString:@"양수 20/20"]);
        assert([history containsString:@"+10.0%"] && [history containsString:@"-10.0%"]);
        assert(![acquisition_history(db,2032) containsString:@"양수"]);
        // The training outcomes became available in 2033. The cohort
        // signed in 2032 cannot benefit from them, even in retrospect.
        for (int t=2033;t<=2036;t++) for (int route=0;route<2;route++) {
            NSString *key=[NSString stringWithFormat:@"check-%d-%d",t,route];
            db[@"arrivals"][key]=@{@"target":@(t),@"end":@(t+1),@"pitcher":@YES,
                @"route":@(route),@"war":@(t==2036 ? 0 : route==(t==2035))};
        }
        RouteCheck check=acquisition_check(db,2034);
        assert(check.insufficient==2 && !check.aligned && !check.reversed);
        check=acquisition_check(db,2037);
        assert(check.insufficient==2 && check.aligned==1 && check.reversed==1 && check.tied==1);
        NSMutableDictionary *archive=[NSMutableDictionary dictionary];
        for (int t=1900;t<2000;t++) for (int i=0;i<40;i++)
            archive[@(t*40+i)]=@{@"target":@(t),@"end":@(t+3),@"route":@(i/20),
                @"pitcher":@YES,@"war":@(i<20 ? 1 : 0)};
        // A finalized result cannot precede its target season.
        archive[@0]=@{@"target":@1899,@"end":@1898,@"route":@0,@"war":@1};
        NSDictionary *corrupt=@{@"arrivals":@{@"past":archive[@0],
            @"bad":@{@"target":@1900,@"end":@1901,@"route":@0,@"war":@100}}};
        assert([acquisition_history(corrupt,2003) containsString:@"확인 불가 2"]);
        clock_t begin=clock();
        RouteCheck years=acquisition_check(@{@"arrivals":archive},2003);
        assert(years.insufficient==4 && years.aligned==96 && !years.reversed && !years.tied);
        fprintf(stderr,"100 seasons, 4000 arrivals %.3f ms\n",1000.0*(clock()-begin)/CLOCKS_PER_SEC);
        wr16(players[1],P_AGE,23);
        for (int i=2;i<=20;i++) wr16(players[i],P_AGE,25);
        for (int i=1;i<=20;i++) observe_lab(i,22,i<=15);
        AgeProfile profiles[26]; age_profiles(true,profiles);
        int nearby=0;
        assert(isnan(age_estimate(&profiles[22],22,&nearby)) && nearby==1);
        assert(fabs(age_estimate(&profiles[22],23,&nearby)-.75)<1e-6 && nearby==20);
        bool local=false;
        AgeProfile ageSample=profiles[22];
        ageSample.evaluated=20;
        assert(validated_probability(&ageSample,23,&nearby,&local)==.75 && !local);
        ageSample.base_loss=1;
        assert(validated_probability(&ageSample,23,&nearby,&local)==.75 && local);
        ageSample.evaluated--;
        assert(validated_probability(&ageSample,23,&nearby,&local)==.75 && !local);
        year--; age_profiles(true,profiles);
        assert(isnan(age_estimate(&profiles[22],23,&nearby)));
        db=[NSMutableDictionary dictionary];
        year=2031; month=12; day=20;
        int rec[]={1,1,2,3};
        recommendations_show(RECOMMEND_FA,rec,4);
        recommendations_show(RECOMMEND_FA,rec,4);
        recommendations_show(RECOMMEND_TRADE,rec,1);
        year=2032; month=1; day=5;
        acquisition_add(db,1,1,0,year,1);
        acquisition_add(db,2,777,0,year,1);
        acquisition_add(db,3,3,1,year,1);
        assert([recommendations_history(db,year) containsString:@"FA 추천 후 90일 내 같은 경로 합류 1 · 기간 종료 미확인 0 · 대기 2"]);
        assert([recommendations_history(db,year) containsString:@"트레이드 추천 후 90일 내 같은 경로 합류 0"]);
        year=2031; month=12; day=22;
        assert([recommendations_history(db,year) containsString:@"대기 3"]);
        year=2032; month=5; day=1;
        assert([recommendations_history(db,year) containsString:@"기간 종료 미확인 2"]);
        NSMutableDictionary *e=db[@"arrivals"][@"2032-1-1"];
        e[@"end"]=@2034; e[@"war"]=@2.5;
        assert(![recommendations_history(db,2033) containsString:@"평균"]);
        assert([recommendations_history(db,2034) containsString:@"평균 +2.50 WAR (1건)"]);
        NSMutableDictionary *other=db[@"arrivals"][@"2032-2-777"];
        other[@"end"]=@2034; other[@"war"]=@0;
        NSMutableDictionary *trade=db[@"arrivals"][@"2032-3-3"];
        trade[@"end"]=@2034; trade[@"war"]=@9;
        for (int k=0;k<4;k++) {
            NSMutableDictionary *excluded=[other mutableCopy];
            excluded[@"war"]=@10;
            if (k==0) excluded[@"pitcher"]=@NO;
            if (k==1) excluded[@"target"]=@2032;
            if (k==2) [excluded removeObjectForKey:@"recommended"];
            if (k==3) [excluded removeObjectForKey:@"war"];
            db[@"arrivals"][@(k).stringValue]=excluded;
        }
        assert([recommendations_history(db,2034) containsString:@"같은 시즌·역할의 다른 영입 대비 +2.50 WAR (추천 1명 · 비교 1명)"]);
        assert(![recommendations_history(db,2033) containsString:@"다른 영입 대비"]);
        NSMutableDictionary *events=[NSMutableDictionary dictionary];
        for (int i=0;i<80;i++)
            events[@(i)]=@{@"age":@(i<40 ? 23 : 34),@"plan":@10,@"group":@1,
                @"day":@1,@"end":@5,@"ok":@(i<40)};
        events[@80]=@{@"age":@23,@"plan":@10,@"group":@1,@"day":@4,@"end":@7,@"ok":@YES};
        events[@81]=@{@"age":@23,@"plan":@10,@"group":@1,@"day":@6,@"end":@7,@"ok":@YES};
        NSDictionary *sample=@{@"labResults":events,@"rule5Watch":events};
        assert(!calibration_check(sample,true,5).count);
        CalibrationCheck lab=calibration_check(sample,true,7),rule=calibration_check(sample,false,7);
        assert(lab.count==2 && rule.count==1 && fabs(lab.age_error-1.0/9)<1e-8);
        assert(fabs(rule.base_error-lab.base_error)<1e-8);
        assert(fabs(rule.base_error-.25)<1e-8 && rule.age_error<rule.base_error);
        NSString *report=outcomes_history(sample);
        assert([report containsString:@"룰5 이탈 · 비교 가능 1/82건"]);
        assert([report containsString:@"캠프 목표 도달 · 비교 가능 2/82건"]);
        assert([report containsString:@"오차 감소 0.1389"]);
        NSMutableDictionary *forecasts=[NSMutableDictionary dictionary];
        for (int y=2030;y<=2033;y++) {
            NSMutableDictionary *entry=[@{@"date":[NSString stringWithFormat:@"%d-04-01",y],
                @"games":@162,@"wins":@80} mutableCopy];
            forecasts[@(y).stringValue]=entry;
            assert(!forecast_update(entry,@"2029-01-01",162,84));
            assert(forecast_update(entry,[NSString stringWithFormat:@"%d-10-01",y],162,84));
        }
        NSString *early=forecast_summary(forecasts,2032,@"2032-05-01");
        assert(![early containsString:@"2033년"] && [early containsString:@"완료 2시즌"]);
        NSString *late=forecast_summary(forecasts,2033,@"2033-12-01");
        assert([late containsString:@"보정 전 4.00승 / 보정 후 2.00승"]);
        forecasts[@"2033"][@"model"]=@2;
        assert(![forecast_summary(forecasts,2033,@"2033-12-01") containsString:@"보정 전"]);
        [forecasts[@"2033"] removeObjectForKey:@"model"];
        forecasts[@"2032"][@"observed"]=@"2033-04-01";
        assert(![forecast_summary(forecasts,2033,@"2033-12-01") containsString:@"보정 전"]);
        forecasts[@"2032"][@"observed"]=@"2033-06-01";
        assert(![forecast_summary(forecasts,2033,@"2033-12-01") containsString:@"보정 전"]);
        // Twenty consecutive preseason forecasts. Reverse the direction of bias
        // after ten seasons to make a stale correction measurably worse.
        [forecasts removeAllObjects];
        for (int y=2000;y<2020;y++) {
            NSMutableDictionary *entry=[@{@"date":[NSString stringWithFormat:@"%d-03-01",y],
                @"games":@162,@"wins":@80} mutableCopy];
            forecasts[@(y).stringValue]=entry;
            assert(forecast_update(entry,[NSString stringWithFormat:@"%d-10-01",y],162,y<2010 ? 86 : 74));
        }
        NSString *stable=forecast_summary(forecasts,2009,@"2009-12-01");
        assert([stable containsString:@"동일 7시즌"] && [stable containsString:@"오차 감소"]);
        NSString *shift=forecast_summary(forecasts,2010,@"2010-12-01");
        assert([shift containsString:@"보정 악화 1시즌"]);
        NSString *longRun=forecast_summary(forecasts,2019,@"2019-12-01");
        assert([longRun containsString:@"동일 17시즌"] && [longRun containsString:@"보정 악화 10시즌"]);
        year=2033; month=11; day=5;
        NSData *saved=[NSData dataWithContentsOfFile:@"tests/fixtures/mlb-2033-history.json"];
        assert(saved);
        NSDictionary *snapshot=[NSJSONSerialization JSONObjectWithData:saved options:0 error:nil];
        NSString *screen=outcomes_history(snapshot);
        assert([screen containsString:@"룰5 이탈 4/38 · 관찰 중 55명 · 확인 불가 11명"]);
        assert([screen containsString:@"비교 가능 0/38건"]);
        NSString *prediction=forecast_summary(snapshot[@"forecast"],year,@"2033-11-05");
        assert([prediction containsString:@"예상 93.6승"] && [prediction containsString:@"162경기 84승"]);
        assert([prediction containsString:@"결과 대기"] && [prediction containsString:@"완료 1시즌"]);
        assert([prediction rangeOfString:@"완료 1시즌"].location<[prediction rangeOfString:@"2034년"].location);
        assert([prediction rangeOfString:@"2034년"].location<[prediction rangeOfString:@"2033년"].location);
        NSData *six=[NSData dataWithContentsOfFile:@"tests/fixtures/mlb-2037-history.json"];
        assert(six);
        NSDictionary *final=[NSJSONSerialization JSONObjectWithData:six options:0 error:nil];
        year=2037; month=10; day=30;
        NSString *sixYears=forecast_summary(final[@"forecast"],year,@"2037-10-30");
        assert([sixYears containsString:@"완료 5시즌"]);
        assert([sixYears containsString:@"보정 전 19.09승 / 보정 후 16.75승"]);
        assert([outcomes_history(final) containsString:@"비교 가능 117/237건"]);
        assert([acquisition_history(final,year) containsString:@"대기 19 · 확인 불가 0"]);
        assert([acquisition_history(final,year) containsString:@"FA 투수 · 평균 +0.30 WAR · 양수 17/46"]);
        db=[NSMutableDictionary dictionary];
        for(int i=1;i<=4;i++) { players[i][P_DELETED]=0; wr32(players[i],P_BIRTH,100+i); }
        NSArray *legs=@[@{@"id":@1,@"partner":@3,@"terms":@42,@"in":@[@1],@"out":@[@2]},
                        @{@"id":@2,@"partner":@3,@"terms":@42,@"in":@[@3],@"out":@[@4]}];
        offer_watch(legs); offer_watch(legs);
        assert([db[@"offerPlans"] count]==1);
        long startDay=days_from_civil(year,month,day);
        assert(offer_update(db,startDay+3,fake_offer));
        assert(!offer_update(db,startDay+3,fake_offer));
        assert([offer_history(db,startDay+3) containsString:@"선행 거래 확인 필요"]);
        assert(![offer_history(db,startDay) containsString:@"선수 이동 확인"]);
        assert(offer_update(db,startDay+91,fake_offer));
        assert([offer_history(db,startDay+91) containsString:@"확인 불가"]);
        NSData *paired=[NSData dataWithContentsOfFile:@"tests/fixtures/mlb-forecast-v2.json"];
        NSArray *runs=[NSJSONSerialization JSONObjectWithData:paired options:0 error:nil];
        assert(runs.count==2);
        for (NSDictionary *run in runs) {
            int completed=0;
            for (NSDictionary *e in run.allValues) {
                assert(fabs(forecast_team([e[@"internal"] doubleValue],162)-[e[@"wins"] doubleValue])<1e-7);
                if (e[@"actual"]) completed++;
            }
            assert(completed==4);
        }
        assert([forecast_summary(runs[0],2037,@"2037-10-31") containsString:@"기본 예측 3.51승"]);
        NSString *secondRun=forecast_summary(runs[1],2037,@"2037-10-31");
        assert([secondRun containsString:@"기본 예측 6.30승"]);
        assert([secondRun containsString:@"오차 증가 1.93승"]);
        assert(![secondRun containsString:@"이전 3시즌 오차 보정"]);
        NSDictionary *rosterEntry=@{@"model":@3,@"date":@"2032-03-25",@"games":@162,@"roster":@91,@"wins":@89};
        NSString *fallback=forecast_summary(@{@"2033":rosterEntry},2032,@"2032-03-25");
        assert([fallback containsString:@"재정 미확인 · 계약 선수만 91.0승"]);
        assert(![fallback containsString:@"계획 잔액"] && ![fallback containsString:@"외부 FA 포함안"]);
        puts("PASS year rollover, draft membership without MLB contract, lab and Rule 5");
    }
}
