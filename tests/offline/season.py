"""Six-season offline comparison. No live game calls. Rebuild from an MLB CSV export."""
import bisect,csv,ctypes as ct,sys,random,statistics as st,math,json
from pathlib import Path
from collections import defaultdict,Counter
seed_offset=int(sys.argv[sys.argv.index('--seed-offset')+1]) if '--seed-offset' in sys.argv[4:] else 0
def load_engine(path):
    engine=ct.CDLL(path)
    engine.war.restype=engine.gap.restype=ct.c_double
    return engine
lib=load_engine(sys.argv[1])
competitive='--competitive' in sys.argv[4:]
gap=lib.late_gap if competitive and hasattr(lib,'late_gap') else lib.gap
gap.restype=ct.c_double
succession=competitive and hasattr(lib,'succession')
expanded=competitive and (succession or '--expanded-market' in sys.argv[4:])
if succession:lib.succession.restype=ct.c_double
if hasattr(lib,'late_cash'):lib.late_cash.restype=ct.c_double
carry={}
control_market='--control-year' in sys.argv[4:]
if control_market:assert expanded
absent={}
# Optional paired experiments change only the tracked clubs' FA decisions.
engine=lib
opponents=load_engine(sys.argv[sys.argv.index('--opponents')+1]) if '--opponents' in sys.argv[4:] else engine
root=Path(sys.argv[2])
def data(name):
    with (root/(name+'.csv')).open(encoding='latin1') as f:
        yield from csv.DictReader(f)
def table(name,ids=None):
    return {int(r['player_id']):r for r in data('players'+name) if ids is None or int(r['player_id']) in ids}
def vec(*x):return (ct.c_double*len(x))(*x)
teams={int(r['team_id']):r for r in data('teams') if r['league_id']=='203' and r['level']=='1' and int(r['team_id'])<=30}
assert len(teams)==30 and teams[15]["abbr"]=="LAD" and teams[27]["abbr"]=="TB"
fin={int(r['team_id']):r for r in data('team_financials') if int(r['team_id']) in teams}
tax=1.4*st.mean(float(t['player_payroll']) for t in fin.values())/1e6
budget={i:(float(fin[i]['player_payroll'])+float(fin[i]['cash_trades_available']))/1e6 for i in teams}
average=st.mean(budget.values())
middle=min(teams,key=lambda t:(abs(budget[t]-average),t))
by_abbr={r['abbr']:i for i,r in teams.items()}
clubs=tuple(by_abbr[x] for x in ('LAD','SD','COL')) if '--rockies' in sys.argv[4:] else (15,27,middle)
print(average,[(teams[t]['abbr'],budget[t]) for t in clubs],flush=True)
v={int(r['player_id']):r for r in data('players_value') if int(r['oa'])>=20 and (int(r['team_id']) in teams or int(r['pot'])>=45)}
a={int(r['player_id']):r for r in data('players') if int(r['player_id']) in v and r['retired']=='0'}
d=table('_roster_status',a)
pitch=table('_pitching',a)
contracts=table('_contract',a)
active={t:[i for i in a if int(a[i]['team_id'])==t and d[i]['is_active']=='1'] for t in teams}
assert all(len(active[t])==26 for t in clubs)
def role(i):
    p=int(a[i]['position'])
    if p==1:
        return 9 if int(a[i]['role'])==11 and int(pitch.get(i,{}).get('pitching_ratings_misc_stamina',0))>=50 else 10
    return max(0,min(8,p-2))
def age(i,y):return int(a[i]['age'])+y
def grade(i,y):
    o=int(v[i]['oa']); pot=int(v[i]['pot']); z=int(a[i]['age'])
    return max(20,min(80,o+max(0,pot-o)*min(1,min(y,max(0,28-z))*.30)-1.6*max(0,min(y,z+y-30))))
def salary(i,y):
    r=contracts.get(i)
    if not r:return 0
    k=2027+y-int(r['season_year'])
    return int(r['salary'+str(k)])/1e6 if 0<=k<min(15,int(r['years'])) else 0
def years(i):
    r=contracts.get(i,{})
    return max(0,int(r.get('season_year',0))+int(r.get('years',0))-2027,6-int(d[i]['mlb_service_years']))
def price(i,y):
    # Interpolate league salary bands. No future performance inputs.
    x=max(0,min(7,(grade(i,y)-40)/5))
    b=[1.5,2.5,4.5,8,14,18,24,32.5,40]
    n=int(x)
    return round((b[n]+(x-n)*(b[n+1]-b[n]))*(.59 if role(i)==10 else 1),2)
