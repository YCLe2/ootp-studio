#include "staff.h"
static bool on_bench(int job) { return job == SEAT_BENCH || job == SEAT_FIRST || job == SEAT_THIRD; }
static int taste(const StaffMan *a, const StaffMan *b) { return (a->likes >= 0 && b->self == a->likes) - (a->dislikes >= 0 && b->self == a->dislikes); }
int staff_score(const StaffSeat *s, const StaffMan *m, int bond) {
    int score;
    switch (s->job) {
    case SEAT_MANAGER: score = m->overall * 3 / 2 * 2; break;
    case SEAT_BENCH: score = 2 * (m->overall / 2 + m->bench); break;
    case SEAT_PITCHING: score = 2 * (m->overall / 8 + m->pitching); break;
    case SEAT_HITTING: score = 2 * (m->overall / 8 + m->hitting); break;
    case SEAT_FIRST: case SEAT_THIRD: score = 2 * (m->overall / 8 + m->bench); break;
    case SEAT_TRAINER: return 2 * m->healing;
    default: return s->job >= SEAT_SCOUT && s->job < SEAT_TRAINER ? 2 * m->scouting : 0;
    }
    score += 20 * bond; for (int i = 0; i < s->nwith; i++) score += 5 * s->fit * (taste(m, s->with[i]) + taste(s->with[i], m));
    if (!on_bench(s->job)) return score;
    int more = 0;
    for (int k = 0; k < 4; k++) { int best = 0; for (int i = 0; i < 2; i++) if (s->bench[i] && s->bench[i]->teach[k] > best) best = s->bench[i]->teach[k]; if (m->teach[k] > best) more += m->teach[k] - best; }
    more /= 4; return score + (more < m->bench ? more : m->bench);
}
double staff_worth(int score, double pay, double usual) {
    if (score <= 50) return 0;       // the game takes nobody below it
    if (usual <= 0) return score;
    if (pay < usual / 2) pay = usual / 2;
    if (pay > usual) pay += (pay - usual) / 2;
    return score + usual * ((score - 50.) * (score - 50.) / 200 + score) / pay;
}
void staff_choose(StaffOffer *o, int n) {
    for (int i = 0; i < n; i++) { o[i].take = false; o[i].gone = o[i].gain <= 0; }
    for (;;) {
        int at = -1; for (int i = 0; i < n; i++) if (!o[i].gone && (at < 0 || o[i].gain > o[at].gain)) at = i;
        if (at < 0) return;
        for (int i = 0; i < n; i++) if (o[i].seat == o[at].seat || o[i].man == o[at].man) o[i].gone = true;
        o[at].take = true;
    }
}
