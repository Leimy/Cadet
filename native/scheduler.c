// EL0 policy. The transport owns a cursor and calls place() for each
// admission. Rotate across CPUs, skipping places reserved by live grants.
// The kernel sees a nonzero, single-use word. Only this file interprets it.
#include "port.h"
#include "../kernel/ipc.h"
word place(word *cursor,const word occupied[CONTEXTS]) {
    for (;;) {
        word token=++*cursor;
        if (!token) continue;
        word i=0;
        while (i<CONTEXTS && (!occupied[i] || occupied[i]%CORES!=token%CORES)) i++;
        if (i==CONTEXTS) return token;
    }
}

// All four CPUs run this same loop. Prefer placed work, then loaders,
// then a turn driving the serial device. A losing claim simply returns.
void scheduler(word cpu) {
    for (;;) {
        for (word i=0;i<CONTEXTS;i++) {
            word token=invoke(K_PEEK,i,0);
            if (token && token%CORES==cpu) invoke(K_RUN,i,token);
        }
        for (word i=0;i<CONTEXTS;i++) invoke(K_LOAD,i,0);
        invoke(K_PUMP,0,0);
    }
}
