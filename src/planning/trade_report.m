#import "trade_report.h"
#include "../finance/dollars.h"
#include "../core.h"
#include "../game.h"
#include <math.h>

static NSString *text(const char *s) { return [NSString stringWithUTF8String:s] ?: @"?"; }
static NSArray *side_json(const Side *s) {
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < s->n; i++) {
        const PInfo *q = &s->p[i];
        [a addObject:@{ @"id": @(q->id), @"name": [NSString stringWithUTF8String:q->name] ?: @"?", @"pos": @(q->pos), @"age": @(q->age),
                        @"ovr": @(q->ovr), @"pot": @(q->pot), @"salary": @(q->salary), @"later": @(q->later), @"years_left": @(q->years_left),
                        @"starter": @(q->starter), @"keep": @(q->keep), @"ntc": @(q->ntc), @"active": @(q->active), @"on40": @(q->on40) }];
    }
    return a;
}
static NSArray *picks_json(const Side *s) {
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < s->npk; i++) {
        char tn[96]; if (!g_team_name(s->pk[i].team, tn, sizeof tn)) snprintf(tn, sizeof tn, "#%d", s->pk[i].team);
        [a addObject:@{ @"round": @(s->pk[i].round), @"team": [NSString stringWithUTF8String:tn] ?: @"?" }];
    }
    return a;
}
static NSNumber *r2(double v) { return @(round(v * 100) / 100); }
static NSNumber *rm(double v) { double cent = money_small ? 1 : 1e4; return @(round(v / cent) * cent / 1e6); }   // millions, to the hundredth; to the dollar in a league that pays thousands
NSArray *trade_codes_json(unsigned c, bool kr) {
    NSMutableArray *a = [NSMutableArray array];
    for (int b = 0; b < TC_N; b++) if (c >> b & 1) [a addObject:[NSString stringWithUTF8String:kr ? tc_kr(b) : tc_name(b)] ?: @"?"];
    return a;
}

// Counter-terms and what would turn the answer around (spec 13, 15): computed and shown, never sent.
static NSArray *counters(const Work *w, const TPolicy *P) {
    NSMutableArray *a = [NSMutableArray array];
    if (!w->evaluated || w->ev.dpw <= 0) return a;
    double dpw = w->ev.dpw;
    if (w->dec == TD_ACCEPT) {
        double room = w->st.lo - P->accept_margin;
        [a addObject:[NSString stringWithFormat:@"이득이 %.2f승(%@) 넘게 줄면 보류로 바뀌어요%@.", room, @(money_text(room * dpw, 1)),
                      w->st.tail > 0 ? [NSString stringWithFormat:@" · 하방 손실 여유 %.2f승", P->loss_limit - w->st.tail] : @""]];
        return a;
    }
    double c = trade_shift_to_accept(&w->ev, P, 200e6 / dpw);
    [a addObject:c >= 0 ? [NSString stringWithFormat:@"현금 %@를 더 받으면 수락 기준을 넘어요.", @(money_text(money_ceil(c * dpw), 1))]
                        : @"현금 추가만으로는 수락 기준에 도달하지 못해요 ($200M까지 확인)."];
    // retained salary on a player I get: what he still costs me falls by that share
    for (int i = 0; i < w->get.n; i++) {
        const PInfo *q = &w->get.p[i]; if (q->keep >= 100) continue;
        double left = q->salary * w->ev.season_share + q->later; if (left <= 0) continue;
        int need = -1;
        for (int pct = q->keep + 1; pct <= 100 && need < 0; pct++)
            if (trade_decide_eval(&w->ev, (pct - q->keep) / 100.0 * left / dpw, P, true, NULL, NULL) == TD_ACCEPT) need = pct;
        if (need > 0) [a addObject:[NSString stringWithFormat:@"%@ 연봉을 상대가 %d%% 이상 보조하면 수락 기준을 넘어요.", text(q->name), need]];
    }
    // Use the re-evaluated package after dropping an outgoing asset.
    // Translate its remaining shortfall into an estimated retention request.
    for (int i=0; i<w->nd; i++) {
        const Driver *d=&w->drv[i];
        if (!d->ok || d->kind!=1 || w->give.n<2 || !(d->cash_accept>0)) continue;
        int best=-1, extra=101;
        for (int j=0; j<w->get.n; j++) {
            const PInfo *q=&w->get.p[j];
            double left=q->salary*w->ev.season_share+q->later;
            if (!(left>0 && d->cash_accept<=left)) continue;
            int pct=(int)ceil(100*d->cash_accept/left);
            if (pct+q->keep<=100 && pct<extra) { extra=pct; best=j; }
        }
        if (best>=0) {
            const PInfo *q=&w->get.p[best];
            [a addObject:[NSString stringWithFormat:@"%@ 제외 후 %@ 연봉 보조 총 %d%%로 재검토하세요. 현금 환산 추정치이므로 변경 후 다시 분석하세요.",text(d->name),text(q->name),q->keep+extra]];
        }
    }
    // one asset out (the drivers' runs), and that with cash
    for (int i = 0; i < w->nd; i++) {
        const Driver *d = &w->drv[i]; if (!d->ok || (d->kind != 1 && d->kind != 3)) continue;
        if (d->dec == TD_ACCEPT) [a addObject:[NSString stringWithFormat:@"%@를 제안에서 빼면 수락 기준을 넘어요.", text(d->name)]];
        else if (d->cash_accept > 0 && (c < 0 || d->cash_accept < c * dpw))
            [a addObject:[NSString stringWithFormat:@"%@를 빼고 현금 %@를 더 받으면 수락 기준을 넘어요.", text(d->name), @(money_text(money_ceil(d->cash_accept), 1))]];
    }
    if (w->dec == TD_REJECT && w->evaluated && w->st.hi >= -P->reject_margin)
        [a addObject:@"이득이 수락 기준에 못 미쳐 거절했어요 (애매하면 거절 설정)."];
    if (w->dec == TD_REJECT && w->st.hi < -P->reject_margin)
        [a addObject:[NSString stringWithFormat:@"거절에서 보류로 바뀌려면 낙관적 상한이 −%.2f승을 넘어야 해요 (지금 %+.2f승).", P->reject_margin, w->st.hi]];
    return a;
}

