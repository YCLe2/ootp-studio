#include "signings.h"
#include "core.h"
#include "finance/dollars.h"
#include "finance/terms.h"
#include "evaluation/clubbook.h"
#include "evaluation/league.h"
#include "game.h"
#include "planning/layout.h"
#include "planning/season.h"
#include "stove.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
enum { P_FIGURE = 0x8a4, P_QO_KIND = 0xde8, P_QO = 0xdf7, P_OFFERS = 0x1768, P_NOFFERS = 0x1774, P_OPTION = 0x8d6, P_NOW = 0x93d,
       LG_PHASE = 0x4640, LG_MIN = 0x278, P_BEST_OFFER = 0x1788, O_DISCARDED = 0xb0, O_SENT = 0xb2, O_REACTED = 0xb1, O_STATUS = 0xb6, O_ID = 0xdc, O_DELETED = 0xe0, OPTION_TEAM = 2, DEALS = 160, LENGTHS = 16, MAIL_FROM = 0x5c, MAIL_WHO = 0x60, MAIL_TEXT = 0x98, FROM_PLAYER = 2 };
typedef struct { StoveDeal d; int last, times, offer, heard, told, talk; uint32_t paper; bool live; char name[96], letter[1500]; } Bid;   // offer: its number in the save, 0 none out; paper: his contract when it was made; heard: the figure his arbitration case would give him; told: the answer already written down, -1 none; talk: the number of the first offer; letter: the last he sent
typedef struct { int id, most[LENGTHS], times; } Past;   // the most a man was offered this winter, by years: he is not asked again for less
typedef struct { int id, instead, group, day, talk; char name[96], why[40]; } Failed;
typedef struct { int id, group, day; char name[96]; } Joined;
static Bid bids[DEALS]; static int nbids; static SigningCount count; static int gone[256], ngone;   // no more talks with these this winter
static Past past[DEALS]; static Failed failed[DEALS]; static Joined joined[DEALS]; static int npast, nfailed, njoined;
static void (*execute_fn)(void *team, void *p, uint8_t his, uint8_t opt_out), (*decline_fn)(void *team, void *p, uint8_t his, uint8_t opt_out);

void signings_reset(void) { nbids = ngone = npast = nfailed = njoined = 0; count = (SigningCount){ 0 }; }
SigningCount signings_count(void) { return count; }
static const char *money(long long v) { return money_text((double)v, money_places); }
static void who(uint8_t *p, char *out, size_t cap) { if (!g_player_name(p, out, cap)) snprintf(out, cap, "#%d", rd32(p, P_ID)); }
static bool refused(int id) { for (int i = 0; i < ngone; i++) if (gone[i] == id) return true; return false; }
static void refuse(int id) { if (!refused(id)) { if (ngone == 256) { memmove(gone, gone + 1, sizeof gone - sizeof *gone); ngone--; } gone[ngone++] = id; } }
static void drop(Bid *b) { b->live = false; }
static Bid *bid_of(int id) { for (int i = 0; i < nbids; i++) if (bids[i].live && bids[i].d.id == id) return &bids[i]; return NULL; }
static const uint8_t *offer_of(const uint8_t *p, int id) {   // his own list: an offer he no longer holds is over
    int n = rd32(p, P_NOFFERS); uint8_t **l = rdptr(p, P_OFFERS); if (!l || n <= 0 || n > 5000) return NULL;
    for (int i = n - 1; i >= 0; i--) if (l[i] && rd32(l[i], O_ID) == id) return l[i];
    return NULL;
}
static uint32_t paper(const uint8_t *p) {   // the contract and extension he has, whatever season of it this is
    uint32_t h = 2166136261u; for (int i = P_SALARY; i <= P_CONTRACT_YEARS; i++) h = (h ^ p[i]) * 16777619u;
    for (int i = P_EXT_SALARY; i <= P_EXT_YEARS; i++) h = (h ^ p[i]) * 16777619u;
    return h;
}
static bool kept(uint8_t *p, const Bid *b) {   // the deal is signed. A new year or a settled arbitration case changes his contract too, but into one of a single year at that figure
    if (!g_mine(p) || !b->d.ext) return g_mine(p);
    if (paper(p) == b->paper) return false;
    return g_ext_years(p) == b->d.years || (p[P_CONTRACT_YEARS] == b->d.years && (b->d.years > 1 || rd32(p, P_SALARY) != b->heard));
}
static Past *past_of(int id) {
    for (int i = 0; i < npast; i++) if (past[i].id == id) return &past[i];
    if (npast == DEALS) { memmove(past, past + 1, sizeof past - sizeof *past); npast--; }
    past[npast] = (Past){ .id = id }; return &past[npast++];
}
static int today(void) { int y, m, d; g_date(&y, &m, &d); return y * 10000 + m * 100 + d; }
static int group_of(const uint8_t *p) { int s = p[P_POSITION]; return s == 1 ? p[P_ROLE] == 11 ? 1 : 2 : s == 2 ? 3 : s <= 6 ? 4 : s <= 9 ? 5 : 6; }   // starter, reliever, catcher, infield, outfield, hitter only

