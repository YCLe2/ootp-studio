#include <assert.h>
#include <stdio.h>
#include "event.h"
int main(void) {
    assert(qa_notice("Greg Johnson has announced that they set their team focus from 'Neutral' to 'Win Now!'"));
    assert(qa_notice("The season is over! Your season score this year is 847. "));
    assert(!qa_notice("The season is over! Your season score this year is 847. Accept?"));
    assert(!qa_notice("Decision required"));
    assert(!qa_notice("Owner has announced that they set their team focus from 'Neutral' to 'Win Now!' Accept?"));
    assert(qa_notice("The season is over! Your season score this year is 557. This is a very fine score Jim, good job."));
    assert(!qa_notice("The season is over! Your season score this year is 557. This is a very fine score Jim, good job. Sign"));
    assert(qa_notice("The season is over! Your season score this year is 1187. THIS IS THE PERFECT SCORE! YOU ARE AN OOTP GOD!"));
    assert(qa_notice("Congratulations, you have won it all! You and your players join the immortals in the MLB Champions section. Well done, Jim!"));
    assert(!qa_notice(NULL));
    const char *deadline="The 샌프란시스코 자이언츠 have a player designated for assignment whose DFA time runs out today. He must be assigned or released. Please go to the team transaction screen, select the Waivers & DFA area and handle the situation.";
    assert(!qa_notice(deadline) && qa_dfa_deadline(deadline));
    assert(!qa_dfa_deadline("The club has a player designated for assignment."));
    assert(!qa_dfa_deadline(NULL));
    QAGate gate={0};
    assert(qa_gate(&gate,0,10)==QA_RUN);
    assert(qa_gate(&gate,1,11)==QA_WAIT);
    assert(qa_gate(&gate,1,12)==QA_WAIT);
    assert(qa_gate(&gate,0,13)==QA_RESUME);
    assert(qa_gate(&gate,1,100)==QA_WAIT);
    assert(qa_gate(&gate,1,132)==QA_TIMEOUT);
    puts("PASS live event wait, resume and timeout");
}
