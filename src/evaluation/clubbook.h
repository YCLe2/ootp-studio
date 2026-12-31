// What the season that plays itself writes down of its own decisions, one line of JSON each: nothing here decides anything.
#pragma once
#include <stdbool.h>
#include <stddef.h>
typedef struct { char s[12000]; size_t n; bool full; } BookLine;
void line_open(BookLine *, const char *what);                       // {"what":"..."
void line_num(BookLine *, const char *name, double v);              // not a number: null
void line_nums(BookLine *, const char *name, const float *v, int n);
void line_text(BookLine *, const char *name, const char *v);        // a mail's marks (<...>) are left out
void line_raw(BookLine *, const char *name, const char *json);
bool line_write(BookLine *, const char *path);                      // closes it and adds it to the file; false: not written whole, and then not at all

// Why a man on the injured list who could play again is not on the active roster.
typedef struct { int hurt, least, rehab; bool foreign_full, seat, swap, worse; } HoldFacts;   // hurt: days left; least: days of the shortest stay left; seat: an open place; swap: a worse man of his kind may be sent down; worse: there is a worse one, but he may not be
typedef enum { HOLD_HURT, HOLD_LEAST, HOLD_REHAB, HOLD_FOREIGN, HOLD_MISSED, HOLD_LOCKED, HOLD_WORST, HOLD_CAUSES } HoldCause;   // MISSED: he could have come back that day; LOCKED: only by letting go of a worse man; WORST: he is no better than those who play
HoldCause hold_cause(HoldFacts);
const char *hold_name(HoldCause);
bool hold_rule(HoldCause);      // the rules or his health, no choice of the club's

double pythagoras(double scored, double allowed, double exponent, double games);   // wins; NAN without runs

// A learned model is kept for good: a copy of file goes to the folder models beside it under a name of its own, with a line on it in models/index.jsonl. The same bytes are kept once.
bool model_keep(const char *file, int season, const char *engine, const char *note);
