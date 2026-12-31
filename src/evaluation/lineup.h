#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <math.h>

enum { SL_C, SL_1B, SL_2B, SL_3B, SL_SS, SL_LF, SL_CF, SL_RF, SL_DH, SL_SP, SL_RP, SL_N, HY = 5,
       ROT = 5, PEN = 8 };
typedef struct { float dev_age, aging_age, spd; int raw_speed; bool known; } Dev;
typedef struct { double b, c, repl, pt, pm, reg; } WarScale;   // reg: the regulars' mean rating (war_setup)
typedef struct {
    WarScale hit, sp, rp;
    double games, leverage[PEN], relief[2], bench[4], starters[2];
} LineupModel;

static inline double pt_f(WarScale w, double v) { return fmax(0, 1 + w.pt * (v - w.pm)); }
static inline double war_base(WarScale w, double v) { return w.b * (v - w.repl) + w.c * (v * v - w.repl * w.repl); }
static inline double war_of(WarScale w, double v) { return pt_f(w, v) * war_base(w, v); }
static inline double war_slope(WarScale w, double v) { return pt_f(w, v) * (w.b + 2 * w.c * v) + w.pt * war_base(w, v); }
// The same with the rating uncertain, X ~ N(mu, sd): a club benches a player who falls under
// replacement level (the floor), so this is E[WAR(max(X, repl))].
static inline double npdf(double z) { return 0.3989422804 * exp(-0.5 * z * z); }
static inline double ncdf(double z) { return 0.5 * erfc(-z / 1.4142135624); }
static inline double war_e(WarScale w, double mu, double sd) {
    double L = w.repl;
    if (sd < 0.05) return war_of(w, mu > L ? mu : L);
    double z = (mu - L) / sd, P = ncdf(z), d = npdf(z);
    double ey = L * (1 - P) + mu * P + sd * d;                                     // E[max(X, L)]
    double ey2 = L * L * (1 - P) + (mu * mu + sd * sd) * P + sd * d * (mu + L);   // E[max(X, L)^2]
    double ey3 = L * L * L * (1 - P) + (mu * mu * mu + 3 * mu * sd * sd) * P + sd * d * (mu * mu + mu * L + L * L + 2 * sd * sd);
    // E[f(Y) base(Y)], Y = max(X, L): (1 + pt (Y - pm)) (b (Y - L) + c (Y^2 - L^2)) expanded in powers of Y
    double a0 = 1 - w.pt * w.pm, a1 = w.pt;   // f(Y) = a0 + a1 Y (its floor at 0 is far outside the ratings)
    double k0 = -w.b * L - w.c * L * L;       // base(Y) = k0 + b Y + c Y^2
    return a0 * (k0 + w.b * ey + w.c * ey2) + a1 * (k0 * ey + w.b * ey2 + w.c * ey3);
}

typedef struct {
    uint8_t *p; int id, age, ovr0, pot0, role, service, salary, pos;
    bool pitcher, mine;
    bool foreign;       // he takes one of the league's places for foreigners
    bool nogrow;        // my own re-signing / arbitration case: judged on what he is now, no growth toward potential
    float v[SL_N][HY];  // projected rating at a slot, season k ahead (< 0: can't play there)
    float o[SL_N], pt[SL_N];
    float sd[HY];       // uncertainty of his projected rating in season k (rating points, 1 sd)
    int stay;           // seasons he is on my roster without a decision (0..HY)
    int bslot;          // his best slot
    Dev dv;             // his development clock
    int inj;            // days left on his current injury (0 healthy, 1000 career-ending)
    float avail0;       // share of season k=0 he is healthy for
    float fit[HY];      // how much of season k he is expected to be there for, 1: as an average man
    float glove[SL_N];  // of o and pt: points his fielding there is worth that the game's overall does not count (gloves.h)
    float perf;         // rating points this season's stats moved him (+ better than his ratings)
    float perf_sd;      // 1 sd of that shift (chance in his sample)
    int sample;         // this season's PA (hitters) or IP (pitchers) behind perf
    float pick;         // outside free agent: draft pick(s) I give up to sign him, in WAR
    bool super2;        // trades: arbitration starts a year early
} Cand;

typedef struct { int hit[9]; float hv[9]; int sp[ROT]; float spv[ROT]; int rp[PEN]; float rpv[PEN]; } Lineup;

double lineup_assign(const LineupModel *model, const Cand *players, const int *ids, int count, int year, Lineup *out);

// A search prices thousands of rosters, the men who stay anyway (Cand.stay) with a few more: what each man is worth is figured
// once, and a set of hitters or of pitchers met before is not seated again. Zeroed memory is an empty memo; it serves one model and one
// list of players. The answer is lineup_assign's to the last bit, for those who stay and then the others.
enum { LINEUP_MEN = 400, LINEUP_WORDS = (LINEUP_MEN + 63) / 64, LINEUP_MEMO = 4096, STAFF_PARTS = ROT + PEN + 2 + 2 };
typedef struct { double at[SL_N][HY], off[HY]; } ManWorth;   // at each spot he can play; off the bench
typedef struct {
    bool ready; ManWorth man[LINEUP_MEN];
    struct { int n, ids[LINEUP_MEN], foreign[3]; uint64_t bat[LINEUP_WORDS], arm[LINEUP_WORDS]; } stay[HY];   // foreign: in all, pitchers, hitters
    struct { uint64_t men[LINEUP_WORDS]; int season; double war; } nine[LINEUP_MEMO];
    struct { uint64_t men[LINEUP_WORDS]; int season, parts; double part[STAFF_PARTS]; } staff[LINEUP_MEMO];
} LineupMemo;
bool lineup_ready(LineupMemo *memo, const LineupModel *model, const Cand *players, int all);   // false: more men than a memo holds
double lineup_recall(LineupMemo *memo, const LineupModel *model, const Cand *players, const int *others, int count, int year);
