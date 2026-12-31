#include "../src/evaluation/play.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
// A made-up league: a rating point is worth .08 WAR a season to a hitter, more at some positions than at others. Some men have a knack no rating shows.
static unsigned s; static double unit(void) { s = s * 1103515245u + 12345u; return (s >> 16 & 0x7fff) / 32768.0; }
static double bell(void) { double t = 0; for (int i = 0; i < 12; i++) t += unit(); return t - 6; }
static int league(PlayLine *out, unsigned seed, int first, int seasons, int men, double knack) {
    int n = 0; s = seed;
    for (int id = 1; id <= men; id++) {
        int pos = 2 + (int)(11 * unit()), now = 40 + (int)(30 * unit()), age = 21 + (int)(12 * unit()); double his = knack * bell();
        for (int k = 0; k < seasons; k++) {
            double full = pos == 11 ? 170 : pos == 12 ? 60 : 550, time = full * (.4 + .7 * unit()), worth = pos == 11 ? .07 : pos == 12 ? .03 : .08;
            out[n++] = (PlayLine){ first + k, id, pos, age + k, now, now + 5, (float)time, (float)((worth * (now - 45 + his) + (pos == 6 ? 1 : 0)) * time / full + .03 * sqrt(time / full) * 10 * bell() * worth / .08) };
        }
    }
    return n;
}
int main(void) {
    enum { MEN = 700 }; static PlayLine own[MEN * 6], kin[MEN * 6]; static PlayModel m, again, luck, young;
    int n = league(own, 3, 2027, 5, MEN, 4); assert(play_learn(own, n, NULL, 0, &m) && m.own == n && m.seasons == 5 && !m.other);
    assert(m.share > 0 && m.taught < m.plain - .3);                                        // the knack shows in the seasons before
    // a man who did better than his rating year after year is expected to again, one who did worse is not
    PlayLine good[2] = { { 2030, 9001, 4, 26, 55, 60, 600, 0 }, { 2031, 9001, 4, 27, 55, 60, 600, 0 } }, bad[2], next = { 2032, 9001, 4, 28, 55, 60, 0, 0 };
    for (int i = 0; i < 2; i++) { bad[i] = good[i]; good[i].war = (float)(.08 * (55 - 45 + 8) * 600 / 550); bad[i].war = (float)(.08 * (55 - 45 - 8) * 600 / 550); }
    static PlayLine with[MEN * 6]; for (int i = 0; i < n; i++) with[i] = own[i];
    with[n] = good[0]; with[n + 1] = good[1]; double up = play_edge(&m, with, n + 2, &next); with[n] = bad[0]; with[n + 1] = bad[1]; double down = play_edge(&m, with, n + 2, &next);
    printf("eight points better than his rating: %+.1f, eight worse: %+.1f\n", up, down); assert(up > 1.5 && down < -1.5 && up < 8 && down > -8);
    PlayLine rookie = { 2032, 9002, 4, 22, 55, 60, 0, 0 }; assert(fabs(play_edge(&m, own, n, &rookie)) < 1.5);      // nothing is known of him
    assert(play_learn(own, n, NULL, 0, &again) && again.taught == m.taught && play_edge(&again, with, n + 2, &next) == down);   // the same seasons, the same answer
    int k = league(kin, 11, 2027, 5, MEN, 0); assert(play_learn(kin, k, NULL, 0, &luck)); printf("no knack: %.2f, %.2f, share %.2f\n", luck.plain, luck.taught, luck.share);
    assert(luck.share == 0 && luck.taught == luck.plain && play_edge(&luck, kin, k, &next) == 0);                 // luck alone is not learned
    // a young save: too little of its own; another save's seasons teach until it has them
    int few = league(own, 5, 2027, 1, 200, 4); assert(!play_learn(own, few, NULL, 0, &young) && young.share == 0 && young.own == few);
    k = league(kin, 21, 2027, 5, MEN, 4); assert(play_learn(own, few, kin, k, &young) && young.other == k && young.share > 0);
    // the more is played, the closer a season it has not seen is foretold
    double was = 1; for (int y = 2; y <= 4; y += 2) {
        n = league(own, 3, 2027, 5, MEN, 4); int seen = 0; static PlayLine past[MEN * 6]; for (int i = 0; i < n; i++) if (own[i].season < 2027 + y) past[seen++] = own[i];
        PlayYear r; assert(play_learn(past, seen, NULL, 0, &m) && play_judge(&m, own, n, 2027 + y, &r) && r.players == MEN && r.season == 2027 + y); printf("after %d seasons: %.2f to %.2f\n", y, r.plain, r.taught);
        assert(r.taught < r.plain && r.taught / r.plain < was + .02); was = r.taught / r.plain;
    }
    // what the overall rating gets wrong about the ratings behind it shows after a single season, and for men who have none yet
    k = league(kin, 31, 2027, 1, 3 * MEN, 0); double full = 550; for (int i = 0; i < k; i++) { double strong = bell(); kin[i].part[0] = (float)(300 + 80 * strong); kin[i].part[1] = (float)(300 + 80 * bell()); if (kin[i].pos <= 10) kin[i].war += (float)(.08 * 5 * strong * kin[i].time / full); }
    assert(play_learn(kin, k, NULL, 0, &m) && m.share > 0 && m.taught < m.plain - .2);
    PlayLine slugger = { 2028, 99001, 4, 27, 55, 60, 0, 0, { 420, 300 } }, slapper = { 2028, 99002, 4, 27, 55, 60, 0, 0, { 180, 300 } }; up = play_edge(&m, kin, 0, &slugger); down = play_edge(&m, kin, 0, &slapper);
    printf("the strong man %+.1f, the weak one %+.1f (7.5 apart from the rating)\n", up, down); assert(up > 3 && down < -3 && up < 11 && down > -11);
    PlayLine child = { 2028, 99003, 4, 17, 20, 60, 0, 0, { 420, 300 } }; assert(play_edge(&m, kin, 0, &child) == 0);   // nobody like him was seen
    // where he plays moves what he makes of it: the park, and the fielders behind a pitcher
    k = league(kin, 41, 2027, 1, 4 * MEN, 0); for (int i = 0; i < k; i++) { double park = bell(); for (int j = 0; j < PLAY_ROUND; j++) kin[i].round[j] = (float)bell(); kin[i].round[0] = (float)(1 + .05 * park); if (kin[i].pos <= 10) kin[i].war += (float)(.08 * 5 * park * kin[i].time / full); }
    assert(play_learn(kin, k, NULL, 0, &m) && m.share > 0 && m.uses & PLAY_USES_ROUND);
    PlayLine high = { 2028, 99004, 4, 27, 55, 60, 0, 0, .round = { 1.08f } }, low = { 2028, 99004, 4, 27, 55, 60, 0, 0, .round = { .92f } }, nowhere = { 2028, 99004, 4, 27, 55, 60, 0, 0, .round = { NAN, NAN, NAN, NAN } };
    up = play_edge(&m, kin, 0, &high); down = play_edge(&m, kin, 0, &low); double mid = play_edge(&m, kin, 0, &nowhere); printf("a friendly park %+.1f, a hard one %+.1f, not known %+.1f\n", up, down, mid); assert(up > 3 && down < -3 && fabs(mid) < 2);
    // how he hit the ball last year foretells this one even where his results did not show it
    k = league(kin, 51, 2027, 2, 2 * MEN, 0); for (int i = 0; i + 1 < k; i += 2) { double hard = bell(); kin[i].did[0] = (float)(88 + 2 * hard); kin[i + 1].did[0] = NAN; if (kin[i].pos <= 10) kin[i + 1].war += (float)(.08 * 6 * hard * kin[i + 1].time / full); }
    assert(play_learn(kin, k, NULL, 0, &m) && m.share > 0 && m.uses & PLAY_USES_DID);
    PlayLine last = { 2028, 99005, 4, 27, 55, 60, 550, (float)(.08 * 10), .did = { 91 } }, now = { 2029, 99005, 4, 28, 55, 60, 0, 0 }; up = play_edge(&m, &last, 1, &now); last.did[0] = 85; down = play_edge(&m, &last, 1, &now);
    printf("he hit it hard last year %+.1f, softly %+.1f\n", up, down); assert(up - down > 4);
    // what has nothing to say is left out, however much of it there is
    k = league(kin, 61, 2027, 5, MEN, 4); for (int i = 0; i < k; i++) { for (int j = 0; j < PLAY_PARTS; j++) kin[i].part[j] = (float)bell(); for (int j = 0; j < PLAY_DID; j++) kin[i].did[j] = (float)bell(); for (int j = 0; j < PLAY_ROUND; j++) kin[i].round[j] = (float)bell(); }
    assert(play_learn(kin, k, NULL, 0, &m) && m.share > 0 && m.taught < m.plain - .2 && !(m.uses & PLAY_USES_ROUND));
    // who will be on the field: a third of a season lost every year by the brittle, none by the others; nothing learned where it is all chance
    for (int real = 1; real >= 0; real--) {
        k = league(kin, 71, 2027, 3, 2 * MEN, 0); for (int i = 0; i < k; i++) { bool brittle = kin[i].id % 3 == 0; kin[i].part[PLAY_BODY] = brittle ? 160 : 40; double lost = unit() < (real ? (brittle ? .5 : .05) : .2) ? .2 + .6 * unit() : 0; kin[i].missed[0] = (float)lost; kin[i].missed[1] = kin[i].missed[2] = NAN; }
        assert(play_learn(kin, k, NULL, 0, &m)); PlayLine glass = { 2030, 99006, 4, 27, 55, 60, 0, 0, .missed = { NAN, NAN, NAN } }, iron = glass; glass.part[PLAY_BODY] = 160; iron.part[PLAY_BODY] = 40;
        double g = play_health(&m, kin, 0, &glass), h = play_health(&m, kin, 0, &iron); printf("%s: the brittle man plays %.2f of an average season, the sturdy one %.2f (error %.3f to %.3f)\n", real ? "real" : "chance", g, h, m.well.plain, m.well.taught);
        if (real) assert(g > .75 && g < .93 && h > 1.03 && h < 1.12 && m.well.taught < m.well.plain); else assert(g == 1 && h == 1 && m.well.share == 0);
    }
    // as the game deals injuries: most men lose nothing, a few lose half a year, and the brittle only somewhat more of them. A net left to itself learns the few by heart
    k = league(kin, 91, 2027, 3, 2 * MEN, 0); for (int i = 0; i < k; i++) {
        double prone = kin[i].id * 37 % 101 / 50. - 1; for (int j = 0; j < 12; j++) kin[i].part[PLAY_BODY + j] = (float)bell(); kin[i].part[PLAY_BODY] = (float)(60 + 25 * prone);
        kin[i].missed[0] = unit() < .22 + .15 * prone ? (float)(unit() < .2 ? .5 + .5 * unit() : .3 * unit()) : 0; kin[i].missed[1] = kin[i].missed[2] = (float)(unit() < .3 ? .3 * unit() : 0);
    }
    assert(play_learn(kin, k, NULL, 0, &m)); PlayLine frail = { 2030, 99008, 4, 27, 55, 60, 0, 0, .missed = { NAN, NAN, NAN } }, firm = frail; frail.part[PLAY_BODY] = 85; firm.part[PLAY_BODY] = 35;
    up = play_health(&m, kin, 0, &firm); down = play_health(&m, kin, 0, &frail); printf("a weak word on injuries: the frail man %.3f, the firm one %.3f (error %.4f to %.4f)\n", down, up, m.well.plain, m.well.taught); assert(m.well.share > 0 && up - down > .02 && up - down < .15);
    // a season he lost whole is one to learn from too
    k = league(kin, 81, 2027, 3, 2 * MEN, 0); for (int i = 0; i < k; i++) { bool gone = kin[i].age >= 34; kin[i].missed[0] = gone ? 1 : 0; if (gone) kin[i].time = kin[i].war = 0; }
    PlayLine old = { 2030, 99007, 4, 36, 55, 60, 0, 0 }, spry = old; spry.age = 25; assert(play_learn(kin, k, NULL, 0, &m) && play_health(&m, kin, 0, &old) < .5 && play_health(&m, kin, 0, &spry) > 1);
    PlayYear r; assert(!play_judge(&m, own, n, 2050, &r)); PlayModel none = { 0 }; assert(play_edge(&none, own, n, &next) == 0);
    puts("PASS play learned: hidden skill found, luck refused, other saves, a season foretold");
}
