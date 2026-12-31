#include "optimizer.h"
#include "club_policy.h"
#include "../decision.h"
#include <dispatch/dispatch.h>
#include <stdlib.h>
#include <string.h>

// The chosen items' places in the list, in its order: a plan holds a few of hundreds, and is asked about many times.
typedef struct { int n, at[MAXI]; } Picks;
static void picks_of(const PlanView *plan, const uint8_t *sel, Picks *p) { p->n = 0; for (int i = 0; i < plan->options; i++) if (sel[i]) p->at[p->n++] = i; }

// Salaries offered now (re-signings and free agents): the game takes them out of the current budget's room.
static long long offers(const PlanView *plan, const Picks *p) {
    long long s = 0;
    for (int j = 0; j < p->n; j++) {
        const Item *it = &plan->items[p->at[j]];
        if ((it->type == IT_SIGN || it->type == IT_RESIGN || it->type == IT_EXTEND || it->resign || (it->type == IT_QO && it->qo == 1)) && it->cost[0] > 0) s += it->cost[0];
    }
    return s;
}
long long plan_offers(const PlanView *plan, const uint8_t *sel) { Picks p; picks_of(plan, sel, &p); return offers(plan, &p); }
static double wins_of(const PlanView *plan,const Picks *p,int k) {
    int ids[MAXU + MAXI];
    bool memo = plan->cache && lineup_ready(plan->cache, plan->model, plan->players, plan->count); int n = 0;
    if (!memo) for (int u = 0; u < plan->count; u++) if (plan->players[u].stay > k) ids[n++] = u;
    for (int j = 0; j < p->n; j++) { const Item *it = &plan->items[p->at[j]]; if (it->stay > k && k >= it->from) ids[n++] = it->u; }
    double war = memo ? lineup_recall(plan->cache, plan->model, plan->players, ids, n, k) : lineup_assign(plan->model, plan->players, ids, n, k, NULL);
    return  plan->funds->G / 2 + (war - plan->funds->lgwar) * plan->funds->G / plan->model->games;
}
static double projected_wins(const PlanView *plan,const uint8_t *sel,int k) { Picks p; picks_of(plan,sel,&p); return wins_of(plan,&p,k); }

// Approximate October upside, not an OOTP probability. Use the league's
// playoff line as opponent strength and neutral best-of-5, 7, 7 series.
double plan_title_chance(const Ctx *f,double wins) {
    if (!(f->G>0 && f->line>0 && f->line<f->G) || !isfinite(wins)) return 0;
    double w=fmin(.95,fmax(.05,wins/f->G));
    double enter=ncdf((wins-f->line)/sqrt(f->G*w*(1-w)));
    return enter*october_series(f->G,f->line,wins);
}

static double rich_of(const Ctx *f) { return f->field.rich>0 ? f->field.rich : club_field(NULL,0,NULL,0,0,0,0).rich; }

// Compare external and returning free agents against the same controlled roster. A redundant
// signing cannot earn another bonus for wins already supplied by a teammate.
static double market_bonus(const Ctx *f,int k,double before,double after,double room,double durable) {
    if (!(after>before && f->budget>0 && room>0)) return 0;
    double flexibility=fmin(1,room/(rich_of(f)*f->budget));
    double gain=plan_title_chance(f,after)-plan_title_chance(f,before);
    // One point of title probability is worth up to half a win. Cap the
    // premium at 50% of the incremental wins, even in a short season.
    double chance=ncdf((after-f->line)/sqrt(.25*f->G));
    double urgency=chance*club_unit(f->wk[k]);
    double investment=investment_rate(room,durable,f->dpw,urgency);
    double window=roster_window(f->G,before,after,k,room,f->dpw,chance);
    // A deep rebuilding roster deficit can coexist with unspent cash.
    // Value immediate help only up to .500 and only if future budgets fit.
    double deficit=fmax(0,fmin(after,.5*f->G)-before);
    if (!k && f->dpw>0)
        window+=.25*deficit*club_unit(durable/(8*f->dpw))*flexibility;
    return flexibility*fmin(.5*(after-before),50*fmax(0,gain))+investment*(after-before)+window;
}

