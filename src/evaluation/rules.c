#include "rules.h"
#include "../finance/dollars.h"
#include <stdio.h>
#include <string.h>
enum { LG_SEASON = 0x4644, LG_SUBLEAGUES = 0x4b88, LG_SUBLEAGUE_COUNT = 0x4b94, SUB_DH = 0x3c, MILLION = 1000000 };
typedef enum { K_YES, K_COUNT, K_MONEY, K_DH, K_COMP } Kind;
#define YOUTH "선수단"
#define DEAL "계약·FA"
static const struct { const char *key, *group, *name; short at; signed char width; Kind kind; const char *unit, *zero; } R[RULES] = {   // width below 0: signed; zero: what none means
    [RULE_GAMES] = { "games", "경기", "정규 시즌", 0x3dc, 2, K_COUNT, "경기", "없음" },
    [RULE_DH] = { "dh", "경기", "지명타자", 0, 0, K_DH, "", "" },
    [RULE_INTERLEAGUE] = { "interleague", "경기", "인터리그", 0x3e5, 1, K_YES, "", "없음" },
    [RULE_TIES] = { "ties", "경기", "무승부", 0x3b0, 1, K_YES, "", "없음" },
    [RULE_GHOST] = { "ppi", "경기", "연장 승부치기", 0x3aa, 1, K_YES, "", "없음" },
    [RULE_RELIEVER_MIN] = { "rp_min", "경기", "구원 투수 최소 상대 타자", 0x3ac, 1, K_COUNT, "명", "없음" },
    [RULE_ALL_STAR] = { "asg", "경기", "올스타전", 0x4740, 1, K_YES, "", "없음" },
    [RULE_ACTIVE] = { "active", YOUTH, "1군 엔트리", 0x24a, 2, K_COUNT, "명", "제한 없음" },
    [RULE_EXPANDED] = { "expanded", YOUTH, "확대 엔트리", 0x24e, 2, K_COUNT, "명", "없음" },
    [RULE_FORTY] = { "forty", YOUTH, "보호 명단", 0x24c, 2, K_COUNT, "명", "없음" },
    [RULE_OPTIONS] = { "options", YOUTH, "마이너 옵션", 0x23d, 1, K_YES, "", "없음" },
    [RULE_OPTION_YEARS] = { "option_years", YOUTH, "옵션 연수", 0x3ad, 1, K_COUNT, "년", "없음" },
    [RULE_OPTION_TIMES] = { "option_times", YOUTH, "한 해 옵션 횟수", 0x3ae, 1, K_COUNT, "회", "제한 없음" },
    [RULE_RULE5] = { "rule5", YOUTH, "룰5 드래프트", 0x23b, 1, K_YES, "", "없음" },
    [RULE_FOREIGN] = { "foreign", YOUTH, "외국인 선수", 0x274, -2, K_COUNT, "명", "제한 없음" },
    [RULE_FOREIGN_PITCHERS] = { "foreign_pitchers", YOUTH, "외국인 투수", 0x260, -2, K_COUNT, "명", "제한 없음" },
    [RULE_FOREIGN_HITTERS] = { "foreign_hitters", YOUTH, "외국인 타자", 0x262, -2, K_COUNT, "명", "제한 없음" },
    [RULE_IL_HITTERS] = { "il_hitters", "부상자 명단", "타자 최소 기간", 0x270, 1, K_COUNT, "일", "없음" },
    [RULE_IL_PITCHERS] = { "il_pitchers", "부상자 명단", "투수 최소 기간", 0x271, 1, K_COUNT, "일", "없음" },
    [RULE_IL_LONG] = { "il_long", "부상자 명단", "장기 부상자 명단", 0x272, 1, K_COUNT, "일", "없음" },
    [RULE_RESERVE] = { "reserve", DEAL, "보류 조항 (구단이 계속 보유)", 0x310, 1, K_YES, "", "없음" },
    [RULE_FA_YEARS] = { "fa_years", DEAL, "FA 자격", 0x25a, 2, K_COUNT, "년", "없음" },
    [RULE_ARB_YEARS] = { "arb_years", DEAL, "연봉조정 자격", 0x25c, 2, K_COUNT, "년", "없음" },
    [RULE_SUPER2] = { "super2", DEAL, "슈퍼 2 비율", 0x2d9, 1, K_COUNT, "%", "없음" },
    [RULE_MINOR_FA_YEARS] = { "minor_fa_years", DEAL, "마이너 FA 자격", 0x25e, 2, K_COUNT, "년", "없음" },
    [RULE_COMPENSATION] = { "compensation", DEAL, "FA 보상", 0x2da, 1, K_COMP, "", "" },
    [RULE_QO] = { "qo", DEAL, "퀄리파잉 오퍼 금액", 0x2c0, 4, K_MONEY, "", "없음" },
    [RULE_YEAR_DAYS] = { "year_days", DEAL, "서비스 타임 1년", 0x254, 2, K_COUNT, "일", "없음" },
    [RULE_LONGEST] = { "longest", DEAL, "최장 계약", 0x268, 2, K_COUNT, "년", "제한 없음" },
    [RULE_OPT_OUTS] = { "opt_outs", DEAL, "옵트아웃", 0x394, 1, K_YES, "", "없음" },
    [RULE_LEAST_PAY] = { "least_pay", "재정", "최저 연봉", 0x278, 4, K_MONEY, "", "없음" },
    [RULE_AVERAGE_PAY] = { "average_pay", "재정", "보통 선수 연봉", 0x28c, 4, K_MONEY, "", "없음" },
    [RULE_STAR_PAY] = { "star_pay", "재정", "슈퍼스타 연봉", 0x29c, 4, K_MONEY, "", "없음" },
    [RULE_CAP] = { "cap", "재정", "샐러리 캡", 0x27c, 4, K_MONEY, "", "없음" },
    [RULE_TAX] = { "tax", "재정", "사치세", 0x2de, 1, K_YES, "", "없음" },
    [RULE_TAX_LINE] = { "tax_line", "재정", "사치세 기준 (평균 페이롤 대비)", 0x2df, 1, K_COUNT, "%", "없음" },
    [RULE_TAX_RATE] = { "tax_rate", "재정", "사치세율", 0x2e1, 1, K_COUNT, "%", "없음" },
    [RULE_SHARING] = { "sharing", "재정", "수익 분배", 0x2dd, 1, K_YES, "", "없음" },
    [RULE_CASH] = { "cash", "재정", "보유 현금 한도", 0x2bc, 4, K_MONEY, "", "제한 없음" },
    [RULE_INFLATION_MIN] = { "inflation_min", "재정", "물가 상승 최소", 0x391, -1, K_COUNT, "%", "0%" },
    [RULE_INFLATION_MAX] = { "inflation_max", "재정", "물가 상승 최대", 0x392, -1, K_COUNT, "%", "0%" },
    [RULE_TRADES] = { "trades", "트레이드·웨이버", "트레이드", 0x23c, 1, K_YES, "", "없음" },
    [RULE_TEN_FIVE] = { "ten_five", "트레이드·웨이버", "10-5 거부권", 0x30e, 1, K_YES, "", "없음" },
    [RULE_WAIVERS] = { "waivers", "트레이드·웨이버", "웨이버 기간", 0x256, 2, K_COUNT, "일", "없음" },
    [RULE_DFA] = { "dfa", "트레이드·웨이버", "지명할당 기간", 0x258, 2, K_COUNT, "일", "없음" },
    [RULE_DRAFT] = { "draft", "드래프트", "신인 드래프트", 0x218, 1, K_YES, "", "없음" },
    [RULE_ROUNDS] = { "rounds", "드래프트", "라운드 수", 0x222, 2, K_COUNT, "라운드", "없음" },
};
static int get(const uint8_t *p, int width) {
    int8_t b; int16_t h; int32_t w;
    switch (width) {
    case 1: return *p; case -1: memcpy(&b, p, 1); return b; case 2: memcpy(&h, p, 2); return (uint16_t)h; case -2: memcpy(&h, p, 2); return h;
    default: memcpy(&w, p, 4); return w;
    }
}
void rules_read(const uint8_t *lg, LeagueRules *o) {
    *o = (LeagueRules){ .season = get(lg + LG_SEASON, 2) };
    for (int i = 0; i < RULES; i++) if (R[i].width) { o->value[i] = get(lg + R[i].at, R[i].width); if (R[i].kind == K_YES) o->value[i] = o->value[i] != 0; }
    const uint8_t *const *subs; memcpy(&subs, lg + LG_SUBLEAGUES, sizeof subs); int n = get(lg + LG_SUBLEAGUE_COUNT, 4), with = 0;
    if (subs && n > 0 && n <= 2) { for (int i = 0; i < n; i++) with += subs[i] && subs[i][SUB_DH]; o->value[RULE_DH] = !with ? 0 : with < n ? 1 : 2; }
    int star = o->value[RULE_STAR_PAY]; o->small_money = star > 0 && star < MILLION;
}
bool rule_moot(const LeagueRules *r, RuleId i) {
    const int *v = r->value;
    switch (i) {
    case RULE_TAX_LINE: case RULE_TAX_RATE: return !v[RULE_TAX];
    case RULE_QO: return v[RULE_COMPENSATION] < 2;
    case RULE_OPTION_YEARS: case RULE_OPTION_TIMES: return !v[RULE_OPTIONS];
    case RULE_ROUNDS: return !v[RULE_DRAFT];
    case RULE_SUPER2: return v[RULE_ARB_YEARS] <= 0;
    default: return false;
    }
}
int rules_changed(const LeagueRules *was, const LeagueRules *now, int out[RULES]) {
    int n = 0; for (int i = 0; i < RULES; i++) if (was->value[i] != now->value[i] && !(rule_moot(was, i) && rule_moot(now, i))) out[n++] = i;
    return n;
}
const char *rule_name(RuleId i) { return R[i].name; }
const char *rule_group(RuleId i) { return R[i].group; }
const char *rule_key(RuleId i) { return R[i].key; }
void rule_say(RuleId i, int v, char *out, size_t cap) {
    static const char *const dh[] = { "없음", "한 리그만", "모든 리그" }, *const comp[] = { "없음", "보상 지명권", "퀄리파잉 오퍼", "퀄리파잉 오퍼 (개정)" };
    if (R[i].kind == K_DH || R[i].kind == K_COMP) { bool d = R[i].kind == K_DH; if (v >= 0 && v < (d ? 3 : 4)) snprintf(out, cap, "%s", d ? dh[v] : comp[v]); else snprintf(out, cap, "방식 %d", v); }
    else if (R[i].kind == K_YES) snprintf(out, cap, "%s", v ? "있음" : "없음");
    else if (!v) snprintf(out, cap, "%s", R[i].zero);
    else if (R[i].kind == K_MONEY) snprintf(out, cap, "%s", money_exact(v));
    else if (v < 0 && !strcmp(R[i].unit, "명")) snprintf(out, cap, "허용 안 함");
    else snprintf(out, cap, "%d%s", v, R[i].unit);
}
bool rules_page(const LeagueRules *r, const char *page) {
    const int *v = r->value;
    if (!strcmp(page, "40인 가드")) return v[RULE_FORTY] > 0 || v[RULE_RULE5];
    if (!strcmp(page, "트레이드") || !strcmp(page, "트레이드 블록") || !strcmp(page, "트레이드 계산기") || !strcmp(page, "트레이드 찾기")) return v[RULE_TRADES];
    if (!strcmp(page, "지명할당")) return v[RULE_WAIVERS] > 0 || v[RULE_DFA] > 0;
    return true;
}
bool pay_counts(int service, int fa) { return fa <= 0 || service >= fa; }
int seasons_kept(const double *worth, const double *pay, int n, int least) { int last = least; for (int i = least; i < n; i++) if (worth[i] > pay[i]) last = i + 1; return last; }
int seasons_held(int service, int fa, int left, int most) { int n = fa > 0 ? fa - service : most; if (n < left) n = left; return n < 0 ? 0 : n > most ? most : n; }
