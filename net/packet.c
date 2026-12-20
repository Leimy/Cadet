#include "ethernet.h"
// A persistent EL0 continuation. The kernel supplies only length and
// generation in x0. The virtual slot always holds exactly one packet.
void ip_actor(u64 message) {
    u8 *frame=(u8 *)(SLOT+HEADER);
    asm volatile("ldr wzr,[%0]"::"r"(BAR):"memory");
    asm volatile("ldr wzr,[%0]"::"r"(pool):"memory");
    if (call(NOTIFY,3,1,0,0)!=~0UL) call(0,30,0,0,0);
    for (;;) {
        u64 epoch=message>>16;
        unsigned n=message&0xffff;
        unsigned size=validate(frame,n,0);
        if (size) {
#if defined(yield) || defined(tamper)
            // Give the driver a turn. The stack retains the page until DONE.
            if (get(frame+12)==0x800) {
                if (call(PAUSE_TEST,epoch,0,0,0)!=1) call(0,31,0,0,0);
            }
#endif
            size=respond(frame,size);
        }
        if (call(DONE,epoch-1,size,0,0)!=~0UL) call(0,32,0,0,0);
        message=call(DONE,epoch,size,0,0);
        if (message==~0UL) call(0,33,0,0,0);
    }
}