// A club already past the league's places may still do nothing: only a season the plan adds a foreigner to is checked.
static bool seats(const PlanView *plan, const Picks *p) {
    const int *most = plan->funds->foreigners;
    if (!most[0] && !most[1] && !most[2]) return true;
    int come[MAXI], comes = 0; for (int j = 0; j < p->n; j++) if (plan->players[plan->items[p->at[j]].u].foreign) come[comes++] = p->at[j];
    if (!comes) return true;
    for (int k = 0; k < HY; k++) {
        int n[3] = { 0 }; bool adds[3] = { false };
        if (plan->cache && lineup_ready(plan->cache, plan->model, plan->players, plan->count)) memcpy(n, plan->cache->stay[k].foreign, sizeof n);
        else for (int u = 0; u < plan->count; u++) { const Cand *c = &plan->players[u]; if (c->foreign && c->stay > k) { n[0]++; n[c->pitcher ? 1 : 2]++; } }
        for (int j = 0; j < comes; j++) {
            const Item *it = &plan->items[come[j]]; const Cand *c = &plan->players[it->u]; if (it->stay <= k || k < it->from || c->stay > k) continue;
            int kind = c->pitcher ? 1 : 2; n[0]++; n[kind]++; adds[0] = adds[kind] = true;
        }
        for (int j = 0; j < 3; j++) if (adds[j] && most[j] && n[j] > (most[j] < 0 ? 0 : most[j])) return false;
    }
    return true;
}
bool plan_seats(const PlanView *plan, const uint8_t *sel) { Picks p; picks_of(plan, sel, &p); return seats(plan, &p); }

double plan_evaluate(const PlanView *plan, const uint8_t *sel, double wins[HY], long long cost_out[HY]) {
    Picks all,controlled,without_renewals; picks_of(plan,sel,&all); controlled.n=without_renewals.n=0;
    long long market[HY]={0};
    bool renewal=false;
    long long cost[HY] = { 0 }; double s = 0, variance = 0;
    for (int q = 0; q < all.n; q++) {
        int i=all.at[q];
        for (int k = 0; k < HY; k++) cost[k] += plan->items[i].cost[k];
        int type=plan->items[i].type;
        if (type==IT_SIGN || type==IT_RESIGN) {
            for (int k=0;k<HY;k++) market[k]+=plan->items[i].cost[k];
        } else controlled.at[controlled.n++]=i;
        if (type==IT_RESIGN) renewal=true;
        else without_renewals.at[without_renewals.n++]=i;
        s += plan->items[i].beyond_value - plan->items[i].beyond_cost;
        // Same player's seasons are correlated. Existing roster risk cancels
        // against the no-deal baseline, only newly acquired seasons enter.
        if (plan->funds->measured) {
            double exposure=0;
            for (int k=plan->items[i].from;k<plan->items[i].stay && k<HY;k++) exposure+=plan->funds->risk_sd[plan->items[i].u][k];
            variance+=exposure*exposure;
        }
    }
    if (cost_out) memcpy(cost_out, cost, sizeof cost);
    // one man takes one place: a foreigner may be wanted for each of mine
    uint64_t taken[LINEUP_WORDS]={0};
    for (int q=0;q<all.n;q++) if (plan->items[all.at[q]].type==IT_SIGN) {
        int u=plan->items[all.at[q]].u; if (taken[u/64]>>(u%64)&1) return -INFINITY;
        taken[u/64]|=UINT64_C(1)<<(u%64);
    }
    if (!seats(plan, &all)) return -INFINITY;
    // a club already past its budget may still do nothing: only money a plan adds is checked
    int used = 0;
    for (int q = 0; q < all.n; q++) { const Item *it = &plan->items[all.at[q]]; if (it->from == 0 && it->stay > 0 && !plan->players[it->u].stay) used++; }
    if (used && used > plan->funds->slots) return -INFINITY;
    for (int k = 0; k < HY; k++)
        if (!plan_fits(plan->funds->budget, plan->funds->reserve, plan->funds->committed[k], cost[k])) return -INFINITY;
    // the game checks each offer's salary against the room left in the current budget
    long long on = offers(plan, &all);
    if (on > 0 && on > plan->funds->room0) return -INFINITY;
    const Ctx *f=plan->funds;
    double room[HY],durable=f->room0-offers(plan,&controlled);
    for (int k=0;k<HY;k++) {
        room[k]=f->budget-f->reserve-f->committed[k]-(cost[k]-market[k]);
        if (k==0) room[k]=fmin(room[k],durable);
        if (k<3) durable=fmin(durable,room[k]);
    }
    for (int k = 0; k < HY; k++) {
        double w=wins_of(plan,&all,k);
        if (wins) wins[k] = w;
        double bonus=0;
        if (market[k]>0 && f->line>0) {
            double before=wins_of(plan,&controlled,k);
            bonus=market_bonus(f,k,before,w,room[k],durable);
            // Replacing a core player on the open market is uncertain.
            // Credit only irreplaceable wins, never merely a familiar name.
            if (renewal && k<3 && w>before) {
                double lost=w-wins_of(plan,&without_renewals,k);
                bonus+=continuity_credit(lost,w-before,k,room[k],f->dpw);
            }
        }
        s += season_value(w - plan->funds->G / 2 + bonus, plan->funds->dpw, plan->funds->wk[k], cost[k], k);
        if (plan->funds->tax_rate > 0) { double over = plan->funds->committed[k] + cost[k] - plan->funds->tax_line; if (over > 0) s -= plan->funds->tax_rate * over; }
    }
    if (variance>0) {
        // Integral of max(0,-gain) over the bottom decile of a normal forecast.
        double sd=sqrt(variance), delta=s-plan->funds->baseline, z=fmin(-1.281551565545,-delta/sd);
        s -= plan->funds->downside * fmax(0,sd*npdf(z)-delta*ncdf(z))/.10;
    }
    return s;
}