// Where each part of the card comes from (spec 02): observed = read from the save, inferred = the
// model's estimate from it, unknown = not available (and how it is treated).
static NSDictionary *fields_quality(const Work *w) {
    NSMutableDictionary *q = [NSMutableDictionary dictionary];
    if (!w->readable) { q[@"offer"] = @"unknown"; return q; }
    q[@"players"] = @"observed"; q[@"ratings"] = @"observed"; q[@"contracts"] = @"observed"; q[@"cash"] = @"observed";
    q[@"retained_pct"] = @"observed"; q[@"retained_pay"] = @"observed (게임 함수 reduce_by_retained)";
    q[@"option_years"] = @"inferred (옵션 해는 보조 없음 규칙)";
    q[@"deadline"] = w->dy ? @"observed" : @"unknown";
    q[@"picks"] = w->get.npk || w->give.npk ? (w->evaluated && w->ev.coverage < 1 ? @"unknown (드래프트 기록 없음 → 데이터 비중에서 뺌)" : @"inferred (리그 드래프트 성과)") : @"없음";
    q[@"pick_owner"] = @"observed (제안에 적힌 구단)";
    q[@"injuries"] = @"observed (현재 일수) · inferred (시즌 손실 확률)";
    q[@"projection"] = @"inferred"; q[@"playoff"] = @"inferred"; q[@"stance"] = @"observed (게임 판단) 또는 사용자 지정";
    q[@"roster40"] = @"observed"; q[@"rule5"] = @"observed (게임 판정 PLAYER::rule_5_eligible, 오늘 기준)";
    q[@"postseason"] = @"inferred (선수 플래그로 추정)"; q[@"ntc"] = @"observed";
    return q;
}
NSMutableDictionary *trade_record_of(Work *w, const TPolicy *P, const SaveOptions *opt, const TradePhilosophy *ph) {
    int y, m, d; g_date(&y, &m, &d);
    static const char *const kind_kr[] = { "윈나우", "균형", "리빌딩" };
    NSMutableDictionary *r = [@{ @"date": [NSString stringWithFormat:@"%04d-%02d-%02d", y, m, d],
                                 @"team": [NSString stringWithUTF8String:w->tname] ?: @"?", @"stance": @(kind_kr[ph->kind]),
                                 @"stance_why": [NSString stringWithUTF8String:ph->why] ?: @"",
                                 @"result": @(td_kr[w->dec]), @"exec": @(w->exec), @"action": @(w->action),
                                 @"codes": trade_codes_json(w->codes, false), @"reasons": trade_codes_json(w->codes, true),
                                 @"policy_version": [NSString stringWithFormat:@"%08x", trade_policy_version(&opt->trade)],
                                 @"mode": opt->trade.auto_accept && opt->trade.auto_reject ? @"자동 수락·거절" : opt->trade.auto_accept ? @"자동 수락" :
                                          opt->trade.auto_reject ? @"자동 거절" : @"분석 전용" } mutableCopy];
    r[@"offer"] = @{ @"id": @(w->id), @"team_id": @(w->other), @"rev": @(w->rev), @"hash": [NSString stringWithFormat:@"%016llx", (unsigned long long)w->hash],
                     @"deadline": w->dy ? [NSString stringWithFormat:@"%04d-%02d-%02d", w->dy, w->dm, w->dd] : @"",
                     @"source": w->mailed ? @"메일에서 기다리던 제안" : @"게임 제안 (메일 전)", @"quality": w->readable ? @"필드별 품질은 fields 참고" : @"읽기 실패" };
    r[@"fields"] = fields_quality(w);
    {   // what other recommenders would say (spec 16 backtest): ratings alone, contract surplus alone
        double op = 0; for (int i = 0; i < w->get.n; i++) op += (w->get.p[i].ovr + w->get.p[i].pot) / 2.0;
        for (int i = 0; i < w->give.n; i++) op -= (w->give.p[i].ovr + w->give.p[i].pot) / 2.0;
        NSMutableDictionary *b = [@{ @"ovr_pot": r2(op), @"ovr_pot_result": @(op > 0 ? "수락" : "거절") } mutableCopy];
        if (w->evaluated) { double sp = w->ev.surplus_in - w->ev.surplus_out; b[@"surplus_m"] = rm(sp); b[@"surplus_result"] = @(sp > 0 ? "수락" : "거절"); }
        r[@"baseline"] = b;
    }
    { char u[37]; core_uuid(u); r[@"build"] = @{ @"game": @(u), @"editor": @(__DATE__ " " __TIME__) }; }
    if (w->problem[0]) r[@"problem"] = [NSString stringWithUTF8String:w->problem] ?: @"";
    r[@"in"] = side_json(&w->get); r[@"out"] = side_json(&w->give);
    r[@"picks_in"] = @(w->get.npk); r[@"picks_out"] = @(w->give.npk); r[@"picks_in_list"] = picks_json(&w->get); r[@"picks_out_list"] = picks_json(&w->give);
    r[@"cash_in"] = @(w->get.cash); r[@"cash_out"] = @(w->give.cash); r[@"salary_delta"] = @(w->delta);
    r[@"later_delta"] = @(w->get.pay_later - w->give.pay_later); r[@"new_guarantee"] = @(w->guar);
    if (w->get.iafa || w->give.iafa) r[@"iafa"] = @[ @(w->get.iafa), @(w->give.iafa) ];
    uint8_t *my_team = g_team(w->mine == 0 ? rd32(w->t, T_TEAM0) : rd32(w->t, T_TEAM0 + 4));
    if (my_team) { long long room = g_room(my_team); r[@"payroll"] = @(g_payroll(my_team)); r[@"room"] = @(room); r[@"room_after"] = @(room - w->delta); }
    if (w->evaluated) {
        const TradeEval *e = &w->ev;
        r[@"model"] = @"구단 모델 · 두 세계 재최적화 · 같은 시나리오";
        r[@"why"] = [NSString stringWithUTF8String:e->why] ?: @"";
        r[@"gain_war"] = r2(e->gain_war); r[@"gain_m"] = rm(e->gain); r[@"dpw_m"] = rm(e->dpw);
        r[@"title_value"]=@(e->title_value);
        r[@"downside"]=@(e->downside);
        r[@"title"]=@[@(e->title[0]),@(e->title[1])];
        r[@"wins_now"] = @[ @(round(e->wins_now[0] * 10) / 10), @(round(e->wins_now[1] * 10) / 10) ];
        r[@"wins_next"] = @[ @(round(e->wins_next[0] * 10) / 10), @(round(e->wins_next[1] * 10) / 10) ];
        r[@"surplus_in_m"] = rm(e->surplus_in); r[@"surplus_out_m"] = rm(e->surplus_out);
        r[@"value_in_m"] = rm(e->value_in); r[@"value_out_m"] = rm(e->value_out);
        r[@"delta"] = @{ @"mean": r2(w->st.mean), @"q10": r2(w->st.q10), @"q50": r2(w->st.q50), @"q90": r2(w->st.q90), @"p_loss": r2(w->st.p_loss),
                         @"tail": r2(w->st.tail), @"score": r2(w->st.score), @"lo": r2(w->st.lo), @"hi": r2(w->st.hi), @"se": @(round(w->st.se * 1000) / 1000),
                         @"n": @(w->st.n), @"gap_bad": r2(e->gap_bad), @"gap_good": r2(e->gap_good), @"coverage": r2(e->coverage), @"injury": r2(e->inj_mean),
                         @"star_out": r2(e->star_out) };
        NSMutableArray *yd = [NSMutableArray array], *pb = [NSMutableArray array], *pa = [NSMutableArray array], *ww = [NSMutableArray array];
        for (int k = 0; k < TA_HY; k++) { [yd addObject:r2(e->yearly[k])]; [pb addObject:rm(e->pay[0][k])]; [pa addObject:rm(e->pay[1][k])]; [ww addObject:r2(e->w[k])]; }
        r[@"yearly"] = yd; r[@"pay_before_m"] = pb; r[@"pay_after_m"] = pa; r[@"weights"] = ww;
        r[@"retained_m"] = @[ rm(e->retained_in), rm(e->retained_out) ];
        if (e->playoff[0] >= 0) r[@"playoff"] = @[ r2(e->playoff[0]), r2(e->playoff[1]) ];
        r[@"r40"] = @[ @(e->r40[0]), @(e->r40[1]), @(e->r40[2]) ];
        r[@"seconds"] = r2(w->secs);
        r[@"reopt"] = @{ @"n": @(e->nfull), @"resid_mean": r2(e->resid_mean), @"resid_sd": r2(e->resid_sd) };
        r[@"depth"] = @[ @[ @(e->depth[0][0]), @(e->depth[0][1]) ], @[ @(e->depth[1][0]), @(e->depth[1][1]) ], @[ @(e->depth[2][0]), @(e->depth[2][1]) ] ];
        r[@"rule5"] = @[ @(e->r5[0]), @(e->r5[1]), @(e->r5_room[0]), @(e->r5_room[1]) ];
        if (e->post_locked) r[@"post_inelig"] = @(e->post_inelig);
        if (e->rival) { r[@"rival"] = @(e->rival == 1 ? "같은 지구" : "같은 리그"); if (e->playoff_rival >= 0) r[@"playoff_rival"] = r2(e->playoff_rival); }
        NSMutableArray *tt = [NSMutableArray array]; for (int b = 0; b < TT_N; b++) if (e->ttype >> b & 1) [tt addObject:@(tt_kr[b])];
        r[@"types"] = tt; r[@"type_bits"] = @(e->ttype);
        if (e->star_p > 0) r[@"star_p"] = r2(e->star_p);
        if (e->dump_saved > 0) r[@"dump_m"] = rm(e->dump_saved);
        if (e->retrade_cost > 0 || e->retrade_info > 0) r[@"retrade_m"] = @[ rm(e->retrade_cost), rm(e->retrade_info) ];
        if (e->buyout_hi > 0) r[@"buyout_m"] = @[ rm(e->buyout_lo), rm(e->buyout_hi) ];
        if (e->notes2[0]) r[@"notes"] = [NSString stringWithUTF8String:e->notes2] ?: @"";
    }
    if (w->nd) {
        Driver s[MAXD]; memcpy(s, w->drv, sizeof(Driver) * w->nd);
        for (int i = 0; i < w->nd; i++) for (int j = i + 1; j < w->nd; j++) if (fabs(s[j].war) > fabs(s[i].war)) { Driver t = s[i]; s[i] = s[j]; s[j] = t; }
        NSMutableArray *dv = [NSMutableArray array];
        for (int i = 0; i < w->nd && i < 3; i++) [dv addObject:@{ @"name": [NSString stringWithUTF8String:s[i].name] ?: @"?", @"war": r2(s[i].war) }];
        r[@"drivers"] = dv;
    }
    r[@"counters"] = counters(w, P);
    r[@"stance_weights_note"] = @"우승 경쟁은 잔여 시즌, 리빌딩은 2~5년 쪽 가중";
    return r;
}
