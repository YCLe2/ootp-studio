#include <math.h>
#include "rosterplan.h"
#include <stdlib.h>
#include <string.h>

Control control_years(int s, int arb, int fa, bool super2) {
    Control c;
    c.to_fa = fa > 0 ? (s >= fa ? 0 : fa - s) : -1;
    bool past = fa > 0 && s >= fa;
    if (arb <= 0 || past) c.to_arb = -1;
    else if (s >= arb || (super2 && s == arb - 1)) c.to_arb = 0;
    else c.to_arb = arb - s;
    return c;
}
static int by_value_desc(const void *a, const void *b) { double x = ((const Valued *)a)->value, y = ((const Valued *)b)->value; return x == y ? ((const Valued *)a)->id - ((const Valued *)b)->id : (x < y) - (x > y); }
int rule5_protect(const Valued *c, int nc, const Valued *w, int nw, int open, int *p, int *d, int *nd) {
    *nd = 0;
    if (nc <= 0) return 0;
    Valued *cs = malloc(sizeof *cs * (size_t)nc), *ws = malloc(sizeof *ws * (size_t)(nw > 0 ? nw : 1));
    if (!cs || !ws) { free(cs); free(ws); return 0; }
    memcpy(cs, c, sizeof *cs * (size_t)nc); qsort(cs, (size_t)nc, sizeof *cs, by_value_desc);
    if (nw > 0) { memcpy(ws, w, sizeof *ws * (size_t)nw); qsort(ws, (size_t)nw, sizeof *ws, by_value_desc); }
    int n = 0, weakest = nw - 1;   // ws sorted best first: the weakest is at the end
    for (int i = 0; i < nc; i++) {
        if (cs[i].value <= 0) break;
        if (open > 0) { p[n++] = cs[i].id; open--; continue; }
        if (weakest < 0 || cs[i].value <= ws[weakest].value) break;   // the rest are worth less still
        p[n++] = cs[i].id; d[(*nd)++] = ws[weakest--].id;
    }
    free(cs); free(ws);
    return n;
}
int service_days_remainder(int total, int per_year) {
    return per_year > 0 ? total % per_year : total;
}
int callup_wait(int days_left, int service_remainder, int earned_this_season, int per_year) {
    if (days_left <= 0 || per_year <= 0) return 0;
    int needed = per_year - service_remainder;
    if (days_left < needed || per_year - earned_this_season < needed) return 0;
    return days_left - needed + 1;
}
static int season_until(int season, int served, int years) { return years > 0 && served < years ? season + years - served : 0; }
CallupTiming callup_timing(int season, int svc, int arb, int fa, bool reaches, int wait, double gain, double cost) {
    bool ahead = fa > 0 && svc < fa;
    CallupTiming c = { .matters = ahead && reaches && wait > 0, .wait = wait, .fa_later = season_until(season, svc, fa), .arb_later = season_until(season, svc, arb) };
    c.fa_now = c.fa_later - (c.fa_later && reaches); c.arb_now = c.arb_later - (c.arb_later && reaches);
    c.hold = c.matters && (gain <= 0 || cost < gain / pow(1.05, c.fa_later - season));   // the yearly discount of the winter plan
    return c;
}
static const char *control_test(void) {
    struct { int s, arb, fa; bool s2; int to_arb, to_fa; } k[] = {
        { 0, 3, 6, false, 3, 6 }, { 2, 3, 6, false, 1, 4 }, { 2, 3, 6, true, 0, 4 }, { 3, 3, 6, false, 0, 3 },
        { 5, 3, 6, false, 0, 1 }, { 6, 3, 6, false, -1, 0 }, { 9, 3, 6, false, -1, 0 }, { 1, 0, 6, false, -1, 5 }, { 4, 3, 0, false, 0, -1 },
    };
    for (size_t i = 0; i < sizeof k / sizeof *k; i++) {
        Control c = control_years(k[i].s, k[i].arb, k[i].fa, k[i].s2);
        if (c.to_arb != k[i].to_arb || c.to_fa != k[i].to_fa) return "통제 연한: 연봉조정·FA까지 남은 해가 틀려요";
    }
    return NULL;
}
static bool has(const int *a, int n, int id) { for (int i = 0; i < n; i++) if (a[i] == id) return true; return false; }
static const char *rule5_test(void) {
    Valued c[] = { { 3, 50 }, { 1, 90 }, { 2, 70 } }, w[] = { { 11, 80 }, { 10, 60 } };
    int p[8], d[8], nd, n = rule5_protect(c, 3, w, 2, 1, p, d, &nd);
    if (n != 2 || !has(p, n, 1) || !has(p, n, 2) || has(p, n, 3)) return "Rule 5: 빈자리 1개 + 60보다 나은 70만 올려야 해요";
    if (nd != 1 || d[0] != 10) return "Rule 5: 가장 약한 60만 빼야 해요";
    n = rule5_protect(c, 3, w, 2, 5, p, d, &nd);
    if (n != 3 || nd != 0) return "Rule 5: 빈자리가 넉넉하면 아무도 빼지 않아야 해요";
    n = rule5_protect(c, 0, w, 2, 1, p, d, &nd);
    if (n != 0 || nd != 0) return "Rule 5: 대상이 없으면 아무것도 안 해야 해요";
    return NULL;
}
static const char *callup_test(void) {
    if (service_days_remainder(1273, 172) != 69 || service_days_remainder(860, 172) != 0)
        return "서비스: 누적 일수에서 지난 서비스 연수를 빼야 해요";
    if (callup_wait(186, 0, 0, 172) != 15) return "콜업: 186일 남으면 1년이 차고 15일 뒤부터 안 차야 해요";
    if (callup_wait(172, 0, 0, 172) != 1 || callup_wait(171, 0, 0, 172) != 0)
        return "콜업: 172일 남으면 딱 1년이 차고 171일이면 못 채워요";
    int service = service_days_remainder(194, 172);
    if (callup_wait(150, service, 10, 172) != 1 || callup_wait(149, service, 10, 172) != 0)
        return "콜업: 이전 서비스 연수 전체 대신 남은 일수만 더해야 해요";
    if (callup_wait(100, 80, 80, 172) != 9 || callup_wait(100, 80, 81, 172) != 0 ||
        callup_wait(100, 80, 172, 172) != 0 || callup_wait(0, 80, 0, 172) != 0)
        return "콜업: 이번 시즌에 더 쌓을 수 있는 서비스 일수와 일정이 필요해요";
    return NULL;
}
bool is_prospect(double peak, int age, int dev_age, double regular) { return age < dev_age && peak >= regular; }
bool cand_worth(int ovr, double peak, int age, int dev_age, double repl, double regular) {
    return ovr >= repl || is_prospect(peak, age, dev_age, regular);
}
SeasonPlan season_plan(int phase, int season) {
    if (phase <= 1) return (SeasonPlan){ true, season, season - 1 };       // new season, spring
    if (phase <= 3) return (SeasonPlan){ false, season + 1, season - 1 };   // regular season, playoffs
    return (SeasonPlan){ false, season + 1, season };                       // after the playoffs, before the rollover
}
double qo_comp_round(int comp, double total, bool tax_payer) {
    if (comp == 2) return 1.5;
    if (tax_payer) return 4.5;
    return total >= 50e6 ? 1.5 : 2.5;
}

