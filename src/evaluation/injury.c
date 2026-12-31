#include "injury.h"
#include <math.h>
enum { SHORTEST = 28, OLD = 30, LEAST = 10, MOST = 700, SPARED = 50 };   // days; age; chances in 1000
double injury_drop_odds(int days, int age, bool pitching, double rarity, int setting) {
    if (days < SHORTEST || setting <= 1) return 0;
    double w = pitching ? (200 + 2 * days) * (age >= OLD ? 2 : 1) : (days < 30 ? 20 * days - 400 : 200) + 3 * days;
    if (rarity > 0) w = round(w / rarity);
    double held = fmin(MOST, fmax(LEAST, w));
    if (!pitching && age >= OLD && w > SPARED) held = (held + SPARED) / 2;   // a coin toss spares an older man
    return held / 1000 * fmin(1, (setting - 1) / 100.0);
}
double injury_big_odds(int days) { return days <= 30 ? 0 : fmin(1, (days - 1) / 500.0); }
double injury_position_cost(double lose, double here, double elsewhere) { return lose > 0 && here > elsewhere ? lose * (here - elsewhere) : 0; }
