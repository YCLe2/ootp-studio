// Settings and history storage. One JSON file holds every save's settings; each save also
// gets an append-only growth history file. Game hooks only read copies under a lock.
#ifndef OOTP_STORE_H
#define OOTP_STORE_H
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    int enabled;           // rule on/off
    int start_age, end_age;// inclusive age window
    int no_drop;           // current ratings never drop during development
    int no_pot_drop;       // potentials never drop
    int protect_def;       // also hold fielding ratings
    int protect_run;       // also hold running ratings
    int min_gain;          // 0..5 internal points per development pass (batting/pitching pairs)
    int raise_pot;         // raise potential when needed for the minimum gain
    int no_injury;         // no new injuries
    int drop_cut;          // with no_drop: share of a current-rating drop taken away, % (100: no drop at all)
} GrowthRule;

typedef struct {
    int id;
    int32_t birth;         // birth date bytes, guards against reused IDs
    GrowthRule rule;
    int dev_age, dev_speed, aging_age; // 0 = game value
    char name[96];         // display only
} PlayerSetting;

typedef struct { int team; GrowthRule rule; } TeamSetting;

// Trade automation policy (trade automation spec 01, 03, 08, 09). Thresholds in 1/100 win.
enum { TPROT_FREE = 0, TPROT_MANUAL = 1, TPROT_NEVER = 2 };
enum { TRADE_PROTECT_MAX = 40, TPOL_NONE = -1 };
typedef struct { int id; int level; char name[64]; } TradeProtect;
typedef struct {
    int auto_accept, auto_reject;     // answers the editor may give by itself (both off: analysis only, every offer to the mail)
    int accept_margin_c, reject_margin_c, loss_limit_c; // wins x100
    int lambda_pct;                   // weight of the tail loss in the score, %
    int min_coverage_pct;             // share of the deal's value resting on observed data, %
    int max_gap_c;                    // largest gap between the scenario model and the re-optimised rosters, wins x100
    int cash_out_k, cash_season_k;    // cash I send: per trade, per season ($1000; TPOL_NONE no limit)
    int guarantee_k;                  // new guaranteed money after this season a trade may add ($1000; TPOL_NONE)
    int prospects_out, picks_out;     // most prospects / draft picks one trade may send (TPOL_NONE)
    int same_team_season;             // trades with one club per season (TPOL_NONE)
    int protect_pot;                  // prospects (not on the active roster) with potential at least this: my call (0 off)
    int over_limit_reject;            // past a limit: 0 hold for me, 1 reject
    int stance;                       // 0 the game's call, 1 win now, 2 balanced, 3 rebuild
    int paused;                       // set after a post-trade check failed; I clear it
    int auto_types;                   // trade types (TT_* bits) the editor may answer by itself; others go to the mail
    int stop_fails;                   // pause after this many failed or mismatched executions in a row (0 never)
    int no_hold;                      // an offer the policy can neither accept nor reject on value is rejected (no hold)
    int nprotect; TradeProtect protect[TRADE_PROTECT_MAX];
} TradePolicy;

typedef struct {
    int fa_accept;          // FA and extension offers from my team are accepted
    int arbitration_club;   // arbitration hearings pick my team's figure
    int no_demotion_refusal;// my players cannot refuse a demotion
    int lab_critical;       // development lab programs end in critical success
    int no_waiver_claims;   // other teams never claim my players off waivers
    int trade_auto;         // answer other teams' trade proposals automatically
    int trade_salary_k;     // largest payroll increase a trade may bring, in $1000
    int trade_max_season;   // trades accepted per calendar year at most (99: no limit)
    int draft_auto;         // my team's amateur draft picks are made by the editor's model
    int iafa_accept;        // international amateur free agents take my team's bonus offers
    int il_auto;            // my club's injured list, rehab assignments and active roster are managed daily
    int focus_auto;         // my organization's development focus is assigned once a month
    int focus_day;          // the game day of the last assignment, yyyymmdd (0: none)
    int order_preset;       // how my batting order is built (ORDER_*)
    int stopper_plan;       // the best reliever goes where the game hangs on it, the next one closes
    TradePolicy trade;      // trade automation policy
} SaveOptions;
TradePolicy store_trade_policy_default(void);

typedef struct {
    bool challenge_unlock;  // applied at launch
} GlobalOptions;

void store_init(const char *directory);
const char *store_directory(void);

// Hot path (thread safe, copies out)
bool store_player(const char *save, int id, int32_t birth, PlayerSetting *out);
int store_team_rules(const char *save, TeamSetting *out, int max);
SaveOptions store_options(const char *save);
// The on/off options alone, for game hooks that run for every player or offer: no 3 KB copy, and a
// per-thread copy reused until the settings change (no lock).
typedef struct {
    int fa_accept, arbitration_club, no_demotion_refusal, lab_critical, no_waiver_claims,
        trade_auto, draft_auto, iafa_accept, il_auto, focus_auto;
} SaveFlags;
SaveFlags store_flags(const char *save);
void store_season(bool on);      // while a season is played by the button, everything that answers for me is on; the saved settings stay as they are
GlobalOptions store_global(void);
uint64_t store_generation(void); // bumps on every change
bool store_any_player_no_injury(const char *save);

// Mutations (UI thread), saved to disk immediately
void store_set_player(const char *save, const PlayerSetting *p);
void store_remove_player(const char *save, int id);
int store_players(const char *save, PlayerSetting *out, int max);
void store_set_team(const char *save, const TeamSetting *t);
void store_remove_team(const char *save, int team);
void store_set_options(const char *save, SaveOptions o);
void store_set_global(GlobalOptions g);

// ---- at-bat results (codes of the game's plate-appearance result) --------
enum { PA_NONE = 0, PA_K = 1, PA_BB = 2, PA_GROUND = 4, PA_FLY = 5, PA_SINGLE = 6,
       PA_DOUBLE = 7, PA_TRIPLE = 8, PA_HR = 9 };

// ---- growth history -----------------------------------------------------
typedef struct { uint8_t rating; int16_t before, game, after; } GrowthChange;
void store_history_append(const char *save, int id, int age, int year, int month, int day,
                          const GrowthChange *ch, int n);
// JSON text of one player's history (caller frees), newest last.
char *store_history_json(const char *save, int id);

#endif
