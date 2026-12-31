#pragma once
// Yield the current simulation slice
// and re-check on the next native monitor tick, even across season changes.
typedef struct { int waiting; double since; } QAGate;
typedef enum { QA_RUN, QA_WAIT, QA_RESUME, QA_TIMEOUT } QAGateResult;
static inline QAGateResult qa_gate(QAGate *gate,int pending,double now) {
    if (!pending) {
        int waited=gate->waiting;
        gate->waiting=0;
        return waited ? QA_RESUME : QA_RUN;
    }
    if (!gate->waiting) {
        gate->since=now;
        gate->waiting=1;
    }
    return now-gate->since >= 30 ? QA_TIMEOUT : QA_WAIT;
}

#include <string.h>
// The copied game's monitor has no human reading its informational popups.
// Only recognize complete statements, never prompts or compound messages.
static inline int qa_named_message(const char *s,const char *prefix,const char *suffix) {
    size_t a=strlen(prefix), b=strlen(suffix), n=strlen(s);
    return n>a+b && n-a-b<=80 && !strncmp(s,prefix,a) && !strcmp(s+n-b,suffix) &&
        strspn(s+a,"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ -'")>=n-a-b;
}

static inline int qa_notice(const char *s) {
    if (!s || strpbrk(s,"?\r\n")) return 0;
    const char score[]="The season is over! Your season score this year is ";
    if (!strncmp(s,score,sizeof score-1)) {
        s+=sizeof score-1;
        size_t n=strspn(s,"0123456789");
        if(!n || n>4 || s[n]!='.') return 0;
        s+=n+1;
        s+=strspn(s," ");
        if (!*s || !strcmp(s,"PERFECT SCORE FOR YOUR PERFECT TEAM!") ||
            !strcmp(s,"THIS IS THE PERFECT SCORE! PERFECT TEAM IS NO MATCH FOR YOU!") ||
            !strcmp(s,"THIS IS THE PERFECT SCORE! YOU ARE AN OOTP GOD!")) return 1;
        static const char *const ratings[][2]={
            {"This is the worst score possible, what a shame, ","."},
            {"This is just a terrible score, ","."},
            {"This is a very poor score ",". Come on, you can do better!"},
            {"You should do better next year ",", the score is nothing to be proud of."},
            {"This is not a very good score ",", you can do better!"},
            {"This is an average score, ","."},
            {"This is a very fine score ",", good job."},
            {"A nice score indeed, well done ","."},
            {"",", this is a great score, congratulations!"},
            {"What a fantastic score! You can be proud, ","."},
            {"This is an astronomical score, you are an OOTP genius, ","!"}
        };
        for(size_t i=0;i<sizeof ratings/sizeof ratings[0];i++)
            if(qa_named_message(s,ratings[i][0],ratings[i][1])) return 1;
        return 0;
    }
    const char won[]="Congratulations, you have won it all! You and your players join the immortals in the ";
    if (!strncmp(s,won,sizeof won-1)) {
        const char *end=strstr(s," Champions section. Well done, ");
        return end && end>s+sizeof won-1 && qa_named_message(end," Champions section. Well done, ","!");
    }
    const char *verbs[]={" has announced that they set their team focus from '",
                         " have announced that they set their team focus from '"};
    for(int i=0;i<2;i++) {
        const char *p=strstr(s,verbs[i]);
        if (!p || p==s || p-s>100) continue;
        p+=strlen(verbs[i]);
        const char *q=strchr(p,39);
        if (!q || q==p || strncmp(q,"' to '",6)) continue;
        p=q+6;
        q=strchr(p,39);
        return q && q>p && !q[1];
    }
    return 0;
}

// A decision, never an informational notice. In a designated test copy only,
// the native manager can handle this deadline on the next simulation tick.
static inline int qa_dfa_deadline(const char *s) {
    const char suffix[]=" have a player designated for assignment whose DFA time runs out today. He must be assigned or released. Please go to the team transaction screen, select the Waivers & DFA area and handle the situation.";
    if (!s || strncmp(s,"The ",4) || strpbrk(s,"?\n\r")) return 0;
    size_t n=strlen(s),m=sizeof suffix-1;
    return n>4+m && n<256+m && !strcmp(s+n-m,suffix);
}
