// What the club pages (batting order, pitching staff, farm, 40-man guard, award races) read from the running game. Main thread.
#pragma once
#include "club.h"
#include "evaluation/farm.h"
#include "evaluation/milestones.h"
#include "evaluation/scoutreport.h"
enum { HUB_BATS = 80, HUB_ARMS = 90, HUB_FARM = 700, HUB_GUARD = 500 };
typedef struct {
    int id, pos, hand, ovr, traits; char name[96], lvl[12]; bool farm, hurt;                 // hand: the side he bats from
    int lock, spot;                                                                          // my own man locked to a position (2-10) or a batting spot (1-9); 0 none
    double obp[2], slg[2], woba[2]; bool known[2];                                            // expected against right- and left-handers
    int con, pow, eye, spd, glove[11], at[11]; double field[11], raa[11]; bool can[11]; float xp[11];        // by position 2-10: the plain average of his fielding tools, the game's overall there, the tools by the runs they save (field_tools), runs saved this season or last (NAN), experienced enough, the share of the experience the game counts, 1 all of it
} HubBat;
int hub_bats(int team, HubBat *out, int cap, bool farm);     // a club's (0: mine) active hitters; farm: the 40-man and AAA too
typedef struct {
    int id, age, hand, role, slot, sp, spp, rp, rpp, stuff, control, movement, homers, babip, stamina, kinds, salary, traits, low, outs, days; double era, fip;   // slot: 1-6 his place in the rotation
    char name[96], lvl[12], arm[40], pitches[64]; bool active, hurt;
} HubArm;
int hub_arms(int team, HubArm *out, int cap);                // a club's (0: mine) active, injured and AAA pitchers, rotation first
void hub_init(void);                                         // resolve game functions (before the symbol table is released)
typedef struct { ListRow r; int tool[3], now2, own; bool top, room; char over[96], team[64]; unsigned takes; unsigned char own_at[FARM_CLUBS], now2_at[FARM_CLUBS]; bool seated, hurt, rehab; int over_id; } HubFarm;   // own: his overall against his own league; top: the first team is next above him; room: he would play up there, over: whose place in the first team he would take (empty: a free one); tool: contact, power, eye (stuff, movement, control) against his own league; now2: the best two added up; takes: a bit for every one of hub_farm_clubs whose league would have him; own_at, now2_at: own and now2 against the league of every one of them; seated: on his club's active list; rehab: a first-team man getting back into shape
int hub_farm(HubFarm *out, int cap);
typedef struct { int team, rung, limit, active, size, age_min, age_max, service; char lvl[12], name[64]; } HubClub;   // an affiliate and its league's rules, 0 none; active: without the first team's men on rehab; size: the limit, or how many the other clubs of a league without one carry; service: professional years allowed, -1 nobody with a day in the majors
int hub_farm_clubs(HubClub *out, int cap);                   // by level; at most FARM_CLUBS
typedef struct { int id, from, to; } FarmGo;                 // from == to: from the club's reserve onto its active list
int hub_farm_apply(const FarmGo *go, int n, char *msg, int cap);   // the men moved between my affiliates, all or (when the farm is not as it was, or a league would not have it) none: -1. msg: what happened
void hub_plan(const HubFarm *men, int nmen, const HubClub *clubs, int nclubs, bool kbo, FarmVerdict *does, FarmMove *moves);   // hub_plan.c: where each should go; does and moves: one for every man
int hub_plan_moves(const HubFarm *men, int nmen, const HubClub *clubs, const FarmMove *moves, FarmGo *go);   // of them, those to carry out; go NULL: only how many
int hub_slot(const ListRow *r);                              // FARM_SP.., -1 no position
bool hub_farm_ai(void);                                      // the game's own staff runs my farm rosters: it may move them again
typedef struct { int id, pos, role, age, ovr, pot, years, used, options; bool forty, active, hurt; char name[96], lvl[12]; } HubGuard;   // years: until Rule 5 can take him; used of options: minor-league option years
int hub_guard(HubGuard *out, int cap, int *forty, int *limit);
enum { HUB_COACHES = 120 };
typedef struct { int id, job, age, rung, team, hit, pitch, run, old, young, people, catching, infield, outfield, heal, prevent, scout; char name[96], lvl[12], club[64]; } HubCoach;   // job: the game's number (coach_job); skills 0-200
int hub_coaches(HubCoach *out, int cap);                     // my club's staff, then the farm's by level
typedef struct { int team, rung, job; HubCoach now, next; int score, salary, years, fire, usual, next_score, demand, demand_years, willing; double gain; char lvl[12], club[64]; } HubSeat;   // now.id 0: vacant; next.id 0: nobody on the market is better; fire: what letting him go costs; usual: a club's pay for the seat, 0 no money here; willing: free agents who would come
int hub_staff(HubSeat *out, int cap, int *market);           // every seat of my club and the farm with the free agent to put there; market: unemployed coaches read. -1: this world plays without coaches
bool scout_look(int id, ScoutLook *out);                          // what a scouting report needs past the profile: level, arm angle, the growth forecast
bool hub_rookie(int id, int season);                         // still a rookie when that season began
enum { HUB_MILES = 3000 };
typedef struct { int id, pos, role, age, kind, career, now, mark, season, game; bool mine, when, soon; double pace; Milestone next; char name[96], abbr[16]; } HubMile;   // kind: MilestoneKind; now: of it this season (the last one before the opener); pace: a full season's worth, over his last three; when: season, and which of his club's games in it, are known; soon: in the season being played or the next one to open
// Men on my league's major-league clubs and what they reach next: those close to it, those who should get there soon and those within three seasons of one of the league's great marks. Soonest first.
int hub_milestones(HubMile *out, int cap);
