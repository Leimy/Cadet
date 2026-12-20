#include "actor.h"

#ifndef FEE
#define FEE 0
#endif
#ifdef WORK_MS
// Make overlap visible in the scheduling experiment. Keep the first read
// live across a second launch and issue the second read just before reply.
static unsigned long now(void) {
    unsigned long ticks;
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(ticks));
    return ticks;
}
#endif
// Exercise both the initialized data and zero-fill portions of the image.
static volatile long fee=FEE;
static volatile unsigned runs;
long actor(const Startup *start) {
    if (runs++ || !start->ticket || !start->grant_ticks) __builtin_trap();
    long units=cadet_get(start->work,UNITS);
#ifdef WORK_MS
    unsigned long begin=now();
    while (now()-begin<start->frequency*WORK_MS/1000) {}
#endif
    long rate=cadet_get(start->work,RATE);
    long total;
    if (__builtin_mul_overflow(units,rate,&total) ||
        __builtin_add_overflow(total,fee,&total)) __builtin_trap();
    return total;
}
