// Fixed names and text decoding that the engine in the game and the editor app both use.
#include "game.h"
#include "features.h"
#include "profile.h"
#include "roles.h"
#include <stdlib.h>
#include <string.h>

#define W(off, g, n) { off, 1, g, n }
#define B(off, g, n) { off, 0, g, n }
const RatingDef rating_defs[RATING_COUNT] = {
    W(0xa86, RG_BAT, "파워"), W(0xa88, RG_BAT, "갭"), W(0xa8a, RG_BAT, "선구안"), W(0xa8c, RG_BAT, "삼진 회피"), W(0xa8e, RG_BAT, "BABIP"),
    W(0xabe, RG_BAT_POT, "파워 잠재"), W(0xac0, RG_BAT_POT, "갭 잠재"), W(0xac2, RG_BAT_POT, "선구안 잠재"), W(0xac4, RG_BAT_POT, "삼진 회피 잠재"), W(0xac6, RG_BAT_POT, "BABIP 잠재"),
    W(0xb1c, RG_PIT, "제구"), W(0xb1e, RG_PIT, "무브먼트"), W(0xb20, RG_PIT, "피BABIP"),
    W(0xb4c, RG_PIT_POT, "제구 잠재"), W(0xb4e, RG_PIT_POT, "무브먼트 잠재"), W(0xb50, RG_PIT_POT, "피BABIP 잠재"),
    // pitches in the order of the game's export (pitching_ratings_pitches_fastball, slider, curveball, screwball ...)
    W(0xb86, RG_PITCH, "포심"), W(0xb88, RG_PITCH, "슬라이더"), W(0xb8a, RG_PITCH, "커브"), W(0xb8c, RG_PITCH, "스크루볼"),
    W(0xb8e, RG_PITCH, "포크"), W(0xb90, RG_PITCH, "체인지업"), W(0xb92, RG_PITCH, "싱커"), W(0xb94, RG_PITCH, "스플리터"),
    W(0xb96, RG_PITCH, "너클볼"), W(0xb98, RG_PITCH, "커터"), W(0xb9a, RG_PITCH, "서클체인지"), W(0xb9c, RG_PITCH, "너클커브"),
    W(0xbb6, RG_PITCH_POT, "포심 잠재"), W(0xbb8, RG_PITCH_POT, "슬라이더 잠재"), W(0xbba, RG_PITCH_POT, "커브 잠재"), W(0xbbc, RG_PITCH_POT, "스크루볼 잠재"),
    W(0xbbe, RG_PITCH_POT, "포크 잠재"), W(0xbc0, RG_PITCH_POT, "체인지업 잠재"), W(0xbc2, RG_PITCH_POT, "싱커 잠재"), W(0xbc4, RG_PITCH_POT, "스플리터 잠재"),
    W(0xbc6, RG_PITCH_POT, "너클볼 잠재"), W(0xbc8, RG_PITCH_POT, "커터 잠재"), W(0xbca, RG_PITCH_POT, "서클체인지 잠재"), W(0xbcc, RG_PITCH_POT, "너클커브 잠재"),
    B(0xbfe, RG_PMISC, "구속"), B(0xc03, RG_PMISC, "구속 잠재"), B(0xbff, RG_PMISC, "체력"), B(0xc01, RG_PMISC, "주자 견제"),
    B(0xc16, RG_DEF, "내야 수비 범위"), B(0xc17, RG_DEF, "내야 실책 억제"), B(0xc18, RG_DEF, "내야 송구"), B(0xc19, RG_DEF, "병살 처리"),
    B(0xc1a, RG_DEF, "외야 수비 범위"), B(0xc1b, RG_DEF, "외야 실책 억제"), B(0xc1c, RG_DEF, "외야 송구"),
    B(0xc1d, RG_DEF, "포수 송구"), B(0xc1e, RG_DEF, "포수 블로킹"), B(0xc1f, RG_DEF, "포수 프레이밍"),
    B(0xc2e, RG_RUN, "스피드"), B(0xc2f, RG_RUN, "도루 능력"), B(0xc31, RG_RUN, "주루"),
};
#undef W
#undef B
_Static_assert(sizeof rating_defs / sizeof *rating_defs == RATING_COUNT, "rating catalogue");
const int rating_def_count = sizeof rating_defs / sizeof rating_defs[0];
const char *const profile_persona[PF_PERSONA] = { "리더십", "성실성", "지능", "충성심", "승부욕", "금전욕" };
const char *const profile_bar_name[2][5] = { { "컨택", "파워", "선구안", "주루", "수비" }, { "구위", "제구", "무브먼트", "체력", "주무기" } };
const char *const bat_strategy_names[RB_COUNT] = { "도루", "주루", "번트 안타", "희생 번트", "히트 앤 런", "대타 교체", "플래툰 대타" };
const char *const pit_strategy_names[RP_COUNT] = { "선발 교체", "불펜 교체", "승부 회피", "고의 4구", "주자 견제", "내야 전진", "라인 수비", "내야 시프트", "외야 시프트", "외야 전진", "코너 전진" };
const char *const team_strategy_names[TS_COUNT] = {
    "도루", "주루", "대주자 기용", "야수 대타", "투수 대타", "선발 교체 시점", "불펜 교체 시점", "번트 안타", "희생 번트", "히트 앤 런",
    "스퀴즈 번트", "승부 회피", "고의 4구", "주자 견제", "라인 수비", "내야 전진 수비", "외야 전진 수비", "코너 전진 수비", "내야 시프트", "외야 시프트" };
// The game stores non-Latin text as "\x01,c0c8,ac8c\x01" runs of hex code points.
static size_t put_utf8(char *out, size_t cap, size_t n, unsigned cp) {
    char b[4]; size_t k;
    if (cp < 0x80) { b[0] = (char)cp; k = 1; }
    else if (cp < 0x800) { b[0] = (char)(0xc0 | cp >> 6); b[1] = (char)(0x80 | (cp & 0x3f)); k = 2; }
    else if (cp < 0x10000) { b[0] = (char)(0xe0 | cp >> 12); b[1] = (char)(0x80 | ((cp >> 6) & 0x3f)); b[2] = (char)(0x80 | (cp & 0x3f)); k = 3; }
    else { b[0] = (char)(0xf0 | cp >> 18); b[1] = (char)(0x80 | ((cp >> 12) & 0x3f)); b[2] = (char)(0x80 | ((cp >> 6) & 0x3f)); b[3] = (char)(0x80 | (cp & 0x3f)); k = 4; }
    if (n + k >= cap) return n;
    memcpy(out + n, b, k); return n + k;
}
void g_decode(const char *raw, char *out, size_t cap) {
    size_t n = 0;
    if (!cap) return;
    for (const unsigned char *p = (const unsigned char *)(raw ? raw : ""); *p && n + 1 < cap;) {
        if (*p == 1) {
            p++;
            while (*p && *p != 1) {
                if (*p == ',') { p++; continue; }
                char *end; unsigned long cp = strtoul((const char *)p, &end, 16);
                if (end == (const char *)p) { p++; continue; }
                n = put_utf8(out, cap, n, (unsigned)cp); p = (const unsigned char *)end;
            }
            if (*p == 1) p++;
        } else {
            n = put_utf8(out, cap, n, *p++);  // Latin-1 bytes map directly to code points
        }
    }
    out[n] = 0;
}