typedef struct { uint8_t sel[MAXI]; double score; } State;
static bool group_used(const PlanView *plan, const uint8_t *sel, int g) { for (int i = 0; i < plan->options; i++) if (sel[i] && plan->items[i].group == g) return true; return false; }
static int cmp_state(const PlanView *plan, const void *a, const void *b) {
    const State *x=a, *y=b;
    if (x->score != y->score) return x->score > y->score ? -1 : 1;
    long long dx=0, dy=0;
    int moves=0;
    for (int i=0;i<plan->options;i++) if (x->sel[i] != y->sel[i]) {
        for (int k=0;k<HY;k++) { dx+=x->sel[i]*plan->items[i].cost[k]; dy+=y->sel[i]*plan->items[i].cost[k]; }
        moves += (x->sel[i]-y->sel[i]) * (plan->items[i].type == IT_SIGN);
    }
    return dx != dy ? (dx < dy ? -1 : 1) : moves ? moves : memcmp(x->sel,y->sel,plan->options);
}

// Keep only the best distinct states. Equal selections have the same
// score and tie-breaks, so a binary search also locates duplicates.
static void retain_state(const PlanView *plan,State *next,int *count,const State *candidate) {
    if (*count==BEAM && cmp_state(plan,candidate,&next[BEAM-1])>=0) return;
    int lo=0,hi=*count;
    while (lo<hi) {
        int mid=(lo+hi)/2;
        int cmp=cmp_state(plan,candidate,&next[mid]);
        if (!cmp) return;
        if (cmp<0) hi=mid;
        else lo=mid+1;
    }
    if (*count<BEAM) (*count)++;
    memmove(next+lo+1,next+lo,(*count-lo-1)*sizeof *next);
    next[lo]=*candidate;
}

// Drop or swap a decision while it improves.
static void descend(const PlanView *plan, State *best, int excluded) {
    for (int pass = 0; pass < 6; pass++) {
        bool improved = false;
        for (int i = 0; i < plan->options && !improved; i++) {
            if (!best->sel[i]) continue;
            State t = *best; t.sel[i] = 0; t.score = plan_evaluate(plan, t.sel, NULL, NULL);
            if (t.score > best->score + 1) { *best = t; improved = true; break; }
            for (int j = 0; j < plan->options; j++) {
                if (plan->items[j].group == excluded || t.sel[j] || j == i || group_used(plan, t.sel, plan->items[j].group)) continue;
                State w = t; w.sel[j] = 1; w.score = plan_evaluate(plan, w.sel, NULL, NULL);
                if (w.score > best->score + 1) { *best = w; improved = true; break; }
            }
        }
        if (!improved) break;
    }
}

