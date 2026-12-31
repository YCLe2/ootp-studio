// Automatic answers to trade proposals other teams send to my team ("트레이드" tab).
#ifndef OOTP_TRADE_H
#define OOTP_TRADE_H
#include <stdbool.h>
#include <stddef.h>

enum { TP_CONTEND, TP_BALANCED, TP_REBUILD };
typedef struct {
    int kind;              // TP_*
    int wins, losses, games, season_games, mode; // mode: game's team mode (0 neutral, 1 win now, 2 rebuilding, 3 dynasty)
    char why[200];
} TradePhilosophy;

bool trade_install(void);
int trade_decline_all(void);              // says no to every offer other clubs have open in my mail; how many                    // hooks the proposal mail; false if this build lacks a site
bool trade_philosophy(TradePhilosophy *out); // my team's current stance
// The game's own buyer/seller call for any club (TEAM::trade_mode); false when unavailable.
bool trade_team_mode(const void *team, bool *buyer, bool *seller);
// JSON array text of this save's decisions, newest last (caller frees), NULL if none.
char *trade_log_json(void);
#include "store.h"
uint32_t trade_policy_version(const TradePolicy *t);   // shown with the settings and in each decision
void trade_resume(void);
void trade_fixed_policy(SaveOptions *o);     // the fixed policy the editor answers with (protections, pause kept)                     // clears the pause and restarts the stop rule's count
char *trade_backtest_text(void);             // backtest summary of this save's log (caller frees), NULL no save
#endif
