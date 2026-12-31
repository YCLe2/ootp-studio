// Everything the player profile window shows about one player, read once from the running game.
#ifndef OOTP_PROFILE_H
#define OOTP_PROFILE_H
#include <stdbool.h>
#include <stdint.h>
#include "evaluation/gloves.h"
#include "evaluation/grades.h"

// One rating: 20-80 against my league's active players (batters or pitchers), 0 when he has none.
typedef struct { char name[32]; int cur, pot, top; bool idle; } ProfileGrade;   // pot 0: no potential; top: "top N %" of the league; idle: his position does not use it
typedef struct {
    int year, level, g, pa, rbi, r, sb, w, l, s, hr; char team[64], league[64]; bool pitching;
    BatLine bat; PitLine pit; double war;                               // war NAN: unknown
    int team_id, league_id; double woba, ops_plus, wrc_plus, fip, era_plus;   // the game's own; only profile_read fills them, NAN unknown
} ProfileSeason;
// Fielding, batted balls (hit, or allowed by a pitcher) and pitches (seen, or thrown) per season and club, newest first. NAN: no value.
typedef struct { int year, level, pos, g, gs, po, a, e, dp; double ip, pct, rf, caught, zr, framing, arm, runs; char team[64], league[64]; } ProfileField;   // caught: share of runners thrown out, catchers; runs: ZR with framing and arm
typedef struct { int year, level, balls; double ev, ev_max, la, barrel, hard, gb, fb, ld, pull, xba, xslg, xwoba; char team[64], league[64]; } ProfileBalls;   // speeds in the game's unit
typedef struct { int year, level, pitches; double velo, zone, swing, whiff, chase, rv_fast, rv_break, rv_off, rv; char team[64], league[64]; } ProfilePitches;   // run values: more is better for him
typedef struct { int year, month, day, us, them; bool home; char club[16], foe[16]; ProfileSeason line; } ProfileGame;   // one game he played in; line: what he did (a pitcher's w, l, s: his decision)
typedef struct { double when; int age, ovr, pot; } ProfilePoint;        // when: season + share of the year
typedef struct { int year, salary, option; bool current, extension; } ProfilePay;   // option: 1 player, 2 team, 3 vesting
enum { PF_SEASONS = 60, PF_POINTS = 64, PF_PAY = 30, PF_PERSONA = 6, PF_RADAR = 6, PF_FIELD = 120, PF_GAMES = 10 };
typedef struct {
    int id, pos, role, age, number, height, weight, bats, throws_, ovr, pot;
    char name[128], team[160], nation[64], save[300];
    bool pitcher, mine;
    ProfileGrade main[8], side[13], body[5], radar[PF_RADAR]; int nmain, nside, nbody;
    int vs_r, vs_l; double ops_r, ops_l;                                // OPS NAN for pitchers or without at-bats
    int at[13]; bool trained[13];                                       // rating at 2-10 (fielders) or 11 / 12 (pitchers)
    int persona[PF_PERSONA], prone;                                     // 0-200
    int salary, years_left, service, options, no_trade;
    ProfileSeason season[PF_SEASONS]; int nseason;                      // newest first
    ProfileSeason split[3];                                             // his newest season at its level: all, vs RHP / RHB, vs LHP / LHB
    ProfileField field[PF_FIELD]; int nfield;                           // these three: only profile_read
    ProfileBalls balls[PF_SEASONS]; int nballs;
    ProfilePitches pitches[PF_SEASONS]; int npitches; bool kmh;
    ProfileGame game[PF_GAMES]; int ngame;                              // his latest games, newest first; only profile_records
    double xobp[2], xslg[2], raa; char balls_word[48], ground[48], fly[48], morale[40]; int mood;   // expected against right / left; runs saved at his position in his newest season; words: GameWords
    ProfilePoint point[PF_POINTS]; int npoint;                          // oldest first, today last
    ProfilePay pay[PF_PAY]; int npay;
} Profile;
extern const char *const profile_persona[PF_PERSONA];
int profile_trait(const uint8_t *player, int i);   // 0-200, as profile_persona names them

const char *profile_self_test(void);        // after profile_init
void profile_init(void);                    // resolve game functions (before the symbol table is released)
bool profile_read(int id, Profile *out);    // main thread; false: no such player or no save
bool profile_brief(int id, Profile *out);   // the same without the growth history, fielding and league-adjusted numbers (quicker)
void profile_records(Profile *o);             // adds fielding, batted balls, pitches and league-adjusted numbers to a brief one
extern const char *const profile_bar_name[2][5];                // batters, pitchers
typedef struct { int cur[5], pot[5]; } ProfileBars;             // 20-80 against my league, 0 none
void profile_scale(int league);                 // ratings are 20-80 against this league's active players from now on; 0: my club's league
int profile_arm(const uint8_t *player, int tool);             // a pitcher's rating (PF_STUFF ...) on the 20-80 scale
enum { PF_STUFF, PF_CONTROL, PF_MOVEMENT, PF_HOMERS, PF_BABIP };  // movement: the game's blend of keeping the ball in the park and weak contact
void profile_bars_in(const uint8_t *player, int league, ProfileBars *out);   // against another league
int profile_rating(const uint8_t *player, int offset, bool byte);            // one raw rating on the 20-80 scale
int profile_glove(const uint8_t *player, int pos);                           // his fielding tools for a position (2-9), 0 none: their plain average, as the pages show it
double profile_field(const uint8_t *player, int pos);                        // the same tools by the runs each saves there (field_tools), 0 none
void profile_tools(ToolScale *out);                                          // the hitters of my club's league, whichever league the pages show
void profile_bars(const uint8_t *player, ProfileBars *out);     // the five ratings a list shows
// One split line of a season at a league level summed over his clubs (split 1 all, 2 vs left, 3 vs right; year -1: career).
bool season_total(const uint8_t *player, int year, int level, int split, bool pitching, ProfileSeason *out);
void profile_sample(Profile *out, bool pitcher);          // made-up player for the preflight snapshot
#endif
