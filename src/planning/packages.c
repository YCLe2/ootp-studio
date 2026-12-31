#include "packages.h"
#include <stdlib.h>
#include <string.h>

static bool has(const int *ids,int n,int id) {
    for (int i=0;i<n;i++) if (ids[i]==id) return true;
    return false;
}
static bool involved(const TradeAssets *a,int id) {
    return has(a->in_ids,a->nin,id) || has(a->out_ids,a->nout,id);
}

bool package_plan(const Package *p,const TradeEval *e,const ContractSet *sets,int ns,
                  const Addition *rows,int nf,const AdditionRoster *r,PackagePlan *out) {
    if (!p || !sets || !rows || !r || !out || ns<1 || ns>CONTRACT_SETS ||
        nf<0 || nf>r->count || r->count>JOINT_CANDIDATES || r->active<1 ||
        r->active>JOINT_ACTIVE || !r->enforce_active || package_status(p,e)!=PACKAGE_ESTIMATE ||
        e->ntc_out || e->r40[2]<=0 || !(e->season_share>0 && e->season_share<=1)) return false;
    const TradeAssets *a=&p->assets;
    if (a->nin<1 || a->nin>10 || a->nout<0 || a->nout>10) return false;
    PackagePlan result={.package_id=p->id};
    int incoming[10],origin[JOINT_ACTIVE],n=0;
    long long pay[HY]={0};
    for (int i=0;i<a->nout;i++)
        if (a->out_ids[i]<=0 || has(a->out_ids,i,a->out_ids[i])) return false;
    for (int i=0;i<a->nin;i++) {
        int id=a->in_ids[i],j=nf;
        if (id<=0 || has(a->in_ids,i,id) || has(a->out_ids,a->nout,id)) return false;
        while (j<r->count && rows[j].id!=id) j++;
        if (j==r->count || r->players[r->active+j].id!=id || rows[j].pay[4]<0) return false;
        incoming[i]=j;
        // The trade projection ends one year before the FA plan. Reserve
        // the last guaranteed year without assuming any salary relief.
        pay[4]+=rows[j].pay[4];
    }
    for (int k=0;k<HY;k++) {
        double delta=e->pay[1][k]-e->pay[0][k];
        if (!isfinite(delta) || fabs(delta)>1e11) return false;
        if (k) pay[k-1]=(long long)ceil(fmax(0,delta));
    }
    // Do not use projected savings to finance another deal.
    long long due=(long long)ceil(fmax(0,(e->pay[1][0]-e->pay[0][0])*e->season_share+
                                           a->cash_out-a->cash_in));
    // The trade engine carries over existing 40-man status. Our plan
    // additionally promotes every incoming player to the active roster.
    int slots=e->r40[1]-e->r40[0]+p->need_registration;
    if (e->r40[1]+p->need_registration>e->r40[2]) return false;
    AdditionRoster *post=calloc(1,sizeof *post);
    Addition *farm=calloc(nf+1,sizeof *farm);
    ContractSet *plans=malloc(ns*sizeof *plans);
    bool ok=false;
    if (!post || !farm || !plans) goto done;
    post->model=r->model; post->fraction=r->fraction; post->price=r->price;
    post->enforce_active=true; post->vacancies=r->vacancies;
    for (int i=0;i<r->active;i++) {
        int id=r->players[i].id;
        if (has(a->in_ids,a->nin,id)) goto done;
        if (has(a->out_ids,a->nout,id)) { post->vacancies++; continue; }
        origin[n]=i; post->players[n]=r->players[i]; post->can_option[n++]=r->can_option[i];
    }
    double loss=0;
    for (int i=0;i<a->nin;i++) {
        Cand player=r->players[r->active+incoming[i]];
        int at=n;
        if (post->vacancies>0) {
            if (n>=JOINT_ACTIVE) goto done;
            post->vacancies--; n++;
        } else {
            post->active=n;
            post->players[n]=player;
            double cost[JOINT_ACTIVE];
            active_costs(post,cost);
            AdditionPlan one={.count=1};
            if (!active_make_room(post,cost,&one)) goto done;
            at=one.down[0];
            result.original[result.ndrops++]=origin[at];
            double after=active_after(post,&one);
            one.drops=0;
            loss+=fmax(0,active_after(post,&one)-after)*r->fraction;
        }
        post->players[at]=player; post->can_option[at]=false; origin[at]=-1;
    }
    post->active=n; post->count=nf;
    memcpy(post->players+n,r->players+r->active,nf*sizeof(Cand));
    memcpy(farm,rows,nf*sizeof *farm);
    for (int i=0;i<nf;i++) if (involved(a,farm[i].id)) farm[i].id=0;
    memcpy(plans,sets,ns*sizeof *plans);
    for (int i=0;i<ns;i++) {
        ContractSet *s=&plans[i];
        if (s->signed_count<0 || s->signed_count>CONTRACT_IDS) goto done;
        for (int j=0;j<s->signed_count;j++) if (involved(a,s->signed_ids[j])) s->delta=-INFINITY;
        AdditionRoom *room=&s->room;
        if ((due && due>room->cash) || slots>room->open_now ||
            (slots>0 && slots>room->open_plan)) s->delta=-INFINITY;
        room->cash-=due; room->open_now-=slots;
        if (slots>0) room->open_plan-=slots;
        for (int k=0;k<HY;k++) {
            if (pay[k] && pay[k]>room->remaining[k]) s->delta=-INFINITY;
            room->remaining[k]-=pay[k];
        }
        s->delta+=e->gain-loss*r->price;
        if (isfinite(s->delta)) result.feasible|=1u<<i;
    }
    if (!additions_joint(plans,ns,farm,nf,post,&result.plan)) goto done;
    for (int i=0;i<result.plan.drops;i++)
        result.original[result.ndrops++]=origin[result.plan.down[i]];
    *out=result;
    ok=true;
done:
    free(post); free(farm); free(plans);
    return ok;
}

