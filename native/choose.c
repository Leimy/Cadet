// A separately linked EL0 scheduling policy. Input 1 is a ready mask
// offered to this CPU, possibly one aged remote turn. Input 2 packs the CPU number and circular scan cursor.
// Return the slot, the CPU to use after preemption and a turn in ms.
#include "actor.h"
#ifndef STEP
#define STEP 1
#endif
#ifndef TURN_MS
#define TURN_MS 10
#endif

long actor(const Startup *start) {
#ifdef STALL_AFTER
    unsigned calls=0;
#endif
    for (;;) {
        unsigned mask=cadet_get(start->work,1);
        unsigned position=cadet_get(start->work,2);
        unsigned cpu=position&255, slot=(position>>8)&255, cpus=position>>16;
        if (!cpus) cpus=4;
        while (!(mask & (1U<<slot))) slot=(slot+1)%8;
#ifdef STALL_AFTER
        // Exercise actual preemption, including a hang after valid turns.
        if (calls++==STALL_AFTER) for (;;) __asm__ volatile("nop");
#endif
#ifdef THINK_MS
        // Test fixture only. Make the independent decision intervals visible.
        unsigned long begin,now;
        asm volatile("isb; mrs %0,cntvct_el0":"=r"(begin));
        do {
            asm volatile("isb; mrs %0,cntvct_el0":"=r"(now));
        } while (now-begin < start->frequency*THINK_MS/1000);
#endif
        unsigned next=(cpu+cpus+STEP)%cpus;
        cadet_yield(slot | next<<8 | TURN_MS<<16);
    }
}
