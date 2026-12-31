#include "features.h"
#include "core.h"
#include <stdarg.h>
#include <stdio.h>

static FeatureState states[F_COUNT] = {
    [F_GROWTH] = { "성장 규칙" }, [F_DEV_CURVE] = { "성장 곡선(나이·속도)" }, [F_INJURY] = { "부상 방지" },
    [F_HISTORY] = { "성장 기록" }, [F_LAB] = { "육성센터 대성공" }, [F_FA] = { "FA·연장 무조건 수락" },
    [F_ARBITRATION] = { "연봉조정 구단액" }, [F_DEMOTION] = { "강등 거부 방지" },
    [F_WAIVER] = { "웨이버 클레임 막기" },
    [F_UNLOCK] = { "챌린지 모드 해제" }, [F_ATBAT] = { "타석 결과 예약" }, [F_IME] = { "한글 입력" }, [F_ROLES] = { "역할 추천" }, [F_TRADE] = { "트레이드 자동 판단" }, [F_STOVE] = { "스토브리그" }, [F_DRAFT] = { "드래프트 자동 지명" }, [F_IL] = { "부상자 명단 자동 관리" }, [F_ROSTER] = { "로스터 관리" }, [F_FOCUS] = { "육성 포커스 월간 배정" },
};

void feature_ok(FeatureId f) { states[f].ok = true; states[f].why[0] = 0; ed_log("feature", "%s: 사용 가능", states[f].name); }
void feature_fail(FeatureId f, const char *fmt, ...) {
    va_list ap; va_start(ap, fmt); vsnprintf(states[f].why, sizeof states[f].why, fmt, ap); va_end(ap);
    states[f].ok = false;
    ed_log("feature", "%s: 꺼짐 — %s", states[f].name, states[f].why);
}
void feature_skip(FeatureId f, const char *why) {
    states[f].ok = false; states[f].skipped = true; snprintf(states[f].why, sizeof states[f].why, "%s", why);
    ed_log("feature", "%s: 설치 안 함 — %s", states[f].name, why);
}
const FeatureState *feature_state(FeatureId f) { return &states[f]; }
