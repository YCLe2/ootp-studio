// The league's own rules, read from the save: what they are, how they are said and what a new year changed. And money in a league that pays thousands.
#include "../src/evaluation/rules.h"
#include "../src/finance/dollars.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
static uint8_t lg[0x5000], subs[2][0x60]; static const uint8_t *sub_list[2] = { subs[0], subs[1] };
static void put(int at, int v, int n) { memcpy(lg + at, &v, (size_t)n); }
static void dh(int first, int second) { const uint8_t **l = sub_list; int two = 2; memcpy(lg + 0x4b88, &l, 8); memcpy(lg + 0x4b94, &two, 4); subs[0][0x3c] = (uint8_t)first; subs[1][0x3c] = (uint8_t)second; }
static const char *said(const LeagueRules *r, RuleId id) { static char s[96]; rule_say(id, r->value[id], s, sizeof s); return s; }
int main(void) {
    // the majors of 1946 as the game keeps them
    put(0x4644, 1946, 2); put(0x3dc, 154, 2); put(0x24a, 25, 2); put(0x24c, 40, 2); put(0x270, 15, 1); put(0x272, 60, 1); put(0x310, 1, 1); put(0x23b, 1, 1); put(0x278, 5000, 4); put(0x29c, 42800, 4); put(0x2e4, 1, 1); put(0x222, 168, 2); dh(0, 0);
    LeagueRules old; rules_read(lg, &old);
    assert(old.season == 1946 && old.small_money);
    assert(old.value[RULE_GAMES] == 154 && old.value[RULE_ACTIVE] == 25 && old.value[RULE_RESERVE] == 1 && old.value[RULE_DH] == 0);
    assert(!strcmp(said(&old, RULE_GAMES), "154경기") && !strcmp(said(&old, RULE_FA_YEARS), "없음") && !strcmp(said(&old, RULE_DH), "없음") && !strcmp(said(&old, RULE_LEAST_PAY), "$5,000"));
    int ch[RULES]; assert(rules_changed(&old, &old, ch) == 0);
    // years on: free agency, arbitration, a designated hitter in one league, better pay
    put(0x4644, 1976, 2); put(0x3dc, 162, 2); put(0x310, 0, 1); put(0x25a, 6, 2); put(0x25c, 2, 2); put(0x278, 19000, 4); dh(1, 0);
    LeagueRules now; rules_read(lg, &now); int n = rules_changed(&old, &now, ch); bool seen[RULES] = { false }; for (int i = 0; i < n; i++) seen[ch[i]] = true;
    assert(n == 6 && seen[RULE_GAMES] && seen[RULE_RESERVE] && seen[RULE_FA_YEARS] && seen[RULE_ARB_YEARS] && seen[RULE_LEAST_PAY] && seen[RULE_DH]);
    assert(!strcmp(said(&now, RULE_FA_YEARS), "6년") && !strcmp(said(&now, RULE_DH), "한 리그만"));
    // today's majors: paid in millions; a rule kept as a signed number
    memset(lg, 0, sizeof lg); put(0x4644, 2027, 2); put(0x29c, 32500000, 4); put(0x278, 780000, 4); put(0x274, 0xffff, 2); dh(1, 1);
    LeagueRules mod; rules_read(lg, &mod); assert(!mod.small_money && mod.value[RULE_FOREIGN] == -1 && mod.value[RULE_DH] == 2);
    // a number that belongs to something the league does not have says nothing, and its change is none
    assert(rule_moot(&old, RULE_TAX_LINE) && rule_moot(&old, RULE_TAX_RATE) && rule_moot(&old, RULE_QO) && rule_moot(&old, RULE_ROUNDS) && !rule_moot(&old, RULE_GAMES));
    LeagueRules a = old, b = old; b.value[RULE_TAX_LINE] = 140; assert(rules_changed(&a, &b, ch) == 0); a.value[RULE_TAX] = b.value[RULE_TAX] = 1; assert(rules_changed(&a, &b, ch) == 1 && ch[0] == RULE_TAX_LINE);
    // pages about a rule the league does not have
    assert(rules_page(&old, "순위") && rules_page(&mod, "순위"));
    old.value[RULE_FORTY] = old.value[RULE_RULE5] = 0; assert(!rules_page(&old, "40인 가드") && rules_page(&now, "40인 가드"));
    old.value[RULE_TRADES] = 0; assert(!rules_page(&old, "트레이드") && !rules_page(&old, "트레이드 블록") && !rules_page(&old, "트레이드 계산기") && !rules_page(&old, "트레이드 찾기"));
    // money
    assert(!strcmp(money_text(1234567, 2), "$1.23M") && !strcmp(money_text(-3000000, 1), "-$3.0M") && !strcmp(money_move(1200000, 1), "+1.2M") && !strcmp(money_plain(1200000, 1), "1.2M"));
    money_small = true;
    assert(!strcmp(money_text(42800, 2), "$42,800") && !strcmp(money_text(1470000, 1), "$1,470,000") && !strcmp(money_text(900, 1), "$900") && !strcmp(money_text(-5000, 2), "-$5,000"));
    assert(!strcmp(money_move(1200, 1), "+$1,200") && !strcmp(money_move(-1200, 1), "-$1,200") && !strcmp(money_plain(1200, 1), "$1,200"));
    // no free agency: every contract counts for what a win costs, and a man stays as long as his club wants him
    assert(pay_counts(3, 0) && pay_counts(6, 6) && !pay_counts(5, 6)); assert(seasons_held(4, 6, 1, 7) == 2 && seasons_held(9, 0, 1, 7) == 7 && seasons_held(8, 6, 3, 7) == 3);
    {   // held for good he stays while a later season is still worth more than its pay: a boy's empty first years count towards his good ones, an old man's last ones do not
        double boy[8] = { 0, 0, 0, 5, 9, 9, 4, 0 }, old[8] = { 5, 3, 1, 0, 0, 0, 0, 0 }, pay[8] = { 2, 2, 2, 2, 2, 2, 2, 2 };
        assert(seasons_kept(boy, pay, 8, 1) == 7 && seasons_kept(old, pay, 8, 1) == 2 && seasons_kept(old, pay, 8, 4) == 4 && seasons_kept(old, pay, 0, 1) == 1);
    }
    puts("rules ok"); return 0;
}
