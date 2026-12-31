// A scouting report: grades, role, risk and arrival follow from the player, and nothing is claimed that the game does not say.
#include "../src/evaluation/scoutreport.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static const char *note(const ScoutReport *r, const char *head) { for (int i = 0; i < r->nnote; i++) if (!strcmp(r->note[i].head, head)) return r->note[i].text; return ""; }
static const ScoutGrade *tool(const ScoutReport *r, const char *name) { for (int i = 0; i < r->ngrade; i++) if (!strcmp(r->grade[i].tool, name)) return &r->grade[i]; return NULL; }
static bool says(const ScoutReport *r, const char *what) { for (int i = 0; i < r->nnote; i++) if (strstr(r->note[i].text, what)) return true; return false; }
static void sound(const ScoutReport *r) {   // no gaps, no broken numbers
    for (int i = 0; i < r->nnote; i++) { const char *t = r->note[i].text; assert(r->note[i].head[0] && t[0] && !strstr(t, "nan") && !strstr(t, "(null)") && !strstr(t, "  ") && strlen(t) < sizeof r->note[i].text - 1); }
}
static Profile batter(void) {
    Profile p = { .id = 1, .pos = 6, .age = 28, .height = 185, .weight = 88, .bats = 2, .throws_ = 1, .ovr = 58, .pot = 60, .name = "주전 유격수", .team = "서울", .vs_r = 58, .vs_l = 57, .prone = 24, .salary = 5000000, .years_left = 2,
        .main = { { "컨택", 60, 62, 14, false }, { "삼진 회피", 55, 55, 30, false }, { "BABIP", 50, 52, 50, false }, { "갭 파워", 49, 50, 55, false }, { "파워", 38, 40, 90, false }, { "선구안", 52, 52, 41, false } }, .nmain = 6,
        .side = { { "내야 범위", 66, 0, 5, false }, { "내야 실책 억제", 60, 0, 12, false }, { "내야 송구", 61, 0, 12, false }, { "병살 처리", 58, 0, 20, false }, { "외야 범위", 30, 0, 95, true } }, .nside = 5,
        .body = { { "주력", 63, 0, 12, false }, { "도루 능력", 55, 0, 25, false }, { "주루 센스", 50, 0, 50, false } }, .nbody = 3, .persona = { 100, 100, 100, 100, 100, 100 }, .mood = -1, .raa = NAN };
    p.radar[4].cur = 62;
    p.season[0] = (ProfileSeason){ .year = 2030, .level = 1, .g = 140, .pa = 600, .team = "서울", .bat = { .ab = 540, .h = 155, .d = 28, .t = 3, .hr = 9, .bb = 50, .hp = 4, .sf = 5, .k = 90 }, .war = 4.1 }; p.nseason = 1;
    return p;
}
static Profile pitcher(void) {
    Profile p = { .id = 2, .pos = 1, .role = 11, .pitcher = true, .age = 27, .height = 190, .weight = 95, .bats = 1, .throws_ = 2, .ovr = 62, .pot = 64, .name = "좌완 선발", .team = "부산", .vs_r = 55, .vs_l = 68, .prone = 170,
        .main = { { "구위", 64, 66, 9, false }, { "제구", 41, 45, 80, false }, { "무브먼트", 58, 58, 22, false }, { "피홈런 억제", 62, 62, 14, false }, { "피BABIP", 47, 50, 61, false } }, .nmain = 5,
        .side = { { "포심", 62, 64, 12, false }, { "체인지업", 45, 55, 70, false }, { "슬라이더", 70, 72, 3, false } }, .nside = 3,
        .body = { { "체력", 61, 0, 15, false }, { "구속", 65, 0, 8, false }, { "주자 견제", 35, 0, 91, false } }, .nbody = 3, .persona = { 100, 100, 100, 100, 100, 100 }, .mood = -1, .raa = NAN };
    p.at[11] = 62; p.at[12] = 60; return p;
}

