#include "tabutil.h"
#include <stdlib.h>
#include <string.h>

static bool blank(const char *s) {
    while (*s == ' ') s++;
    return !*s || !strcmp(s, "-") || !strcmp(s, "—") || !strcmp(s, "–");
}
// The number a cell shows: [sign][$]digits[,digits][.digits][K|M|%], nothing else after it.
static bool number(const char *s, double *out) {
    char buf[64]; int n = 0; double scale = 1; bool digit = false;
    while (*s == ' ') s++;
    if (*s == '+' || *s == '-') buf[n++] = *s++;
    if (*s == '$') s++;
    for (; *s && n < 62; s++) {
        if (*s >= '0' && *s <= '9') { buf[n++] = *s; digit = true; }
        else if (*s == '.') buf[n++] = '.';
        else if (*s == ',') continue;
        else break;
    }
    if (*s == 'M') { scale = 1e6; s++; } else if (*s == 'K') { scale = 1e3; s++; } else if (*s == '%') s++;
    while (*s == ' ') s++;
    if (!digit || *s) return false;
    buf[n] = 0; *out = strtod(buf, NULL) * scale;
    return true;
}

int cell_compare(const char *a, const char *b, bool ascending) {
    bool ea = blank(a), eb = blank(b);
    if (ea || eb) return ea - eb;   // empty last
    double x, y; bool na = number(a, &x), nb = number(b, &y);
    int order;
    if (na && nb) order = (x > y) - (x < y);
    else if (na != nb) order = na ? -1 : 1;
    else order = strcmp(a, b);
    return ascending ? order : -order;
}

static const char *sort_test(void) {
    static const struct { const char *lo, *hi; } before[] = {
        { "9", "12" }, { "$1.50M", "$12.0M" }, { "-0.4", "0.3" }, { "+0.2", "1" },
        { "$900K", "$1.20M" }, { "8%", "45%" }, { "1,200", "13,000" },
        { "가", "나" }, { "12", "" }, { "0", "—" }, { "나", "" },
    };
    for (size_t i = 0; i < sizeof before / sizeof *before; i++) {
        if (cell_compare(before[i].lo, before[i].hi, true) >= 0) return "표 정렬: 작은 값이 먼저 와야 해요";
        if (cell_compare(before[i].hi, before[i].lo, true) <= 0) return "표 정렬: 큰 값이 나중에 와야 해요";
    }
    if (cell_compare("3.0", "3", true) != 0) return "표 정렬: 같은 수는 같아야 해요";
    if (cell_compare("12", "9", false) >= 0) return "표 정렬: 내림차순은 큰 값이 먼저 와야 해요";
    static const char *const missing[] = { "", " ", "-", "–", "—" };
    for (size_t i = 0; i < sizeof missing / sizeof *missing; i++) {
        if (cell_compare("9", missing[i], false) >= 0 || cell_compare(missing[i], "9", false) <= 0)
            return "표 정렬: 내림차순에서도 빈 값은 마지막이어야 해요";
    }
    return NULL;
}

const char *tabutil_self_test(void) {
    return sort_test();
}