def put(i,y,stay=1,offer=0,term=0,own=False):
    assert lib.add(i,role(i),stay,round(offer*1e6),term,int(own),vec(*(grade(i,y+k) for k in range(5))))>=0
def war(ids,y):
    lib.reset_team()
    for i in ids:put(i,y)
    return lib.war()
initial={t:war(ids,0) for t,ids in active.items()}
mean=st.mean(initial.values())
line=88
def strength(ids,y): return 81+war(ids,y)-mean
def race(w,left=162):return .5*math.erfc((line-w)/math.sqrt(.5*left))
def pay(i,y):
    service=int(d[i]['mlb_service_years'])+y
    return salary(i,y) or max(.78,price(i,y)*[0,0,0,.35,.55,.75][min(5,service)])
roster={};farm={};fixed={};deals=defaultdict(dict)
for t in teams:
    roster[t]={i:max(1,years(i)) for i in a if int(a[i]['organization_id'])==t and (d[i]['is_on_secondary']=='1' or i in active[t])}
    assert set(active[t])<=set(roster[t])
    if len(roster[t])>40:
        for i in sorted(set(roster[t])-set(active[t]),key=lambda i:(grade(i,0),i))[:len(roster[t])-40]:
            del roster[t][i]
    farm[t]={i for i in a if int(a[i]['organization_id'])==t and i not in roster[t] and int(a[i]['age'])<27}
    fixed[t]=float(fin[t]['player_payroll'])/1e6-sum(pay(i,0) for i in roster[t])
def payroll(t,y):
    return sum(deals[t][i] if i in deals[t] else pay(i,y) for i,end in roster[t].items() if end>y)+fixed[t]*max(0,1-y/3)
# Initial free agents. Subsequent classes come from expiring contracts.
pool=defaultdict(set)
for i in a:
    team=int(a[i]['team_id'])
    if a[i]['free_agent']=='1' and team==0 and int(v[i]['oa'])>=44:pool[0].add(i)
def prob(w): return max(.2,min(.8,w/162))
def run_league(seed,expect):
    rng=random.Random(seed)
    W=Counter(); G=Counter()
    def win(i,j):
        x,y=prob(expect[i]),prob(expect[j])
        return i if rng.random()<x*(1-y)/(x*(1-y)+y*(1-x)) else j
    order=list(teams);rng.shuffle(order)
    for k in range(162):
        if k in (100,122):
            yield W.copy(),None
        for i,j in zip(order[:15],order[:14:-1]):
            W[win(i,j)]+=1;G[i]+=1;G[j]+=1
        order=[order[0],order[-1]]+order[1:-1]
    assert set(G.values())=={162} and sum(W.values())==2430
    if absent:absent.clear();update()
    stage={i:0 for i in teams}
    def series(i,j,n):
        winner=i if sum(win(i,j)==i for _ in range(n))>n//2 else j
        stage[winner]+=1
        return winner
    def pennant(s):
        ids=[i for i in teams if teams[i]['sub_league_id']==s]
        ids.sort(key=lambda i:(W[i],rng.random()),reverse=True)
        h=[next(i for i in ids if teams[i]['division_id']==k) for k in ('0','1','2')]
        h.sort(key=ids.index);h+=[i for i in ids if i not in h][:3]
        for i in h:stage[i]=1
        for i in h[:2]:stage[i]=2
        return series(series(h[0],series(h[3],h[4],3),5),series(h[1],series(h[2],h[5],3),5),7)
    series(pennant('0'),pennant('1'),7)
    yield W,stage
rows=[]
market=pool[0]
def check():
    all_ids=[i for r in roster.values() for i in r]
    assert len(all_ids)==len(set(all_ids)) and not set(all_ids)&market
    assert all(len(r)<=40 for r in roster.values())
def update():
    global mean
    totals={t:war([i for i in roster[t] if i!=absent.get(t)],y) for t in teams}
    mean=st.mean(totals.values())
    for t in teams:expect[t]=81+.8*(totals[t]-mean)
    check()
