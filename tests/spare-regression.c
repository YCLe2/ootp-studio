// A list of the game grows while other threads read it: it raises the count before it writes the entry. What they may meet there (src/core/spare.h).
#include "../src/core/spare.h"
#include <assert.h>
#include <stdio.h>
typedef struct { void **at; int cap, n; short step; } List;   // the game's PTRARRAY
int main(void) {
    int a = 1, b = 2, idle = 0; List l = { malloc(2 * sizeof(void *)), 2, 2, 16 }; l.at[0] = &a; l.at[1] = &b;
    assert(spare_fill(&l, 8, &idle)); assert(l.n == 2 && l.cap >= 10 && l.at[0] == &a && l.at[1] == &b);
    for (int i = l.n; i < l.cap; i++) assert(l.at[i] == &idle);          // whatever the count says for a moment, there is an entry
    void **stood = l.at; l.at[l.n++] = &a; assert(spare_fill(&l, 8, &idle)); assert(l.at[2] == &a && l.at[3] == &idle);
    l.n = 0; assert(spare_fill(&l, 8, &idle)); assert(l.at == stood || l.cap >= 8);   // cleared after a season: nothing of it is left behind
    assert(l.at[0] == &idle); free(l.at);
    List none = { NULL, 0, 0, 16 }; assert(spare_fill(&none, 8, &idle)); assert(none.n == 0 && none.cap >= 8 && none.at[7] == &idle); free(none.at);
    List bad = { NULL, 0, 5, 16 }; assert(!spare_fill(&bad, 8, &idle)); assert(!bad.at);   // not a list: left alone
    puts("spare: ok");
}
