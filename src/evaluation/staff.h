#pragma once
#include <stdbool.h>
// Coaches for the seats of a club, scored as the game's own clubs score them (GET_COACH_VALUE_TASK). Pure: the hub reads the men and the seats.
enum { SEAT_GM = 1, SEAT_MANAGER, SEAT_BENCH, SEAT_PITCHING, SEAT_HITTING, SEAT_SCOUT, SEAT_TRAINER = 12, SEAT_ASSISTANT, SEAT_FIRST, SEAT_THIRD };   // the game's numbers
typedef struct { int overall, pitching, hitting, scouting, healing, bench, teach[4], self, likes, dislikes; } StaffMan;   // COACH::make_value, 0-200; teach: catching, infield, outfield, running; personalities: -1 none
typedef struct { int job, fit; const StaffMan *const *with; int nwith; const StaffMan *bench[2]; } StaffSeat;             // fit: how much personalities count in this world; with: the rest of the staff; bench: the other two of bench, first and third
int staff_score(const StaffSeat *seat, const StaffMan *m, int bond);     // bond: how the club's players get along with him, on the game's short scale
double staff_worth(int score, double pay, double usual);                 // the score against what he costs; usual: a club's pay for the seat, 0 no money in this league
typedef struct { int seat, man; double gain; bool take, gone; } StaffOffer;
void staff_choose(StaffOffer *o, int n);                                 // each man to one seat, the largest gains first
