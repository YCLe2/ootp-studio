#pragma once
#include <stdbool.h>
#include <math.h>

// Same inputs for each decision: usable cash, projected roster quality,
// playoff position and conditional strength against playoff opponents.
typedef struct {
    double flexibility, strength, contention, reserve_rate, downside;
} ClubPolicy;

// Where the clubs of this league stand: what counts as cash-rich, weak, strong and a favourite is read from them.
typedef struct {
    double rich;          // the room, as a share of the budget, of a club with cash to spare (one spread above the average)
    double weak, strong;  // winning rates of the league's worst and best clubs
    double favourite;     // the title chance of the club most likely to win it
} ClubField;
enum { FIELD_MIN = 4 };
static inline double club_unit(double x) { return fmin(1,fmax(0,x)); }

static inline double october_series(double games,double line,double wins) {
    if (!(games>0 && line>0 && line<games) || !isfinite(wins)) return 0;
    double w=fmin(.95,fmax(.05,wins/games)),opp=line/games;
    double p=w*(1-opp)/(w*(1-opp)+opp*(1-w));
    double five=p*p*p*(10+p*(-15+6*p));
    double seven=p*p*p*p*(35+p*(-84+p*(70-20*p)));
    return five*seven*seven;
}

static inline double field_playoff(double games,double line,double wins) {
    double w=fmin(.95,fmax(.05,wins/games));
    return .5*erfc((line-wins)/sqrt(2*games*w*(1-w)));
}
// share[i]: club i's room over its budget; rate[i]: its projected winning rate. price: a market win over my budget - less than
// that is no spare cash, however poor the rest are. Until enough clubs can be read, what a big league usually looks like.
static inline ClubField club_field(const double *share,int nshare,const double *rate,int nrate,
                                   double games,double line,double price) {
    ClubField f={.25,.4,.6,.20};
    if (nshare>=FIELD_MIN) {
        double sum=0,sq=0;
        for (int i=0;i<nshare;i++) { double x=club_unit(share[i]); sum+=x; sq+=x*x; }
        double mean=sum/nshare;
        f.rich=fmax(mean+sqrt(fmax(0,sq/nshare-mean*mean)),fmax(.01,price));
    }
    if (nrate>=FIELD_MIN && games>0 && line>0 && line<games) {
        double lo=1,hi=0,top=0;
        for (int i=0;i<nrate;i++) {
            lo=fmin(lo,rate[i]); hi=fmax(hi,rate[i]);
            top=fmax(top,field_playoff(games,line,rate[i]*games)*october_series(games,line,rate[i]*games));
        }
        if (hi-lo>.02) { f.weak=lo; f.strong=hi; }
        if (top>0) f.favourite=top;
    }
    return f;
}

static inline ClubPolicy club_policy(const ClubField *f,double budget,double room,double games,double line,
                                     double wins,double playoff) {
    ClubPolicy c={0};
    c.flexibility=budget>0 ? club_unit(room/(f->rich*budget)) : 0;
    c.strength=games>0 ? club_unit((wins/games-f->weak)/(f->strong-f->weak)) : 0;
    double title=club_unit(playoff)*october_series(games,line,wins);
    c.contention=.5*club_unit(playoff)+.5*club_unit(title/f->favourite);
    // Preserve more room for a thin roster. A funded contender can
    // commit more, but never spend the entire budget on opening day.
    c.reserve_rate=.02+.03*(1-c.flexibility)+.02*(1-c.strength)+.01*(1-c.contention);
    c.downside=.15+.15*(1-c.flexibility)+.05*(1-c.strength)+.05*(1-c.contention);
    return c;
}

// Compare an expiring player's remaining-season contribution with the
// incentive to recoup value. Listing is not permission to accept a deal.
static inline bool list_rental(ClubPolicy c,double playoff,double after,double lost_wins,
                               double salary_relief,double per_win) {
    if (!(playoff>=0 && playoff<=1 && after>=0 && after<=1 && per_win>0 &&
          isfinite(lost_wins) && isfinite(salary_relief))) return false;
    double incentive=.18*(1-c.strength)+.20*(1-c.contention)
        +.20*(1-c.flexibility)*club_unit(salary_relief/per_win);
    double keep=c.contention+fmax(0,playoff-after)*3+fmax(0,lost_wins)*.3;
    // A redundant expiring player can fund a different position.
    if (lost_wins<=.05 && after>=playoff-.002 && salary_relief>0)
        incentive+=.35*club_unit(salary_relief/per_win);
    return incentive>keep;
}

static inline double gap_value(ClubPolicy c,double gain,double per_win,double fraction,double cost) {
    if (!(gain>0 && per_win>0 && fraction>0 && fraction<=1 && cost>=0)) return -INFINITY;
    return gain*per_win*fraction*(1+.5*c.flexibility*c.contention)-cost;
}

