#include "gloves.h"
#include "grades.h"
#include <math.h>
enum { SEASON_PA = 600, LEAST = 40, REGULARS = 100 };   // a regular's plate appearances over the innings LeagueRuns.glove stands for
double tools_field(const ToolScale *t, int pos, const float raw[10]) {
    int tool[10]; for (int i = 0; i < 10; i++) { tool[i] = grade_score((int)lroundf(raw[i]), t->mean[i], t->sd[i]); if (tool[i] < 20) tool[i] = 20; }   // no rating at all: the bottom of the scale
    return field_tools(pos, tool);
}
double glove_points(const LeagueRuns *L, int pos, double field) {
    if (pos < 2 || pos > 9 || field <= 0 || !(L->bat_point > 0)) return 0;
    return (L->glove[pos] / 10 / (L->bat_point * SEASON_PA) - L->counted[pos]) * (field - L->usual[pos]);
}
bool overall_counts(const double *bat, const double *field, const double *overall, int n, double *counts, double *usual) {
    if (n < LEAST) return false;
    double b = 0, f = 0, o = 0, bb = 0, ff = 0, bf = 0, bo = 0, fo = 0;
    for (int i = 0; i < n; i++) { b += bat[i] / n; f += field[i] / n; o += overall[i] / n; }
    for (int i = 0; i < n; i++) { double x = bat[i] - b, y = field[i] - f, z = overall[i] - o; bb += x * x; ff += y * y; bf += x * y; bo += x * z; fo += y * z; }
    double apart = bb * ff - bf * bf; if (bb < n || ff < n || apart < .05 * bb * ff) return false;
    *counts = fmax(0, (fo * bb - bo * bf) / apart); *usual = f; return true;
}
double gloves_add(const Gloves *g, int pos, const float raw[10]) { return pos < 2 || pos > 9 ? 0 : glove_points(&g->runs, pos, tools_field(&g->tools, pos, raw)); }
int gloves_kept(const Gloves *g, int pos, const float kept[4]) {
    static const int at[3][4] = { { 9, 8, 7, -1 }, { 0, 1, 2, 3 }, { 4, 5, 6, -1 } }; if (pos < 2 || pos > 9) return 0;
    const int *k = at[pos == 2 ? 0 : pos <= 6 ? 1 : 2]; float raw[10] = { 0 }; for (int i = 0; i < 4; i++) if (k[i] >= 0) raw[k[i]] = kept[i];
    return (int)lround(gloves_add(g, pos, raw));
}
double bat_point_of(const double *pa, const double *bat, const double *runs, int n, double usual) {
    double w = 0, x = 0, y = 0, xx = 0, xy = 0, most = REGULARS * (double)SEASON_PA * 100;   // the usual worth stands for so many regulars ten points apart
    for (int i = 0; i < n; i++) { w += pa[i]; x += pa[i] * bat[i]; y += pa[i] * runs[i]; xx += pa[i] * bat[i] * bat[i]; xy += pa[i] * bat[i] * runs[i]; }
    return w > 0 ? fmax(usual / 2, (xy - x * y / w + most * usual) / (xx - x * x / w + most)) : usual;
}
