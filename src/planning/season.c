#include "season.h"
#include <ctype.h>
#include <string.h>
bool season_may_start(int phase, bool kbo) { return !kbo && phase >= SEASON_NEW && phase <= SEASON_WINTER; }
bool season_ended(int was, int now) { return (was == SEASON_REGULAR || was == SEASON_PLAYOFFS) && now != SEASON_REGULAR && now != SEASON_PLAYOFFS; }
// The game's own words (WORLD::can_advance_world and whatever sets APP_FRAMEWORK::request_event), without the names it fills in.
static const struct { const char *has; SeasonNotice is; const char *korean; } known[] = {
    { "You have received a trade proposal", NOTICE_READ, "트레이드 제안" }, { "You have received a reply to a trade proposal", NOTICE_READ, "트레이드 답장" }, { "You have received a personal message", NOTICE_READ, "개인 메일" },
    { " suffered a day-to-day injury", NOTICE_READ, "부상" }, { " was diagnosed with ", NOTICE_READ, "부상 진단" }, { ") was injured", NOTICE_READ, "부상" }, { "He will be out for about ", NOTICE_READ, "부상" }, { "It's a career-ending injury", NOTICE_READ, "부상" },
    { "the diagnosis is not yet complete", NOTICE_READ, "부상 진단 대기" }, { "is eligible to come off the IL", NOTICE_READ, "부상자 명단 복귀 가능" },
    { "has suffered a setback in his recovery", NOTICE_READ, "부상 회복 지연" }, { " announced that they set their team focus from '", NOTICE_READ, "구단 방향 변경" },
    { "will not miss any additional time", NOTICE_READ, "부상 진단" }, { "will undergo Tommy John Surgery", NOTICE_READ, "부상 진단" }, { "It will now take at least ", NOTICE_READ, "부상 회복 지연" }, { "your team trainer just told you that ", NOTICE_READ, "부상 회복 소식" }, { " got suspended for ", NOTICE_READ, "출장 정지" },
    { "must be activated from the ", NOTICE_HAND, "명단에서 풀어야 하는 선수" }, { " is injured and needs your attention", NOTICE_HAND, "1군에 남은 부상 선수" },
    { "The season is over! Your season score this year is ", NOTICE_READ, "시즌 점수" }, { "Congratulations, you have won it all!", NOTICE_READ, "우승" }, { "Scheduled game was postponed due to weather", NOTICE_READ, "우천 순연" },
    { "whose DFA time runs out today", NOTICE_HAND, "지명할당 기한이 끝나는 선수" }, { "who is not assigned to any roster", NOTICE_HAND, "소속 명단이 없는 선수" }, { "too many foreigners on the active roster", NOTICE_HAND, "외국인 등록 인원 초과" },
    { "still have non-roster invitees on their active roster", NOTICE_HAND, "개막일까지 남은 초청 선수" }, { "too many players in their international complex", NOTICE_HAND, "국제 유망주 시설 인원 초과" }, { "may not be on the IL during the ", NOTICE_HAND, "오프시즌에 풀어야 하는 부상자 명단" }, { "on the IL (", NOTICE_HAND, "부상자 명단에서 풀어야 하는 선수" },
    { "on the restricted list (", NOTICE_HAND, "제한 명단에서 풀어야 하는 선수" }, { "who has returned from a tournament", NOTICE_HAND, "대회에서 돌아온 선수" }, { "whose rehab time runs out", NOTICE_HAND, "재활 경기 기한이 끝나는 선수" },
    { "not eligible for the league anymore", NOTICE_HAND, "산하 리그 자격을 넘긴 선수" }, { "too many players on its active roster", NOTICE_HAND, "1군 등록 인원 초과" }, { "Scheduled game cannot be completed: ", NOTICE_HAND, "로스터가 맞지 않아 못 치르는 경기" },
    { "You are now taken to the draft screen", NOTICE_HAND, "신인 드래프트" }, { "You will be taken to the Trading Deadline page", NOTICE_HAND, "트레이드 마감" },
    { "has not submitted its protection list", NOTICE_HAND, SEASON_PROTECT }, { "You are now taken to the protection list screen", NOTICE_HAND, SEASON_PROTECT }, { "The following event has not been finished yet", NOTICE_HAND, "아직 끝나지 않은 드래프트" },
};
SeasonNotice season_notice(const char *text, const char **korean) {
    if (korean) *korean = NULL;
    if (!text) return NOTICE_NONE;
    for (unsigned i = 0; i < sizeof known / sizeof *known; i++) if (strstr(text, known[i].has)) {
        if (korean) *korean = known[i].korean;
        return known[i].is == NOTICE_READ && strchr(text, '?') ? NOTICE_STOP : known[i].is;   // a question is for me
    }
    return NOTICE_STOP;
}
enum { ASKS = 3, WEEK = 7 };
SeasonNext season_next(bool moved, SeasonNotice notice, int handed, int tries) {
    if (notice == NOTICE_STOP) return NEXT_STOP;
    if (moved && notice != NOTICE_HAND) return NEXT_PLAY;
    if (notice == NOTICE_READ && tries < ASKS) return NEXT_PLAY;
    return handed >= HAND_ALL ? NEXT_STOP : NEXT_HAND;
}
unsigned season_duties(int phase, int day, int month, int last_lineup, int last_farm, int last_stove, int fewest) {
    bool games = phase == SEASON_REGULAR || phase == SEASON_PLAYOFFS; unsigned due = 0;
    if (games && (last_lineup < 0 || day - last_lineup >= WEEK)) due |= DUTY_LINEUP;
    if (phase == SEASON_REGULAR && (month != last_farm || fewest < FARM_LEAST)) due |= DUTY_FARM;
    if (!games && (last_stove < 0 || day - last_stove >= WEEK)) due |= DUTY_STOVE;
    return due;
}
BidAnswer bid_answer(bool reacted, int status) {
    if (!reacted) return ANSWER_WAIT;
    switch (status) {
    case 1: return ANSWER_YES;
    case 2: case 4: case 5: case 7: return ANSWER_NEVER;   // no minor-league deal, not this league, only a contender
    case 15: return ANSWER_OUTBID;   // written in one place of the game only (PLAYER::react_to_offers), with the letter "I just received a better offer"
    default: return ANSWER_MORE;
    }
}
BidStep bid_next(const BidTerms *now, int last, BidAnswer said, int *pay, BidDrop *why) {
    *why = DROP_NONE;
    if (said == ANSWER_WAIT || said == ANSWER_YES) return BID_WAIT;
    int next = now->first > last ? now->first : now->contend < now->most ? now->contend : now->most;
    *why = said == ANSWER_NEVER ? DROP_NEVER : !now->wanted ? DROP_PLAN : now->first > now->most ? DROP_PRICE : next <= last ? DROP_UNKNOWN : DROP_NONE;
    if (*why == DROP_UNKNOWN && said == ANSWER_OUTBID && now->external_fa) {
        if (last >= now->most) { *why = DROP_PRICE; return BID_DROP; }
        *why = DROP_NONE;
        *pay = last + 1;
        return BID_CHECK_RIVAL;
    }
    if (*why) return BID_DROP;
    *pay = next; return BID_OFFER;
}
// One wording of the table, as it is stored: %names stand for what the game fills in (% may be spelled &#37; or fullwidth). Its fixed words must all be in the text, in order; returns how many letters they have, 0 if they are not.
static size_t fits(const char *w, const char *end, const char *text) {
    char part[1024]; size_t n = 0, all = 0; const char *at = text;
    for (;;) {
        bool name = false; char c = 0;
        if (w < end) {
            static const struct { const char *code; char is; } codes[] = { { "&#37;", '%' }, { "&#39;", '\'' }, { "&amp;", '&' }, { "&quot;", '"' }, { "&lt;", '<' }, { "&gt;", '>' }, { "％", '%' } };
            size_t step = 1; c = *w; for (unsigned i = 0; i < sizeof codes / sizeof *codes; i++) { size_t l = strlen(codes[i].code); if ((size_t)(end - w) >= l && !memcmp(w, codes[i].code, l)) { c = codes[i].is; step = l; } }
            w += step; if (c == '%' && w < end && isalpha((unsigned char)*w)) { name = true; while (w < end && (isalnum((unsigned char)*w) || *w == '_' || *w == '-')) w++; }
        }
        if (c && !name) { if (n + 1 >= sizeof part) return 0; part[n++] = c; continue; }
        while (n && isspace((unsigned char)part[n - 1])) n--;
        part[n] = 0; size_t skip = 0; while (isspace((unsigned char)part[skip])) skip++;
        if (part[skip]) { const char *hit = strstr(at, part + skip); if (!hit) return 0; at = hit + (n - skip); all += n - skip; }
        n = 0; if (!name) return all;
    }
}
bool notice_english(const char *table, const char *text, char *out, size_t cap) {
    size_t best = 0; const char *en = NULL, *en_end = NULL; if (!table || !text || !cap) return false;
    for (const char *e = strstr(table, "<HCS "), *next; e; e = next) {
        const char *stop = strstr(e, "</HCS>"), *from = strstr(e, "<EN>"), *to = from ? strstr(from, "</EN>") : NULL; if (!stop) break;
        next = strstr(stop, "<HCS "); if (!to || to > stop) continue;
        for (const char *l = to + 5; l < stop && (l = memchr(l, '<', (size_t)(stop - l))); l++) {   // <KR>..</KR>, <ES>..</ES>
            if (l[1] == '/' || !l[1] || !l[2] || l[3] != '>') continue;
            const char shut[] = { '<', '/', l[1], l[2], '>', 0 }, *end = strstr(l + 4, shut); if (!end || end > stop) break;
            size_t n = fits(l + 4, end, text); if (n > best) { best = n; en = from + 4; en_end = to; } l = end;
        }
    }
    if (!en) return false;
    size_t n = 0; while (en < en_end && n + 1 < cap) { if (!strncmp(en, "&#37;", 5)) { out[n++] = '%'; en += 5; } else if (!strncmp(en, "&#39;", 5)) { out[n++] = '\''; en += 5; } else if (!strncmp(en, "&amp;", 5)) { out[n++] = '&'; en += 5; } else out[n++] = *en++; }
    out[n] = 0; return true;
}