bool plan_optimize(const PlanView *plan, uint8_t *best_sel, double *best_score, int excluded) {
    State beam[BEAM]={0},next[BEAM];
    int nb=1;
    beam[0].score=plan_evaluate(plan,beam[0].sel,NULL,NULL);
    State best = beam[0];
    for (int depth = 0; depth < plan->options && nb > 0; depth++) {
        int nn = 0;
        for (int b = 0; b < nb; b++) {
            bool occupied[MAXI]={0};
            for (int j=0;j<plan->options;j++) if (beam[b].sel[j]) occupied[plan->items[j].group]=true;
            retain_state(plan,next,&nn,&beam[b]);   // keeping a state as is lets the beam stop growing
            for (int i = 0; i < plan->options; i++) {
                if (plan->items[i].group == excluded || beam[b].sel[i] || occupied[plan->items[i].group]) continue;
                State t = beam[b]; t.sel[i] = 1;
                t.score = plan_evaluate(plan, t.sel, NULL, NULL);
                if (!isfinite(t.score)) continue;
                retain_state(plan,next,&nn,&t);
            }
        }
        memcpy(beam,next,nn*sizeof *beam);
        nb=nn;
        if (nb && beam[0].score > best.score + 1) best = beam[0];
        else break;
    }
    descend(plan, &best, excluded);
    memcpy(best_sel, best.sel, MAXI); *best_score = best.score;
    return true;
}

PlanJob *plan_copy(const PlanView *s) {
    if (!s || !s->model || !s->funds || !s->players || !s->items ||
        s->count<1 || s->count>MAXU || s->options<0 || s->options>MAXI) return NULL;
    for (int i=0;i<s->options;i++) {
        const Item *item=s->items+i;
        if ((unsigned)item->group>=MAXI || (unsigned)item->u>=(unsigned)s->count || item->from<0) return NULL;
    }
    PlanJob *j=calloc(1,sizeof *j);
    if (!j) return NULL;
    memcpy(j->players,s->players,s->count*sizeof(Cand));
    for (int i=0;i<s->count;i++) j->players[i].p=NULL;
    memcpy(j->items,s->items,s->options*sizeof(Item));
    j->model=*s->model;
    j->funds=*s->funds;
    j->view=(PlanView){j->players,s->count,j->items,s->options,&j->funds,&j->model,&j->cache};
    return j;
}

// All competing contracts stay funded when bidding for this player.
static int plan_ceiling(PlanJob *j,int i,double alternative) {
    Item original=j->items[i];
    int limit=400000000, unit=j->funds.step ? j->funds.step : 50000;
    // A raised structured bid can change vesting or yearly splits. Never
    // authorize a higher price for it without re-reading the new terms.
    if (original.st || original.aav>=limit) return original.aav;
    int low=0, high=(limit-original.aav)/unit;
    while (low<high) {
        int mid=low+(high-low+1)/2;
        j->items[i]=original;
        int delta=mid*unit;
        j->items[i].aav+=delta;
        int years=original.type==IT_TENDER ? 1 : original.years;
        for (int k=0;k<years;k++) {
            if (k<HY) j->items[i].cost[k]+=delta;
            else j->items[i].beyond_cost+=delta;
        }
        if (plan_evaluate(&j->view,j->selected,NULL,NULL)>alternative+1) low=mid;
        else high=mid-1;
    }
    j->items[i]=original;
    return original.aav+low*unit;
}

// Estimate the lineup loss if this offer fails and no substitute signs.
// The independently optimized alternative still sets the hard ceiling.
static double bid_priority(const PlanJob *j,int index) {
    const Ctx *f=&j->funds;
    if (!(f->G>0 && f->line>0 && f->line<f->G)) return 0;
    uint8_t missing[MAXI];
    memcpy(missing,j->selected,sizeof missing);
    missing[index]=0;
    double priority=0,weights=0;
    // Discount later years. Two lost wins count as a full regular,
    // with half the priority retained for clubs above the playoff line.
    for (int k=0;k<j->items[index].years && k<3;k++) {
        double wins=projected_wins(&j->view,missing,k);
        if (!isfinite(wins)) return 0;
        double weight=1.0/(k+1);
        double need=club_unit((f->line-wins)/(.1*f->G));
        double impact=club_unit((j->best.wins[k]-wins)/2);
        // Respect the chosen development window. For a rebuilding club
        // a rental cannot consume a premium intended for later seasons.
        double timing=f->wk[0]<1 ? club_unit(f->wk[k]) : 1;
        priority+=weight*(.5+.5*need)*impact*timing;
        weights+=weight;
    }
    return weights>0 ? priority/weights : 0;
}

