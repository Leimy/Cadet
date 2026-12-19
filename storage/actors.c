#include "live.h"
void scheduler(void) {
    for (;;) invoke(STEP,0,0);
}
void client(word cpu) {
    if (cpu==1) for (;;) invoke(POST,0,0);
    if (cpu==2) for (;;) invoke(OFFER,250,0);
    for (;;) {
        register word op asm("x8")=OBSERVE, value asm("x0")=0, ready asm("x1")=0;
        asm volatile("svc #0" : "+r"(value),"+r"(ready) : "r"(op) : "memory");
        if (ready) invoke(ACK,value,0);
    }
}
