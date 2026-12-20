#include "actor.h"

// Leave a visible interval for a withdrawal. The time is charged to this
// program's sponsor. A different policy can link against the same ABI.
#ifndef DECISION_MS
#define DECISION_MS 120
#endif
static unsigned long counter(void) {
    unsigned long now;
    __asm__ volatile("isb; mrs %0,cntvct_el0":"=r"(now));
    return now;
}
long actor(const Startup *start) {
    cadet_propose(start->work);
    unsigned long begin=counter();
    while (counter()-begin < start->frequency*DECISION_MS/1000) {}
    cadet_redirect(start->work);
}