int plan_competing_bid(const PlanJob *j,int index,double marginal,int ceiling) {
    const Item *it=&j->items[index];
    if (it->st || it->later || it->topt || it->years<1 || it->years>HY || it->aav<=0 || !j->selected[index] ||
        (it->type!=IT_SIGN && it->type!=IT_RESIGN) || ceiling<=it->aav) return it->aav;
    const Ctx *f=&j->funds; int unit=f->step ? f->step : 50000;
    double room=f->room0-plan_offers(&j->view,j->selected);
    double share=room;
    for (int k=0;k<it->years;k++) {
        double simultaneous=0;
        for (int b=0;b<j->view.options;b++) if (j->selected[b] &&
             (j->items[b].type==IT_SIGN || j->items[b].type==IT_RESIGN))
            simultaneous+=fmax(0,j->items[b].cost[k]);
        double left=f->budget-f->reserve-f->committed[k]-j->best.cost[k];
        if (!k) left=fmin(left,room);
        share=fmin(share,left*it->aav/fmax(it->aav,simultaneous));
    }
    double step=bid_step(it->aav,it->years,marginal,share,f->budget,room,f->dpw,f->tax_rate,rich_of(f));
    if (share>0 && marginal>0) {
        double range=ceiling-it->aav;
        step=fmax(step,fmin(share,range*.85*bid_priority(j,index)));
    }
    return (int)fmin(ceiling,it->aav+floor(step/unit)*unit);
}

static bool summed(const PlanView *view,const uint8_t *sel,PlanResult *result) {
    result->score=plan_evaluate(view,sel,result->wins,result->cost);
    return isfinite(result->score);
}
static bool summarize(PlanJob *j,const uint8_t *sel,PlanResult *result) { return summed(&j->view,sel,result); }

// The best plan without each man chosen: searches of their own over the same men, so they run side by side, each with its own memo.
static bool plan_without(PlanJob *j) {
    int groups[MAXI],n=0;
    for (int i=0;i<j->view.options;i++) if (j->selected[i]) groups[n++]=j->items[i].group;
    const int *group=groups; int *lost=calloc(1,sizeof *lost); if (!lost) return false;
    dispatch_apply((size_t)n,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^(size_t at) {
        int g=group[at]; double score; LineupMemo *memo=malloc(sizeof *memo);
        if (memo) memcpy(memo,&j->cache,sizeof *memo);
        PlanView view=j->view; view.cache=memo;
        if (!memo || !plan_optimize(&view,j->without[g],&score,g) || !summed(&view,j->without[g],&j->alternative[g])) __atomic_store_n(lost,1,__ATOMIC_RELAXED);
        free(memo);
    });
    bool ok=!*lost; free(lost); return ok;
}

bool plan_solve(PlanJob *j) {
    double score;
    uint8_t empty[MAXI]={0};
    if (!j || !plan_shortlist(j) || !plan_optimize(&j->view,j->selected,&score,-1)) return false;
    memcpy(j->no_fa,j->selected,MAXI);
    for (int i=0;i<j->view.options;i++) if (j->items[i].type==IT_SIGN) j->no_fa[i]=0;
    if (!summarize(j,j->selected,&j->best) || !summarize(j,empty,&j->baseline) ||
        !summarize(j,j->no_fa,&j->internal)) return false;
    if (!plan_without(j)) return false;
    for (int i=0;i<j->view.options;i++) if (j->selected[i]) j->ceiling[i]=plan_ceiling(j,i,j->alternative[j->items[i].group].score);
    // Hold other contracts fixed. Even unaffordable offers need a
    // first-year win projection for the explanation shown to the user.
    for (int i=0;i<j->view.options;i++) {
        uint8_t trial[MAXI];
        memcpy(trial,j->selected,sizeof trial);
        for (int k=0;k<j->view.options;k++)
            if (j->items[k].group==j->items[i].group) trial[k]=0;
        trial[i]=1;
        if (!summarize(j,trial,&j->terms[i]))
            j->terms[i].wins[0]=projected_wins(&j->view,trial,0);
    }
    plan_lineups(j);
    return true;
}