int main(void) {
    static ScoutReport r;
    // the words of the scale
    assert(!strcmp(scout_word(50), "평균") && !strcmp(scout_word(60), "플러스") && !strcmp(scout_word(70), "플러스플러스") && !strcmp(scout_word(80), "최상급") && !strcmp(scout_word(0), "-"));

    // an established shortstop: graded tool by tool, already a regular
    Profile p = batter(); ScoutLook k = { .level = "MLB", .rung = 1, .spot = 6, .seen = true, .rating = { 58, 59, 59, 58, 57, 55, 53 }, .spread = { 0, 3, 4, 5, 6, 6, 7 }, .regular = 54, .spare = 42 };
    scout_report(&p, &k, &r); sound(&r);
    assert(r.now == 58 && r.future == 60 && tool(&r, "컨택")->now == 60 && tool(&r, "컨택")->future == 62 && tool(&r, "주력")->future == 63);   // a tool the game gives no potential stays as it is
    assert(tool(&r, "송구")->now == 61 && tool(&r, "수비")->now == 62 && !tool(&r, "외야 범위"));   // only what his position uses
    assert(strstr(r.role, "주전") && !strcmp(r.arrival, "지금") && !strcmp(r.risk, "낮음"));
    assert(strstr(note(&r, "신체 조건"), "185cm") && strstr(note(&r, "신체 조건"), "우투좌타") && strstr(note(&r, "기록"), ".287") && strstr(note(&r, "보완할 점"), "파워") && !strstr(note(&r, "보완할 점"), "컨택"));

    // a teenager far from the league: the forecast says when he passes its regulars, and that it is far from sure
    p = batter(); p.age = 19; p.ovr = 34; p.pot = 66; p.nseason = 0; k = (ScoutLook){ .level = "A", .rung = 5, .spot = 6, .seen = true, .rating = { 34, 40, 46, 51, 55, 58, 60 }, .spread = { 0, 6, 8, 9, 10, 10, 11 }, .regular = 54, .spare = 42 };
    scout_report(&p, &k, &r); sound(&r);
    assert(!strstr(r.role, "주전") && strstr(r.ceiling, "주전") && !strcmp(r.arrival, "4년 뒤") && !strcmp(r.risk, "매우 높음") && strstr(note(&r, "기록"), "없음"));
    assert(!strcmp(r.role, "1군 전력 밖") && !says(&r, "현재 아직"));
    // a raw player has many holes: the worst three are named
    { Profile w = p; for (int i = 0; i < w.nmain; i++) w.main[i].cur = 30 + i, w.main[i].pot = 50; scout_report(&w, &k, &r); int n = 1; for (const char *c = note(&r, "보완할 점"); *c; c++) n += *c == '\n'; assert(n == 3); scout_report(&p, &k, &r); }
    // where regulars and replacements are close, a regular is no star yet
    { ScoutLook n = k; n.regular = 50; n.spare = 47; p.ovr = 53; p.pot = 54; scout_report(&p, &n, &r); assert(strstr(r.role, "주전급") && !strstr(r.role, "중심")); p.ovr = 34; p.pot = 66; }
    // the same boy forecast to stall never arrives as a regular
    for (int i = 0; i < SR_YEARS; i++) k.rating[i] = 34 + i; scout_report(&p, &k, &r); sound(&r);
    assert(strcmp(r.arrival, "4년 뒤") && !strstr(r.arrival, "년 뒤"));

    // a left-handed starter: pitches best first, the arm angle, his weak side and his health
    p = pitcher(); k = (ScoutLook){ .level = "MLB", .arm = "보통 (3/4)", .rung = 1, .spot = 11, .seen = true, .rating = { 62, 62, 62, 61, 60, 58, 56 }, .spread = { 0, 3, 4, 5, 6, 6, 7 }, .regular = 53, .spare = 40 };
    p.pitches[0] = (ProfilePitches){ .year = 2030, .level = 1, .pitches = 2400, .velo = 95.4, .zone = 46, .swing = 47, .whiff = 29.5, .chase = 31 }; p.npitches = 1;
    scout_report(&p, &k, &r); sound(&r);
    const char *a = strstr(note(&r, "구종"), "슬라이더"), *b = strstr(note(&r, "구종"), "포심"), *c = strstr(note(&r, "구종"), "체인지업"); assert(a && b && c && a < b && b < c);
    assert(strstr(note(&r, "신체·투구 폼"), "보통 (3/4)") && strstr(note(&r, "구종"), "95.4") && strstr(r.role, "선발") && strstr(note(&r, "보완할 점"), "제구") && strstr(note(&r, "건강"), "10단계") && says(&r, "좌타자"));
    assert(strstr(note(&r, "구종"), "체인지업(45)은 평균 약간 아래지만 평균 이상까지 자랄 수 있음") && strstr(note(&r, "구종"), "슬라이더(70)는 플러스플러스"));   // written out, with the right particle
    assert(!strcmp(r.grade[0].tool, "슬라이더") && r.ngrade == 8);

    // without a forecast nothing is said about when; an empty profile still reads
    k.seen = false; scout_report(&p, &k, &r); sound(&r); assert(!r.arrival[0]);
    p = (Profile){ .pos = 10, .raa = NAN, .mood = -1 }; k = (ScoutLook){ 0 }; scout_report(&p, &k, &r); sound(&r); assert(!r.ngrade);
    puts("PASS scouting report: grades, role, arrival, risk, evidence");
    return 0;
}
