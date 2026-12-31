#include "contracts.h"
#include <math.h>
int len_price(const LenRule *L, int aav, int dy, int y, int age, bool rp, int sal_a, int yrs_a) {
    if (y == dy) return aav;
    int e = y - dy;
    if (e > 0) {   // longer: his demand grows by `add` for the extra years; he takes no more a year than he asked
        double base = fmin(sal_a, aav); int A = age + dy;
        int d = A < L->pivot_gt ? L->pivot - A : A - L->pivot;
        double f = L->one - d / L->div_a + (yrs_a - e) / L->div_y;
        if (rp) f *= L->rp_mul;
        if (f < L->lo1) f = L->lo1; else if (f > L->hi1) f = L->hi1;
        double add = floor(base * f * e + 0.5), a = ((double)dy * aav + add) / y;
        return (int)fmin(aav, a);
    }
    // shorter: the offer is credited h x min(his worth, the offer) for each missing year
    int A = age + y; double k = -e;
    double g = A <= L->young_max ? (L->pivot - A) / L->young_div + L->one
             : A <= L->mid_max ? (A + L->mid_sub) / L->mid_div + L->one : L->old_v;
    double h = g + (yrs_a + e) / L->yrs_div;
    if (h < L->lo2) h = L->lo2; else if (h > L->hi2) h = L->hi2;
    double a = (double)dy * aav / (y + h * k);
    if (a > sal_a) a = ((double)dy * aav - sal_a * h * k) / y;
    return (int)ceil(fmax(aav, a));
}