static const char *worth_test(void) {
    // league: replacement 45, average regular 55
    if (!is_prospect(56.0, 21, 27, 55.0)) return "유망주: 주전 평균을 넘어 클 성장 중 선수는 유망주예요";
    if (is_prospect(52.0, 21, 27, 55.0)) return "유망주: 예상 최고치가 주전 평균에 못 미치면 유망주가 아니에요";
    if (!is_prospect(55.0, 21, 27, 55.0)) return "유망주: 주전 평균에 딱 닿아도 유망주예요";
    if (is_prospect(60.0, 27, 27, 55.0)) return "유망주: 성장 나이에 이르면 유망주로 보지 않아요";
    if (!cand_worth(46, 46.0, 31, 27, 45.0, 55.0)) return "후보: 대체 수준 이상이면 남겨야 해요";
    if (cand_worth(44, 44.0, 30, 27, 45.0, 55.0)) return "후보: 성장이 끝난 대체 수준 미만은 빼야 해요";
    if (!cand_worth(38, 57.0, 21, 27, 45.0, 55.0)) return "후보: 대체 수준 미만이어도 유망주는 남겨야 해요";
    if (cand_worth(38, 50.0, 21, 27, 45.0, 55.0)) return "후보: 대체 수준 미만이고 유망주도 아니면 빼야 해요";
    return NULL;
}
static const char *season_test(void) {
    SeasonPlan s = season_plan(0, 2031);
    if (!s.pre || s.plan != 2031 || s.last_done != 2030) return "시즌 구분: 새 시즌 시작 전이면 그 시즌을 계획해야 해요";
    s = season_plan(1, 2031);
    if (!s.pre || s.plan != 2031 || s.last_done != 2030) return "시즌 구분: 스프링 캠프면 그 시즌을 계획해야 해요";
    s = season_plan(2, 2030);
    if (s.pre || s.plan != 2031 || s.last_done != 2029) return "시즌 구분: 정규시즌 중이면 다음 시즌을 계획해야 해요";
    s = season_plan(3, 2030);
    if (s.pre || s.plan != 2031 || s.last_done != 2029) return "시즌 구분: 플레이오프 중에도 시즌 중이에요";
    s = season_plan(4, 2030);   // contracts still sit in the 2030 slot until the league rolls over (phase 0)
    if (s.pre || s.plan != 2031 || s.last_done != 2030) return "시즌 구분: 플레이오프 뒤에도 리그가 넘어가기 전엔 계약이 이번 시즌 칸에 있어요";
    return NULL;
}
int draft_pick_now(const double *value, const int *rank, int n, int gap) {
    int best = 0; double top = -INFINITY;
    for (int x = 0; x < n; x++) {
        double later = 0;   // the best of the others still there at my next pick
        for (int y = 0; gap >= 0 && y < n; y++) if (y != x && (rank[y] < 0 || rank[y] >= gap) && value[y] > later) later = value[y];
        if (value[x] + later > top) { top = value[x] + later; best = x; }
    }
    return best;
}
long long arb_hearing(long long ask, long long fair, double perf, long long least, bool switched, bool *club_wins) {
    *club_wins = false; if (switched && least < ask) { *club_wins = true; return least; }
    if (fair <= 0) return ask;
    double over = (double)ask / fair - 3 * perf / 100;           // how far his ask is past the figure, less what his season earns him
    if (over < 1) return ask;
    long long offer = (long long)ceil(fair * (2.1 - over) - 1e-6); if (offer < least) offer = least;
    if (offer >= ask) return ask;
    *club_wins = true; return offer;
}
static const char *qo_test(void) {
    if (qo_comp_round(2, 10e6, false) != 1.5) return "QO 보상: 옛 제도는 1라운드 뒤예요";
    if (qo_comp_round(3, 60e6, false) != 1.5) return "QO 보상: $50M 이상 계약은 1라운드 뒤예요";
    if (qo_comp_round(3, 49e6, false) != 2.5) return "QO 보상: $50M 미만 계약은 2라운드 뒤예요";
    if (qo_comp_round(3, 200e6, true) != 4.5) return "QO 보상: 사치세를 낸 구단은 4라운드 뒤예요";
    return NULL;
}
const char *rosterplan_self_test(void) {
    const char *t;
    if ((t = control_test()) || (t = rule5_test()) || (t = callup_test())) return t;
    if ((t = worth_test()) || (t = season_test()) || (t = qo_test())) return t;
    return NULL;
}
