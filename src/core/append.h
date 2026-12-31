#pragma once
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
static inline size_t cat(char *out, size_t n, const char *fmt, ...) __attribute__((format(printf, 3, 4)));
static inline size_t cat(char *out, size_t n, const char *fmt, ...) {
    size_t l = strlen(out); if (l + 1 >= n) return l;
    va_list ap; va_start(ap, fmt); vsnprintf(out + l, n - l, fmt, ap); va_end(ap);
    return strlen(out);
}
