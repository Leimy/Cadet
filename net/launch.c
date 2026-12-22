// One-shot EL0 network bootstrap for the native guest. Slot order is
// the authority manifest. Never admit a second image to a device root.
#include "port.h"
#include "schedule.h"
#include "serial.h"
#include "stack.h"

// Called only by the issuer. A sample is available when every turn
// has ended and the driver has retired the requested number of frames.
static int sample(word want,int tagged,word quiet) {
    if (__atomic_load_n((word *)LINK_UP+1,__ATOMIC_ACQUIRE)<want) return 0;
    Sample s;
    for (word i=0;i<MEMBERS;i++) {
        s.left[i]=invoke(K_BALANCE,STACK_SLOT(i),0);
        if (!s.left[i]) return 0;
    }
    s.frames=__atomic_load_n((word *)LINK_UP+1,__ATOMIC_ACQUIRE);
    s.interrupts=invoke(K_INTERRUPTS,K_IRQS,K_ACTOR_LINE);
    s.serial=serial_count();
    s.timed=invoke(K_INTERRUPTS,K_TIMED_WAITS,0);
    s.serial_quiet=tagged ? quiet : invoke(K_INTERRUPTS,K_QUIET,K_ISSUER_LINE);
    s.nic_quiet=invoke(K_INTERRUPTS,K_QUIET,K_ACTOR_LINE);
    for (word i=0;i<CORES;i++) s.ipi[i]=invoke(K_INTERRUPTS,K_IPIS,i);
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(s.at));
    if (tagged) {
        word tag[]={0,NETWORK_TICKET};
        send_words(tag,2);
    }
    send_words((const word *)&s,sizeof s/sizeof(word));
    return 1;
}

void network_sample(word want,word quiet) {
    while (!sample(want,1,quiet)) invoke(K_YIELD,0,0);
}

// Network roots remain reserved for the entire boot. Return their
// receipts only after shutdown and never recycle them as clerk roots.
_Noreturn void network_stop(int trace) {
    __atomic_store_n((word *)LINK_STOP,1,__ATOMIC_RELEASE);
    invoke(K_SIGNAL,0,0);
    word done=0;
    while (done!=(1UL<<MEMBERS)-1) {
        for (word i=0;i<MEMBERS;i++) {
            word slot=STACK_SLOT(i);
            Plan *p=&plans[slot];
            if ((done>>i)&1 || !invoke(K_FETCH,slot,0) ||
                __atomic_load_n(&p->turn,__ATOMIC_ACQUIRE)!=LOG_READY ||
                __atomic_load_n(&p->readers,__ATOMIC_ACQUIRE)) continue;
            word receipt[CLERK_WORDS];
            for (word k=0;k<CLERK_WORDS;k++) receipt[k]=invoke(K_FETCH,slot,k);
            send_words(receipt,CLERK_WORDS);
            if (trace) {
                send_words(&p->count,1);
                send_words((const word *)p->log,p->count*sizeof(Slice)/sizeof(word));
            }
            done|=1UL<<i;
        }
        if (done!=(1UL<<MEMBERS)-1) invoke(K_YIELD,0,0);
    }
    for (word i=0;i<MEMBERS;i++) invoke(K_RELEASE,STACK_SLOT(i),0);
    invoke(K_STOP,0,0);
    __builtin_trap();
}

void network_start(word hz) {
    serial_start();
    __atomic_store_n(&state->hz,hz,__ATOMIC_RELEASE);
    word hello[]={STACK_HELLO,CORES,hz};
    send_words(hello,3);
    // Only benchmark controls request a maintenance deadline.
    word period;
    receive(&period,sizeof period);
    int interactive=period==REPL_STACK;
    state->continuous=interactive;
    if (interactive) period=0;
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
        place(STACK_SLOT(i),i,hz,1,0);
        if (!post(msg,K_ONCE,STACK_SLOT(i))) __builtin_trap();
        invoke(K_YIELD,STACK_SLOT(i)+1,0);
        word ack=invoke(K_EVENT,STACK_SLOT(i),0);
        send_words(&ack,1);
        if (ack!=i+1) __builtin_trap();
    }
    invoke(K_YIELD,RELEASE_TICKET,0);
    while (!__atomic_load_n((word *)LINK_UP,__ATOMIC_ACQUIRE)) invoke(K_YIELD,0,0);
    word ready=STACK_READY;
    send_words(&ready,1);
    if (interactive) return;
    word seen=serial_count();
    serial_arm(RX_IRQ);
    unsigned char request=0;
    for (;;) {
        // Keep the line masked while a request awaits actor progress.
        // A queued byte will assert the level again on rearm.
        if (!request && serial_count()!=seen) {
            seen=serial_count();
            if (!(uart[6]&16)) receive(&request,1);
            if (!request) serial_arm(RX_IRQ);
        }
        if (request==STOP_STACK) network_stop(1);
        if (request>=SAMPLE_STACK && sample(request-SAMPLE_STACK,0,0)) {
            request=0;
            serial_arm(RX_IRQ);
        }
        invoke(K_YIELD,0,0);
    }
}
