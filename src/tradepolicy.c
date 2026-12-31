// Trade decision policy: scenario statistics, accept / reject / hold, the best set of offers.
#include "tradepolicy.h"
#include "planning/club_policy.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

const char *const td_kr[3] = { "수락", "거절", "보류" };

static const char *const tc_names[TC_N] = {
    "BLOCKED_RULE", "NEEDS_CONSENT", "STALE", "MISSING_MATERIAL_DATA", "UNSUPPORTED_ASSET", "POLICY_REVIEW",
    "NEVER_TRADE", "ROSTER_MOVE", "MARGIN_BELOW_TARGET", "TAIL_LIMIT_EXCEEDED", "LOW_COVERAGE", "MODEL_GAP",
    "NOT_IN_BEST_SET", "OVER_LIMIT", "PAUSED", "EXEC_UNCERTAIN", "DUPLICATE", "OUT_OF_WINDOW", "PRICEY_RELIEVER" };
static const char *const tc_text[TC_N] = {
    "규칙상 불가", "선수 동의 필요(거부권)", "제안이 바뀌었거나 끝남", "중요한 데이터를 읽지 못함", "지원하지 않는 자산",
    "수동 확인 대상", "트레이드 금지 선수", "로스터 정리(DFA 등) 필요", "이득이 수락 기준에 못 미침", "하방 손실이 한도를 넘음",
    "확인된 데이터 비중이 낮음", "모델 간 차이가 큼", "더 나은 제안 조합에 빠짐", "자동 한도 초과", "자동 처리 일시 정지",
    "이전 실행 결과가 불확실", "같은 제안을 이미 처리함", "트레이드 마감 주간이 아님", "최저 연봉보다 비싼 불펜 영입" };
const char *tc_name(int bit) { return bit >= 0 && bit < TC_N ? tc_names[bit] : "?"; }
const char *tc_kr(int bit) { return bit >= 0 && bit < TC_N ? tc_text[bit] : "?"; }

typedef struct { double d, w; } DW;
static int cmp_dw(const void *a, const void *b) {
    double x = ((const DW *)a)->d, y = ((const DW *)b)->d;
    return x < y ? -1 : x > y;
}
static double quantile(const DW *s, int n, double W, double q) {
    double acc = 0, at = q * W;
    for (int i = 0; i < n; i++) { acc += s[i].w; if (acc >= at - 1e-12) return s[i].d; }
    return n ? s[n - 1].d : 0;
}

// w == NULL: n equally likely samples from a simulation (the mean carries a standard error);
// otherwise the paths and their probabilities are given exactly (no sampling error).
TStats tp_stats(const double *d, const double *w, int n, double gap, const TPolicy *p) {
    TStats o = { 0 }; o.n = n;
    if (n <= 0) return o;
    DW *s = malloc(n * sizeof *s); if (!s) return o;
    double W = 0, W2 = 0, m = 0;
    for (int i = 0; i < n; i++) { s[i].d = d[i]; s[i].w = w ? fmax(0, w[i]) : 1; W += s[i].w; W2 += s[i].w * s[i].w; m += s[i].w * d[i]; }
    if (W <= 0) { free(s); return o; }
    m /= W; double v = 0, pl = 0;
    for (int i = 0; i < n; i++) { v += s[i].w * (s[i].d - m) * (s[i].d - m); if (s[i].d < 0) pl += s[i].w; }
    o.mean = m; o.sd = sqrt(v / W); o.p_loss = pl / W;
    o.se = w ? 0 : o.sd / sqrt(W * W / W2);
    qsort(s, n, sizeof *s, cmp_dw);
    o.q10 = quantile(s, n, W, 0.10); o.q50 = quantile(s, n, W, 0.50); o.q90 = quantile(s, n, W, 0.90);
    // the bottom share of the probability mass, the boundary scenario counted in part: with fewer
    // scenarios than the tail holds, the worst one alone stands for it
    double share = p && p->tail_share > 0 ? p->tail_share : 0.10, mass = share * W, left = mass, acc = 0;
    for (int i = 0; i < n && left > 1e-12; i++) { double t = fmin(s[i].w, left); acc += t * fmax(0, -s[i].d); left -= t; }
    o.tail = acc / mass;
    o.score = o.mean - (p ? p->lambda : 0) * o.tail;
    o.lo = o.score - fabs(gap) - 2 * o.se;
    o.hi = o.mean + fabs(gap) + 2 * o.se;
    free(s);
    return o;
}

int tp_decide(const TStats *s, const TPolicy *p, double coverage, double gap, bool in_best, unsigned *codes) {
    unsigned c = 0;
    bool margin = s->lo > p->accept_margin, tail = s->tail <= p->loss_limit + 1e-9;
    bool cov = coverage >= p->min_coverage - 1e-9, fit = fabs(gap) <= p->max_gap + 1e-9;
    if (margin && tail && cov && fit && in_best) return TD_ACCEPT;
    // a clear loss even on the optimistic side; missing data or a model gap never makes a rejection
    if (cov && fit && s->hi < -p->reject_margin) return TD_REJECT;
    if (!margin) c |= TC_MARGIN_BELOW_TARGET;
    if (!tail) c |= TC_TAIL_LIMIT_EXCEEDED;
    if (!cov) c |= TC_LOW_COVERAGE;
    if (!fit) c |= TC_MODEL_GAP;
    if (margin && tail && cov && fit && !in_best) c |= TC_NOT_IN_BEST_SET;
    if (codes) *codes |= c;
    return TD_HOLD;
}

