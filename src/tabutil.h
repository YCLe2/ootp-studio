// Small helpers behind the editor's pages: how table cells sort, which cache files are old enough to
// remove, and whether a page's last result still holds.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <time.h>

// Table sort order for two cells as shown: numbers by value (a leading $, a trailing M/K/%, commas and
// a sign are read), text in code-point order (가나다), an empty cell or a dash after everything else.
int cell_compare(const char *a, const char *b, bool ascending);

// A page's last result holds while the save, the game day and a signature of what else feeds it (my
// roster, the editor's settings) are all unchanged. fresh() answers that and, when not, takes the new
// stamp as the one the page is about to compute for; clear() makes the next fresh() false (refresh).
const char *tabutil_self_test(void);   // preflight