static inline double trade_title_value(double before,double after,double flexibility,
                                       double wins_change) {
    if (!isfinite(before) || !isfinite(after) || !isfinite(wins_change)) return 0;
    double swing=50*(after-before),limit=.5*fabs(wins_change);
    // Never reward a loss of title probability. A cash-strapped team
    // receives less premium for buying, but still counts lost chances.
    return fmax(-limit,fmin(limit,swing))*(swing>0 ? club_unit(flexibility) : 1);
}

// Express uncommitted cash in market wins, not just a fraction of payroll.
// The weakest of the next three budgets limits the discretionary premium.
static inline double investment_rate(double room,double durable,double per_win,double contention) {
    if (!(per_win>0 && room>0 && durable>0)) return 0;
    double capacity=club_unit((fmin(room,durable)/per_win-4)/12);
    return .35*capacity*club_unit(contention);
}

// Credit the race for a playoff berth without counting the title bonus twice.
static inline double trade_opportunity(ClubPolicy c,double before,double after,
                                        double ps_before,double ps_after,double wins) {
    double title=trade_title_value(before,after,c.flexibility,wins);
    if (!(wins>0 && ps_before>=0 && ps_after>=ps_before && ps_after<=1)) return title;
    double race=fmin(.60*wins,10*(ps_after-ps_before))*(.5+.5*c.flexibility);
    // A high-probability playoff club can still improve its October roster.
    double depth=.55*wins*c.contention*c.flexibility*club_unit((ps_after-.5)/.35);
    return fmax(title,fmax(race,depth));
}

// Annual quote must still fit in full. Only value the short-season share
// for a prorated deal. Surface break-even cost when full pay is too high.
static inline double gap_limit(ClubPolicy c,double gain,double per_win,double fraction) {
    return fmax(0,gap_value(c,gain,per_win,fraction,0));
}

// A competing offer can use part of the advantage over the next-best
// plan. Split residual money across simultaneous bids, including future years.
static inline double bid_step(double price,int years,double marginal,double free_share,
                              double budget,double room,double per_win,double tax,double rich) {
    if (!(price>0 && years>0 && marginal>0 && free_share>0 && budget>0 && per_win>0)) return 0;
    double capacity=club_unit(room/(12*per_win));
    double surplus=club_unit((room-8*per_win)/(rich*budget));
    double fraction=.15+.35*capacity+.20*surplus;
    return fmin(free_share,fmin(.25*price,fraction*marginal/(years*(1+fmax(0,tax)))));
}

// A club can pay more for real wins today when uncommitted money would
// expire. Future years receive credit only up to the league-average line.
static inline double roster_window(double games,double before,double after,int season,
                                   double room,double per_win,double playoff) {
    if (!(games>0 && after>before && per_win>0 && room>0)) return 0;
    double capacity=club_unit(room/per_win/12);
    double missing=fmax(0,fmin(after,games*.5)-before);
    if (!season) {
        double surplus=club_unit((room/per_win-6)/12);
        // A non-contender can still address today's below-average roster.
        // Use the larger incentive so race and rebuild credits never stack.
        double race=(after-before)*(.12*capacity+.32*surplus)*club_unit(playoff)*club_unit((room/per_win-4)/4);
        return fmax(race,missing*capacity*.35);
    }
    // Value affordable years of coverage while rebuilding. Taper the
    // credit with forecast distance, even if later payroll appears empty.
    return missing*capacity*.35/sqrt((double)season);
}

// A ready internal option with room to grow can cover multiple seasons.
// Require an actual lineup gain and discount potential heavily.
static inline double succession_gain(double gain,double current,double potential,double age) {
    if (!(gain>0 && current>0 && age>0)) return 0;
    return gain*(1+.25*club_unit((potential-current)/15)*club_unit((29-age)/5));
}

// Expected replacement friction is proportional to unfilled playing time.
// A blocked incumbent gets no credit, even on an inexpensive contract.
static inline double continuity_credit(double lost,double added,int year,double room,double dpw) {
    if (!(lost>0 && added>0 && year>=0 && year<3 && room>0 && dpw>0)) return 0;
    return fmin(.45,.12*fmin(lost,added))*club_unit(room/(3*dpw))/(1+.5*year);
}

// Release part of the emergency reserve as the season winds down.
// Never count a prorated salary as room for the full quote.
static inline double late_room(double room,double budget,double reserve,double fraction) {
    if (!(room>0 && budget>0 && reserve>=0 && fraction>0 && fraction<=1)) return 0;
    return fmax(0,room-budget*reserve*(.25+.75*fraction));
}

// Reward closing a projected next-year deficit, not just adding years.
// Cap at a quarter win and never offset an immediate lineup loss.
static inline double bridge_credit(double games,double before,double after,double now) {
    if (!(games>0 && before>0 && before<games*.5 && after>before && now>=0)) return 0;
    return fmin(.25,.15*(fmin(after,games*.5)-before));
}
