#include "cadet.h"
enum { BOOT=1, STEP, POST, NOTE, OFFER, REFUEL, OBSERVE, READY, RESULT, ACK, READ_WORK };
#define PENDING (~0UL)
static inline word invoke(word op, word a, word b) {
    register word x8 asm("x8")=op, x0 asm("x0")=a, x1 asm("x1")=b;
    asm volatile("svc #0" : "+r"(x0), "+r"(x1) : "r"(x8) : "memory");
    return x0;
}