// Combine terms, never the two standalone gains. The game-backed evaluator
// must price both transactions against one roster and one payroll.
bool package_pair(const Package *left,const Package *right,Package *joined) {
    if (!left || !right || !joined || left->international || right->international ||
        left->id==right->id) return false;
    Package pair={.id=left->id,.need_registration=left->need_registration+right->need_registration};
    TradeAssets *out=&pair.assets;
    out->stance=-1; out->reopt_s=-1;
    out->partner=left->assets.partner==right->assets.partner ? left->assets.partner : 0;
    for (int side=0;side<2;side++) {
        const TradeAssets *src=side ? &right->assets : &left->assets;
        if (src->nin<1 || src->nin>10 || (unsigned)src->nout>10 ||
            (unsigned)src->npin>5 || (unsigned)src->npout>5 ||
            out->nin+src->nin>10 || out->nout+src->nout>10 ||
            src->cash_in<0 || src->cash_out<0 || src->cash_in>500000000 ||
            src->cash_out>500000000) return false;
        out->cash_in+=src->cash_in; out->cash_out+=src->cash_out;
        out->seed=out->seed*16777619u ^ src->seed;
        for (int i=0;i<src->nin+src->nout;i++) {
            bool in=i<src->nin;
            int id=in ? src->in_ids[i] : src->out_ids[i-src->nin];
            if (id<=0 || involved(out,id)) return false;
            if (in) {
                out->in_ids[out->nin]=id;
                out->in_keep[out->nin++]=src->in_keep[i];
            } else {
                out->out_ids[out->nout]=id;
                out->out_keep[out->nout++]=src->out_keep[i-src->nin];
            }
        }
        for (int i=0;i<src->npin+src->npout;i++) {
            bool in=i<src->npin;
            TradePick pick=in ? src->pin[i] : src->pout[i-src->npin];
            if (pick.team<=0 || pick.round<=0) return false;
            for (int j=0;j<out->npin+out->npout;j++) {
                TradePick used=j<out->npin ? out->pin[j] : out->pout[j-out->npin];
                if (pick.team==used.team && pick.round==used.round) return false;
            }
            if (in) out->pin[out->npin++]=pick;
            else out->pout[out->npout++]=pick;
        }
    }
    *joined=pair;
    return true;
}
