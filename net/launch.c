// One-shot EL0 bootstrap for the isolated network guest. Slot order is
// the authority manifest. Never admit a second image to a device root.
#include "port.h"
#include "schedule.h"
#include "serial.h"
#include "stack.h"

void transport(void) {
    word hz=invoke(K_CLOCK,0,0);
    state->hz=hz;
    word hello[]={STACK_HELLO,CORES,hz};
    send_words(hello,3);
    for (word i=0;i<MEMBERS;i++) {
        word size;
        receive(&size,sizeof size);
        if (!size || size>FILE_LIMIT) __builtin_trap();
        receive_image(size);
        word msg[]={i+1,hz*STACK_GRANT_MS/1000,0,0,size};
        place(i,i,hz,1,0);
        if (!post(msg,K_ONCE,i)) __builtin_trap();
        word ack;
        while (!(ack=invoke(K_EVENT,i,0))) invoke(K_YIELD,0,0);
        send_words(&ack,1);
        if (ack!=i+1) __builtin_trap();
    }
    release_group(0,0);
    word ready=0,done=0;
    while (done!=(1UL<<MEMBERS)-1) {
        if (!ready && __atomic_load_n((word *)LINK_UP,__ATOMIC_ACQUIRE)) {
            ready=STACK_READY;
            send_words(&ready,1);
        }
        if (!(uart[6]&16)) {
            unsigned char stop;
            receive(&stop,1);
            if (stop==1) __atomic_store_n((word *)LINK_STOP,1,__ATOMIC_RELEASE);
        }
        for (word i=0;i<MEMBERS;i++) {
            Plan *p=&plans[i];
            if ((done>>i)&1 || !invoke(K_FETCH,i,0) ||
                __atomic_load_n(&p->turn,__ATOMIC_ACQUIRE)!=LOG_READY ||
                __atomic_load_n(&p->readers,__ATOMIC_ACQUIRE)) continue;
            word receipt[CLERK_WORDS];
            for (word k=0;k<CLERK_WORDS;k++) receipt[k]=invoke(K_FETCH,i,k);
            send_words(receipt,CLERK_WORDS);
            send_words(&p->count,1);
            send_words((const word *)p->log,p->count*sizeof(Slice)/sizeof(word));
            done|=1UL<<i;
        }
        invoke(K_YIELD,0,0);
    }
    for (word i=0;i<MEMBERS;i++) invoke(K_RELEASE,i,0);
    invoke(K_STOP,0,0);
    __builtin_trap();
}
