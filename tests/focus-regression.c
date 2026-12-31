// Development focus: how a player's points are shared out, and when the monthly assignment is due.
#include "../src/development/focus.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    int none[12] = { 0 }, out[12];
    int w[2] = { 30, 10 }; focus_allocate(w, none, NULL, 2, 100, out); assert(out[0] == 75 && out[1] == 25);              // in proportion to the room left
    int two[5] = { 10, 30 }; focus_allocate(two, none, NULL, 5, 250, out); assert(out[0] == 100 && out[1] == 100 && out[2] + out[3] + out[4] == 50);   // at most 100 each, the rest to the others
    int even[5] = { 10, 10, 10, 10, 10 }; double worth[5] = { 1, 1, 2, 1, 1 }; focus_allocate(even, none, worth, 5, 250, out); assert(out[2] == 83 && out[0] >= 41 && out[0] <= 42);   // the rating worth twice as much gets twice the points
    int thrown[12] = { 20, 0, 5 }, tier[12] = { 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1 }; focus_allocate(thrown, tier, NULL, 12, 600, out); assert(out[0] == 100 && out[1] == 100 && out[2] == 100);   // pitches he throws come first
    for (int n = 2; n <= 12; n++) for (int j = 0; j < 100; j++) {   // the game's budget is always spent exactly
        int room[12] = { 0 }, sum = 0; for (int k = 0; k < n; k++) room[k] = ((k + 1) * j) % 601;
        focus_allocate(room, none, NULL, n, n * 50, out);
        for (int k = 0; k < n; k++) { assert(out[k] >= 0 && out[k] <= 100); sum += out[k]; }
        assert(sum == n * 50);
    }
    assert(focus_due(0, 20270315, true));                // never assigned
    assert(!focus_due(20270315, 20270316, true));        // done this month
    assert(!focus_due(20270315, 20270331, false));       // still done after the save is opened again
    assert(focus_due(20270315, 20270401, true));         // a new month
    assert(focus_due(20271231, 20280101, true));         // a new year
    assert(focus_due(20270315, 20280315, true));         // the same month a year on
    assert(!focus_due(20270315, 20270315, true));        // twice on one day
    assert(focus_due(20270315, 20270315, false));        // opened again on that day: it may not have been saved
    assert(focus_due(20270315, 20270310, false));        // an older save opened again
    puts("PASS focus shares, 1100 budget checks and the monthly rule");
}
