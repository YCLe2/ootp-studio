// Trade decision policy (trade automation spec 08, 09, 11, 12): pure logic on the scenario
// differences Δ[s] = U(accept, s) − U(reject, s), no game access. Utility is in wins (WAR at the
// market price of a win), the unit the policy thresholds are set in.
#ifndef OOTP_TRADEPOLICY_H
#define OOTP_TRADEPOLICY_H
#include <stdbool.h>

typedef struct {
    double accept_margin, reject_margin, loss_limit; // wins
    double lambda;          // weight of the tail loss in the risk-adjusted score
    double min_coverage;    // share of the deal's value that rests on observed data (0..1)
    double max_gap;         // largest gap between the scenario model and the re-optimised rosters, wins
    double tail_share;      // the "bottom" of the distribution the tail loss averages over (0.10)
} TPolicy;

typedef struct {
    int n;                  // scenarios
    double mean, sd, se;    // E[Δ], its spread, the standard error of the mean
    double q10, q50, q90;   // quantiles
    double p_loss;          // P(Δ < 0)
    double tail;            // E[max(0, −Δ) | Δ in the bottom tail_share]
    double score;           // mean − λ·tail
    double lo, hi;          // conservative lower bound of the score, optimistic upper bound of the mean
} TStats;

// Reason codes (bit flags). Eligibility (spec 03) and policy (spec 09) together.
enum {
    TC_BLOCKED_RULE = 1 << 0, TC_NEEDS_CONSENT = 1 << 1, TC_STALE = 1 << 2, TC_MISSING_MATERIAL_DATA = 1 << 3,
    TC_UNSUPPORTED_ASSET = 1 << 4, TC_POLICY_REVIEW = 1 << 5, TC_NEVER_TRADE = 1 << 6, TC_ROSTER_MOVE = 1 << 7,
    TC_MARGIN_BELOW_TARGET = 1 << 8, TC_TAIL_LIMIT_EXCEEDED = 1 << 9, TC_LOW_COVERAGE = 1 << 10,
    TC_MODEL_GAP = 1 << 11, TC_NOT_IN_BEST_SET = 1 << 12, TC_OVER_LIMIT = 1 << 13, TC_PAUSED = 1 << 14,
    TC_EXEC_UNCERTAIN = 1 << 15, TC_DUPLICATE = 1 << 16, TC_OUT_OF_WINDOW = 1 << 17, TC_PRICEY_RELIEVER = 1 << 18, TC_N = 19
};
const char *tc_name(int bit);    // "MARGIN_BELOW_TARGET", ...
const char *tc_kr(int bit);      // short Korean text

enum { TD_ACCEPT, TD_REJECT, TD_HOLD };
extern const char *const td_kr[3];   // 수락 / 거절 / 보류

// Weighted scenario statistics. w may be NULL (equal weights). gap: model gap added to the bounds.
TStats tp_stats(const double *d, const double *w, int n, double gap, const TPolicy *p);
// The recommendation from the statistics (spec 09 steps 4-5). Adds the reasons to *codes.
// The recommendation never depends on whether automatic answers are on.
int tp_decide(const TStats *s, const TPolicy *p, double coverage, double gap, bool in_best, unsigned *codes);

// Best set of offers that can be made together (spec 11): every subset with no conflicting pair
// (conflict[i] has bit j set when offers i and j cannot both happen) is scored by value(mask, ctx);
// a subset scoring no better than its best part is not preferred. n ≤ 12. Returns the best mask
// (0: none) and its score in *best.
unsigned tp_best_set(int n, const unsigned *conflict, double (*value)(unsigned mask, void *ctx), void *ctx, double *best);

const char *trade_policy_self_test(void);   // preflight
#endif
