#include "packages.h"

// Retain compatible pairs from the former top four, then fill the
// remaining evaluation budget from the entire market. Standalone scores
// order the search only. Each selected pair needs a full joint valuation.
int package_shortlist(const Packages *market,const double scores[PACKAGE_LIMIT],
                      PackagePair out[PAIR_LIMIT],int *eligible) {
    *eligible=0;
    if ((unsigned)market->count>PACKAGE_LIMIT) return 0;
    int order[PACKAGE_LIMIT],n=0;
    for (int i=0;i<market->count;i++) {
        if (!isfinite(scores[i])) continue;
        int j=n++;
        while (j && scores[order[j-1]]<scores[i]) { order[j]=order[j-1]; j--; }
        order[j]=i;
    }
    int count=0;
    Package scratch;
    for (int pass=0;pass<2;pass++) {
        int fixed=count;
        for (int i=0;i<n;i++) for (int j=i+1;j<n;j++) {
            if ((j>=4)!=pass) continue;
            int l=order[i],r=order[j];
            if (!package_pair(&market->items[l],&market->items[r],&scratch)) continue;
            (*eligible)++;
            double score=scores[l]+scores[r];
            int at=count;
            while (at>fixed && out[at-1].score<score) at--;
            if (at>=PAIR_LIMIT) continue;
            if (count<PAIR_LIMIT) count++;
            for (int k=count-1;k>at;k--) out[k]=out[k-1];
            out[at]=(PackagePair){l,r,score};
        }
    }
    return count;
}

// A final portfolio can look affordable even though neither offer can
// close first with that FA plan. Keep only executable starting points.
unsigned package_order(ContractSet *sets,int count,unsigned left,unsigned right) {
    _Static_assert(CONTRACT_SETS<32,"contract masks require wider storage");
    if (!sets || count<1 || count>CONTRACT_SETS) return 0;
    unsigned possible=0;
    for (int i=0;i<count;i++) {
        unsigned bit=1u<<i;
        if (!((left|right)&bit)) sets[i].delta=-INFINITY;
        if (isfinite(sets[i].delta)) possible|=bit;
    }
    return possible;
}
