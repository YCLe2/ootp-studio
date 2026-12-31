#include "scoutreport.h"
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

const char *scout_word(int g) {   // the bands scouts read the scale in
    return g <= 0 ? "-" : g >= 75 ? "최상급" : g >= 65 ? "플러스플러스" : g >= 58 ? "플러스" : g >= 53 ? "평균 이상" : g >= 48 ? "평균" : g >= 43 ? "평균 약간 아래" : g >= 35 ? "평균 미달" : "크게 부족";
}
enum { STRONG = 58, WEAK = 43, CLEAR = 8 };   // from "플러스" up; under "평균 약간 아래"; a difference a scout would write down

static char *begin(ScoutReport *r, const char *head) {
    ScoutNote *n = &r->note[r->nnote < SR_NOTES ? r->nnote++ : SR_NOTES - 1]; snprintf(n->head, sizeof n->head, "%s", head); n->text[0] = 0; return n->text;
}
// One more sentence; one that no longer fits is left out whole.
__attribute__((format(printf, 2, 3))) static void say(char *t, const char *fmt, ...) {
    char s[600]; va_list a; va_start(a, fmt); int n = vsnprintf(s, sizeof s, fmt, a); va_end(a);
    size_t l = strlen(t); if (n <= 0 || n >= (int)sizeof s || l + (size_t)n + 2 >= sizeof ((ScoutNote *)0)->text) return;
    if (l && t[l - 1] != '\n') t[l++] = ' '; memcpy(t + l, s, (size_t)n + 1);
}
static void line(char *t) { size_t l = strlen(t); if (l && l + 2 < sizeof ((ScoutNote *)0)->text) { t[l] = '\n'; t[l + 1] = 0; } }
__attribute__((format(printf, 3, 4))) static void join(char *s, size_t cap, const char *fmt, ...) {
    size_t l = strlen(s); char x[160]; va_list a; va_start(a, fmt); int n = vsnprintf(x, sizeof x, fmt, a); va_end(a);
    if (n > 0 && n < (int)sizeof x && l + (size_t)n + 3 < cap) snprintf(s + l, cap - l, "%s%s", l ? ", " : "", x);
}

static const ProfileGrade *find(const ProfileGrade *g, int n, const char *name) { for (int i = 0; i < n; i++) if (!strcmp(g[i].name, name) && g[i].cur > 0) return &g[i]; return NULL; }
static void grade(ScoutReport *r, const char *tool, const ProfileGrade *g) {
    if (!g || g->cur <= 0 || r->ngrade == SR_GRADES) return;
    ScoutGrade *o = &r->grade[r->ngrade++]; snprintf(o->tool, sizeof o->tool, "%s", tool); o->now = g->cur; o->future = g->pot > g->cur ? g->pot : g->cur; snprintf(o->word, sizeof o->word, "%s", scout_word(g->cur));
}
static int by_grade(const void *a, const void *b) { const ProfileGrade *x = a, *y = b; return y->cur != x->cur ? y->cur - x->cur : strcmp(x->name, y->name); }
// "은" or "는" after a word, by its last Hangul syllable (one with a final consonant takes the first of the pair).
static const char *after(const char *w, const char *closed, const char *open) {
    size_t l = strlen(w); if (l < 3) return open; const unsigned char *c = (const unsigned char *)w + l - 3; int u = (c[0] & 15) << 12 | (c[1] & 63) << 6 | (c[2] & 63);
    return u >= 0xac00 && u <= 0xd7a3 && (u - 0xac00) % 28 ? closed : open;
}
// One tool in a sentence: what it is, how rare that is, and how far it can still go when that is another class of tool.
static void tool(char *t, const ProfileGrade *g) {
    if (!g || g->cur <= 0) return;
    const char *is = scout_word(g->cur), *can = scout_word(g->pot), *p = after(g->name, "은", "는"); char top[48] = ""; if (g->top > 0 && g->top <= 20) snprintf(top, sizeof top, ", 리그 상위 %d%%", g->top);
    if (g->pot > g->cur && strcmp(is, can)) say(t, "%s(%d)%s %s%s %s까지 자랄 수 있음%s.", g->name, g->cur, p, is, g->cur < 48 ? !strcmp(is, "크게 부족") ? "하지만" : after(is, "이지만", "지만") : after(is, "이고", "고"), can, top);
    else say(t, "%s(%d)%s %s%s.", g->name, g->cur, p, is, top);
}

