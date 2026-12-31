// The winter's contracts, for the season that plays itself: what the plan of the 스토브리그 page (stove_deals) recommends is done through the game's own
// functions: arbitration figures, qualifying offers, team options, and offers to my own men and to free agents, raised by planning/season.h's rule.
// Every talk is written to the save's .deals file: each offer, each answer of the game with its number and the letter that came with it, why he was gone after or let go, and who came instead.
#pragma once
#include <stdbool.h>
#include <stdint.h>
typedef struct { int offered, mine, joined, lost, dropped; long long spent; } SigningCount;   // offers made; my men kept, free agents signed, gone to another club, given up; spent: what the signed deals pay in all
typedef void (*SigningTell)(const char *text);
void signings_reset(void);                                   // another save, another club, another button press: nothing is remembered
void signings_plan(uint8_t *league, uint8_t *team, SigningTell tell);   // looks the market over again and does what it says
void signings_day(uint8_t *league, uint8_t *team, SigningTell tell);    // reads the answers to the offers that are out
SigningCount signings_count(void);
void signings_install(void);                                 // hears the letters players send
