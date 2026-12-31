// The scouting report: a player written up the way a club's scout files him - 20-80 grades now and future, what each tool
// is, what the record says, where he ends up and how sure that is. Pure: tested in tests/scoutreport-regression.c.
#pragma once
#include "../profile.h"
enum { SR_YEARS = 7, SR_GRADES = 20, SR_NOTES = 12 };
// What the profile does not hold. seen: the growth forecast is there; rating[k] after k seasons at `spot` (2-10, 11 starter, 12 reliever), spread one sd of it.
typedef struct { char level[24], arm[48]; int rung, spot; bool seen; float rating[SR_YEARS], spread[SR_YEARS], regular, spare; } ScoutLook;   // rung 1: the league I play in; regular / spare: its average regular and a free replacement there
typedef struct { char tool[32], word[32]; int now, future; } ScoutGrade;
typedef struct { char head[32], text[1400]; } ScoutNote;
typedef struct {
    ScoutGrade grade[SR_GRADES]; int ngrade;
    int now, future;                                   // overall, as the game rates him
    char role[48], ceiling[48], risk[16], arrival[32]; // what he is today, what he becomes; "" unknown
    ScoutNote note[SR_NOTES]; int nnote;
} ScoutReport;
void scout_report(const Profile *p, const ScoutLook *look, ScoutReport *out);
const char *scout_word(int grade);                     // a 20-80 grade in a scout's words
