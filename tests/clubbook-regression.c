#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "../src/evaluation/clubbook.h"
static int lines(const char *path, char *last, size_t cap) { FILE *f = fopen(path, "r"); int n = 0; if (!f) return 0; char row[13000]; while (fgets(row, sizeof row, f)) { n++; if (last) strlcpy(last, row, cap); } fclose(f); return n; }
static void put(const char *path, const char *s) { FILE *f = fopen(path, "w"); fputs(s, f); fclose(f); }
int main(void) {
    char dir[] = "/tmp/clubbook.XXXXXX", at[300], row[13000]; assert(mkdtemp(dir));
    // one decision, one line
    static BookLine l; snprintf(at, sizeof at, "%s/x.deals", dir);
    line_open(&l, "offer"); line_num(&l, "code", 15); line_num(&l, "gain", 1.25); line_num(&l, "none", NAN); float w[3] = { 1, -.5f, NAN }; line_nums(&l, "wins", w, 3);
    line_text(&l, "mail", "I just received a \"better\" offer\nfrom <a href=\"team_3\">Boston</a>. 1 < 2"); assert(line_write(&l, at) && line_write((line_open(&l, "end"), &l), at));
    assert(lines(at, NULL, 0) == 2); FILE *f = fopen(at, "r"); assert(fgets(row, sizeof row, f)); fclose(f);
    assert(!strcmp(row, "{\"what\":\"offer\",\"code\":15,\"gain\":1.25,\"none\":null,\"wins\":[1,-0.5,null],\"mail\":\"I just received a \\\"better\\\" offer from Boston. 1 < 2\"}\n"));
    char *big = malloc(20000); memset(big, 'a', 19999); big[19999] = 0; line_open(&l, "long"); line_text(&l, "t", big); assert(!line_write(&l, at) && lines(at, NULL, 0) == 2);   // half a line would spoil the file
    // held back: by the rules, by the club, or by mistake
    assert(hold_cause((HoldFacts){ .hurt = 4, .seat = true }) == HOLD_HURT && hold_cause((HoldFacts){ .least = 3, .seat = true }) == HOLD_LEAST && hold_cause((HoldFacts){ .rehab = 6, .swap = true }) == HOLD_REHAB);
    assert(hold_cause((HoldFacts){ .foreign_full = true, .seat = true }) == HOLD_FOREIGN);
    assert(hold_cause((HoldFacts){ .seat = true }) == HOLD_MISSED && hold_cause((HoldFacts){ .swap = true, .worse = true }) == HOLD_MISSED);
    assert(hold_cause((HoldFacts){ .worse = true }) == HOLD_LOCKED && hold_cause((HoldFacts){ 0 }) == HOLD_WORST);
    assert(hold_rule(HOLD_HURT) && hold_rule(HOLD_LEAST) && hold_rule(HOLD_REHAB) && hold_rule(HOLD_FOREIGN) && !hold_rule(HOLD_MISSED) && !hold_rule(HOLD_LOCKED) && !hold_rule(HOLD_WORST));
    for (int i = 0; i < HOLD_CAUSES; i++) assert(hold_name(i)[0]);
    // 800 scored and 700 allowed is 91.8 wins of 162 with an exponent of 2
    assert(fabs(pythagoras(800, 700, 2, 162) - 91.75) < .01 && fabs(pythagoras(700, 700, 1.83, 162) - 81) < 1e-9 && isnan(pythagoras(0, 0, 2, 162)));
    // no model is ever written over
    char model[300], kept[400], index[400]; snprintf(model, sizeof model, "%s/a.plays.learned", dir); snprintf(index, sizeof index, "%s/models/index.jsonl", dir);
    put(model, "one"); assert(model_keep(model, 2041, "fa-1", "first") && model_keep(model, 2041, "fa-1", "again") && lines(index, NULL, 0) == 1);
    put(model, "two"); assert(model_keep(model, 2041, "fa-2", "same season") && lines(index, row, sizeof row) == 2 && strstr(row, "\"engine\":\"fa-2\"") && strstr(row, "\"season\":2041"));
    put(model, "three"); assert(model_keep(model, 2042, "fa-2", "") && lines(index, NULL, 0) == 3);
    snprintf(kept, sizeof kept, "%s/models/a.plays.learned.2041.1", dir); assert(lines(kept, row, sizeof row) == 1 && !strcmp(row, "one")); snprintf(kept, sizeof kept, "%s/models/a.plays.learned.2041.2", dir); assert(lines(kept, row, sizeof row) == 1 && !strcmp(row, "two"));
    put(model, "one"); assert(model_keep(model, 2041, "fa-2", "") && lines(index, NULL, 0) == 3);   // gone back to: it is there already
    assert(!model_keep("/tmp/none/such.learned", 2041, "fa-2", ""));
    puts("PASS clubbook: lines, who is held back and why, models kept");
}
