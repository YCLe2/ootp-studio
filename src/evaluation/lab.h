// The game's development lab: how a program is likely to end (tests/hub-regression.c).
// DEVELOP_PERSON::update_development_program adds 1-5 a day and, when a roll stays under his drive, one more (one less when it is
// negative); DEVELOPMENT_STRUCT::get_success then compares the sum with the game's own three goals.
#pragma once
typedef struct { double fail, partial, good, great; } LabOdds;
double lab_push(int drive);                  // a day's chance of the extra point, negative: of the point less
LabOdds lab_odds(int progress, int days, int fail_goal, int goal, int great_goal, double push);
double lab_reach(LabOdds o);                 // good or better
