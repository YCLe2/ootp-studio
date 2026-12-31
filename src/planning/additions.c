#include "additions.h"
#include <stdlib.h>

enum { WIDTH=64 };
static bool duplicate(const ContractSet *set,const AdditionPlan *p,const Addition *a,int id) {
    for (int i=0;i<set->signed_count;i++) if (set->signed_ids[i]==id) return true;
    for (int i=0;i<p->count;i++) if (a[p->picks[i]].id==id) return true;
    return false;
}
static void retain(AdditionPlan *beam,int *count,AdditionPlan p) {
    int lo=0,hi=*count;
    while (lo<hi) {
        int mid=(lo+hi)/2;
        if (beam[mid].value>=p.value) lo=mid+1;
        else hi=mid;
    }
    if (lo==WIDTH) return;
    if (*count<WIDTH) (*count)++;
    for (int j=*count-1;j>lo;j--) beam[j]=beam[j-1];
    beam[lo]=p;
}
bool additions_solve(const ContractSet *sets,int ns,const Addition *a,int n,AdditionPlan *out) {
    return additions_joint(sets,ns,a,n,NULL,out);
}

static bool solve_except(const ContractSet *sets,int ns,const Addition *a,int n,
                         const AdditionRoster *roster,int excluded,AdditionPlan *out) {
    if (!sets || !out || ns<=0 || ns>CONTRACT_SETS || n<0 || (n && !a)) return false;
    int ids[JOINT_ACTIVE+ADD_POSITIONS];
    double base=0, cost[JOINT_ACTIVE];
    if (roster) {
        if (n!=roster->count || n>JOINT_CANDIDATES || roster->active<1 ||
            roster->active>JOINT_ACTIVE || !(roster->price>0) ||
            !(roster->fraction>0 && roster->fraction<=1)) return false;
        for (int i=0;i<roster->active;i++) ids[i]=i;
        base=lineup_assign(&roster->model,roster->players,ids,roster->active,0,NULL);
        if (!isfinite(base)) return false;
        if (roster->enforce_active) active_costs(roster,cost);
    }
    // Build once for all contract sets. Reverse insertion keeps the
    // original order for tied candidates. Preserve unbounded solo solves.
    int first[13],link[JOINT_CANDIDATES];
    for (int pos=2;pos<=12;pos++) first[pos]=-1;
    if (n<=JOINT_CANDIDATES) for (int i=n-1;i>=0;i--) {
        int pos=a[i].position;
        if (pos<2 || pos>12 || a[i].ask<0 || a[i].id<=0 || a[i].id==excluded ||
            !isfinite(a[i].value) || a[i].value<=0) continue;
        link[i]=first[pos]; first[pos]=i;
    }
    AdditionPlan best={.value=-INFINITY};
    for (int s=0;s<ns;s++) {
        const ContractSet *set=&sets[s];
        if (!isfinite(set->delta) || set->signed_count<0 || set->signed_count>CONTRACT_IDS) continue;
        if (excluded>0 && duplicate(set,&(AdditionPlan){0},a,excluded)) continue;
        AdditionPlan states[2][WIDTH];
        states[0][0]=(AdditionPlan){.contract=s,.room=set->room,.value=set->delta};
        int count=1,read=0;
        for (int pos=2;pos<=12;pos++) {
            if (n<=JOINT_CANDIDATES && first[pos]<0) continue;
            AdditionPlan *next=states[1-read];
            int used=0;
            for (int j=0;j<count;j++) {
                AdditionPlan prev=states[read][j];
                retain(next,&used,prev);
                for (int i=n<=JOINT_CANDIDATES ? first[pos] : 0;i>=0 && i<n;
                     i=n<=JOINT_CANDIDATES ? link[i] : i+1) {
                    const Addition *x=&a[i];
                    if (x->ask<0 || x->position!=pos || x->id<=0 || x->id==excluded || !isfinite(x->value) || x->value<=0 ||
                        !addition_fits(&prev.room,x->due,x->pay,x->slot) ||
                        duplicate(set,&prev,a,x->id)) continue;
                    AdditionPlan p=prev;
                    p.room.cash-=x->due;
                    for (int k=0;k<5;k++) p.room.remaining[k]-=x->pay[k];
                    if (x->slot) { p.room.open_now--; p.room.open_plan--; }
                    p.value+=x->value;
                    p.picks[p.count++]=i;
                    if (roster && roster->enforce_active && !active_make_room(roster,cost,&p)) continue;
                    retain(next,&used,p);
                }
            }
            read=1-read; count=used;
        }
        // Reassign playing time jointly on the finalists. Always retain the
        // no-move option even when the beam is full of positive solo gains.
        if (set->delta>best.value)
            best=(AdditionPlan){.value=set->delta,.room=set->room,.contract=s};
        for (int j=0;j<(roster ? count : 1);j++) {
            AdditionPlan p=states[read][j];
            if (roster && p.count) {
                double due=0;
                for (int k=0;k<p.count;k++) {
                    ids[roster->active+k]=roster->active+p.picks[k];
                    due+=a[p.picks[k]].due+a[p.picks[k]].give;
                }
                double war=lineup_assign(&roster->model,roster->players,ids,roster->active+p.count,0,NULL);
                if (p.drops) {
                    double after=active_after(roster,&p);
                    p.lost_war=(war-after)*roster->fraction;
                    war=after;
                }
                p.team_war=(war-base)*roster->fraction;
                p.value=set->delta+p.team_war*roster->price-due;
            }
            if (p.value>best.value || (p.value==best.value && p.count<best.count)) best=p;
        }
    }
    if (!isfinite(best.value)) return false;
    *out=best;
    return true;
}

bool additions_joint(const ContractSet *sets,int ns,const Addition *a,int n,
                     const AdditionRoster *roster,AdditionPlan *out) {
    return solve_except(sets,ns,a,n,roster,0,out);
}

// Exclude the player across all acquisition routes and re-solve with the
// same budget and joint lineup model. This is a value ceiling, not a bid.
double additions_ceiling(const ContractSet *sets,int ns,const Addition *a,int n,
                         const AdditionRoster *roster,const AdditionPlan *plan,int index) {
    if (!a || !plan || index<0 || index>=plan->count || index>=ADD_POSITIONS ||
        plan->picks[index]<0 || plan->picks[index]>=n) return NAN;
    AdditionPlan alternative;
    if (!solve_except(sets,ns,a,n,roster,a[plan->picks[index]].id,&alternative)) return NAN;
    return fmax(0,plan->value-alternative.value);
}
