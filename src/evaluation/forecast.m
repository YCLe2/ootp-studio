#import "forecast.h"
#include "../finance/dollars.h"

static bool visible(NSString *date,NSString *through) {
    return [date isKindOfClass:NSString.class] && date.length==10 &&
           [date compare:through]!=NSOrderedDescending;
}

bool forecast_update(NSMutableDictionary *entry,NSString *today,int played,int wins) {
    if (!visible(entry[@"date"],today) || played<=0 || played>[entry[@"games"] intValue] ||
        wins<0 || wins>played) return false;
    if (visible(entry[@"observed"],today) && played==[entry[@"played"] intValue] &&
        wins==[entry[@"actual"] intValue]) return false;
    entry[@"played"]=@(played); entry[@"actual"]=@(wins); entry[@"observed"]=today;
    return true;
}

// Rebuild each historical adjustment from information available on
// its issue date. Undated legacy results cannot train this replay.
static ForecastErrors prior(NSDictionary *records,int target,NSString *issued) {
    ForecastErrors errors={0};
    int model=[records[@(target).stringValue][@"model"] intValue];
    for (NSString *key in records) {
        NSDictionary *e=records[key];
        if (![e isKindOfClass:NSDictionary.class] || [e[@"model"] intValue]!=model || !e[@"actual"] ||
            !visible(e[@"date"],issued) || !visible(e[@"observed"],issued) ||
            !visible(e[@"date"],e[@"observed"]) ||
            [e[@"observed"] compare:issued]!=NSOrderedAscending) continue;
        forecast_observe(&errors,key.intValue,target,[e[@"games"] intValue],
            [e[@"played"] intValue],[e[@"wins"] doubleValue],[e[@"actual"] intValue]);
    }
    return errors;
}

// Compare only errors already observable on the issue date. Keep the
// hypothetical adjustment in the historical scorecard even when withheld.
static bool supported(NSDictionary *records,int target,NSString *issued) {
    int model=[records[@(target).stringValue][@"model"] intValue],count=0;
    double gain=0;
    for (NSString *key in records) {
        NSDictionary *e=records[key];
        if (![e isKindOfClass:NSDictionary.class] || key.intValue>=target ||
            [e[@"model"] intValue]!=model || !e[@"actual"] ||
            !visible(e[@"date"],e[@"observed"] ?: @"") || !visible(e[@"observed"],issued) ||
            [e[@"observed"] compare:issued]!=NSOrderedAscending) continue;
        int games=[e[@"games"] intValue],actual=[e[@"actual"] intValue];
        double wins=[e[@"wins"] doubleValue];
        if (games<=0 || [e[@"played"] intValue]!=games || actual<0 || actual>games ||
            !isfinite(wins) || wins<0 || wins>games) continue;
        ForecastErrors history=prior(records,key.intValue,e[@"date"]);
        if (history.n<3) continue;
        gain+=(fabs(wins-actual)-fabs(forecast_adjust(history,wins,games)-actual))/games;
        count++;
    }
    return count>=3 && gain>1e-9;
}

