#include "learn.h"
#include <stdlib.h>
#include <string.h>
// The fitted cell at age index ai for a rating g, interpolated between band centres.
DevC dev_c(const DevFit *fit, int ai, double g) {
    double x = (g - fit->lo) / DL_W - 0.5; int l = (int)floor(x); double w = x - l;
    if (l < 0) { l = 0; w = 0; } if (l >= DL_N - 1) { l = DL_N - 2; w = 1; }
    const DevC *p = &fit->c[ai][l], *q = &fit->c[ai][l + 1];
    return (DevC){ p->a + w * (q->a - p->a), p->r + w * (q->r - p->r), p->b + w * (q->b - p->b),
                   p->q + w * (q->q - p->q), p->u + w * (q->u - p->u), p->v + w * (q->v - p->v) };
}
int dev_age_ix(const DevFit *fit, int a, const Dev *dv) {
    if (dv->known && fit->aging_mean > 0) a += (int)lround(fit->aging_mean - dv->aging_age);
    return a < DA_LO ? DA_LO : a > DA_HI ? DA_HI : a;
}
double dev_speed(const DevFit *fit, const Dev *dv) { return dv->known && fit->spd_mean > 0 ? dv->spd / fit->spd_mean : 1; }
double proj_d(const DevFit *fit, double o, double pot, int age, double steps, const Dev *dv) {
    double g = o; if (pot < o) pot = o;
    if (fit->ok) {
        double rs = dev_speed(fit, dv);
        for (int s = 0; steps > 1e-9; s++) {
            double f = steps >= 1 ? 1 : steps; steps -= f;
            int ai = dev_age_ix(fit, age + s, dv); double gap = pot - g;
            DevC c = dev_c(fit, ai, g);
            double dg = c.a + c.r * rs * gap, dp = c.b + c.q * gap;
            if (fit->net) net_year(fit->net, fit, g, pot, age + s, dv, &dg, &dp);
            g += f * dg; pot += f * dp; if (pot < g) pot = g;
        }
        return g;
    }
    for (int s = 1; steps > 1e-9; s++) {
        double f = steps >= 1 ? 1 : steps; steps -= f;
        int a = age + s;
        double d;
        if (a <= dv->dev_age) {
            double r = a <= 23 ? 0.30 : a <= 26 ? 0.22 : a <= 29 ? 0.10 : 0.08;
            d = (pot - g) * fmin(0.6, r * dv->spd);
        } else if (a < dv->aging_age) d = 0;
        else { int y = a - (int)dv->aging_age; d = y < 2 ? -1.2 : y < 4 ? -2.0 : y < 6 ? -2.8 : -3.5; }
        g += f * d;
    }
    return g;
}
// ---- uncertainty and health ---------------------------------------------------------------
// One standard deviation of his rating `steps` seasons from now: how far players of his age (and gap
// to potential) move in a year in this save, plus the chance error in what his stats said. Default
// curve until the save has its own: scouting error, age, the prospect's gap, a thin record.
double sd_at(const DevFit *fit, const Cand *c, double steps) {
    double dis = c->perf_sd;
    if (fit->ok) {   // the save's own year-to-year spread at each age he passes through
        double var = 0, years = steps, g = c->ovr0, gap = fmax(0, c->pot0 - c->ovr0), rs = dev_speed(fit, &c->dv);
        for (int s = 0; steps > 1e-9; s++) {
            double f = steps >= 1 ? 1 : steps; steps -= f;
            int ai = dev_age_ix(fit, c->age + s, &c->dv); DevC d = dev_c(fit, ai, g);
            var += f * fmax(0, d.u + d.v * gap);
            double dg = d.a + d.r * rs * gap; g += f * dg;
            gap = fmax(0, gap - f * (d.r * rs * gap - d.q * gap));
        }
        if (fit->wide[0] > 0) {   // as wide as the misses on players the curves had not seen
            double y = fmin(WIDE_YEARS, years); int k = (int)y; double k1 = fit->wide[k], w = k < WIDE_YEARS ? k1 + (y - k) * (fit->wide[k + 1] - k1) : k1; var *= w * w;
        }
        return sqrt(dis * dis + var);
    }
    double g = c->age <= 23 ? 3.0 : c->age <= 26 ? 2.2 : c->age <= 30 ? 1.6 : c->age <= 33 ? 2.0 : 2.6;
    double gap = 0.10 * fmax(0, c->pot0 - c->ovr0) * fmin(1, steps / 2);
    double thin = c->sample == 0 && c->age <= 24 ? 1.0 : 0;
    return sqrt(4.0 + g * g * steps * steps + gap * gap + dis * dis + thin * thin);
}
void dev_fit(DevFit *fit, const DevPair *P, int n) {
    DevFit F = { 0 }; F.aging_mean = fit->aging_mean; F.spd_mean = fit->spd_mean;
    if (n <= 0) return;
    F.lo = P[0].o; for (int i = 1; i < n; i++) if (P[i].o < F.lo) F.lo = P[i].o;   // the scale's floor
    // Each widening window includes complete age/rating cells. Group
    // indices once so the two regression passes visit only those cells.
    int counts[DA_HI+1][DL_N]={0},begin[DA_HI+1][DL_N]={0};
    int *idx=malloc(sizeof *idx*(size_t)n);
    if (!idx) return;
    for (int pass=0;pass<2;pass++) {
        for (int i=0;i<n;i++) {
            int l=(int)((P[i].o-F.lo)/DL_W),a=P[i].age;
            l=l<0 ? 0 : l>=DL_N ? DL_N-1 : l;
            if (a<DA_LO || a>DA_HI) { free(idx); return; }
            if (pass) idx[begin[a][l]+counts[a][l]]=i;
            counts[a][l]++;
        }
        if (!pass) {
            int offset=0;
            for (int a=DA_LO;a<=DA_HI;a++) for (int l=0;l<DL_N;l++) {
                begin[a][l]=offset;
                offset+=counts[a][l];
                counts[a][l]=0;
            }
        }
    }
    bool have[DA_HI + 1][DL_N]; memset(have, 0, sizeof have);
    for (int a = DA_LO; a <= DA_HI; a++) for (int l = 0; l < DL_N; l++) {
        // widen the window (ages within w, bands within w-1) until it holds DEV_MIN pairs
        for (int w = 1; w <= DA_HI - DA_LO; w++) {
            int low=a-w<DA_LO ? DA_LO : a-w, high=a+w>DA_HI ? DA_HI : a+w;
            int left=l-w+1<0 ? 0 : l-w+1, right=l+w-1>=DL_N ? DL_N-1 : l+w-1;
            int m=0;
            for (int age=low;age<=high;age++)
                m+=begin[age][right]+counts[age][right]-begin[age][left];
            if (m<DEV_MIN && (m<3 || w<DA_HI-DA_LO)) continue;
            double sw=m,sx=0,sxx=0,sy=0,sxy=0,sg=0,sgg=0,sp=0,sgp=0;
            for (int age=low;age<=high;age++)
                for (int j=begin[age][left];j<begin[age][right]+counts[age][right];j++) {
                    const DevPair *p=P+idx[j];
                    sx+=p->xg; sxx+=p->xg*p->xg; sy+=p->dg; sxy+=p->xg*p->dg;
                    sg+=p->gap; sgg+=p->gap*p->gap; sp+=p->dp; sgp+=p->gap*p->dp;
                }
            double vx = sxx - sx * sx / sw, vg = sgg - sg * sg / sw;
            double r = vx > 1e-9 ? (sxy - sx * sy / sw) / vx : 0, q = vg > 1e-9 ? (sgp - sg * sp / sw) / vg : 0;
            double A = (sy - r * sx) / sw, B = (sp - q * sg) / sw;
            // spread per year around the fit, against the gap
            double se = 0, sge = 0;
            for (int age=low;age<=high;age++)
                for (int j=begin[age][left];j<begin[age][right]+counts[age][right];j++) {
                    const DevPair *p=P+idx[j];
                    double e=p->dg-A-r*p->xg,e2=e*e*p->t;
                    se+=e2; sge+=p->gap*e2;
                }
            double v = vg > 1e-9 ? (sge - sg * se / sw) / vg : 0, u = (se - v * sg) / sw;
            if (v < 0 || u < 0) { v = 0; u = se / sw; }
            F.c[a][l] = (DevC){ A, r, B, q, u, v }; have[a][l] = true; F.ok = true;
            break;
        }
    }
    free(idx);
    if (!F.ok) return;
    for (int a = DA_LO; a <= DA_HI; a++) for (int l = 0; l < DL_N; l++) if (!have[a][l])
        for (int d = 1; d <= DA_HI - DA_LO; d++) {
            int b = a - d >= DA_LO && have[a - d][l] ? a - d : a + d <= DA_HI && have[a + d][l] ? a + d : -1;
            if (b >= 0) { F.c[a][l] = F.c[b][l]; have[a][l] = true; break; }
        }
    for (int a = DA_LO; a <= DA_HI; a++) for (int l = 0; l < DL_N; l++) if (!have[a][l])   // bands no one reached
        for (int d = 1; d < DL_N; d++) {
            int b = l - d >= 0 && have[a][l - d] ? l - d : l + d < DL_N && have[a][l + d] ? l + d : -1;
            if (b >= 0) { F.c[a][l] = F.c[a][b]; break; }
        }
    for (int a = 0; a < DA_LO; a++) for (int l = 0; l < DL_N; l++) F.c[a][l] = F.c[DA_LO][l];
    F.pairs = n; *fit = F;
}
// An amateur's first year in the league's records: how far his potential moves past what the curve
// gives a player of his age, rating and gap (scouting reports on amateurs settle once they turn pro).
// For each age, the entrants within a widening window of ages (DEV_MIN of them): residual = e0 + e1 x gap.
void ent_fit(DevFit *fit, const DevPair *P, const bool *entry, int n) {
    fit->ent_ok = false; fit->ent_n = 0; memset(fit->ent, 0, sizeof fit->ent);
    double *res = malloc(sizeof *res * (size_t)(n + 1)); if (!res) return;
    int ne = 0;
    for (int i = 0; i < n; i++) if (entry[i]) {
        DevC c = dev_c(fit, P[i].age, P[i].o); res[i] = P[i].dp - (c.b + c.q * P[i].gap); ne++;
    }
    if (ne < DEV_MIN) { free(res); return; }
    for (int a = DA_LO; a <= DA_HI; a++) {
        for (int w = 0; w <= DA_HI - DA_LO; w++) {
            double sw = 0, sg = 0, sgg = 0, sr = 0, sgr = 0;
            for (int i = 0; i < n; i++) if (entry[i] && abs(P[i].age - a) <= w) {
                sw++; sg += P[i].gap; sgg += P[i].gap * P[i].gap; sr += res[i]; sgr += P[i].gap * res[i];
            }
            if (sw < DEV_MIN && w < DA_HI - DA_LO) continue;
            double vg = sgg - sg * sg / sw, e1 = vg > 1e-9 ? (sgr - sg * sr / sw) / vg : 0;
            fit->ent[a][0] = (sr - e1 * sg) / sw; fit->ent[a][1] = e1;
            break;
        }
    }
    for (int a = 0; a < DA_LO; a++) { fit->ent[a][0] = fit->ent[DA_LO][0]; fit->ent[a][1] = fit->ent[DA_LO][1]; }
    fit->ent_ok = true; fit->ent_n = ne;
    free(res);
}
