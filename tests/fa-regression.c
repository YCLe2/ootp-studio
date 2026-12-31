// The free-agent ranking and the foreigners' places, against worked examples.
#include "../src/evaluation/fa.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
int main(void) {
    // five who beat a replacement stand at 10, 30, 50, 70 and 90 of a hundred in each part; the sixth does not and is left out of it
    FaMerit m[6] = { { 1, .5, 5e6 }, { 5, 4, 1e6 }, { 3, 3, 3e6 }, { 0, 0, 9e6, -4 }, { 4, 1, 4e6 }, { 2, 2, 2e6 } }; FaPlace p[6]; fa_rank(m, 6, p);
    assert(p[1].part[FA_WAR] == 90 && p[1].part[FA_GAIN] == 90 && p[1].part[FA_SURPLUS] == 10 && p[1].score == 63);
    assert(p[0].part[FA_WAR] == 10 && p[0].part[FA_SURPLUS] == 90 && p[0].score == 37);
    assert(p[2].score == 57 && p[4].score == 57 && p[5].score == 37);   // 50 + 70 + 50; 70 + 30 + 70; 30 + 50 + 30
    assert(p[1].rank == 1 && p[4].rank == 2 && p[2].rank == 3 && p[5].rank == 4 && p[0].rank == 5 && p[3].rank == 6 && p[3].score == 0);   // even scores: the better player; last the one a replacement matches
    // a part nobody could work out counts for nothing, and does not hide the man
    FaMerit q[2] = { { 2, NAN, 1e6 }, { 1, NAN, 2e6 } }; fa_rank(q, 2, p); assert(p[0].rank == 1 && p[1].rank == 2 && p[0].part[FA_GAIN] == 0 && p[0].score == 50);
    fa_rank(m, 0, p);
    // a market with nobody above a replacement is still put in order, by how near they come; the one who will not sign stays out
    FaMerit thin[4] = { { .margin = -6 }, { .margin = -1 }, { .margin = -3 }, { .war = 2, .margin = 5, .shut = true } }; fa_rank(thin, 4, p);
    assert(p[1].rank == 1 && p[2].rank == 2 && p[0].rank == 3 && p[3].rank == 0 && !p[1].score && !p[3].score && !p[3].part[FA_WAR]);
    // three foreigners a club, two of them pitchers at most: with two pitchers there only a hitter fits
    assert(foreign_room(2, 3, 2, 2) == 0 && foreign_room(2, 3, 0, 0) == 1 && foreign_room(0, 3, 0, 2) == 2 && foreign_room(4, 3, 1, 2) == 0);
    assert(foreign_room(9, 0, 9, 0) == -1 && foreign_room(9, 0, 1, 4) == 3 && foreign_room(0, -1, 0, 2) == 0);
    // three foreigners: the new man would add 3 wins in the first one's place, who adds 4 himself, and 2 in the second's, who adds half a win. The third cannot be judged
    int at; double in[3] = { 3, 2, NAN }, was[3] = { 4, .5, 1 }; assert(fabs(foreign_swap(in, was, 3, &at) - 1.5) < 1e-9 && at == 1);
    assert(fabs(foreign_swap(in, was, 1, &at) + 1) < 1e-9 && at == 0 && isnan(foreign_swap(in, was, 0, &at)) && at == -1);
    // the KBO club he asked for: two pitchers and a hitter, whatever wider rules the league has; a tighter league still holds
    int most[3] = { 4, 3, 2 }; foreign_mix(most); assert(most[0] == 3 && most[1] == 2 && most[2] == 1);
    int free_for_all[3] = { 0, 0, 0 }; foreign_mix(free_for_all); assert(free_for_all[0] == 3 && free_for_all[1] == 2 && free_for_all[2] == 1);
    int tight[3] = { 2, 1, 1 }; foreign_mix(tight); assert(tight[0] == 2 && tight[1] == 1 && tight[2] == 1);
    int none[3] = { -1, 0, 0 }; foreign_mix(none); assert(none[0] == -1);
    // six weeks out ask for a stand-in, a day less does not, nor does a man whose injury is over
    assert(needs_stand_in(42, 42) && needs_stand_in(60, 5) && !needs_stand_in(41, 41) && !needs_stand_in(90, 0));
    // the part of a season the stand-in would play: 45 of 180 days; no more than the 30 left; before the season only what is past its opening
    assert(fabs(stand_in_share(45, (SeasonSpan){ 0, 120, 180 }) - .25) < 1e-9 && fabs(stand_in_share(1000, (SeasonSpan){ 0, 30, 180 }) - 1 / 6.) < 1e-9);
    assert(fabs(stand_in_share(100, (SeasonSpan){ 55, 180, 180 }) - .25) < 1e-9 && stand_in_share(50, (SeasonSpan){ 55, 180, 180 }) == 0 && stand_in_share(50, (SeasonSpan){ 0 }) == 0);
    // a starter's place takes a starter; a reliever's any pitcher; a hitter's any hitter, the lineup finds him a position
    assert(stands_in(11, 11) && !stands_in(11, 12) && stands_in(12, 11) && stands_in(12, 12) && !stands_in(11, 3) && stands_in(3, 7) && stands_in(3, 10) && !stands_in(3, 12));
    puts("fa ok"); return 0;
}