// ---- what is written down ----
static void name_in(BookLine *l, const char *key, int id) { char nm[96] = ""; uint8_t *p = id > 0 ? g_player(id) : NULL; if (p) who(p, nm, sizeof nm); line_text(l, key, nm); }
static void plan_in(BookLine *l, const StoveDeal *d) {   // what he was worth to me that day, and against what
    line_num(l, "years", d->years); line_num(l, "takes", d->first); line_num(l, "most", d->most); line_num(l, "contend", d->contend); line_num(l, "gain", d->why.gain);
    line_nums(l, "wins", d->why.wins, PLAN_YEARS); line_nums(l, "war", d->why.war, PLAN_YEARS); line_num(l, "room", (double)d->why.room);
    float left[PLAN_YEARS]; for (int k = 0; k < PLAN_YEARS; k++) left[k] = (float)((double)d->why.left[k] / 1e6); line_nums(l, "left_m", left, PLAN_YEARS);
    line_num(l, "structure", d->shape.kind); if (d->why.instead) { line_num(l, "instead", d->why.instead); name_in(l, "instead_name", d->why.instead); } if (d->why.note[0]) line_text(l, "plan_says", d->why.note);
}
static void note_open(BookLine *l, const char *what, const Bid *b) {
    line_open(l, what); line_text(l, "engine", CLUB_ENGINE); line_num(l, "day", today()); line_num(l, "talk", b->talk); line_num(l, "id", b->d.id); line_text(l, "name", b->name); line_num(l, "mine", b->d.ext);
}
static void note_done(BookLine *l) { char path[1200]; save_file("deals", path, sizeof path); if (!path[0] || !line_write(l, path)) ed_log("signing", "협상 기록을 저장하지 못했어요"); }
static BookLine line;
static void note_end(const Bid *b, const char *how, const char *why, int to) {
    note_open(&line, "end", b); line_text(&line, "how", how); line_text(&line, "why", why); line_num(&line, "offers", b->times); line_num(&line, "years", b->d.years); line_num(&line, "last", b->last); line_num(&line, "code", b->told); if (to > 0) line_num(&line, "to", to);
    line_num(&line, "gain", b->d.why.gain); line_nums(&line, "wins", b->d.why.wins, PLAN_YEARS); line_nums(&line, "war", b->d.why.war, PLAN_YEARS); note_done(&line);
    const uint8_t *p = g_player(b->d.id); if (!p) return; int g = group_of(p);
    if (!strcmp(how, "signed")) { if (njoined < DEALS && !b->d.ext) { Joined *j = &joined[njoined++]; *j = (Joined){ .id = b->d.id, .group = g, .day = today() }; strlcpy(j->name, b->name, sizeof j->name); } for (int i = 0; i < nfailed; i++) if (failed[i].id == b->d.id) failed[i--] = failed[--nfailed]; return; }
    if (!b->times) return;
    for (int i = 0; i < nfailed; i++) if (failed[i].id == b->d.id) return;   // the same man, given up once more
    if (nfailed < DEALS) { Failed *f = &failed[nfailed++]; *f = (Failed){ .id = b->d.id, .instead = b->d.why.instead, .group = g, .day = today(), .talk = b->talk }; strlcpy(f->name, b->name, sizeof f->name); strlcpy(f->why, why, sizeof f->why); }
}
static void after_winter(void) {   // of each man not signed: who came instead
    for (int i = 0; i < nfailed; i++) {
        const Failed *f = &failed[i]; int n = 0; bool planned = false; char list[1500] = "["; size_t at = 1;
        for (int j = 0; j < njoined; j++) { planned |= joined[j].id == f->instead; if (joined[j].group == f->group && joined[j].day >= f->day && at < sizeof list - 40) { at += (size_t)snprintf(list + at, sizeof list - at, "%s%d", n ? "," : "", joined[j].id); n++; } }
        snprintf(list + at, sizeof list - at, "]"); line_open(&line, "instead"); line_text(&line, "engine", CLUB_ENGINE); line_num(&line, "day", today()); line_num(&line, "talk", f->talk); line_num(&line, "id", f->id); line_text(&line, "name", f->name); line_text(&line, "why", f->why);
        line_num(&line, "planned", f->instead); line_num(&line, "planned_came", planned); line_num(&line, "same_place", n); line_raw(&line, "came", list); note_done(&line);
    }
    nfailed = 0;
}