unsigned tp_best_set(int n, const unsigned *conflict, double (*value)(unsigned, void *), void *ctx, double *best) {
    unsigned arg = 0; double top = 0;
    if (n > 12) n = 12;
    // every proper subset of a mask is numerically smaller, so a strict improvement keeps the
    // smaller set on a tie
    for (unsigned m = 1; m < (1u << n); m++) {
        bool ok = true;
        for (int i = 0; i < n && ok; i++) if ((m >> i & 1) && (conflict[i] & m)) ok = false;
        if (!ok) continue;
        double v = value(m, ctx);
        if (v > top + 1e-12) { top = v; arg = m; }
    }
    if (best) *best = top;
    return arg;
}

// ---- self test: the spec's worked examples (pages 12 and 13) ------------------------------
static const double ex_val[3] = { 2.2, 1.8, 1.5 };
static double additive(unsigned m, void *ctx) {
    double v = 0; for (int i = 0; i < 3; i++) if (m >> i & 1) v += ex_val[i];
    return v;
}
const char *trade_policy_self_test(void) {
    static char msg[200];
    TPolicy p = { .accept_margin = 0.25, .reject_margin = 0.25, .loss_limit = 1.00, .lambda = 0.25,
                  .min_coverage = 0.8, .max_gap = 0.5, .tail_share = 0.10 };
    const double d[3] = { -1.2, 0.4, 2.0 }, w[3] = { 0.25, 0.50, 0.25 };
    TStats s = tp_stats(d, w, 3, 0, &p);
    unsigned codes = 0; int dec = tp_decide(&s, &p, 1.0, 0, true, &codes);
    if (fabs(s.mean - 0.40) > 1e-9 || fabs(s.tail - 1.20) > 1e-9 || fabs(s.score - 0.10) > 1e-9 || fabs(s.p_loss - 0.25) > 1e-9) {
        snprintf(msg, sizeof msg, "13쪽 예제: 평균 %.3f 하위손실 %.3f 점수 %.3f 손실확률 %.3f", s.mean, s.tail, s.score, s.p_loss); return msg;
    }
    if (dec != TD_HOLD || codes != (TC_MARGIN_BELOW_TARGET | TC_TAIL_LIMIT_EXCEEDED)) {
        snprintf(msg, sizeof msg, "13쪽 예제 판정 %d 사유 %#x (보류·MARGIN_BELOW_TARGET·TAIL_LIMIT_EXCEEDED여야 함)", dec, codes); return msg;
    }
    // Same assets and payroll in two clubs. Only downside tolerance differs.
    const ClubField usual=club_field(NULL,0,NULL,0,0,0,0);
    TPolicy team=p;
    team.accept_margin=0; team.loss_limit=10;
    team.lambda=club_policy(&usual,300e6,95e6,162,88,100,.97).downside;
    TStats contender=tp_stats(d,w,3,0,&team);
    team.lambda=club_policy(&usual,100e6,1e6,162,88,65,.01).downside;
    TStats thin=tp_stats(d,w,3,0,&team);
    if (tp_decide(&contender,&team,1,0,true,NULL)!=TD_ACCEPT ||
        tp_decide(&thin,&team,1,0,true,NULL)==TD_ACCEPT)
        return "구단별 하방 손실 반영률이 거래 판정에 반영되지 않음";
    // the year's wins must not be added to Δ again: Δ already holds the five-season difference
    const double d2[3] = { -1.2 + 1.4, 0.4 + 1.4, 2.0 + 1.4 };
    TStats s2 = tp_stats(d2, w, 3, 0, &p); unsigned c2 = 0;
    if (tp_decide(&s2, &p, 1.0, 0, true, &c2) == TD_HOLD) return "13쪽 회귀: 이번 시즌 승수를 다시 더한 Δ가 구분되지 않음";
    // page 12: A and B both want prospect P; A and C break the 40-man limit together
    unsigned conflict[3] = { 1u << 1 | 1u << 2, 1u << 0, 1u << 0 };
    double best; unsigned m = tp_best_set(3, conflict, additive, NULL, &best);
    if (m != (1u << 1 | 1u << 2) || fabs(best - 3.3) > 1e-9) { snprintf(msg, sizeof msg, "12쪽 조합: %#x %.2f (B+C 3.3이어야 함)", m, best); return msg; }
    // sampled scenarios: a symmetric grid keeps the median at the mean and a small standard error
    double g[1001]; for (int i = 0; i <= 1000; i++) g[i] = -1 + 2.0 * i / 1000;
    TStats s3 = tp_stats(g, NULL, 1001, 0, &p);
    if (fabs(s3.mean) > 1e-9 || fabs(s3.q50) > 0.003 || s3.se <= 0 || s3.se > 0.03 || fabs(s3.tail - 0.9) > 0.003) {
        snprintf(msg, sizeof msg, "표본 통계: 평균 %.4f 중앙 %.4f 표준오차 %.4f 하위손실 %.4f", s3.mean, s3.q50, s3.se, s3.tail); return msg;
    }
    // a clear loss is rejected; the same loss with missing data is held
    const double d4[2] = { -2.0, -1.0 }; TStats s4 = tp_stats(d4, (const double[]){ 0.5, 0.5 }, 2, 0, &p); unsigned c4 = 0;
    if (tp_decide(&s4, &p, 1.0, 0, true, &c4) != TD_REJECT) return "명확한 손실이 거절되지 않음";
    c4 = 0; if (tp_decide(&s4, &p, 0.5, 0, true, &c4) != TD_HOLD || !(c4 & TC_LOW_COVERAGE)) return "데이터 부족 손실이 보류되지 않음";
    return NULL;
}
