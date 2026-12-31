// The rules of the league I play in, as the save has them now (LEAGUE::do_serialize_settings names each and says where it is kept). Never a table
// of years: a league changes its own as the seasons go by. Pure (tests/rules-regression.c); src/rules.m reads the running game.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
typedef enum {
    RULE_GAMES, RULE_DH, RULE_INTERLEAGUE, RULE_TIES, RULE_GHOST, RULE_RELIEVER_MIN, RULE_ALL_STAR,
    RULE_ACTIVE, RULE_EXPANDED, RULE_FORTY, RULE_OPTIONS, RULE_OPTION_YEARS, RULE_OPTION_TIMES, RULE_RULE5, RULE_FOREIGN, RULE_FOREIGN_PITCHERS, RULE_FOREIGN_HITTERS,
    RULE_IL_HITTERS, RULE_IL_PITCHERS, RULE_IL_LONG,
    RULE_RESERVE, RULE_FA_YEARS, RULE_ARB_YEARS, RULE_SUPER2, RULE_MINOR_FA_YEARS, RULE_COMPENSATION, RULE_QO, RULE_YEAR_DAYS, RULE_LONGEST, RULE_OPT_OUTS,
    RULE_LEAST_PAY, RULE_AVERAGE_PAY, RULE_STAR_PAY, RULE_CAP, RULE_TAX, RULE_TAX_LINE, RULE_TAX_RATE, RULE_SHARING, RULE_CASH, RULE_INFLATION_MIN, RULE_INFLATION_MAX,
    RULE_TRADES, RULE_TEN_FIVE, RULE_WAIVERS, RULE_DFA,
    RULE_DRAFT, RULE_ROUNDS, RULES
} RuleId;
// small_money: the best are paid less than a million
typedef struct { int season, value[RULES]; bool small_money; } LeagueRules;
void rules_read(const uint8_t *league, LeagueRules *out);
int rules_changed(const LeagueRules *was, const LeagueRules *now, int out[RULES]);        // which differ, in order
bool rule_moot(const LeagueRules *r, RuleId id);                                           // about something the league does not have: a tax rate without the tax
const char *rule_name(RuleId id);
const char *rule_group(RuleId id);
const char *rule_key(RuleId id);                                                          // in the file the seasons are kept in
void rule_say(RuleId id, int value, char *out, size_t cap);
bool rules_page(const LeagueRules *r, const char *page);                                  // false: the page is about something this league does not have
bool pay_counts(int service, int free_agent_years);                                       // his contract tells what a win costs: signed as a free agent, or nobody is one
int seasons_kept(const double *worth, const double *pay, int n, int least);               // held for good: up to the last of n seasons worth more than its pay, never fewer than least
int seasons_held(int service, int free_agent_years, int left, int most);                  // seasons his club keeps him: until free agency, for good (most) without it, never less than he is signed for