static uint8_t (*orig_send)(void *db, void *mail, uint8_t flag);
static uint8_t hook_send(void *db, uint8_t *mail, uint8_t flag) {   // his words are read before the game files the letter away
    if (mail && nbids && rd32(mail, MAIL_FROM) == FROM_PLAYER) { Bid *b = bid_of(rd32(mail, MAIL_WHO)); const uint8_t *s = b ? rdptr(mail, MAIL_TEXT) : NULL; const char *raw = s ? rdptr(s, 8) : NULL; if (raw) g_decode(raw, b->letter, sizeof b->letter); }
    return orig_send(db, mail, flag);
}
void signings_install(void) {
    static bool did; if (did) return; did = true; uintptr_t send = sym("__ZN8DATABASE12send_messageEP12MAIL_MESSAGEh");
    if (!send || !hook_function(send, hook_send, (void **)&orig_send)) ed_log("signing", "선수가 보낸 메일을 읽지 못해요. 응답 코드만 기록해요");
}

// ---- bargaining ----
static const uint8_t *rival_offer(const uint8_t *p, int team) {
    if (!g_owner_thread()) return NULL;
    int best = rd32(p, P_BEST_OFFER);
    const uint8_t *rival = best > 0 ? offer_of(p, best) : NULL;
    if (!rival || rival[O_DELETED] || rival[O_DISCARDED] || !rival[O_SENT] ||
        rival[CO_EXTENSION] || bid_answer(rival[O_REACTED], rd16(rival, O_STATUS)) != ANSWER_YES ||
        rival[PC_YEARS] < 1 || rival[PC_YEARS] > PC_MAX_YEARS) return NULL;
    int other = rd32(rival, PC_TEAM);
    return other > 0 && other != team && g_team(other) ? rival : NULL;
}

