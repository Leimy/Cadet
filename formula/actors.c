#include "port.h"

void scheduler(void) {
    invoke(BOOT,0,0);
    for (;;) invoke(STEP,0,0);
}

void client(word cpu) {
    if (cpu==1) {
        // POST returns the new version immediately. Keep doing other work
        // until the second write lands while the formula is out of credit.
        word version, progress=0;
        do version=invoke(POST,8,0); while (!version);
        while (invoke(NOTE,version,++progress)==1) {}
#if REPRICE
        invoke(POST,9,version);
#endif
        invoke(ACK,version,progress);
    } else if (cpu==2) {
        word hz;
        asm volatile("mrs %0,cntfrq_el0":"=r"(hz));
        invoke(OFFER,hz/500,1);
        while (!invoke(REFUEL,hz/10,2)) {}
    } else {
        word answer;
        do answer=invoke(OBSERVE,0,0); while (!answer);
        if (answer!=PENDING) __builtin_trap();
        invoke(ACK,PENDING,0);
        do answer=invoke(OBSERVE,0,0); while (answer==PENDING);
        invoke(ACK,(unsigned)answer,answer>>32);
    }
    for (;;) asm volatile("wfe");
}