// ---- where he stands ---------------------------------------------------------------------------------
enum { OUT, FRINGE, BENCH, REGULAR, CORE };
static int standing(const ScoutLook *k, double v) {   // against the league's own regulars and free replacements; the scale's meaning where they are unknown
    double reg = k->seen && k->regular > 0 ? k->regular : 50, spare = k->seen && k->regular > k->spare && k->spare > 0 ? k->spare : reg - 10;
    return v >= fmax(reg + (reg - spare) / 2, STRONG) ? CORE : v >= reg ? REGULAR : v >= (reg + spare) / 2 ? BENCH : v >= spare ? FRINGE : OUT;
}
static const char *job(const Profile *p, const ScoutLook *k) {
    static const char *const at[] = { "선수", "투수", "포수", "1루수", "2루수", "3루수", "유격수", "좌익수", "중견수", "우익수", "지명타자" };
    if (p->pitcher) return p->role == 13 ? "마무리 투수" : p->role == 11 || (!p->role && k->spot == 11) ? "선발 투수" : "불펜 투수";
    return at[p->pos >= 0 && p->pos <= 10 ? p->pos : 0];
}
static void role_text(char *s, size_t cap, const Profile *p, const ScoutLook *k, int st) {
    if (st == OUT) snprintf(s, cap, "1군 전력 밖");
    else snprintf(s, cap, "%s %s", st == CORE ? "중심 주전급" : st == REGULAR ? "주전급" : st == BENCH ? "백업급" : "1군 경계선", job(p, k));
}
static void money(char *s, size_t cap, long long v) {
    if (v >= 1000000) snprintf(s, cap, "$%.1fM", v / 1e6); else if (v >= 1000) snprintf(s, cap, "$%lld,%03lld", v / 1000, v % 1000); else snprintf(s, cap, "$%lld", v);
}

