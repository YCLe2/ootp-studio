// What a season played by one button does next (tests/season-regression.c). Reads nothing from the game.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#define CLUB_ENGINE "fa-6"   // fa-3: a stalled bid for a free agent is priced against the leading rival offer; fa-4: runs per win from the clubs' real runs, over several seasons; fa-5: the nine by runs at the plate and in the field, each fielding tool at what it saves; fa-6: a player's value counts the fielding the game's overall leaves out, and the network learns what is left after it
enum { SEASON_NEW, SEASON_SPRING, SEASON_REGULAR, SEASON_PLAYOFFS, SEASON_WINTER };   // LEAGUE+0x4640
bool season_may_start(int phase, bool kbo);   // any day of the year; never for a KBO club, which its user runs by hand
bool season_ended(int was, int now);         // the last game has been played: the season's report is closed and the winter begins
// What the game puts up in the middle of a simulation. READ: only news, taken away. HAND: a roster or draft matter the game's own staff may settle for the day. STOP: mine to answer.
typedef enum { NOTICE_NONE, NOTICE_READ, NOTICE_HAND, NOTICE_STOP } SeasonNotice;
#define SEASON_PROTECT "확장팀에 내주지 않을 보호 명단"
SeasonNotice season_notice(const char *text, const char **korean);   // korean: what it is about, NULL when unknown
bool notice_english(const char *table, const char *text, char *out, size_t cap);   // the English of a message in the game's language, by the game's own table of translations: the entry whose fixed words fit it best; false: none
typedef enum { NEXT_PLAY, NEXT_HAND, NEXT_STOP } SeasonNext;
// After a day was asked for: moved: the date changed; handed: the staff had this date already; tries: times it was asked for without moving.
enum { HAND_CLUB = 1, HAND_ALL };   // how much of a stuck day the game's staff was given: my big club, then the farm as well
SeasonNext season_next(bool moved, SeasonNotice notice, int handed, int tries);
enum { FARM_LEAST = 9 };   // the game plays no game with a club of fewer (TEAM::load_active_players_game)
enum { DUTY_LINEUP = 1, DUTY_FARM = 2, DUTY_STOVE = 4 };
// Work of the editor's own due today: lineups and staff once a week, the farm once a month of the regular season, contracts and the market once a week from the last game to opening day. day: days counted from any date, month: months likewise; the last ones it was done on, below 0 never.
unsigned season_duties(int phase, int day, int month, int last_lineup, int last_farm, int last_stove, int fewest);   // fewest: men on the shortest active list among the affiliates
// Bargaining over one contract, answered from what the plan makes of him on the day (his seasons to come, the roster, the money of this year and the next ones, who else is there): never by a fixed step.
typedef enum { ANSWER_NONE, ANSWER_WAIT, ANSWER_YES, ANSWER_MORE, ANSWER_OUTBID, ANSWER_NEVER } BidAnswer;   // NONE: nothing offered yet; OUTBID: another club went higher and he would hear more; NEVER: no money would do
typedef enum { BID_OFFER, BID_WAIT, BID_DROP, BID_CHECK_RIVAL } BidStep;
typedef enum { DROP_NONE, DROP_NEVER, DROP_PLAN, DROP_PRICE, DROP_UNKNOWN } BidDrop;   // PLAN: the money does more elsewhere now; PRICE: he asks more than he is worth to me; UNKNOWN: he wants more, and the game names no figure over what he was offered
typedef struct { bool wanted; int first, most, contend; bool external_fa; } BidTerms;   // wanted: he is in today's plan; first: the least he takes as things stand, the other clubs' offers counted; most: what he is worth to me; contend: how far his place in the plan is worth contending for, 0 unknown
BidAnswer bid_answer(bool reacted, int status);   // of an offer of mine (CONTRACT_OFFER_STATUS)
BidStep bid_next(const BidTerms *now, int last, BidAnswer said, int *pay, BidDrop *why);   // last: the most he was offered so far for as many years, 0 nothing
