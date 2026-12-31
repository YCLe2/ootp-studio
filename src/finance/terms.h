#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef struct {
    void (*demand)(void *,void *,int,uint8_t,uint8_t,uint8_t,uint8_t);
    void (*create)(void *);
    void (*destroy)(void *);
    int (*average)(const void *);
    void (*release)(void *);
} OfferAPI;
void terms_init(OfferAPI api);
bool terms_available(void);
int terms_view_demand(void *p,int team);
int terms_status(void);
const char *terms_brief(void);
int terms_buyout(int salary, int share);   // the buyout to offer: share % of the option year, never under the league's minimum
extern int money_places;        // decimals of $M that show every salary here: 2, 3 where they move by less than $10,000
int terms_step(int min_sal);   // the step salaries are bargained in here
int terms_buyout_least(void);              // that minimum, %
int terms_vest_most(int kind);             // the most of it one player can be asked for: a season's
int terms_incentive_period(int group);

enum { PC_NO_TRADE = 0x09, PC_MINOR = 0x0a, PC_NOT_GUAR = 0x0b, PC_OPT_TYPE = 0x0e, PC_VEST_KIND = 0x10, PC_VEST_REQ = 0x12,
       PC_BUYOUT = 0x18, PC_ROLE = 0x20, PC_BONUS = 0x24, PC_TEAM = 0x28, PC_SAL = 0x38, PC_OPT_OUT = 0x76, PC_RELEGATE = 0x77,
       PC_PA_N = 0x78, PC_PA_BONUS = 0x7c, PC_IP_N = 0x80, PC_IP_BONUS = 0x84, PC_HIT_AWARD = 0x88, PC_PIT_AWARD = 0x8c,
       PC_ALLSTAR = 0x90, CO_EXTENSION = 0xd8, PC_MAX_YEARS = 15 };
enum { ST_FLAT, ST_TOPT, ST_POPT, ST_VEST, ST_SHAPE, ST_INC, ST_NTC, ST_N };
typedef struct {
    int kind, grp, min_sal;
    double room[PC_MAX_YEARS];   // ST_SHAPE: budget room each season before this deal
    int buy, vkind, vreq;        // ST_TOPT: the buyout, % of the option year; ST_VEST: what he has to play (options.h) and how much
} Shape;
enum { PB = 0x8c8 };   // the player's PLAYER_CONTRACT
typedef struct { double r, p; int einc; } Price;
const char *role_kr(int r);
int pgroup(const uint8_t *p);
void shape_sal(const Shape *s, int years, int sal, int *out);
int contract_terms(uint8_t *p, int team, bool ext, int years, int aav, int max_aav, int min_sal, const Shape *sh, char *out, size_t n);
// With a rival, *pay is the minimum AAV and receives the compared offer AAV.
// Puts the contract contract_terms describes in front of him for real, at `pay` a year (bonus included): what the offer screen's button does. Returns the offer's number in the save, 0: not made.
int contract_submit(uint8_t *p, int team, bool ext, int years, int *pay, int min_sal, const Shape *sh, const uint8_t *rival, const uint8_t *prior, int ceiling, const char **why);
void opt_setup(int league_id, int season);
typedef struct { bool flat_asked, shape_asked; int flat, shaped; } Lowest;   // what he was found to take on one deal (0: no salary would do): flat, and with the last shape tried on it, which the next one's is near
Price struct_price(uint8_t *p, int team, bool ext, int years, int min_sal, const Shape *sh, Lowest *known);