void scout_report(const Profile *p, const ScoutLook *k, ScoutReport *r) {
    memset(r, 0, sizeof *r); char s[400], a[120], b[40]; char *t;
    r->now = p->ovr; r->future = p->pot > p->ovr ? p->pot : p->ovr;
    int now = standing(k, p->ovr), top = standing(k, r->future), when = -1, gap = r->future - r->now, hurt = injury_level(p->prone);
    if (k->seen) for (int i = 0; i < SR_YEARS && when < 0; i++) if (k->rating[i] >= k->regular) when = i;
    if (p->ovr > 0) { role_text(r->role, sizeof r->role, p, k, now); role_text(r->ceiling, sizeof r->ceiling, p, k, top); }
    if (k->seen && p->ovr > 0) { if (when > 0) snprintf(r->arrival, sizeof r->arrival, "%d년 뒤", when); else snprintf(r->arrival, sizeof r->arrival, "%s", when ? "예측 기간 안엔 없음" : "지금"); }
    int doubt = (gap >= 20 ? 2 : gap >= 10) + (k->rung > 1) + (k->rung > 3) + (hurt >= 9);   // far to go, not yet tried at the top, or often hurt
    snprintf(r->risk, sizeof r->risk, "%s", doubt >= 3 ? "매우 높음" : doubt == 2 ? "높음" : doubt ? "보통" : "낮음");

    // ---- the grades: a pitcher's pitches first, best first
    ProfileGrade arms[13]; int narm = 0;
    const ProfileGrade *con = find(p->main, p->nmain, "컨택"), *pow = find(p->main, p->nmain, "파워"), *gap_pow = find(p->main, p->nmain, "갭 파워"), *eye = find(p->main, p->nmain, "선구안"), *avoid = find(p->main, p->nmain, "삼진 회피");
    const ProfileGrade *run = find(p->body, p->nbody, "주력"), *steal = find(p->body, p->nbody, "도루 능력"), *stamina = find(p->body, p->nbody, "체력"), *speed = find(p->body, p->nbody, "구속"), *hold = find(p->body, p->nbody, "주자 견제");
    const ProfileGrade *stuff = find(p->main, p->nmain, "구위"), *control = find(p->main, p->nmain, "제구"), *move = find(p->main, p->nmain, "무브먼트"), *homers = find(p->main, p->nmain, "피홈런 억제");
    ProfileGrade glove = p->radar[4], throwing = { 0 };
    if (p->pitcher) {
        for (int i = 0; i < p->nside && narm < 13; i++) if (p->side[i].cur > 0) arms[narm++] = p->side[i];
        qsort(arms, (size_t)narm, sizeof *arms, by_grade); for (int i = 0; i < narm; i++) grade(r, arms[i].name, &arms[i]);
        grade(r, "구위", stuff); grade(r, "제구", control); grade(r, "무브먼트", move); grade(r, "피홈런 억제", homers); grade(r, "체력", stamina);
    } else {
        for (int i = 0; i < p->nside; i++) if (!p->side[i].idle && strstr(p->side[i].name, "송구")) throwing = p->side[i];
        grade(r, "컨택", con); grade(r, "파워", pow); grade(r, "갭 파워", gap_pow); grade(r, "선구안", eye); grade(r, "삼진 회피", avoid); grade(r, "주력", run); grade(r, "수비", &glove); grade(r, "송구", &throwing);
    }

    // ---- what stands out and what holds him back
    ProfileGrade good[SR_GRADES]; int ngood = 0; for (int i = 0; i < r->ngrade; i++) if (r->grade[i].now >= STRONG) { good[ngood] = (ProfileGrade){ .cur = r->grade[i].now }; snprintf(good[ngood++].name, sizeof good->name, "%s", r->grade[i].tool); }
    qsort(good, (size_t)ngood, sizeof *good, by_grade); s[0] = 0; for (int i = 0; i < ngood && i < 3; i++) join(s, sizeof s, "%s(%d)", good[i].name, good[i].cur);
    static const char *const throws_[] = { "", "우투", "좌투", "양투" }, *const bats[] = { "", "우타", "좌타", "양타" };
    snprintf(a, sizeof a, "%s%s", p->throws_ > 0 && p->throws_ < 4 ? throws_[p->throws_] : "", p->bats > 0 && p->bats < 4 ? bats[p->bats] : "");

    t = begin(r, "총평"); say(t, "%d세 %s%s%s%s%s.", p->age, p->pitcher && p->throws_ == 2 ? "좌완 " : !p->pitcher && p->bats == 2 ? "좌타 " : !p->pitcher && p->bats == 3 ? "스위치 타자 " : "", job(p, k), k->level[0] && strcmp(k->level, "-") ? " (" : "", k->level[0] && strcmp(k->level, "-") ? k->level : "", k->level[0] && strcmp(k->level, "-") ? ")" : "");
    if (s[0]) say(t, "장점은 %s.", s); else if (r->ngrade) say(t, "눈에 띄는 플러스급 툴은 없음.");
    if (p->ovr > 0) say(t, "지금은 %s(종합 %d)이고, %s", r->role, p->ovr, gap >= 10 ? "성장 여지가 큼." : gap > 3 ? "아직 더 자랄 수 있음." : "거의 완성된 선수.");

    // ---- body
    t = begin(r, p->pitcher ? "신체·투구 폼" : "신체 조건");
    if (p->height > 0) say(t, "%dcm, %dkg%s%s.", p->height, p->weight, a[0] ? ", " : "", a);
    if (p->pitcher && k->arm[0]) say(t, "팔 각도는 %s.", k->arm);
    if (speed) tool(t, speed); if (stamina) tool(t, stamina);
    if (!t[0]) say(t, "확인된 정보 없음.");

    int year = p->nseason ? p->season[0].year : 0; const char *unit = p->kmh ? "km/h" : "mph";
    const ProfilePitches *v = NULL; const ProfileBalls *h = NULL;
    for (int i = 0; i < p->npitches && !v; i++) if (!year || p->pitches[i].year >= year - 1) v = &p->pitches[i];
    for (int i = 0; i < p->nballs && !h; i++) if (!year || p->balls[i].year >= year - 1) h = &p->balls[i];
    if (p->pitcher) {
        if (narm) {
            t = begin(r, "구종"); int usable = 0;
            for (int i = 0; i < narm; i++) { usable += arms[i].cur >= 48; if (i) line(t); else if (narm > 1) say(t, "주무기는 %s.", arms[0].name); tool(t, &arms[i]); if (i && arms[i].cur >= STRONG) say(t, "승부구로 쓸 만함."); else if (i && arms[i].cur < WEAK) say(t, "아직 보여주는 공 수준."); }
            line(t); if (usable) say(t, "평균급 이상 구종은 %d개.", usable); else say(t, "평균급에 이른 구종은 아직 없음.");
            if (v && v->velo > 0) say(t, "%d년 빠른 공 평균 %.1f%s.", v->year, v->velo, unit);
            if (v && v->whiff >= 0) say(t, "헛스윙 유도 %.1f%%.", v->whiff);
        }
        t = begin(r, "제구·운영");
        if (control) tool(t, control); if (stuff) tool(t, stuff);
        if (move) tool(t, move); if (homers) tool(t, homers);
        if (stuff && control && abs(stuff->cur - control->cur) >= CLEAR) say(t, "%s", stuff->cur > control->cur ? "제구보다 구위로 승부하는 투수." : "구위보다 제구로 승부하는 투수.");
        if (hold && (hold->cur < WEAK || hold->cur >= STRONG)) tool(t, hold);
        if (v && v->zone >= 0) say(t, "%d년 스트라이크존 투구 %.1f%%.", v->year, v->zone);
        if (p->at[11] > 0 && p->at[12] > 0) say(t, "선발로 %d, 불펜으로 %d.", p->at[11], p->at[12]);
        if (!t[0]) say(t, "확인된 정보 없음.");
    } else {
        if (con || pow) {
            t = begin(r, "타격"); if (con) tool(t, con); if (pow) tool(t, pow); if (gap_pow) tool(t, gap_pow);
            if (con && pow) say(t, "%s", pow->cur >= con->cur + CLEAR ? "정확성보다 장타로 승부하는 타자." : con->cur >= pow->cur + CLEAR ? "장타보다 정확성으로 승부하는 타자." : "정확성과 장타가 고른 타자.");
            if (h && h->ev > 0) say(t, "%d년 평균 타구 속도 %.1f%s, 강한 타구 %.1f%%.", h->year, h->ev, unit, h->hard);
            if (p->ground[0] && p->fly[0]) say(t, "타구 방향은 땅볼 ‘%s’, 뜬공 ‘%s’.", p->ground, p->fly);
            line(t); if (eye) tool(t, eye); if (avoid) tool(t, avoid);
            if (v && v->whiff >= 0 && v->chase >= 0) say(t, "%d년 헛스윙 %.1f%%, 존 밖 공 스윙 %.1f%%.", v->year, v->whiff, v->chase);
        }
        if (glove.cur > 0 || run) {
            t = begin(r, "수비·주루"); if (glove.cur > 0) say(t, "%s 수비(%d)는 %s.", job(p, k), glove.cur, scout_word(glove.cur));
            for (int i = 0; i < p->nside; i++) if (!p->side[i].idle && p->side[i].cur > 0) tool(t, &p->side[i]);
            if (!isnan(p->raa)) say(t, "최근 시즌 수비 %+.1f점.", p->raa);
            static const char *const at[] = { "", "", "포수", "1루수", "2루수", "3루수", "유격수", "좌익수", "중견수", "우익수" };
            s[0] = 0; for (int i = 2; i <= 9; i++) if (i != p->pos && p->trained[i] && p->at[i] > 0) join(s, sizeof s, "%s %d", at[i], p->at[i]);
            if (s[0]) say(t, "다른 자리 종합: %s.", s);
            line(t); if (run) tool(t, run); if (steal) tool(t, steal);
        }
    }
    if (p->vs_r > 0 && p->vs_l > 0) {
        t = begin(r, "좌우 상대"); int d = p->vs_r - p->vs_l; const char *who = p->pitcher ? "타자" : "투수";
        say(t, "우%s 상대 %d, 좌%s 상대 %d.", who, p->vs_r, who, p->vs_l);
        if (abs(d) < CLEAR) say(t, "좌우를 크게 가리지 않음."); else say(t, "%s%s에게 뚜렷하게 약함. %s", d > 0 ? "좌" : "우", who, p->pitcher ? "상대 타선에 따라 등판 상황을 골라 쓰는 편이 좋음." : "플래툰 기용을 고려할 만함.");
    }

    // ---- the record: his newest season, whole over his clubs at that level
    t = begin(r, "기록"); int shown = 0;
    for (int i = 0; i < p->nseason && shown < 3; i++) {
        const ProfileSeason *x = &p->season[i]; bool again = false; for (int j = 0; j < i; j++) again |= p->season[j].year == x->year && p->season[j].level == x->level; if (again) continue;
        BatLine q = { 0 }; PitLine w = { 0 }; double war = 0; int games = 0;
        for (int j = i; j < p->nseason; j++) {
            const ProfileSeason *y = &p->season[j]; if (y->year != x->year || y->level != x->level) continue; games += y->g; war += y->war;
            q.ab += y->bat.ab; q.h += y->bat.h; q.d += y->bat.d; q.t += y->bat.t; q.hr += y->bat.hr; q.bb += y->bat.bb; q.hp += y->bat.hp; q.sf += y->bat.sf; q.k += y->bat.k;
            w.outs += y->pit.outs; w.er += y->pit.er; w.h += y->pit.h; w.bb += y->pit.bb; w.k += y->pit.k;
        }
        char z[40] = ""; if (!isnan(war)) snprintf(z, sizeof z, ", WAR %.1f", war);
        if (p->pitcher ? w.outs <= 0 : q.ab <= 0) continue;
        if (shown++) line(t);
        const char *lg = x->league[0] ? x->league : x->team;
        if (p->pitcher) { PitRate e = pit_rate(&w); say(t, "%d년 %s %d경기 %d.%d이닝, 평균자책점 %.2f, WHIP %.2f, 9이닝당 삼진 %.1f 볼넷 %.1f%s.", x->year, lg, games, w.outs / 3, w.outs % 3, e.era, e.whip, e.k9, e.bb9, z); }
        else { BatRate e = bat_rate(&q); char c[3][8]; double f[] = { e.avg, e.obp, e.slg }; for (int j = 0; j < 3; j++) { snprintf(c[j], sizeof c[j], "%.3f", f[j]); if (c[j][0] == '0') memmove(c[j], c[j] + 1, strlen(c[j])); }
            say(t, "%d년 %s %d경기 %s/%s/%s, 홈런 %d%s.", x->year, lg, games, c[0], c[1], c[2], q.hr, z); }
    }
    if (!shown) say(t, "참고할 리그 기록 없음. 능력치만으로 쓴 보고서.");

    // ---- the man
    t = begin(r, "성격"); static const char *const who[PF_PERSONA] = { "리더십", "성실성", "지능", "충성심", "승부욕", "금전욕" };
    s[0] = 0; for (int i = 0; i < PF_PERSONA; i++) if (persona_step(p->persona[i]) != 2) join(s, sizeof s, "%s %s", who[i], persona_word(p->persona[i]));
    if (s[0]) say(t, "%s.", s); else say(t, "눈에 띄게 높거나 낮은 성향 없음."); if (p->morale[0]) say(t, "현재 사기는 %s.", p->morale);
    t = begin(r, "건강"); say(t, "부상 위험 11단계 중 %d단계. %s", hurt, hurt <= 2 ? "매우 튼튼함." : hurt <= 4 ? "튼튼한 편." : hurt <= 6 ? "보통." : hurt <= 8 ? "잘 다치는 편." : "부상이 매우 잦음.");

    // ---- where it goes
    t = begin(r, "전망"); if (p->ovr > 0) say(t, "종합 %d, 잠재력 %d. 다 자라면 %s, 위험도는 %s.", p->ovr, p->pot, r->ceiling, r->risk);
    if (k->seen && p->ovr > 0) {
        int peak = 0; for (int i = 1; i < SR_YEARS; i++) if (k->rating[i] > k->rating[peak]) peak = i;
        line(t); say(t, "성장 추세로는 3년 뒤 %.0f(±%.0f), %d년 뒤 %.0f(±%.0f) 예상.", k->rating[3], k->spread[3], SR_YEARS - 1, k->rating[SR_YEARS - 1], k->spread[SR_YEARS - 1]);
        if (peak && k->rating[peak] >= k->rating[0] + 2) { if (peak == SR_YEARS - 1 || k->rating[peak] < k->rating[3] + 1) say(t, "%s", k->rating[SR_YEARS - 1] >= k->rating[3] + 1 ? "그때까지 계속 오르는 흐름." : "3년 뒤쯤이면 거의 다 자람."); else say(t, "%d년 뒤가 정점.", peak); } else if (k->rating[3] <= k->rating[0] - 3) say(t, "지금 수준을 오래 지키기는 어려워 보임.");
        if (when > 0) say(t, "%d년 뒤 리그 평균 주전(%.0f)을 넘을 것으로 보임.", when, k->regular); else if (when < 0) say(t, "이 추세로는 %d년 안에 리그 평균 주전(%.0f)에 닿지 않음.", SR_YEARS - 1, k->regular);
    }
    if (!t[0]) say(t, "판단할 자료 없음.");

    t = begin(r, "보완할 점"); int holes = 0; bool told[SR_GRADES] = { false };
    for (; holes < 3; holes++) {   // the worst three
        int low = -1; for (int i = p->pitcher ? narm : 0; i < r->ngrade; i++) if (!told[i] && r->grade[i].now < WEAK && (strcmp(r->grade[i].tool, "체력") || p->role == 11) && (low < 0 || r->grade[i].now < r->grade[low].now)) low = i;
        if (low < 0) break;
        const ScoutGrade *g = &r->grade[low]; told[low] = true; if (holes) line(t);
        if (g->future >= g->now + 5) say(t, "%s(%d). 잠재력이 %d까지 있어 키울 여지가 있음.", g->tool, g->now, g->future); else say(t, "%s(%d). 잠재력도 비슷해 크게 나아지기는 어려움.", g->tool, g->now);
    }
    if (!holes) say(t, "평균을 크게 밑도는 툴 없음.");

    t = begin(r, "결론");
    if (p->ovr > 0) say(t, "%s", now >= REGULAR ? (p->mine ? "지금 주전으로 쓰는 것이 맞음." : "즉시 전력감. 영입 후보로 올릴 만함.") : when > 0 && top >= REGULAR ? (p->mine ? "서두르지 말고 키울 주전 후보." : "당장보다 몇 년 뒤를 보고 노릴 선수.") :
                        top >= REGULAR ? (p->mine ? "잠재력은 주전급이지만 성장이 따라와야 함. 계속 지켜볼 선수." : "잠재력만 보고 큰 대가를 주기는 어려움.") : now >= FRINGE || top >= BENCH ? "주전보다는 백업 자원." : "우선순위가 낮은 선수.");
    if (doubt >= 2) say(t, "%s", hurt >= 9 && doubt == 2 ? "부상 위험을 감안할 것." : "예상과 다르게 자랄 가능성을 감안할 것.");
    if (p->years_left > 0 && p->salary > 0) { money(b, sizeof b, p->salary); say(t, "계약은 올해 %s, 이번 시즌 포함 %d년%s.", b, p->years_left, p->no_trade ? ", 트레이드 거부권 있음" : ""); }
    if (!t[0]) say(t, "판단할 자료 없음.");
}