for y in range(6):
    for (t,i),salary_next in carry.items():deals[t][i]=salary_next
    carry.clear()
    expect={};expired={};stats={}
    rng=random.Random(4812+y+seed_offset)
    order=list(teams);rng.shuffle(order)
    for t in teams:
        expired[t]={i for i in roster[t] if roster[t][i]<=y}
        market.update(expired[t])
        for i in expired[t]:del roster[t][i]
        if y and succession:
            # Same eligibility and depth target. Re-evaluate the lineup after each promotion.
            pool_ready=[i for i in farm[t] if grade(i,y)>=40]
            while pool_ready and len(roster[t])<30 and payroll(t,y)+.78<=budget[t]:
                base=war(roster[t],y)
                def rank(i):
                    diff=war([*roster[t],i],y)-base
                    return lib.succession(vec(diff,grade(i,y),int(v[i]['pot']),age(i,y))),grade(i,y),-i
                i=max(pool_ready,key=rank)
                roster[t][i]=y+6;deals[t][i]=.78;farm[t].remove(i);pool_ready.remove(i)
        elif y:
            for i in sorted(farm[t],key=lambda i:(-grade(i,y),i)):
                if len(roster[t])>=30 or grade(i,y)<40:break
                roster[t][i]=y+6;deals[t][i]=.78;farm[t].remove(i)
    check()
    # Simultaneous offers. At equal modeled salaries the club with more
    # incremental roster value wins. Losing clubs can re-plan twice.
    for t in order:
        stats[t]=dict(year=2027+y,team=teams[t]['abbr'],budget=budget[t],opening=payroll(t,y),
                      fa=0,rp=0,fa_spend=0,peak=0,renew=0,targets=set(),peak_bid=0,bought=0,sold=0,gap=0,listed=0)
    for rnd in range(3):
        auction=defaultdict(list)
        ranked=sorted(market,key=lambda i:(-grade(i,y),i))
        for t in order:
            lib=engine if t in clubs else opponents
            r=roster[t];base=war(r,y);lib.reset_team()
            costs=[payroll(t,y+k) for k in range(5)]
            for i,end in r.items():put(i,y,min(5,end-y))
            offers={}
            for own,group in [(True,expired[t]&market),(False,market-expired[t])]:
                for i in [i for i in ranked if i in group][:70]:
                    if grade(i,y)<40:continue
                    term=max(1,min(5,36-age(i,y),1+int((grade(i,y)-45)/6)))
                    offers[i]=(price(i,y),term)
                    put(i,y,0,*offers[i],own)
            out=(ct.c_double*104)();chosen=(ct.c_int*100)();premium=(ct.c_double*100)()
            n=lib.choose(vec(budget[t],*costs,mean,line,40-len(r),tax,base,int(competitive)),out,chosen,premium)
            assert n>=0
            sign=list(chosen[:n])
            assert abs(sum(offers[i][0] for i in sign)-out[3])<.01
            assert all(costs[k]+sum(offers[i][0] for i in sign if offers[i][1]>k)<=max(costs[k],budget[t]*(1-out[0]))+.01 for k in range(5))
            assert abs(strength([*r,*sign],y)-out[2])<.01
            if not rnd:stats[t].update(reserve=100*out[0],risk=100*out[1])
            bids=[(out[4+j] or offers[i][0]) if competitive else offers[i][0] for j,i in enumerate(sign)]
            assert all(costs[k]+sum(b for i,b in zip(sign,bids) if offers[i][1]>k)<=max(costs[k],budget[t]*(1-out[0]))+.01 for k in range(5))
            for j,i in enumerate(sign):
                tie=random.Random(f'{y+seed_offset}-{rnd}-{t}-{i}').random() if competitive else rng.random()
                auction[i].append((bids[j],premium[j],tie,t,*offers[i]))
                if i not in expired[t]:
                    stats[t]['targets'].add(i)
                    stats[t]['peak_bid']=max(stats[t]['peak_bid'],offers[i][0])
        lib=engine
        for i,bidders in auction.items():
            bid,_,_,t,cost,term=max(bidders)
            if competitive and len(bidders)>1:
                cost=min(bid,sorted(bidders)[-2][0]+.05)
            roster[t][i]=y+term;deals[t][i]=cost;market.remove(i)
            if i in expired[t]:stats[t]['renew']+=1
            else:
                stats[t]['fa']+=1;stats[t]['rp']+=role(i)==10;stats[t]['fa_spend']+=cost
                stats[t]['peak']=max(stats[t]['peak'],cost)
        check()
    for t in clubs:
        r=roster[t]
        stats[t]['renew_war']=war(r,y)-war([i for i in r if i not in expired[t]],y)
        stats[t]['deadline_full']=len(r)>=40
        stats[t]['gap_war']=0
    update()
    sim=run_league(2027+y+seed_offset,expect)
    W,_=next(sim)
    def context(t,left):
        est=W[t]+prob(expect[t])*left
        return [budget[t],budget[t]-payroll(t,y),line,est,race(est,left)]
    listings={}
    for t,r in roster.items():
        ctx=context(t,62)
        on_field=set()
        for pitcher in (False,True):
            group=[i for i in r if (role(i)>=9)==pitcher]
            on_field.update(sorted(group,key=lambda i:(-grade(i,y),i))[:13])
        for i,end in r.items():
            if i not in on_field or end!=y+1 or contracts.get(i,{}).get('no_trade')=='1':continue
            loss=(strength(r,y)-strength(set(r)-{i},y))*62/162
            relief=(deals[t][i] if i in deals[t] else pay(i,y))*62/162
            if lib.rental(vec(*ctx,race(ctx[3]-loss,62),loss,relief)):
                listings[i]=(t,relief,loss);stats[t]['listed']+=1
    # Simulate one rental for an unprotected farm player per buyer and seller.
    for t in order:
        r=roster[t];ctx=context(t,62)
        if len(r)>=40 or stats[t]['listed'] or not farm[t]:continue
        prospect=min(farm[t],key=lambda i:(abs(int(v[i]['pot'])-48),i))
        ask=max(.1,(int(v[prospect]['pot'])-40)*.04)
        best=None
        if expanded:
            # One- and two-player packages. Only the cheapest feasible offer
            # at each retention level can dominate for this buyer.
            prices=sorted((max(.1,(int(v[p]['pot'])-40)*.04),p) for p in farm[t])
            packages=[(x,(p,)) for x,p in prices]
            packages.extend((x+z,(p,q)) for j,(x,p) in enumerate(prices) for z,q in prices[j+1:])
            packages.sort()
        for i,(seller,cost,loss) in listings.items():
            if expanded:
                if seller==t or stats[seller]['sold']:continue
                gain=(strength([*r,i],y)-strength(r,y))*62/162
                if gain<=0:continue
                for share in (1,.75,.5):
                    paid=cost*share
                    if paid>ctx[1]:continue
                    k=bisect.bisect_left(packages,(loss-paid/8,))
                    if k==len(packages):continue
                    fee,assets=packages[k]
                    net=gain-paid/8-fee
                    if net<-.5 or (best and net<=best[0]):continue
                    draw=random.Random(f"trade-{y+seed_offset}-{t}-{i}")
                    samples=vec(*(draw.gauss(net,.38) for _ in range(512)))
                    if lib.trade(vec(*ctx,race(ctx[3]+gain,62),gain,0,0),samples):
                        best=net,i,paid,seller,assets
                continue
            if competitive:
                prospect=min(farm[t],key=lambda p:(max(.1,(int(v[p]['pot'])-40)*.04)+cost/8<loss,int(v[p]['pot']),p))
                ask=max(.1,(int(v[prospect]['pot'])-40)*.04)
            if seller==t or stats[seller]['sold'] or cost>ctx[1] or ask+cost/8<loss:continue
            gain=(strength([*r,i],y)-strength(r,y))*62/162
            net=gain-cost/8-ask
            if net<-.5:continue
            draw=random.Random(f"trade-{y+seed_offset}-{t}-{i}") if competitive else rng
            samples=vec(*(draw.gauss(net,.38) for _ in range(512)))
            if lib.trade(vec(*ctx,race(ctx[3]+gain,62),gain,0,0),samples) and (not best or net>best[0]):
                best=net,i,cost,seller,(prospect,)
        if best:
            _,i,cost,seller,assets=best
            del roster[seller][i]
            fixed_cost=deals[seller].get(i,pay(i,y))-cost
            stats[seller]['retained']=fixed_cost
            assert set(assets)<=farm[t] and len(set(assets))==len(assets)
            farm[t].difference_update(assets);farm[seller].update(assets)
            if expanded:
                assert 0<=cost<=listings[i][1] and cost<=ctx[1]
                assert sum(max(.1,(int(v[p]['pot'])-40)*.04) for p in assets)+cost/8+1e-9>=listings[i][2]
                stats[t].update(package=len(assets),subsidy=listings[i][1]-cost)
            r[i]=y+1;deals[t][i]=cost
            stats[t]['bought']=1;stats[seller]['sold']=1
    if control_market:
        # A separate pool of blocked players under contract for one more year.
        # Value both clubs' projected lineups using only current ratings/contracts.
        future={t:[i for i,end in r.items() if end>y+1] for t,r in roster.items()}
        base={t:war(ids,y+1) for t,ids in future.items()}
        league=st.mean(base.values())
        def moved(t):return stats[t]['bought'] or stats[t]['sold']
        offers=[]
        for seller,r in roster.items():
            if moved(seller):continue
            present=war(r,y)
            for i,end in r.items():
                if end!=y+2 or contracts.get(i,{}).get('no_trade')=='1':continue
                loss=(present-war([p for p in r if p!=i],y))*62/162
                if loss>.12:continue
                later=base[seller]-war([p for p in future[seller] if p!=i],y+1)
                if later>.5:continue
                annual=deals[seller].get(i,pay(i,y))
                due=deals[seller].get(i,pay(i,y+1))
                offers.append((seller,i,annual,due,max(.1,loss+.85*later)))
        for t in order:
            r=roster[t]
            if moved(t) or len(r)>=40 or not farm[t]:continue
            ctx=context(t,62);best=None;present=war(r,y)
            prospects=sorted((max(.1,(int(v[p]['pot'])-40)*.04),p) for p in farm[t])
            for seller,i,annual,due,loss in offers:
                if seller==t or moved(seller):continue
                cost=annual*62/162
                if cost>ctx[1] or payroll(t,y+1)+due>budget[t]*(1-stats[t]['reserve']/100):continue
                gain=(war([*r,i],y)-present)*62/162
                later=war([*future[t],i],y+1)-base[t]
                if gain<0 or later<=0:continue
                expense=(cost+.85*due)/8
                idx=bisect.bisect_left(prospects,(loss-expense,))
                if idx==len(prospects):continue
                fee,p=prospects[idx]
                net=gain+.85*later-expense-fee
                if net<-.5 or (best and net<=best[0]):continue
                draw=random.Random(f'bridge-{y+seed_offset}-{t}-{i}')
                samples=vec(*(draw.gauss(net,.38) for _ in range(512)))
                before=81+base[t]-league
                if lib.trade(vec(*ctx,race(ctx[3]+gain,62),gain,before,before+later),samples):
                    best=net,seller,i,annual,due,p
            if best:
                _,seller,i,annual,due,p=best
                del roster[seller][i]
                farm[t].remove(p);farm[seller].add(p)
                r[i]=y+2;deals[t][i]=annual*62/162;carry[t,i]=due
                stats[seller].update(sold=1,retained=annual*100/162)
                stats[t].update(bought=1,bridge=1)
                assert abs(stats[seller]['retained']+deals[t][i]-annual)<1e-6
                assert payroll(t,y)<=budget[t]+1e-6
    update()
    W,_=next(sim)
    if competitive:
        # One regular unavailable for the last 40 games. Keep his 40-man slot.
        for t,r in roster.items():
            absent[t]=random.Random(f"absence-{y+seed_offset}-{t}").choice(sorted(r,key=lambda i:(-grade(i,y),i))[:13])
        update()
    for t in order:
        ctx=context(t,40);r=roster[t];best=None
        if len(r)>=40:continue
        room=ctx[1]-stats[t].get('retained',0)
        reserve=stats[t]['reserve']/100
        available=room-budget[t]*reserve
        if competitive and hasattr(lib,'late_cash'):
            available=lib.late_cash(vec(room,budget[t],reserve,40/162))
        for i in sorted(market,key=lambda i:(-grade(i,y),i))[:120 if competitive else 40]:
            cost=price(i,y)
            if cost>available:continue
            active=[p for p in r if p!=absent.get(t)]
            delta=strength([*active,i],y)-strength(active,y)
            score=gap(vec(*ctx,40/162,delta,cost))
            if competitive:cost*=40/162
            if score>0 and (not best or score>best[0]):best=score,i,cost
        if best:
            _,i,cost=best;r[i]=y+1;deals[t][i]=cost;market.remove(i)
            stats[t]['gap']=1
            stats[t]['gap_war']=(war([*active,i],y)-war(active,y))*40/162
            assert stats[t]['gap_war']>0
    update()
    W,stage=next(sim)
    for t in clubs:
        row=stats[t];row['targets']=len(row['targets']);row.update(wins=W[t],stage=stage[t],spent=payroll(t,y)+row.get('retained',0))
        rows.append(row)
        print(row['year'],row['team'],*(round(row[k],2) for k in ['wins','stage','spent','fa','fa_spend','rp','renew','bought','sold','gap','listed','reserve','risk']),flush=True)
    print('league',round(mean,1),'listings',len(listings),'trades',sum(x['bought'] for x in stats.values()))
Path(sys.argv[3]).write_text(json.dumps(rows,indent=2)+'\n')
