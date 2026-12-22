// One-shot EL0 bootstrap for the isolated network guest. Slot order is
// the authority manifest. Never admit a second image to a device root.
#include "port.h"
#include "schedule.h"
#include "serial.h"
#include "stack.h"

// Called only by the issuer. A sample is available when every turn
// has ended and the driver has retired the requested number of frames.
static int sample(unsigned want) {
    if (__atomic_load_n((word *)LINK_UP+1,__ATOMIC_ACQUIRE)<want) return 0;
    Sample s;
    for (word i=0;i<MEMBERS;i++) {
        s.left[i]=invoke(K_BALANCE,i,0);
        if (!s.left[i]) return 0;
    }
    s.interrupts=invoke(K_INTERRUPTS,K_IRQS,K_ACTOR_LINE);
    s.serial=serial_count();
    s.timed=invoke(K_INTERRUPTS,K_TIMED_WAITS,0);
    s.serial_quiet=invoke(K_INTERRUPTS,K_QUIET,K_ISSUER_LINE);
    s.nic_quiet=invoke(K_INTERRUPTS,K_QUIET,K_ACTOR_LINE);
    for (word i=0;i<CORES;i++) s.ipi[i]=invoke(K_INTERRUPTS,K_IPIS,i);
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(s.at));
    send_words((const word *)&s,sizeof s/sizeof(word));
    return 1;
}

void transport(void) {
    serial_start();
    word hz=invoke(K_CLOCK,0,0);
    __atomic_store_n(&state->hz,hz,__ATOMIC_RELEASE);
    word hello[]={STACK_HELLO,CORES,hz};
    send_words(hello,3);
    // Only benchmark controls request a maintenance deadline.
    word period;
    receive(&period,sizeof period);
    if (period>IPI_TIMED && period!=500 && period!=50) __builtin_trap();
    state->ipi=period<=IPI_TIMED;
    if (period==IPI_TIMED) period=500;
    __atomic_store_n(&state->idle_ticks,hz*period/1000000,__ATOMIC_RELEASE);
    for (word i=0;i<MEMBERS;i++) {
        word size;
        receive(&size,sizeof size);
        if (!size || size>FILE_LIMIT) __builtin_trap();
        receive_image(size);
        word msg[]={i+1,grant_ticks(i,hz),0,0,size};
        place(i,i,hz,1,0);
        if (!post(msg,K_ONCE,i)) __builtin_trap();
        invoke(K_YIELD,i+1,0);
        word ack=invoke(K_EVENT,i,0);
        send_words(&ack,1);
        if (ack!=i+1) __builtin_trap();
    }
    invoke(K_YIELD,RELEASE_TICKET,0);
    word ready=0,done=0,seen=serial_count();
    serial_arm(RX_IRQ);
    unsigned char request=0;
    while (done!=(1UL<<MEMBERS)-1) {
        if (!ready && __atomic_load_n((word *)LINK_UP,__ATOMIC_ACQUIRE)) {
            ready=STACK_READY;
            send_words(&ready,1);
        }
        // Keep the line masked while a request awaits actor progress.
        // A queued byte will assert the level again on rearm.
        if (!request && serial_count()!=seen) {
            seen=serial_count();
            if (!(uart[6]&16)) receive(&request,1);
            if (!request) serial_arm(RX_IRQ);
        }
        if (request==STOP_STACK) {
            __atomic_store_n((word *)LINK_STOP,1,__ATOMIC_RELEASE);
            invoke(K_SIGNAL,0,0);
            request=0;
        } else if (request>=SAMPLE_STACK && sample(request-SAMPLE_STACK)) {
            request=0;
            serial_arm(RX_IRQ);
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
        if (done!=(1UL<<MEMBERS)-1) invoke(K_YIELD,0,0);
    }
    for (word i=0;i<MEMBERS;i++) invoke(K_RELEASE,i,0);
    invoke(K_STOP,0,0);
    __builtin_trap();
}
