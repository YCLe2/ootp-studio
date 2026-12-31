#include "../src/roster/strategy.h"
#include <stdio.h>
#include <string.h>
#include <assert.h>
int main(void) {
    TeamPlan a={0},b={0};
    StrategyInput x={.hitters=9,.outfielders=3,.nb=3,.np=8,.rested=8,
        .bspd=50,.bbat=50,.lmin_spd=50,.worst=50,.penq=50,.rotq=50,.rotstm=50,
        .ctl=50,.carm=50,.ifd=50,.dh=true,.steal=65,.running=65,.speed=65,
        .contact=65,.power=40,.outfield=65};
    strategy_compute(&a,x);
    x.steal=x.running=x.speed=x.contact=x.outfield=35;
    x.power=65; x.rested=2;
    strategy_compute(&b,x);
    for(int i=0;i<TS_INN;i++) for(int j=0;j<TS_SCORE;j++) for(int k=0;k<TS_COUNT;k++) {
        assert(a.grid[i][j][k]<=10 && b.grid[i][j][k]<=10);
        assert(a.why[k][0] && b.why[k][0]);
        if(k==T_PH_P || k==T_IF_SHIFT || k==T_OF_SHIFT)
            assert(a.grid[i][j][k]==5 && b.grid[i][j][k]==5);
    }
    assert(a.grid[2][2][T_STEAL]>b.grid[2][2][T_STEAL]);
    assert(a.grid[2][2][T_SAC]>b.grid[2][2][T_SAC]);
    assert(a.grid[2][2][T_HOOK_SP]>b.grid[2][2][T_HOOK_SP]);
    assert(!strategy_check());
    puts("PASS strategy 20 settings x 15 situations, DH and rested bullpen");
}