static bool make(Bid *b, uint8_t *p, int team, int pay, const uint8_t *rival, SigningTell tell) {
    char say[300]; const char *why;
    int before = b->last;
    int id = contract_submit(p, team, b->d.ext, b->d.years, &pay, b->d.least,
                             b->d.shape.kind ? &b->d.shape : NULL, rival,
                             rival ? offer_of(p, b->offer) : NULL, b->d.most, &why);
    if (!id) {
        snprintf(say, sizeof say, "%s: 제안하지 못했어요 (%s)", b->name, why);
        ed_log("signing", "%s", say);
        if (rival) { count.dropped++; tell(say); }
        note_end(b, "not offered", why, 0);
        drop(b);
        return false;
    }
    Past *was = past_of(b->d.id); if (b->d.years < LENGTHS && was->most[b->d.years] < pay) was->most[b->d.years] = pay;
    was->times++; b->offer = id; b->last = pay; b->times++; count.offered++; if (!b->talk) b->talk = id;
    note_open(&line, b->times > 1 ? "raise" : "offer", b); line_num(&line, "offer", id); line_num(&line, "n", b->times); line_num(&line, "pay", pay); if (before) line_num(&line, "before", before); plan_in(&line, &b->d); note_done(&line);
    b->told = -1; b->letter[0] = 0;
    snprintf(say, sizeof say, "%s: %d년 연 %s에 %s%s", b->name, b->d.years, money(pay), b->d.ext ? "재계약 제안" : "영입 제안", b->times > 1 ? " (조건을 바꿔 다시)" : ""); tell(say); return true;
}
static void bargain(Bid *b, uint8_t *p, int team, BidAnswer said, bool wanted, SigningTell tell) {
    static const char *const words[] = { "", "선수가 받아들이지 않음", "같은 돈을 다른 곳에 쓰는 쪽이 나음", "요구가 이 선수 가치보다 비쌈", "얼마를 더 원하는지 알 수 없음" };
    int pay = 0; char say[300]; BidDrop why;
    BidTerms now = { wanted, b->d.first, b->d.most, b->d.contend, !b->d.ext && is_free_agent(p) };
    BidStep step = bid_next(&now, b->d.years < LENGTHS ? past_of(b->d.id)->most[b->d.years] : b->last, said, &pay, &why);
    switch (step) {
    case BID_WAIT: return;
    case BID_OFFER: make(b, p, team, pay, NULL, tell); return;
    case BID_CHECK_RIVAL: {
        const uint8_t *prior = offer_of(p, b->offer);
        const uint8_t *rival = rival_offer(p, team);
        if (rival && prior && prior[O_SENT] && !prior[O_DISCARDED] && !prior[O_DELETED]) {
            note_open(&line, "rival", b);
            line_num(&line, "rival", rd32(rival, O_ID));
            line_num(&line, "team", rd32(rival, PC_TEAM));
            line_num(&line, "years", rival[PC_YEARS]);
            line_num(&line, "most", b->d.most);
            note_done(&line);
            make(b, p, team, pay, rival, tell);
            return;
        }
        why = DROP_UNKNOWN;
        break;
    }
    case BID_DROP: break;
    }
    if (why == DROP_NEVER) refuse(b->d.id);   // otherwise a later plan may want him again, on better terms than he was offered
    if (b->times) { count.dropped++; note_open(&line, "judged", b); plan_in(&line, &b->d); line_text(&line, "why", words[why]); note_done(&line); note_end(b, "given up", words[why], 0); snprintf(say, sizeof say, "%s: 협상을 접었어요 (%s)", b->name, words[why]); tell(say); }
    drop(b);
}
static const StoveDeal *plan_today(int *n) {   // one plan a day is enough for all who answered
    static StoveDeal plan[DEALS]; static int day, got; static const void *db; if (day != today() || db != g_solo_db()) { char error[200]; day = today(); db = g_solo_db(); got = stove_deals(plan, DEALS, error, sizeof error); if (got < 0) ed_log("signing", "다시 제안할지 정할 계획을 세우지 못했어요: %s", error); }
    *n = got; return plan;
}
static bool think_again(Bid *b) {   // he wants more: what is he worth today, his seasons to come, my roster, the money and the others on the market all looked at anew. false: he is not in the plan any more
    int n; const StoveDeal *plan = plan_today(&n);
    for (int i = 0; i < n; i++) if (plan[i].id == b->d.id && (plan[i].act == DEAL_SIGN || plan[i].act == DEAL_PASS)) { bool wanted = plan[i].act == DEAL_SIGN; if (wanted) b->d = plan[i]; else { b->d.why = plan[i].why; b->d.first = plan[i].first; } return wanted; }
    memset(&b->d.why, 0, sizeof b->d.why); b->d.why.gain = NAN; strlcpy(b->d.why.note, n < 0 ? "계획 없음" : "계획의 후보에 없음", sizeof b->d.why.note); return false;
}
void signings_day(uint8_t *league, uint8_t *team, SigningTell tell) {
    int me = rd32(team, TEAM_ID); char say[300]; if (league[LG_PHASE] == SEASON_REGULAR && nfailed) after_winter();
    for (int i = 0; i < nbids; i++) {
        Bid *b = &bids[i]; if (!b->live) continue;
        uint8_t *p = g_player(b->d.id); if (!p) { note_end(b, "gone", "선수가 없음", 0); drop(b); continue; }
        if (b->times && kept(p, b)) {
            if (b->d.ext) count.mine++; else count.joined++; count.spent += (long long)b->last * b->d.years; note_end(b, "signed", "", me); drop(b); refuse(b->d.id);   // one deal a winter: next year's is for next winter
            snprintf(say, sizeof say, "%s: %d년 연 %s에 %s", b->name, b->d.years, money(b->last), b->d.ext ? "재계약했어요" : "영입했어요"); tell(say); continue;
        }
        bool open = b->d.ext ? g_mine(p) : is_free_agent(p);
        if (!open) { if (b->times) { count.lost++; note_end(b, "lost", b->d.ext ? "FA로 나감" : "다른 팀과 계약", rd32(p, P_TEAM)); snprintf(say, sizeof say, "%s: %s", b->name, b->d.ext ? "FA로 나갔어요" : "다른 팀과 계약했어요"); tell(say); } drop(b); continue; }
        const uint8_t *o = b->offer ? offer_of(p, b->offer) : NULL; if (!o) { if (b->times) note_end(b, "withdrawn", "게임이 제안을 거둠", 0); drop(b); continue; }   // the next plan sees to him again
        int code = rd16(o, O_STATUS); BidAnswer said = bid_answer(o[O_REACTED], code);
        if (o[O_REACTED] && code != b->told) { b->told = code; note_open(&line, "answer", b); line_num(&line, "offer", b->offer); line_num(&line, "code", code); line_num(&line, "last", b->last); line_text(&line, "means", said == ANSWER_YES ? "leading" : said == ANSWER_OUTBID ? "outbid" : said == ANSWER_NEVER ? "never" : "more"); line_text(&line, "letter", b->letter); note_done(&line); }
        if (said == ANSWER_WAIT || said == ANSWER_YES) continue;
        bool wanted = said != ANSWER_NEVER && think_again(b); int n; plan_today(&n); if (said != ANSWER_NEVER && n < 0) continue;   // no plan today: tomorrow
        bargain(b, p, me, said, wanted, tell);
    }
}
static void option(uint8_t *team, uint8_t *p, bool take, const char *name, SigningTell tell) {   // the game asks by mail once the season is over; an answered one is no longer an option year
    int slot = p[P_CONTRACT_YEARS] - 3 != p[P_NOW]; char say[300]; if (p[P_OPTION + slot] != OPTION_TEAM || !execute_fn || !decline_fn) return;
    (take ? execute_fn : decline_fn)(team, p, 0, 0); if (p[P_OPTION + slot] == OPTION_TEAM && g_mine(p) && take) { ed_log("signing", "%s: 팀 옵션이 처리되지 않았어요", name); return; }
    snprintf(say, sizeof say, "%s: 팀 옵션 %s", name, take ? "행사" : "거절"); tell(say);
}
void signings_plan(uint8_t *league, uint8_t *team, SigningTell tell) {
    static bool found; if (!found) { found = true; execute_fn = (void *)sym("__ZN4TEAM14execute_optionEP6PLAYERhh"); decline_fn = (void *)sym("__ZN4TEAM14decline_optionEP6PLAYERhh"); }
    static StoveDeal plan[DEALS]; char error[200], say[300]; int me = rd32(team, TEAM_ID), n = stove_deals(plan, DEALS, error, sizeof error); bool winter = league[LG_PHASE] == SEASON_WINTER;
    if (n < 0) { ed_log("signing", "계획을 세우지 못했어요: %s", error); return; }
    int open = 0; for (int i = 0; i < nbids; i++) if (bids[i].live) bids[open++] = bids[i];
    nbids = open;
    for (int i = 0; i < n; i++) {
        const StoveDeal *d = &plan[i]; uint8_t *p = g_player(d->id); char name[96]; if (!p) continue; who(p, name, sizeof name);
        int figure = rd32(p, P_FIGURE), least = (int)fmax(rd32(league, LG_MIN), ceil(.8 * g_salary_now(p)));   // the page itself takes no figure under these
        switch ((DealAct)d->act) {
        case DEAL_OPTION: case DEAL_VOID: if (winter) option(team, p, d->act == DEAL_OPTION, name, tell); break;
        case DEAL_CUT: if (figure > 0) { wr32(p, P_FIGURE, 0); snprintf(say, sizeof say, "%s: 연봉조정 제시를 거둬들였어요 (논텐더)", name); tell(say); } break;
        case DEAL_TENDER: if (figure > 0 && d->first >= least && d->first != figure) { wr32(p, P_FIGURE, d->first); snprintf(say, sizeof say, "%s: 연봉조정 %s 제시", name, money(d->first)); tell(say); } break;
        case DEAL_QO: if (p[P_QO_KIND] && !p[P_QO]) { p[P_QO] = 1; snprintf(say, sizeof say, "%s: 퀄리파잉 오퍼", name); tell(say); } break;
        case DEAL_SIGN:
            if (refused(d->id) || bid_of(d->id) || nbids == DEALS || (d->swap && refused(d->swap))) break;   // nor does a foreigner make way for another the winter he signed
            bids[nbids] = (Bid){ .d = *d, .live = true }; bids[nbids].paper = paper(p); bids[nbids].heard = figure; bids[nbids].told = -1; strlcpy(bids[nbids].name, name, sizeof bids->name); bargain(&bids[nbids++], p, me, ANSWER_NONE, true, tell); break;
        case DEAL_PASS: break;
        }
    }
    ed_log("signing", "계획 %d건 · 나가 있는 제안 %d건 · 재계약 %d · 영입 %d · 놓침 %d", n, nbids, count.mine, count.joined, count.lost);
}