NSString *forecast_summary(NSDictionary *records,int current,NSString *today) {
    NSMutableString *log=[NSMutableString string];
    int better=0,worse=0;
    ForecastErrors plan={0},internal={0},team={0};
    ForecastErrors all={0},raw={0},adjusted={0};
    for (NSString *key in [[records.allKeys sortedArrayUsingSelector:@selector(compare:)] reverseObjectEnumerator]) {
        NSDictionary *e=records[key];
        if (![e isKindOfClass:NSDictionary.class] || !visible(e[@"date"],today)) continue;
        int year=key.intValue,games=[e[@"games"] intValue];
        double wins=[e[@"wins"] doubleValue];
        [log appendFormat:@"\n%@년 (%@ 저장) · 예상 %.1f승",key,e[@"date"],wins];
        if (e[@"remaining"]) [log appendFormat:@" · 계획 잔액 %@",@(money_text([e[@"remaining"] doubleValue], 2))];
        if ([e[@"model"] intValue]==3)
            [log appendFormat:@" · 재정 미확인 · 계약 선수만 %.1f승 (80%%) + 5할 승수 (20%%)",[e[@"roster"] doubleValue]];
        else if ([e[@"model"] intValue]==2)
            [log appendFormat:@" · 내부안 %.1f승 / 외부 FA 포함안 %.1f승",[e[@"internal"] doubleValue],[e[@"plan"] doubleValue]];
        else [log appendString:@" · 이전 방식(외부 FA 포함안)"];
        ForecastErrors history=prior(records,year,e[@"date"]);
        double estimate=forecast_adjust(history,wins,games);
        if (history.n>=3 && supported(records,year,e[@"date"])) [log appendFormat:@" · 이전 %d시즌 오차 보정 %.1f승",history.n,estimate];
        BOOL dated=visible(e[@"observed"],today) && visible(e[@"date"],e[@"observed"]);
        BOOL legacy=!e[@"observed"] && year<current;
        if (!e[@"actual"] || year>current || (!dated && !legacy)) {
            [log appendString:@" · 결과 대기"];
            continue;
        }
        int played=[e[@"played"] intValue],actual=[e[@"actual"] intValue];
        [log appendFormat:@" · %d경기 %d승",played,actual];
        if (legacy) [log appendString:@" (확인일 미상)"];
        if (dated && [e[@"model"] intValue]==2 && e[@"plan"] && e[@"internal"]) {
            double external=[e[@"plan"] doubleValue],inside=[e[@"internal"] doubleValue];
            if (external>=0 && external<=games && inside>=0 && inside<=games && wins>=0 && wins<=games) {
                forecast_observe(&plan,year,current+1,games,played,external,actual);
                forecast_observe(&internal,year,current+1,games,played,inside,actual);
                forecast_observe(&team,year,current+1,games,played,wins,actual);
            }
        }
        forecast_observe(&all,year,current+1,games,played,wins,actual);
        if (games==played) [log appendFormat:@" · 오차 %+.1f승",actual-wins];
        if (history.n>=3 && dated && wins>=0 && wins<=games) {
            int before=raw.n;
            forecast_observe(&raw,year,current+1,games,played,wins,actual);
            forecast_observe(&adjusted,year,current+1,games,played,estimate,actual);
            if (raw.n>before) {
                double gain=fabs(wins-actual)-fabs(estimate-actual);
                better+=gain>1e-8;
                worse+=gain< -1e-8;
            }
        }
    }
    if (!log.length) return @"저장한 시즌 예측이 없어요.";
    NSMutableString *summary=[NSMutableString stringWithString:@"시즌 예측 성적 · 162경기 환산"];
    if (all.n) [summary appendFormat:@"\n완료 %d시즌 · 162경기 환산 평균 차이(실제−예상) %+.1f승 · 평균 절대 오차 %.1f승",
        all.n,162*all.bias/all.n,162*all.absolute/all.n];
    if (team.n) [summary appendFormat:@"\n동일 %d시즌 평균 절대 오차 · 외부 FA 포함 %.2f승 / 내부 계약 %.2f승 / 기본 예측 %.2f승",
        team.n,162*plan.absolute/team.n,162*internal.absolute/team.n,162*team.absolute/team.n];
    if (raw.n) [summary appendFormat:@"\n동일 %d시즌 평균 절대 오차 (162경기 환산) · 보정 전 %.2f승 / 보정 후 %.2f승",
        raw.n,162*raw.absolute/raw.n,162*adjusted.absolute/adjusted.n];
    if (raw.n) {
        double diff=162*(raw.absolute-adjusted.absolute)/raw.n;
        [summary appendFormat:@"\n%@ %.2f승 · 보정 개선 %d시즌 · 보정 악화 %d시즌 · 동일 %d시즌",
            fabs(diff)<.005 ? @"오차 차이" : diff>0 ? @"오차 감소" : @"오차 증가",
            fabs(diff),better,worse,raw.n-better-worse];
    } else [summary appendString:@"\n보정 효과 비교 대기 · 과거 3시즌으로 보정한 예측이 한 시즌 이상 완료돼야 합니다."];
    [summary appendString:@"\n기본 예측은 내부 계약안 80%와 5할 승수 20%를 합산합니다. 외부 FA 영입 효과는 별도입니다."];
    [summary appendString:@"\n오차 개선 여부는 모의 비교입니다. 저장일 이전 같은 방식의 비교가 3시즌 이상이고 평균 절대 오차가 줄었을 때만 참고치를 표시합니다."];
    [summary appendString:@"\n\n시즌별 첫 예측과 실제 팀 성적 · 추천 실행 여부와 무관"];
    [summary appendString:log];
    return summary;
}
