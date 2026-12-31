#include "snapshot.h"
#include "../core.h"

static uint64_t mix(uint64_t h,uint64_t v) {
    return (h^v)*UINT64_C(1099511628211);
}
static bool read_members(const uint8_t *club,int offset,int *ids,int *count,uint64_t *revision) {
    for (int i=0;i<CLUB_ROSTER_CAP;i++) {
        int id=rd32(club,offset+4*i);
        if (id<=0) continue;
        for (int j=0;j<*count;j++) if (ids[j]==id) return false;
        ids[(*count)++]=id;
        *revision=mix(*revision,id);
    }
    *revision=mix(*revision,*count);
    return true;
}
bool club_read(ClubSnapshot *out) {
    if (!out) return false;
    *out=(ClubSnapshot){0};
    uint8_t *db=g_solo_db();
    if (!db || !g_owner_thread()) return false;
    const char *save=g_save_raw();
    int my=g_my_team();
    uint8_t *club=my>0 ? g_team(my) : NULL;
    if (!save || !club) return false;
    ClubSnapshot s={.team=my,.league=rd32(club,TEAM_LEAGUE)};
    uint8_t *lg=g_league(s.league);
    if (!lg) return false;
    g_date(&s.year,&s.month,&s.day);
    s.limit=(uint16_t)rd16(lg,0x24c);
    s.funds=g_club_funds(club);
    s.payroll=s.funds.payroll;
    uint64_t h=mix(UINT64_C(1469598103934665603),(uintptr_t)db);
    for (const unsigned char *q=(const unsigned char *)save;*q;q++) h=mix(h,*q);
    h=mix(mix(h,s.team),s.league);
    h=mix(mix(mix(h,s.year),s.month),s.day);
    h=mix(mix(h,s.limit),lg[0x4640]);
    h=mix(mix(mix(h,s.payroll),s.funds.room),s.funds.budget);
    if (!read_members(club,0x2aa0,s.active,&s.active_count,&h) ||
        !read_members(club,0x2dc0,s.forty,&s.forty_count,&h)) return false;
    s.revision=h ? h : 1;
    *out=s;
    return true;
}
