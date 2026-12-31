// Player profile rules: the 20-80 scale against the league, how far up the league a rating is, and season rates.
#include "../src/evaluation/grades.h"
#include <assert.h>
#include <math.h>
#include <string.h>

int main(void) {
    // league average shows as 50, one sd is ten points, the scale ends at 20 and 80
    assert(grade_score(300, 300, 50) == 50);
    assert(grade_score(400, 300, 50) == 70);
    assert(grade_score(325, 300, 50) == 55);
    assert(grade_score(275, 300, 50) == 45);
    assert(grade_score(600, 300, 50) == 80);
    assert(grade_score(1, 300, 50) == 20);
    assert(grade_score(0, 300, 50) == 0);       // not rated
    assert(grade_score(300, 300, 0) == 0);      // no league to compare with

    // ten players rated 10..100: the best is in the top 10 %, the worst in the top 100 %
    short league[] = { 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 };
    assert(grade_top(league, 10, 100) == 10);
    assert(grade_top(league, 10, 120) == 1);
    assert(grade_top(league, 10, 80) == 30);
    assert(grade_top(league, 10, 10) == 100);
    assert(grade_top(league, 10, 5) == 100);
    assert(grade_top(league, 10, 0) == 0);      // not rated
    assert(grade_top(league, 0, 50) == 0);
    short same[] = { 40, 50, 50, 50, 60 };      // ties share the middle of their block, not its best place
    assert(grade_top(same, 5, 50) == 60);

    // league tables: the best value is first, equal values share a place, an unknown one has none
    double era[] = { 3.1, 4.0, 4.0, 5.2, NAN };
    assert(value_rank(era, 5, 3.1, false) == 1 && value_rank(era, 5, 4.0, false) == 2 && value_rank(era, 5, 5.2, false) == 4);
    assert(value_rank(era, 5, 5.2, true) == 1 && value_rank(era, 5, NAN, false) == 0);
    // rate titles: 3.1 plate appearances a team game (502 over 162), an inning a team game
    assert(bat_qualified(502, 162) && !bat_qualified(501, 162) && pit_qualified(486, 162) && !pit_qualified(485, 162));
    assert(!bat_qualified(0, 0) && !pit_qualified(0, 0));
    // rookie limits: at most 130 at-bats and 50 innings in the majors
    assert(rookie_line(130, 0) && !rookie_line(131, 0) && rookie_line(0, 150) && !rookie_line(0, 151));

    // Judge 2022: 570 AB, 177 H, 28 2B, 0 3B, 62 HR, 111 BB, 6 HBP, 5 SF, 175 K -> .311/.425/.686, BABIP .340
    BatLine b = { .ab = 570, .h = 177, .d = 28, .hr = 62, .bb = 111, .hp = 6, .sf = 5, .k = 175 };
    BatRate r = bat_rate(&b);
    assert(fabs(r.avg - .311) < .0006 && fabs(r.obp - .425) < .0006 && fabs(r.slg - .686) < .0006 && fabs(r.babip - .340) < .0006);
    BatLine none = { 0 };
    assert(isnan(bat_rate(&none).avg) && isnan(bat_rate(&none).obp) && isnan(bat_rate(&none).babip));

    // deGrom 2018: 217 IP, 41 ER, 152 H, 46 BB, 269 K -> 1.70 ERA, 0.91 WHIP, 11.2 K/9, 1.9 BB/9
    PitLine p = { .outs = 651, .er = 41, .h = 152, .bb = 46, .k = 269 };
    PitRate q = pit_rate(&p);
    assert(fabs(q.era - 1.70) < .006 && fabs(q.whip - .912) < .001 && fabs(q.k9 - 11.16) < .01 && fabs(q.bb9 - 1.91) < .01);
    assert(isnan(pit_rate(&(PitLine){ .er = 2 }).era));

    // what a place in the league is called
    assert(!strcmp(grade_word(3), "최상급") && !strcmp(grade_word(20), "우수") && !strcmp(grade_word(35), "평균 이상"));
    assert(!strcmp(grade_word(50), "평균") && !strcmp(grade_word(70), "평균 이하") && !strcmp(grade_word(95), "약점") && !strcmp(grade_word(0), "-"));

    // the game's own eleven injury steps (PLAYER::get_injury_rating_detailed): 1 hardly ever hurt, 11 always
    assert(injury_level(0) == 1 && injury_level(5) == 1 && injury_level(6) == 2 && injury_level(17) == 2 && injury_level(18) == 3);
    assert(injury_level(53) == 5 && injury_level(97) == 6 && injury_level(98) == 7 && injury_level(179) == 10 && injury_level(200) == 11);
    // personality: the five steps of the 0-200 scale (leadership 100, work ethic 165, play for winner 60, greed 150 in the game's own words)
    assert(persona_step(100) == 2 && persona_step(165) == 4 && persona_step(60) == 1 && persona_step(150) == 3 && persona_step(0) == 0 && persona_step(200) == 4);
    assert(!strcmp(persona_word(165), "매우 높음") && !strcmp(persona_word(60), "낮음") && !strcmp(persona_word(98), "보통"));
    // job a pitcher suits: the rotation asks for stamina 50, however good he would be as a starter
    assert(suits_rotation(50, 62, 58) && !suits_rotation(49, 62, 58) && !suits_rotation(20, 80, 40));
    assert(!suits_rotation(70, 55, 60) && suits_rotation(70, 60, 60) && !suits_rotation(0, 62, 58));
    return 0;
}
