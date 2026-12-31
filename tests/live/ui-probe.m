// Opens and draws every page of the editor on a cloned save, and prints what the club pages read. Nothing is saved as a picture.
// tests/live/ui-probe.sh runs it inside the editor app; it fails when the app or the game dies before "PROBE done".
#import "Board.h"
#import "Shell.h"
#import "Sheet.h"
#include "fa.h"
#include "hub.h"
#include "roster.h"
#include "office.h"
#include "photo.h"
#include "remote/client.h"
static void draw(NSWindow *w) { NSView *v = w.contentView; [v layoutSubtreeIfNeeded]; NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds]; [v cacheDisplayInRect:v.bounds toBitmapImageRep:r]; }
#include "evaluation/outcomes.h"
#include "evaluation/farm.h"
#import <objc/message.h>
#import <objc/runtime.h>
static void *held(id o, const char *name) { Ivar v = class_getInstanceVariable([o class], name); return v ? (char *)(__bridge void *)o + ivar_getOffset(v) : NULL; }
// what the farm page recommends on this save, against the leagues' rules: no club may end above its limit, nobody goes where he may not play. Returns how many would move
static int farm_moves(id hub) {
    HubFarm *men = *(HubFarm **)held(hub, "men"); FarmMove *mv = *(FarmMove **)held(hub, "moves"); HubClub *hc = held(hub, "farms"); int n = *(int *)held(hub, "nmen"), nc = *(int *)held(hub, "nfarms"), after[FARM_CLUBS], bad = 0, over = 0, go = 0, does[8] = { 0 }, why[12] = { 0 }; static int at[2][FARM_CLUBS][FARM_SLOTS]; memset(at, 0, sizeof at);
    for (int k = 0; k < nc; k++) { int seated = 0, own = 0, off = 0; after[k] = hc[k].active; for (int i = 0; i < n; i++) { off += !(men[i].takes >> k & 1); if (men[i].r.team == hc[k].team) { seated += men[i].seated && !men[i].rehab; own += !(men[i].takes >> k & 1); } }
        fprintf(stderr, "PROBE club %s %s limit %d active %d seated %d size %d age %d-%d service %d; turns away %d of %d, own %d\n", hc[k].lvl, hc[k].name, hc[k].limit, hc[k].active, seated, hc[k].size, hc[k].age_min, hc[k].age_max, hc[k].service, off, n, own); }
    int grown[2] = { 0 }, weak[2] = { 0 };
    for (int i = 0; i < n; i++) { const FarmMove *m = &mv[i]; if (m->club < 0) continue; does[m->does]++; if (m->does != FARM_KEEP || m->why) why[m->why]++; int to = m->to >= 0 ? m->to : m->club; bool healthy = !men[i].hurt && !men[i].rehab;
        if (healthy) { if (m->slot >= 0) { at[0][m->club][m->slot] += men[i].seated; at[1][to][m->slot] += men[i].seated || m->to >= 0; } grown[0] += men[i].own_at[m->club] >= FARM_GROWN; grown[1] += men[i].own_at[to] >= FARM_GROWN; weak[0] += men[i].now2_at[m->club] < 95; weak[1] += men[i].now2_at[to] < 95; }
        if (m->to < 0) continue; go++; after[m->club] -= m->seated; after[m->to]++; bad += !(men[i].takes >> m->to & 1);
        fprintf(stderr, "PROBE move #%d age %d slot %d pot %d own %d now2 %d -> own %d now2 %d: %s -> %s, does %d why %d swap %d seated %d\n", men[i].r.id, men[i].r.age, m->slot, men[i].r.pot, men[i].own_at[m->club], men[i].now2_at[m->club], men[i].own_at[m->to], men[i].now2_at[m->to], hc[m->club].lvl, hc[m->to].lvl, m->does, m->why, m->swap, m->seated); }
    int lack[2] = { 0 }, empty[2] = { 0 };
    for (int k = 0; k < nc; k++) { over += hc[k].limit && after[k] > hc[k].limit && after[k] > hc[k].active; for (int j = 0; j < 2; j++) for (int s = 0; s < FARM_SLOTS; s++) { int want = farm_target(hc[k].size, s); if (at[j][k][s] < want) lack[j] += want - at[j][k][s]; empty[j] += !at[j][k][s]; }
        fprintf(stderr, "PROBE after %s %s: %d -> %d of %d;", hc[k].lvl, hc[k].name, hc[k].active, after[k], hc[k].limit); for (int s = 0; s < FARM_SLOTS; s++) fprintf(stderr, " %d>%d/%d", at[0][k][s], at[1][k][s], farm_target(hc[k].size, s)); fprintf(stderr, "\n"); }
    fprintf(stderr, "PROBE farm balance: places short %d -> %d, positions empty %d -> %d, grown %d -> %d, overmatched %d -> %d\n", lack[0], lack[1], empty[0], empty[1], grown[0], grown[1], weak[0], weak[1]);
    fprintf(stderr, "PROBE %s farm plan: against a rule %d, clubs pushed over %d; %d move; keep %d up %d down %d pos %d out %d wait %d across %d; free %d rule %d full %d swap %d broken %d crowd %d undone %d fill %d seats %d\n", bad || over ? "FAIL" : "ok  ", bad, over, go, does[0], does[1], does[2], does[3], does[4], does[5], does[6], why[0], why[1], why[2], why[3], why[4], why[5], why[6], why[7], why[8]);
    return go;
}
// the one button, pressed on the clone: everybody is where the page said, no club above its limit, and nothing more is asked for
static void farm_button(Editor *e) {
    [e openPage:@"마이너 관제"]; [e refreshPage:@"마이너 관제"]; draw(e.window); id hub = e.hub; HubFarm *men = *(HubFarm **)held(hub, "men"); FarmMove *mv = *(FarmMove **)held(hub, "moves"); HubClub *hc = held(hub, "farms"); int *n = held(hub, "nmen"), *nc = held(hub, "nfarms"), was[FARM_CLUBS], who[HUB_FARM], where[HUB_FARM], k = 0, wrong = 0, over = 0;
    if (*nc < 2) { fprintf(stderr, "PROBE farm button: %d affiliate, no button\n", *nc); return; }
    if (!farm_moves(hub)) { fprintf(stderr, "PROBE farm button: nothing to move\n"); return; }
    for (int i = 0; i < *nc; i++) was[i] = hc[i].active; for (int i = 0; i < *n; i++) if (mv[i].to >= 0) { who[k] = men[i].r.id; where[k++] = hc[mv[i].to].team; }
    FarmGo no[2] = { { who[0], where[0], where[0] }, { who[0], where[0], where[0] } }; char msg[400] = ""; int refused = hub_farm_apply(no, 2, msg, sizeof msg); fprintf(stderr, "PROBE %s a stale plan is refused: %s\n", refused < 0 ? "ok  " : "FAIL", msg);
    NSDate *t = [NSDate date]; ((void (*)(id, SEL))objc_msgSend)(hub, NSSelectorFromString(@"placeFarm")); double took = -t.timeIntervalSinceNow; draw(e.window);
    for (int j = 0; j < k; j++) { int i = 0; while (i < *n && men[i].r.id != who[j]) i++; if (i == *n || men[i].r.team != where[j] || !men[i].seated) { wrong++; fprintf(stderr, "PROBE   #%d is not where he should be\n", who[j]); } }
    for (int i = 0; i < *nc; i++) over += hc[i].limit && hc[i].active > hc[i].limit && hc[i].active > was[i];
    NSString *said = (__bridge NSString *)*(void **)held(hub, "farmSaid"); int again = farm_moves(hub); fprintf(stderr, "PROBE %s farm button: %d men in %.2fs, wrong %d, clubs over %d, asked for again %d; AI %d; said %s\n", wrong || over || again ? "FAIL" : "ok  ", k, took, wrong, over, again, hub_farm_ai(), said.UTF8String);
}
static void numbers(void) {
    { static ListRow q[400]; int all, n = club_list(LIST_PROSPECTS, q, 400, &all), ranked = 0, odd = 0; for (int i = 0; i < n; i++) { ranked += q[i].rank > 0; odd += i && q[i].rank && q[i].rank <= q[i - 1].rank; if (i < 12) fprintf(stderr, "PROBE prospect #%d %s %s pot %d ovr %d age %d\n", q[i].rank, q[i].name, q[i].abbr, q[i].pot, q[i].ovr, q[i].age); }
      fprintf(stderr, "PROBE prospects %d of %d, ranked %d, out of order %d, last rank %d\n", n, all, ranked, odd, n ? q[n - 1].rank : 0); }
    static HubArm a[HUB_ARMS]; int n = hub_arms(0, a, HUB_ARMS);
    for (int i = 0; i < n && i < 14; i++) fprintf(stderr, "PROBE arm slot %d %s %s '%s' sp %d/%d rp %d/%d stf %d mov %d ctl %d bab %d stm %d %s ip %d era %.2f fip %.2f act %d hurt %d\n", a[i].slot, a[i].name, a[i].lvl, a[i].arm, a[i].sp, a[i].spp, a[i].rp, a[i].rpp, a[i].stuff, a[i].movement, a[i].control, a[i].babip, a[i].stamina, a[i].pitches, a[i].outs / 3, a[i].era, a[i].fip, a[i].active, a[i].hurt);
    static HubBat b[HUB_BATS]; n = hub_bats(0, b, HUB_BATS, false);
    for (int i = 0; i < n; i++) fprintf(stderr, "PROBE bat %s pos %d hand %d known %d%d R %.3f/%.3f/%.3f L %.3f/%.3f/%.3f tools %d %d %d %d glove %d raa %.1f\n", b[i].name, b[i].pos, b[i].hand, b[i].known[0], b[i].known[1], b[i].obp[0], b[i].slg[0], b[i].woba[0], b[i].obp[1], b[i].slg[1], b[i].woba[1], b[i].con, b[i].pow, b[i].eye, b[i].spd, b[i].pos < 10 ? b[i].glove[b[i].pos] : 0, b[i].pos < 10 ? b[i].raa[b[i].pos] : 0);
    static HubFarm f[HUB_FARM]; n = hub_farm(f, HUB_FARM); int c[12] = { 0 }; for (int i = 0; i < n; i++) { if (!c[f[i].r.rung < 11 ? f[i].r.rung : 11]++) fprintf(stderr, "PROBE farm rung %d '%s' %s: %s tools %d %d %d now %d own %d\n", f[i].r.rung, f[i].r.lvl, f[i].team, f[i].r.name, f[i].tool[0], f[i].tool[1], f[i].tool[2], f[i].now2, f[i].own); }
    for (int k = 0; k < 12; k++) if (c[k]) fprintf(stderr, "PROBE farm rung %d: %d men\n", k, c[k]);
    { int hist[9] = { 0 }, grown = 0, room = 0; for (int i = 0; i < n; i++) if (f[i].own) { hist[f[i].own / 10 > 8 ? 8 : f[i].own / 10]++; if (f[i].own >= 65) { grown++; room += f[i].room; fprintf(stderr, "PROBE farm up %s %s pos %d role %d age %d own %d kbo %d/%d top %d wrc %.0f erap %.0f room %d over '%s'\n", f[i].r.name, f[i].r.lvl, f[i].r.pos, f[i].r.role, f[i].r.age, f[i].own, f[i].r.ovr, f[i].r.pot, f[i].top, f[i].r.wrc, f[i].r.erap, f[i].room, f[i].over); } }
      fprintf(stderr, "PROBE farm own by tens 20:%d 30:%d 40:%d 50:%d 60:%d 70:%d 80:%d; grown %d, with room %d\n", hist[2], hist[3], hist[4], hist[5], hist[6], hist[7], hist[8], grown, room); }
    if (g_league_editor() == LEAGUE_EDITOR_MLB) { static CtlRow q[400]; CtlSummary u; NSDate *t = [NSDate date]; int k = roster_control(q, 400, &u), shown = 0; fprintf(stderr, "PROBE calls %d men in %.2fs, %d days left, %d a year, arbitration %d, free %d, season %d\n", k, -t.timeIntervalSinceNow, u.days_left, u.per_year, u.arb_at, u.fa_at, shell_rules.season);
        for (int i = 0; i < k && shown < 15; i++) if (!q[i].active && q[i].evaluated) { shown++; CallupTiming c = callup_timing(shell_rules.season, q[i].svc_years, u.arb_at, u.fa_at, q[i].callup_full, q[i].callup_wait, q[i].fraction > 0 ? q[i].callup_gain / q[i].fraction : 0, q[i].wait_cost); fprintf(stderr, "PROBE call %s %d.%03d now %d/%d later %d/%d wait %d cost %.2f gain %.2f matters %d hold %d\n", q[i].name, q[i].svc_years, q[i].svc_days, c.arb_now, c.fa_now, c.arb_later, c.fa_later, c.wait, q[i].wait_cost, q[i].callup_gain, c.matters, c.hold); } }
    static HubGuard g[HUB_GUARD]; int forty, limit; n = hub_guard(g, HUB_GUARD, &forty, &limit); int y0 = 0, y1 = 0, used[6] = { 0 }; for (int i = 0; i < n; i++) { if (!g[i].forty) { y0 += !g[i].years; y1 += g[i].years == 1; } else used[g[i].used < 5 ? g[i].used : 5]++; }
    fprintf(stderr, "PROBE guard %d listed, forty %d, exposed %d, next year %d, options used 0:%d 1:%d 2:%d 3:%d 4:%d 5+:%d\n", n, forty, y0, y1, used[0], used[1], used[2], used[3], used[4], used[5]);
    { static HubSeat hs[HUB_COACHES]; int market = 0, m = hub_staff(hs, HUB_COACHES, &market), twice = 0; fprintf(stderr, "PROBE staff seats %d market %d\n", m, market); for (int i = 0; i < m; i++) { for (int k = 0; k < i; k++) twice += hs[i].next.id && hs[i].next.id == hs[k].next.id; fprintf(stderr, "PROBE staff %s job %d %s score %d pay %d x%d usual %d fire %d willing %d -> %s id %d score %d asks %d x%d gain %.1f\n", hs[i].lvl, hs[i].job, hs[i].now.name, hs[i].score, hs[i].salary, hs[i].years, hs[i].usual, hs[i].fire, hs[i].willing, hs[i].next.name, hs[i].next.id, hs[i].next_score, hs[i].demand, hs[i].demand_years, hs[i].gain); } fprintf(stderr, "PROBE staff twice %d\n", twice); }
    static HubCoach co[HUB_COACHES]; n = hub_coaches(co, HUB_COACHES); for (int i = 0; i < n; i++) if (co[i].rung < 3) fprintf(stderr, "PROBE coach %s job %d %s age %d hit %d pit %d run %d old %d young %d people %d c %d if %d of %d heal %d prev %d\n", co[i].lvl, co[i].job, co[i].name, co[i].age, co[i].hit, co[i].pitch, co[i].run, co[i].old, co[i].young, co[i].people, co[i].catching, co[i].infield, co[i].outfield, co[i].heal, co[i].prevent); fprintf(stderr, "PROBE coaches %d\n", n);
    static VoteRace v[VOTE_RACES]; for (int sub = 0; sub < 2; sub++) { NSDate *t = [NSDate date]; n = vote_races(sub, v, VOTE_RACES); fprintf(stderr, "PROBE votes half %d: %d races %.2fs\n", sub, n, -t.timeIntervalSinceNow);
        for (int i = 0; i < n; i++) for (int k = 0; k < v[i].n && k < (i < 4 ? 5 : 2); k++) { char nm[96]; player_name(v[i].id[k], nm, sizeof nm); fprintf(stderr, "PROBE vote %d pos %d #%d %s score %.2f pts %.1f first %.1f win %.3f\n", v[i].award, v[i].pos, k + 1, nm, v[i].score[k], v[i].points[k], v[i].firsts[k], v[i].chance[k]); } }
    for (int i = 0; i < 6 && v[i].n; i++) { TradeAsk q; NSDate *t = [NSDate date]; bool ok = trade_ask(v[i].id[0], &q); char nm[96]; player_name(v[i].id[0], nm, sizeof nm); fprintf(stderr, "PROBE price of %s: ok %d state %d, %.2fM, %s (%.2fs)\n", nm, ok, q.state, q.value / 1e6, q.names, -t.timeIntervalSinceNow); }
    static LabMan lm[60]; int slots = 0; n = stove_lab(lm, 60, &slots); fprintf(stderr, "PROBE lab %d men, slots %d\n", n, slots); for (int i = 0; i < n; i++) fprintf(stderr, "PROBE lab %s plan %d left %d/%d at %d goal %d odds %.2f %.2f %.2f %.2f\n", lm[i].name, lm[i].plan, lm[i].days, lm[i].length, lm[i].progress, lm[i].goal, lm[i].odds.fail, lm[i].odds.partial, lm[i].odds.good, lm[i].odds.great);
    static CampRec cr[200]; n = stove_camp(cr, 200); for (int i = 0; i < n && i < 12; i++) for (int k = 0; k < cr[i].nopt; k++) { CampOpt *o = &cr[i].opt[k]; fprintf(stderr, "PROBE camp %s %d plan %d gain %.2f days %d odds %.2f %.2f %.2f %.2f\n", cr[i].name, cr[i].age, o->plan, o->gain, o->days, o->odds.fail, o->odds.partial, o->odds.good, o->odds.great); }
    for (int plan = 1; plan < 26; plan++) { Observations ob = lab_observations(plan); if (ob.count) fprintf(stderr, "PROBE observed plan %d: %d/%d\n", plan, ob.positive, ob.count); }
    static Profile pr; int ids[3] = { a[0].id, b[0].id, f[0].r.id }; for (int i = 0; i < 3; i++) if (profile_read(ids[i], &pr)) { fprintf(stderr, "PROBE games of %s: %d; main", pr.name, pr.ngame); for (int k = 0; k < pr.nmain; k++) fprintf(stderr, " %s %d/%d", pr.main[k].name, pr.main[k].cur, pr.main[k].pot); fprintf(stderr, "\n");
        for (int k = 0; k < pr.ngame; k++) { ProfileGame *q = &pr.game[k]; fprintf(stderr, "PROBE game %d-%d-%d %s %s%s %d-%d ab %d h %d hr %d bb %d k %d rbi %d outs %d er %d pk %d w%d l%d s%d g %d\n", q->year, q->month, q->day, q->club, q->home ? "vs " : "@", q->foe, q->us, q->them, q->line.bat.ab, q->line.bat.h, q->line.bat.hr, q->line.bat.bb, q->line.bat.k, q->line.rbi, q->line.pit.outs, q->line.pit.er, q->line.pit.k, q->line.w, q->line.l, q->line.s, q->line.g); } }
}
static void front_office(void) {   // office.h and the trade the user puts together
    NSDate *t = [NSDate date]; OfficeMoney m; bool ok = office_money(&m); fprintf(stderr, "PROBE office money %d first %d taxed %d cap %d rate %d average %.1f+%.1f line %.1f mine staff %.1f tax now %.1f budget %.1f payroll %.1f (%.2fs)\n", ok, m.first, m.taxed, m.cap, m.rate, m.players / 1e6, m.staff / 1e6, m.line / 1e6, m.my_staff / 1e6, m.tax_now / 1e6, m.funds.budget / 1e6, m.funds.payroll / 1e6, -t.timeIntervalSinceNow);
    static OfficeMan q[OFFICE_MARKET]; t = [NSDate date]; int n = office_men(q, OFFICE_MEN); double sum[OFFICE_YEARS] = { 0 }; for (int i = 0; i < n; i++) for (int k = 0; k < OFFICE_YEARS; k++) sum[k] += q[i].pay[k];
    fprintf(stderr, "PROBE office men %d (%.2fs)\n", n, -t.timeIntervalSinceNow); for (int k = 0; k < OFFICE_YEARS; k++) fprintf(stderr, "PROBE office %d: game %.1f (fixed %.1f option %.1f arb %.1f offers %.1f), men added up %.1f\n", m.first + k, m.total[k] / 1e6, m.part[k][0] / 1e6, m.part[k][1] / 1e6, m.part[k][2] / 1e6, m.part[k][3] / 1e6, sum[k] / 1e6);
    for (int i = 0, k = 0; i < n && k < 45; i++) if (q[i].forty || q[i].pot >= 60) { k++; fprintf(stderr, "PROBE office man %s %d %s spot %d %d/%d:", q[i].name, q[i].age, q[i].lvl, q[i].spot, q[i].ovr, q[i].pot); for (int y = 0; y < OFFICE_YEARS; y++) fprintf(stderr, " %.1f/%d/%.0f", q[i].pay[y] / 1e6, q[i].kind[y], q[i].at[y]); fprintf(stderr, "\n"); }
    office_money(&m); for (int s = 2; s < 13; s++) fprintf(stderr, "PROBE office spot %d regular %.1f spare %.1f\n", s, m.level[0][s], m.level[1][s]);
    t = [NSDate date]; n = office_market(q, OFFICE_MARKET); fprintf(stderr, "PROBE office market %d (%.2fs)\n", n, -t.timeIntervalSinceNow); for (int i = 0; i < n; i += 12) fprintf(stderr, "PROBE office market %s %s %d spot %d %d kinds %d%d%d%d%d\n", q[i].name, q[i].abbr, q[i].age, q[i].spot, q[i].ovr, q[i].kind[0], q[i].kind[1], q[i].kind[2], q[i].kind[3], q[i].kind[4]);
    static OfficeLuck l[OFFICE_LUCK]; t = [NSDate date]; n = office_luck(l, OFFICE_LUCK); int far = 0; double sq = 0; int bats = 0; for (int i = 0; i < n; i++) { far += fabs(l[i].luck) > 2; if (l[i].pos != 1 && l[i].pa > 300) { bats++; sq += l[i].luck * l[i].luck; } }
    fprintf(stderr, "PROBE office luck %d, past two spreads %d, spread of %d regulars %.2f (%.2fs)\n", n, far, bats, bats ? sqrt(sq / bats) : 0, -t.timeIntervalSinceNow); for (int i = 0; i < n; i += 25) fprintf(stderr, "PROBE office luck %s %s pos %d pa %d outs %d got %.3f due %.3f luck %.2f\n", l[i].name, l[i].abbr, l[i].pos, l[i].pa, l[i].outs, l[i].got, l[i].due, l[i].luck);
    static OfficeRoom r[OFFICE_ROOM]; n = office_room(r, OFFICE_ROOM); for (int i = 0; i < n && i < 40; i++) fprintf(stderr, "PROBE office room %s mine %d kind %d morale %d parts %d %d %d %d %d\n", r[i].name, r[i].mine, r[i].kind, r[i].morale, r[i].part[0], r[i].part[1], r[i].part[2], r[i].part[3], r[i].part[4]);
    static ClubLine c[CLUB_MAX]; int nc = club_lines(c, CLUB_MAX), other = 0; for (int i = 0; i < nc && !other; i++) if (!c[i].mine) other = c[i].id;
    static ListRow a[OFFICE_MEN], b[OFFICE_MEN]; int all, na = club_org(0, a, OFFICE_MEN, &all), nb = club_org(other, b, OFFICE_MEN, &all); static HubBat hb[HUB_BATS]; static HubArm ha[HUB_ARMS];
    fprintf(stderr, "PROBE office club %d: %d men, %d bats, %d arms; mine %d\n", other, nb, hub_bats(other, hb, HUB_BATS, false), hub_arms(other, ha, HUB_ARMS), na);
    for (int i = 0; i < 6 && i * 9 < na && i * 9 < nb; i++) { Deal d = { .club = other, .nout = 1, .nin = 1, .out = { a[i * 9].id }, .in = { b[(5 - i) * 9].id } }; static DealAnswer w; t = [NSDate date]; ok = trade_deal(&d, &w);
        fprintf(stderr, "PROBE deal %s %d for %s %d: ok %d allowed %d yes %d ratio %.4f need %.4f weighed %d gain %.1fM chance %.2f (%.2fs) %.60s\n", a[i * 9].name, a[i * 9].ovr, b[(5 - i) * 9].name, b[(5 - i) * 9].ovr, ok, w.allowed, w.yes, w.ratio, w.need, w.weighed, w.gain / 1e6, w.chance, -t.timeIntervalSinceNow, w.why); fprintf(stderr, "PROBE deal stopped by: %s\n", w.stop); }
}
static void market(void) {   // fa.h: the two markets of a league with foreigners' places, and the ratings to come
    static FaMan q[FA_MEN]; FaInfo m; static const char *const why[SHUTS] = { "rules", "league", "club", "money" };
    fprintf(stderr, "PROBE league editor %d, ratings against league %s\n", g_league_editor(), top_league().UTF8String);
    for (int f = 0; f < 2; f++) {
        NSDate *t = [NSDate date]; int n = fa_market(f, q, FA_MEN, &m), ranked = 0, closed = 0, rich = 0; for (int i = 0; i < n; i++) { ranked += q[i].place.rank > 0; closed += !q[i].open; rich += q[i].ask > m.salary_cap; }
        fprintf(stderr, "PROBE fa %s: %d of %d, ranked %d, closed %d (%.2fs) first %d foreigners %d+%d of %d/%d/%d cap %d x %d min %d price %.0f room %lld\n", f ? "foreign" : "home", n, m.all, ranked, closed, -t.timeIntervalSinceNow, m.first, m.pitchers, m.hitters, m.pitcher_limit, m.hitter_limit, m.limit, m.salary_cap, m.years_cap, m.minimum, m.price, m.funds.room);
        for (int k = 0; k < SHUTS; k++) fprintf(stderr, "PROBE fa shut %s %d\n", why[k], m.shut[k]);
        for (int i = 0; i < n && i < 25; i++) fprintf(stderr, "PROBE fa %d %s [for %s] (%s) %d spot %d %d/%d war %.2f gain %.2f ask %d x %d surplus %.0f score %d (%d %d %d) at %.1f %.1f %.1f\n", q[i].place.rank, q[i].name, q[i].out ? q[i].out_name : "-", q[i].nation, q[i].age, q[i].spot, q[i].ovr, q[i].pot, q[i].war, q[i].gain, q[i].ask, q[i].years, q[i].surplus, q[i].place.score, q[i].place.part[0], q[i].place.part[1], q[i].place.part[2], q[i].at[0], q[i].at[1], q[i].at[2]);
    }
    StandIns si; NSDate *st = [NSDate date]; int sn = fa_stand_ins(q, FA_MEN, &si); fprintf(stderr, "PROBE stand-ins %d for %d hurt, rated %d (%.2fs)\n", sn, si.n, si.rated, -st.timeIntervalSinceNow);
    for (int k = 0; k < si.n; k++) fprintf(stderr, "PROBE hurt %s spot %d ovr %d %d of %d days, back %d-%d-%d, share %.3f seat %d\n", si.man[k].name, si.man[k].spot, si.man[k].ovr, si.man[k].left, si.man[k].length, si.man[k].back[0], si.man[k].back[1], si.man[k].back[2], si.man[k].share, si.man[k].seat);
    for (int k = 0; k < sn && k < 12; k++) fprintf(stderr, "PROBE stand-in %s (%s) spot %d %d %d/%d war %.2f gain %.2f ask %d x %d for %s\n", q[k].name, q[k].nation, q[k].spot, q[k].age, q[k].ovr, q[k].pot, q[k].war, q[k].gain, q[k].ask, q[k].years, q[k].out ? q[k].out_name : "-");
    static TcrMan c[TCR_MEN]; TcrInfo i; NSDate *t = [NSDate date]; int n = tcr_men(c, TCR_MEN, &i); fprintf(stderr, "PROBE tcr %d men, randomness %d learned %d (%.2fs)\n", n, i.randomness, i.learned, -t.timeIntervalSinceNow);
    for (int k = 0; k < n; k += n / 25 + 1) fprintf(stderr, "PROBE tcr %s %d %s spot %d %d/%d: %.1f, %.1f±%.1f, %.1f±%.1f, %.1f±%.1f\n", c[k].name, c[k].age, c[k].lvl, c[k].spot, c[k].ovr, c[k].pot, c[k].at[0], c[k].at[1], c[k].sd[1], c[k].at[2], c[k].sd[2], c[k].at[5], c[k].sd[5]);
    static ListRow r[2000]; int all; n = club_list(LIST_ORG, r, 2000, &all); double sum[12] = { 0 }; int num[12] = { 0 }; for (int k = 0; k < n; k++) { int g = r[k].rung < 11 ? r[k].rung : 11; sum[g] += r[k].ovr; num[g]++; } for (int g = 0; g < 12; g++) if (num[g]) fprintf(stderr, "PROBE rung %d: %d men, mean rating %.1f\n", g, num[g], sum[g] / num[g]);
}
#import <objc/objc-exception.h>
// A page that throws while it draws takes the app down; here it is named, and the pages after it are still looked at.
static objc_exception_preprocessor was_thrown;
static id thrown(id e) { fprintf(stderr, "PROBE FAIL threw %s\n%s\n", [e description].UTF8String, [[NSThread.callStackSymbols subarrayWithRange:NSMakeRange(2, 9)] componentsJoinedByString:@"\n"].UTF8String); return was_thrown ? was_thrown(e) : e; }
// The best trades to propose to every club; the best one made on the clone when OOTP_PROBE_SEND is set: the men have to change sides.
static bool in_org(int club, int id) { static ListRow r[700]; int all, n = club_org(club, r, 700, &all); for (int i = 0; i < n; i++) if (r[i].id == id) return true; return false; }
static void trading(void) {
    static ClubLine c[CLUB_MAX]; int n = club_lines(c, CLUB_MAX), all = 0, calls = 0; NSDate *t = [NSDate date]; double worst = 0; static TradeIdea best; best.gain = 0;
    for (int i = 0; i < n; i++) { if (c[i].mine) continue; static TradeIdea o[4]; IdeaInfo f; NSDate *at = [NSDate date]; int k = trade_ideas(c[i].id, o, 4, &f); worst = fmax(worst, -at.timeIntervalSinceNow); calls++; all += k;
        fprintf(stderr, "PROBE ideas %s: %d of mine, %d of theirs, closed %d, %d tried, %d found, %.2fs\n", c[i].name, f.mine, f.theirs, f.closed, f.tried, k, f.seconds);
        for (int j = 0; j < k; j++) { TradeIdea *x = &o[j]; char s[600] = ""; for (int a = 0; a < x->deal.nout; a++) { snprintf(s + strlen(s), 90, "%s %d %d/%d, ", x->out[a].name, x->out[a].age, x->out[a].ovr, x->out[a].pot); }
            strcat(s, "for "); for (int a = 0; a < x->deal.nin; a++) snprintf(s + strlen(s), 90, "%s %d %d/%d, ", x->in[a].name, x->in[a].age, x->in[a].ovr, x->in[a].pot);
            fprintf(stderr, "PROBE idea %s gain %.0f (%.1f WAR) chance %.2f in %.0f out %.0f wins %+.1f %+.1f over %d\n", s, x->gain, x->gain_war, x->chance, x->value_in, x->value_out, x->wins_now[1] - x->wins_now[0], x->wins_next[1] - x->wins_next[0], x->over); if (x->gain > best.gain) best = *x; }
    }
    fprintf(stderr, "PROBE ideas: %d clubs, %d deals, %.1fs, slowest %.2fs\n", calls, all, -t.timeIntervalSinceNow, worst); if (!best.gain || !getenv("OOTP_PROBE_SEND")) return;
    static TradeSent s; bool ok = trade_send(&best.deal, &s); int bad = 0; for (int a = 0; a < best.deal.nout; a++) bad += in_org(0, best.deal.out[a]) || !in_org(best.deal.club, best.deal.out[a]); for (int a = 0; a < best.deal.nin; a++) bad += !in_org(0, best.deal.in[a]) || in_org(best.deal.club, best.deal.in[a]);
    fprintf(stderr, "PROBE %s trade made %d, %d men on the wrong side: %s\n", ok && !bad ? "ok" : "FAIL", ok, bad, s.said); ok = trade_send(&best.deal, &s); fprintf(stderr, "PROBE %s the same again: %s\n", ok ? "FAIL" : "ok", s.said);
}
static void run(void) {
    league_rules(&shell_rules, &shell_rules_before); money_small = shell_rules.small_money; fprintf(stderr, "PROBE rules season %d small money %d, before %d; pages %llx\n", shell_rules.season, money_small, shell_rules_before.season, shell_pages(g_league_editor()));
    for (int i = 0; i < RULES; i++) { char s[96]; rule_say(i, shell_rules.value[i], s, sizeof s); fprintf(stderr, "PROBE rule %s %s\n", rule_name(i), s); }
    was_thrown = objc_setExceptionPreprocessor(thrown); [NSUserDefaults.standardUserDefaults setVolatileDomain:@{ @"NSApplicationCrashOnExceptions": @NO } forName:NSArgumentDomain];
    static ClubLine every[CLUB_MAX]; int nevery = club_lines(every, CLUB_MAX); fprintf(stderr, "PROBE %sclubs %d, first %s (%s)\n", nevery ? "" : "FAIL ", nevery, nevery ? every[0].name : "-", nevery ? every[0].group : "-");
    if (getenv("OOTP_PROBE_OFFICE")) { front_office(); _exit(0); }
    Editor *e = [[Editor alloc] initWithLeague:g_league_editor() db:g_solo_db() team:g_my_team() save:S(g_save_raw())]; [e refreshShell];
    if (getenv("OOTP_PROBE_FARM")) { farm_button(e); fprintf(stderr, "PROBE done\n"); _exit(0); }
    if (getenv("OOTP_PROBE_TRADE")) { trading(); fprintf(stderr, "PROBE done\n"); return; }
    if (getenv("OOTP_PROBE_FIND")) {   // the finder's page as he uses it: the button, the clubs in turn, a deal opened in the calculator
        [e openPage:@"트레이드 찾기"]; [e refreshPage:@"트레이드 찾기"]; id s = e.sheets[@"트레이드 찾기"]; NSDate *t = [NSDate date]; [s performSelector:@selector(find)];
        while ([[s valueForKey:@"busy"] boolValue] && -t.timeIntervalSinceNow < 30) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, .05, false); draw(e.window); }
        int n = [[s valueForKey:@"n"] intValue], asked = [[s valueForKey:@"asked"] intValue]; fprintf(stderr, "PROBE %s finder page: %d clubs asked, %d deals, %.1fs\n", n > 0 && asked == nevery - 1 ? "ok" : "FAIL", asked, n, -t.timeIntervalSinceNow);
        static TradeIdea o[4]; IdeaInfo f; for (int i = 0; i < nevery; i++) if (!every[i].mine && trade_ideas(every[i].id, o, 4, &f) > 0) { fprintf(stderr, "PROBE money %s for %.0f, pay %s\n", money_text(o[0].gain, 1), o[0].gain, money_text(o[0].in[0].salary, 1)); [(DealSheet *)e.sheets[@"트레이드 계산기"] take:o[0].deal]; [e openPage:@"트레이드 계산기"]; draw(e.window); fprintf(stderr, "PROBE ok opened in the calculator\n"); break; }
        fprintf(stderr, "PROBE done\n"); _exit(0);
    }
    for (int i = 0; i < page_def_count; i++) {
        if ([e.tabs indexOfTabViewItemWithIdentifier:page_defs[i].page] == NSNotFound) continue;
        fprintf(stderr, "PROBE page %s ...\n", page_defs[i].page.UTF8String); NSDate *t = [NSDate date]; [e openPage:page_defs[i].page]; [e refreshPage:page_defs[i].page]; double read = -t.timeIntervalSinceNow; draw(e.window); if ([page_defs[i].page isEqual:@"마이너 관제"]) farm_moves(e.hub);
        fprintf(stderr, "PROBE page %s ok, read %.2fs draw %.2fs\n", page_defs[i].page.UTF8String, read, -t.timeIntervalSinceNow - read);
    }
    [e openPage:@"역할 추천"]; [e applyClub:nil]; fprintf(stderr, "PROBE club button: %s | %.300s\n", e.roleResult.stringValue.UTF8String, e.roleDetail.stringValue.UTF8String);
    { static ListRow q[2000]; int all, m = club_list(LIST_LEAGUE, q, 2000, &all), sum = 0; for (int i = 0; i < m; i++) sum += q[i].ovr; int mean = m ? sum / m : 0, above = 0, asked = 0; m = club_list(LIST_FREE, q, 2000, &all);   // the market, whatever the rules say of free agency
      for (int i = 0; i < m; i++) { above += q[i].ovr >= mean; asked += q[i].service > 0; } fprintf(stderr, "PROBE free agents %d, mean big leaguer %d, as good %d, with service %d\n", all, mean, above, asked);
      for (int i = 0; i < m && i < 15; i++) fprintf(stderr, "PROBE free %s pos %d age %d %d/%d service %d\n", q[i].name, q[i].pos, q[i].age, q[i].ovr, q[i].pot, q[i].service); }
    market(); numbers(); front_office(); static ListRow r[2000]; int all, n = club_list(LIST_LEAGUE, r, 2000, &all); static Profile p; NSDate *t = [NSDate date]; int k = 0; for (int i = 0; i < n; i += 25, k++) profile_read(r[i].id, &p);
    n = club_list(LIST_ORG, r, 2000, &all); for (int i = 0; i < n; i++, k++) if (profile_brief(r[i].id, &p)) {
        profile_records(&p); static ScoutLook look; static ScoutReport sr; static int seen, broken; if (!scout_look(r[i].id, &look)) { fprintf(stderr, "PROBE FAIL scout look %d\n", r[i].id); continue; }
        scout_report(&p, &look, &sr); seen += look.seen; for (int q = 0; q < sr.nnote; q++) broken += !sr.note[q].text[0] || strstr(sr.note[q].text, "nan") != NULL || strstr(sr.note[q].text, "inf") != NULL; if (!sr.ngrade || sr.nnote < 8) broken++;
        if (i % (n / 4 + 1) == 0) { fprintf(stderr, "PROBE scout %s: %s / %s / %s / %s forecast %d (%.0f/%.0f)\n", p.name, sr.role, sr.ceiling, sr.arrival, sr.risk, look.seen, look.regular, look.spare); for (int q = 0; q < sr.nnote; q++) fprintf(stderr, "  [%s] %s\n", sr.note[q].head, sr.note[q].text); }
        if (i == n - 1) fprintf(stderr, "PROBE %s scouting reports: %d men, %d with a forecast, %d broken\n", broken || !seen ? "FAIL" : "ok  ", n, seen, broken);
    }
    fprintf(stderr, "PROBE %d profiles in %.2fs\n", k, -t.timeIntervalSinceNow); if (!remote_up()) { fprintf(stderr, "PROBE the game stopped answering\n"); _exit(4); }
    // what takes the game longer than a moment: the winter plan, then the packages compared with it in the app
    // (the game copy plays a day meanwhile, which throws the plan away: then once more)
    [e openPage:@"스토브리그"]; int waited = 0; for (int go = 0; go < 3 && !e.stoveReady; go++) { [e analyzeStove:nil]; for (waited = 0; e.stoveBusy && waited < 600; waited++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, .1, false); if (!e.stoveReady) { fprintf(stderr, "PROBE stove try %d: %s\n", go + 1, e.stoveNote.stringValue.UTF8String); CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, false); } }
    fprintf(stderr, "PROBE stove ready %d after %.1fs, %lu letters\n", e.stoveReady, waited / 10.0, (unsigned long)e.stoveDetail.string.length);
    { StoveReport *r = [e stove]; for (int i = 0; e.stoveReady && i < r->nin; i++) { const char *at = strstr(r->in[i].why, "부상("); if (at) fprintf(stderr, "PROBE injury path %s age %d: %.110s\n", r->in[i].name, r->in[i].age, at); } }
    { StoveReport *r = [e stove]; const StoveFinance *f = &r->fin; 
      fprintf(stderr, "PROBE winter | hears %d budget %.2fM room %.2fM committed %.2fM reserve %.2fM war %.2fM min %d wins %.1f %.1f %.1f line %.1f sets %d fa rows %d\n", f->arbitration, f->budget / 1e6, f->room / 1e6, f->committed[0] / 1e6, f->reserve / 1e6, f->dollars_per_war / 1e6, f->min_salary, f->baseline[0], f->internal[0], f->projected[0], f->playoff_line, r->nsets, r->nfa);
      for (int i = 0; e.stoveReady && i < r->nin; i++) { StoveInternal *x = &r->in[i]; fprintf(stderr, "PROBE winter %s %d %d/%d kind %d svc %d pay %d ask %dx%d keep %d %s | first %d most %d | %s | %s | %.700s\n", x->name, x->age, x->ovr, x->pot, x->kind, x->service, x->salary, x->dem_aav, x->dem_years, x->keep, x->verdict, x->first, x->most, x->offer, x->contract, x->why); }
      for (int i = 0; e.stoveReady && i < r->nneed; i++) fprintf(stderr, "PROBE need %s %s %.1f of %.1f\n", r->need[i].slot, r->need[i].who, r->need[i].mine, r->need[i].league);
      fprintf(stderr, "PROBE winter said %s\n", r->summary); }
    if (e.stoveReady && g_league_editor() == LEAGUE_EDITOR_MLB) { NSString *was = [e.stoveDetail.string copy]; [e compareAdditions:nil]; for (waited = 0; [e.stoveDetail.string isEqual:was] && waited < 300; waited++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, .1, false); for (int i = 0; e.stoveBusy && i < 300; i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, .1, false);
        fprintf(stderr, "PROBE compare said: %.300s\n", e.stoveDetail.string.UTF8String); fprintf(stderr, "PROBE compare %lu letters after %.1fs up %d\n", (unsigned long)e.stoveDetail.string.length, waited / 10.0, remote_up()); }
    farm_button(e); [e.window orderOut:nil];
}
// Then the app as the user has it: its window comes by itself, waits while the game is busy, and goes when the game does.
static void expect(double after, const char *what, BOOL (^good)(void), void (^then)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(after * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        fprintf(stderr, "PROBE %s %s (window %d, link %d, last beat %.1fs)\n", good() ? "ok  " : "FAIL", what, ui_visible(), remote_up(), remote_quiet()); if (!good()) { for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications) if ([a.executableURL.lastPathComponent isEqual:@"OOTP Baseball 27"]) fprintf(stderr, "PROBE   a game is listed: pid %d (mine %s), terminated %d, alive %d\n", a.processIdentifier, getenv("OOTP_PROBE_GAME"), a.terminated, !kill(a.processIdentifier, 0)); fprintf(stderr, "PROBE failed\n"); _exit(5); } then(); });
}
static void use(void) {
    pid_t game = atoi(getenv("OOTP_PROBE_GAME"));
    expect(6, "the window opened by itself", ^BOOL { return ui_visible(); }, ^{
        kill(game, SIGSTOP); expect(3, "a busy game does not close it", ^BOOL { return ui_visible() && remote_quiet() > 1.5; }, ^{
            NSDate *t = [NSDate date]; ui_reread(); double first = -t.timeIntervalSinceNow; t = [NSDate date]; ui_reread(); double second = -t.timeIntervalSinceNow;
            fprintf(stderr, "PROBE a busy game holds the app %.1fs, then %.2fs\n", first, second); kill(game, SIGCONT);
            expect(8, "it goes on afterwards", ^BOOL { return ui_visible() && remote_up() && g_solo_db(); }, ^{
                kill(game, SIGKILL); NSDate *dead = [NSDate date]; __block int looks = 0; [NSTimer scheduledTimerWithTimeInterval:.25 repeats:YES block:^(NSTimer *timer) { if (!ui_visible() && !looks++) fprintf(stderr, "PROBE window closed %.2fs after the game died\n", -dead.timeIntervalSinceNow); }]; expect(getenv("PROBE_GONE") ? 20 : 4, "the game gone: back to the start window", ^BOOL { return !ui_visible() && !remote_up(); }, ^{ fprintf(stderr, "PROBE done\n"); _exit(0); }); }); }); });
}
static void leaving(void) { fprintf(stderr, "PROBE the app leaves: event %s\n", [NSAppleEventManager.sharedAppleEventManager.currentAppleEvent description].UTF8String ?: "none"); for (NSString *s in NSThread.callStackSymbols) fprintf(stderr, "PROBE   %s\n", s.UTF8String); }
void ui_probe(void) {
    atexit(leaving);
    int up = 0; for (int i = 0; i < 400 && up < 6; i++) { sleep(1); if (remote_up() || remote_open() == LINK_OK) up = g_solo_db() ? up + 1 : 0; }
    if (up < 6) { fprintf(stderr, "PROBE no save came up\n"); _exit(3); }
    run(); use();
}
