// A separately linked EL0 scheduling policy. Input 1 is a ready mask
// local to this CPU. Input 2 packs the CPU number and circular scan cursor.
// Return the slot, the CPU to use after preemption and a turn in ms.
#include "actor.h"
#ifndef STEP
#define STEP 1
#endif
#ifndef TURN_MS
#define TURN_MS 10
#endif

long actor(const Startup *start) {
    for (;;) {
        unsigned mask=cadet_get(start->work,1);
        unsigned position=cadet_get(start->work,2);
        unsigned cpu=position&3, slot=position>>8;
        while (!(mask & (1U<<slot))) slot=(slot+1)%8;
#ifdef STALL
        (void)cpu;
        // A real timer must interrupt this decision. No cooperative exit.
        for (;;) __asm__ volatile("nop");
#else
        unsigned next=(cpu+STEP)%4;
        cadet_yield(slot | next<<8 | TURN_MS<<16);
#endif
    }
}
