#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "../src/planning/season.h"
static SeasonNotice says(const char *s) { return season_notice(s, NULL); }
int main(void) {
    // any day of the year; a season's page of the report closes when its last game is played
    for (int p = 0; p <= 4; p++) assert(season_may_start(p, false) && !season_may_start(p, true));   // a KBO club is run by hand
    assert(!season_may_start(5, false) && !season_may_start(-1, false));
    assert(season_ended(3, 4) && season_ended(2, 4) && !season_ended(2, 3) && !season_ended(4, 0) && !season_ended(4, 4) && !season_ended(1, 2));
    // news
    assert(says("You have received a trade proposal!") == NOTICE_READ);
    assert(says("You have received a personal message!") == NOTICE_READ);
    assert(says("Jim Smith (Boston Red Sox) was injured. He will be out for about 3 weeks.") == NOTICE_READ);
    assert(says("Jim Smith (LG 트윈스) suffered a day-to-day injury (sore back), moderate effect. Recovery is expected to take 5 days.") == NOTICE_READ);
    assert(says("Jim Smith was diagnosed with a torn UCL.") == NOTICE_READ);
    assert(says("Greg Johnson has announced that they set their team focus from 'Neutral' to 'Win Now!'") == NOTICE_READ);
    assert(says("The season is over! Your season score this year is 847. ") == NOTICE_READ);
    assert(says("Congratulations, you have won it all! You and your players join the immortals in the MLB Champions section. Well done, Jim!") == NOTICE_READ);
    // roster matters, and what they are called
    const char *ko = NULL;
    assert(season_notice("The 샌프란시스코 자이언츠 have a player designated for assignment whose DFA time runs out today. He must be assigned or released. Please go to the team transaction screen, select the Waivers & DFA area and handle the situation.", &ko) == NOTICE_HAND && ko && strstr(ko, "지명할당"));
    assert(says("The LG 트윈스 have too many foreigners on the active roster.") == NOTICE_HAND);
    assert(says("The following Team has too many players on its active roster: \nBoston") == NOTICE_HAND);
    assert(says("The following event has not been finished yet: \nFirst-Year Player Draft\nYou are now taken to the draft screen. Please use the \"Continue Draft\"-button in order to switch to the main draft screen where you can draft players. Good luck!") == NOTICE_HAND);
    // mine to answer: another job, another club, questions, anything not known
    assert(says("Congratulations!\nYou have been promoted, you now manage Boston in the MLB!") == NOTICE_STOP);
    assert(says("Boston has just announced the firing of Jim Smith.") == NOTICE_STOP);
    assert(says("You have received a trade proposal! Accept?") == NOTICE_STOP);
    ko = "x"; assert(season_notice("Something new", &ko) == NOTICE_STOP && !ko);
    assert(says("") == NOTICE_STOP && says(NULL) == NOTICE_NONE);
    // the game set to another language: its own table (data/text/gui_translations.xml) gives the English back
    static const char table[] = "<HCS i=\"1\">\n<EN>The &#37;team_name have a player designated for assignment whose DFA time runs out today. He must be assigned or released</EN>\n<KR>&#37;team_name 팀에 DFA 기간이 오늘 만료되는 지명 할당 선수가 있습니다. 이 선수는 할당 또는 릴리스되어야 합니다</KR>\n</HCS>\n"
        "<HCS i=\"2\">\n<EN>&#37;pname (&#37;teamname) was diagnosed with &#37;injury</EN>\n<KR>&#37;pname(&#37;teamname) 선수가 &#37;injury 진단을 받았습니다</KR>\n<JP>％pname（％teamname）は％injuryと診断されました</JP>\n</HCS>\n"
        "<HCS i=\"3\">\n<EN>&#37;a</EN>\n<KR>&#37;a</KR>\n</HCS>\n<HCS i=\"4\">\n<EN>You have received a trade proposal</EN>\n<KR>트레이드 제안을 받았습니다</KR>\n</HCS>\n"
        "<HCS i=\"5\">\n<EN>Fans &amp; owner have received a trade proposal and are angry</EN>\n<KR>팬 &amp; 구단주: 트레이드 제안을 받았습니다 그래서 화났습니다</KR>\n</HCS>\n";
    char en[300];
    assert(notice_english(table, "뉴욕 양키스 팀에 DFA 기간이 오늘 만료되는 지명 할당 선수가 있습니다. 이 선수는 할당 또는 릴리스되어야 합니다.", en, sizeof en) && says(en) == NOTICE_HAND);
    assert(notice_english(table, "애런 저지(뉴욕 양키스) 선수가 팔꿈치 염좌 진단을 받았습니다.", en, sizeof en) && !strcmp(en, "%pname (%teamname) was diagnosed with %injury"));
    assert(notice_english(table, "Judge（NYY）はElbow Sprainと診断されました", en, sizeof en) && says(en) == NOTICE_READ);
    assert(notice_english(table, "트레이드 제안을 받았습니다!", en, sizeof en) && !strcmp(en, "You have received a trade proposal"));
    assert(notice_english(table, "팬 & 구단주: 트레이드 제안을 받았습니다 그래서 화났습니다", en, sizeof en) && !strncmp(en, "Fans & owner", 12));   // the closest wording, not the first
    // news made of several sentences comes back as the one that fits best, and any of them is news
    assert(says("He will be out for about %t") == NOTICE_READ && says("It's a career-ending injury") == NOTICE_READ && says("%pname (%teamname) was injured") == NOTICE_READ);
    assert(says("is eligible to come off the IL") == NOTICE_READ && says("has suffered a setback in his recovery. He is not expected to recover for another %t") == NOTICE_READ);
    assert(says("%playername (%teamname) suffered a %degree injury, but the diagnosis is not yet complete. Expect results within the next few days") == NOTICE_READ);
    static const char more[] = "<HCS i=\"1\">\n<EN>may not be on the IL during the &#37;abbr offseason</EN>\n<KR>&#37;abbr 오프시즌에는 IL에 없을 수 있습니다.</KR>\n</HCS>\n<HCS i=\"2\">\n<EN>He will not miss any additional time</EN>\n<KR>출전을 금지하진 않아도 됩니다</KR>\n</HCS>\n";   // the table has the sentences without the name before them
    assert(notice_english(more, "신동건 (롯데 자이언츠)  KBO 오프시즌에는 IL에 없을 수 있습니다..", en, sizeof en) && says(en) == NOTICE_HAND);
    assert(notice_english(more, "전민재(롯데 자이언츠) 선수가 gluteus strain 진단을 받았습니다. 출전을 금지하진 않아도 됩니다.", en, sizeof en) && says(en) == NOTICE_READ);
    assert(says("He will undergo Tommy John Surgery and will miss about %t") == NOTICE_READ && says("It will now take at least %time until this injury is healed") == NOTICE_READ && says("%player got suspended for %n games") == NOTICE_READ);
    assert(says("%player_name must be activated from the IL") == NOTICE_HAND && says("%name is injured and needs your attention") == NOTICE_HAND);
    assert(!notice_english(table, "처음 보는 알림입니다.", en, sizeof en) && !notice_english(NULL, "x", en, sizeof en) && !notice_english("<HCS i=\"9\"><EN>cut", "x", en, sizeof en));
    // the day after
    assert(season_next(true, NOTICE_NONE, 0, 0) == NEXT_PLAY);
    assert(season_next(true, NOTICE_READ, 0, 0) == NEXT_PLAY);
    assert(season_next(true, NOTICE_STOP, 0, 0) == NEXT_STOP);
    assert(season_next(false, NOTICE_READ, 0, 1) == NEXT_PLAY);    // news held the day up: ask again
    assert(season_next(false, NOTICE_READ, 0, 3) == NEXT_HAND);    // and not for ever
    assert(season_next(false, NOTICE_NONE, 0, 1) == NEXT_HAND);    // the game stays put without a word
    assert(season_next(false, NOTICE_HAND, 0, 1) == NEXT_HAND);
    assert(season_next(false, NOTICE_HAND, 2, 2) == NEXT_STOP);     // the staff could not settle it either
    assert(season_next(false, NOTICE_NONE, 2, 2) == NEXT_STOP);
    assert(season_next(false, NOTICE_READ, 2, 4) == NEXT_STOP);
    // the big club was not enough: the whole organization, once
    assert(season_next(false, NOTICE_HAND, 1, 2) == NEXT_HAND && season_next(false, NOTICE_NONE, 1, 2) == NEXT_HAND && season_next(true, NOTICE_NONE, 1, 0) == NEXT_PLAY);
    // the editor's own rounds
    assert(season_duties(2, 100, 10, -1, -1, 100, 28) == (DUTY_LINEUP | DUTY_FARM));
    assert(season_duties(2, 106, 10, 100, 10, 106, 28) == 0 && season_duties(2, 107, 10, 100, 10, 107, 28) == DUTY_LINEUP);
    assert(season_duties(2, 101, 11, 100, 10, 101, 28) == DUTY_FARM);
    // an affiliate short of the nine the game asks for: filled again at once, whatever was done this month
    assert(season_duties(2, 101, 10, 100, 10, 101, 0) == DUTY_FARM && season_duties(2, 101, 10, 100, 10, 101, 8) == DUTY_FARM && season_duties(2, 101, 10, 100, 10, 101, 9) == 0);
    assert(season_duties(1, 107, 11, 100, 10, 107, 0) == 0 && season_duties(3, 101, 10, 100, 10, 101, 0) == 0);
    assert(season_duties(1, 107, 11, 100, 10, 107, 28) == 0);                   // spring rosters are the game's
    assert(season_duties(3, 107, 11, 100, 10, 107, 28) == DUTY_LINEUP);         // no farm moves in the playoffs
    // the winter market: looked over once a week from the last game to opening day
    assert(season_duties(4, 100, 11, 90, 9, -1, 28) == DUTY_STOVE && season_duties(4, 106, 11, 90, 9, 100, 28) == 0 && season_duties(4, 107, 11, 90, 9, 100, 28) == DUTY_STOVE);
    assert(season_duties(0, 107, 1, 90, 9, 100, 28) == DUTY_STOVE && season_duties(1, 107, 2, 90, 9, 100, 28) == DUTY_STOVE && season_duties(2, 107, 5, 106, 5, -1, 28) == 0);
    // the winter's own matters are the staff's
    assert(says("The following Team has not submitted its protection list yet: \nBoston") == NOTICE_HAND);
    assert(says("The following event has not been finished yet: \nRule 5 Draft") == NOTICE_HAND);
    assert(says("신동건 (롯데 자이언츠)  may not be on the IL during the KBO offseason.") == NOTICE_HAND);
    assert(says("You are now taken to the protection list screen. Please drag&drop the players from the left list into the protection area on the right. This will prevent them from being picked in the upcoming expansion draft.") == NOTICE_HAND);
    // bargaining: his least first, halfway to what he is worth to me, then all of it, and no further
    int pay = 0;
    // the game's answers (CONTRACT_OFFER_STATUS)
    // Bargaining. now: what today's plan says of him (first: the least he takes as things stand, most: what he is worth to me, contend: what is worth putting up against another club); last: the most he was offered so far for as many years.
    BidDrop why; BidTerms want = { .wanted = true, .first = 5000, .most = 9000 };
    assert(bid_next(&want, 0, ANSWER_NONE, &pay, &why) == BID_OFFER && pay == 5000);
    assert(bid_next(&want, 5000, ANSWER_WAIT, &pay, &why) == BID_WAIT && bid_next(&want, 5000, ANSWER_YES, &pay, &why) == BID_WAIT);
    // another club went higher: no end of the talks. What he takes now is read from the game, not the old figure plus a step
    BidTerms up = { .wanted = true, .first = 6100, .most = 9000 };
    assert(bid_next(&up, 5000, ANSWER_OUTBID, &pay, &why) == BID_OFFER && pay == 6100);
    assert(bid_next(&up, 5000, ANSWER_MORE, &pay, &why) == BID_OFFER && pay == 6100);
    // it is not answered at any price, nor when the money does more elsewhere
    BidTerms dear = { .wanted = true, .first = 9500, .most = 9000 }, off = { .wanted = false, .first = 5000, .most = 9000 };
    assert(bid_next(&dear, 5000, ANSWER_OUTBID, &pay, &why) == BID_DROP && why == DROP_PRICE);
    assert(bid_next(&dear, 0, ANSWER_NONE, &pay, &why) == BID_DROP && why == DROP_PRICE);
    assert(bid_next(&off, 5000, ANSWER_OUTBID, &pay, &why) == BID_DROP && why == DROP_PLAN);
    // the game names no more than he was already offered: only as far as he is worth contending for, never past his worth
    BidTerms fight = { .wanted = true, .first = 5000, .most = 9000, .contend = 7300 }, wild = { .wanted = true, .first = 5000, .most = 9000, .contend = 12000 };
    assert(bid_next(&fight, 5000, ANSWER_OUTBID, &pay, &why) == BID_OFFER && pay == 7300);
    assert(bid_next(&fight, 7300, ANSWER_OUTBID, &pay, &why) == BID_DROP && why == DROP_UNKNOWN);
    assert(bid_next(&wild, 5000, ANSWER_OUTBID, &pay, &why) == BID_OFFER && pay == 9000);
    assert(bid_next(&want, 5000, ANSWER_OUTBID, &pay, &why) == BID_DROP && why == DROP_UNKNOWN);
    assert(bid_next(&up, 5000, ANSWER_NEVER, &pay, &why) == BID_DROP && why == DROP_NEVER);          // he broke off, or wants no part of this club
    // the game's answers (15 is written in one place only, with the letter "I just received a better offer")
    assert(bid_answer(false, 0) == ANSWER_WAIT && bid_answer(true, 1) == ANSWER_YES && bid_answer(true, 3) == ANSWER_MORE && bid_answer(true, 0) == ANSWER_MORE && bid_answer(true, 14) == ANSWER_MORE);
    assert(bid_answer(true, 15) == ANSWER_OUTBID);
    // Recorded external FA cases: the screen's ask and the planner's bid both fell below our offer.
    BidTerms stale = { .wanted = true, .first = 1900000, .most = 6500000, .contend = 2350000, .external_fa = true };
    BidAnswer outbid = bid_answer(true, 15);
    assert(bid_next(&stale, 2950000, outbid, &pay, &why) == BID_CHECK_RIVAL && pay == 2950001 && why == DROP_NONE);
    stale = (BidTerms){ .wanted = true, .first = 1700000, .most = 4850000, .contend = 2100000, .external_fa = true };
    assert(bid_next(&stale, 2300000, outbid, &pay, &why) == BID_CHECK_RIVAL && pay == 2300001);
    assert(bid_next(&stale, 2300000, ANSWER_MORE, &pay, &why) == BID_DROP && why == DROP_UNKNOWN);
    stale.external_fa = false;
    assert(bid_next(&stale, 2300000, outbid, &pay, &why) == BID_DROP && why == DROP_UNKNOWN);
    stale = (BidTerms){ .wanted = true, .first = 12900000, .most = 13100000, .contend = 12950000, .external_fa = true };
    assert(bid_next(&stale, 13700000, outbid, &pay, &why) == BID_DROP && why == DROP_PRICE);
    assert(bid_next(&stale, 13100000, outbid, &pay, &why) == BID_DROP && why == DROP_PRICE);
    assert(bid_next(&stale, 13099999, outbid, &pay, &why) == BID_CHECK_RIVAL && pay == 13100000);
    stale.wanted = false;
    assert(bid_next(&stale, 13099999, outbid, &pay, &why) == BID_DROP && why == DROP_PLAN);
    stale.wanted = true;
    stale.first = 13100001;
    assert(bid_next(&stale, 13099999, outbid, &pay, &why) == BID_DROP && why == DROP_PRICE);
    assert(bid_next(&stale, 13099999, ANSWER_NEVER, &pay, &why) == BID_DROP && why == DROP_NEVER);
    assert(bid_answer(true, 7) == ANSWER_NEVER && bid_answer(true, 4) == ANSWER_NEVER && bid_answer(true, 5) == ANSWER_NEVER && bid_answer(true, 2) == ANSWER_NEVER);
    puts("PASS season: start and end, notices, the next day, weekly and monthly work");
}
