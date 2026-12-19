#include "actor.h"

#ifndef FEE
#define FEE 0
#endif
// Exercise both the initialized data and zero-fill portions of the image.
static volatile long fee=FEE;
static volatile unsigned runs;
long actor(const Startup *start) {
    if (runs++ || !start->ticket || !start->grant_ticks) __builtin_trap();
    long units=cadet_get(start->work,UNITS);
    long rate=cadet_get(start->work,RATE);
    long total;
    if (__builtin_mul_overflow(units,rate,&total) ||
        __builtin_add_overflow(total,fee,&total)) __builtin_trap();
    return total;
}
