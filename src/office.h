// What the front-office pages read from the running game: money and luxury tax for the seasons ahead, who is still here by then and how good,
// who comes to market, results against ratings, and the clubhouse. Main thread.
#pragma once
#include "club.h"
#include "core.h"
#include "game.h"
#include "hub.h"
enum { OFFICE_YEARS = 5, OFFICE_MEN = 700, OFFICE_MARKET = 900, OFFICE_LUCK = 1400, OFFICE_ROOM = 200 };
// How a season of his is paid, by the game's own forecast (PLAYER::get_future_salary).
typedef enum { PAY_NONE, PAY_CONTRACT, PAY_OPTION, PAY_ARBITRATION, PAY_MINIMUM, PAY_FREE } PayKind;   // NONE: on a minor-league deal; FREE: a free agent by then
typedef struct {
    int id, pos, role, age, ovr, pot, rung, spot, club; bool active, forty, no_trade; char name[96], lvl[12], abbr[16];   // spot: 2-10, 11 starter, 12 reliever
    int pay[OFFICE_YEARS], kind[OFFICE_YEARS]; float at[OFFICE_YEARS];                                                     // $, PayKind, rating at his spot (-1 unknown)
} OfficeMan;
typedef struct {
    int first, season, cap, rate; bool taxed;                          // the first of the five seasons, the league's now; the league's luxury tax: line as a share of the average club, share taken
    double players, staff, line;                                       // the average club's; the line itself
    double my_staff; ClubFunds funds; int minimum;
    double total[OFFICE_YEARS], part[OFFICE_YEARS][4];                 // the game's forecast of my payroll; contracts, options, arbitration, offers still out
    double tax_now;                                                    // on what I spend this season
    float level[2][13];                                                // by spot: the league's average regular, a free replacement
} OfficeMoney;
bool office_money(OfficeMoney *out);
int office_men(OfficeMan *out, int cap);                               // my organization
int office_market(OfficeMan *out, int cap);                            // free agents, and other clubs' men who become free within the five seasons
typedef struct { int id, pos, role, age, ovr, pot, team, pa, outs, hr, salary, years_left; bool mine, block; char name[96], abbr[16]; double got, due, luck; } OfficeLuck;   // hitters: wOBA and what his ratings should give; pitchers: ERA and FIP. luck: spreads of chance, above 0 better than due
int office_luck(OfficeLuck *out, int cap);                             // the season the lists show; hitters' dues follow the league's average
typedef struct { int id, pos, role, age, ovr, kind, morale, part[5], salary; bool mine; char name[96]; } OfficeRoom;   // kind: the game's personality class, 0 ordinary; morale 0-6; part: results of the club, his own, moves, his role, team chemistry
int office_room(OfficeRoom *out, int cap);                             // my active men, then free agents the game calls captains
void office_init(void);                                                // before the symbol table is released
const char *office_self_test(void);                                    // preflight
