#include "live.h"
void scheduler(void) {
    for (;;) invoke(STEP,0,0);
}
void client(word cpu) {
    // One ingress actor, one sponsor and one completion actor.
    word op=cpu==1 ? POST : cpu==2 ? OFFER : OBSERVE;
    for (;;) invoke(op,0,0);
}
