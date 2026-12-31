// Role and strategy recommendations for my team's active roster ("역할 추천" tab).
#ifndef OOTP_ROLES_H
#define OOTP_ROLES_H
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

enum { RB_STEAL, RB_RUN, RB_BUNT_HIT, RB_SAC, RB_HIT_RUN, RB_PH_FOR, RB_PH_PLATOON, RB_COUNT };
enum { RP_HOOK_SP, RP_HOOK_RP, RP_PITCH_AROUND, RP_IBB, RP_HOLD, RP_IF_IN, RP_GUARD, RP_IF_SHIFT, RP_OF_SHIFT, RP_OF_DEPTH, RP_CORNERS, RP_COUNT };
enum { TS_COUNT = 20, TS_INN = 3, TS_SCORE = 5 };
// Team strategy cells, as GAME::get_strategy picks them: innings 1-6 / 7-8 / 9 and later, and the
// score for my side: down 4+ / down 2-3 / tied or one run either way / up 2-3 / up 4+.

typedef struct {
    int id;
    char name[96];
    int pos;                 // game position code (1 = pitcher)
    bool pitcher, starter;   // starter: everyday lineup or rotation
    int order;               // lineup spot 1-9 / rotation slot 1-5, 0 otherwise
    int field;               // starting hitters: the position he plays in the lineup (2-10), 0 otherwise
    int bp_role;             // game bullpen role code for relievers (8 closer, 6 setup, 5 middle, 4 long, 12 mop-up)
    int bp_usage;            // usage option for the primary role (player strategy +0x26)
    int bp_role2;            // secondary role (+0x25): his role when the pitcher ahead is unavailable
    char role[112], why[480], plan[200];
    // Player strategies are adjustments the game adds to the team's situational value ("adjust to
    // team" mode): 5 = same as the team, 0..10 = -5..+5.
    int bat[RB_COUNT];       // 0..10
    int pit[RP_COUNT];       // 0..10
} RoleRec;

typedef struct {
    int grid[TS_INN][TS_SCORE][TS_COUNT];   // recommended, 0..10, per game situation
    int cur[TS_INN][TS_SCORE][TS_COUNT];    // in the game now
    int value[TS_COUNT], current[TS_COUNT]; // the early-innings, close-game cell of each (table)
    bool differs[TS_COUNT];                 // some cell of the game's differs from the recommendation
    char why[TS_COUNT][300];
} TeamPlan;

extern const char *const team_strategy_names[TS_COUNT];
extern const char *const bat_strategy_names[RB_COUNT];
extern const char *const pit_strategy_names[RP_COUNT];

bool roles_init(void);
// Active roster of my team, with roles and player strategies (uses the season's team plan).
int roles_analyze(RoleRec *out, int max, TeamPlan *plan);
int roles_apply_players(const RoleRec *recs, int n);  // returns players changed
bool roles_apply_team(const TeamPlan *plan);
// What the batting-order and pitching-staff pages show, from today's roster, into the game: the four default
// lineups (vs RHP / LHP, with / without the DH) and their depth charts, the rotation with its settings, and
// the bullpen roles. Returns how many places changed (-1: neither half was possible); report (may be NULL)
// says what went in and what was held back.
int roles_apply_club(char *report, size_t cap);
bool roles_can_start(int player_id);   // the game would let him start for my club today
// Position locks for this save: a locked hitter starts, only at that position (2-10; 0 = none).
int roles_lock_get(int player_id);
void roles_lock_set(int player_id, int pos);
// Batting-order locks: a locked hitter starts and bats in that spot (1-9; 0 = none).
int roles_spot_get(int player_id);
void roles_spot_set(int player_id, int spot);
const char *roles_self_test(void); // preflight
#endif
