// One-shot EL0 network bootstrap for the native guest. Slot order is
// the authority manifest. Never admit a second image to a device root.
#include "port.h"
#include "schedule.h"
#include "serial.h"
#include "stack.h"

#ifndef RESIDENTS
#define RESIDENTS MEMBERS
#endif
_Static_assert(RESIDENTS>=2 && RESIDENTS<=MEMBERS,"invalid resident count");

#if defined(EXTENDED_CLIENT) || defined(DISPLAY_GUEST)
// Only a profile's owner can retire its permitted slots. A repeated
// request observes the same immutable receipt until the whole boot ends.
static void retire_client(word i) {
    word slot=STACK_SLOT(i);
    while (!invoke(K_FETCH,slot,0)) {
        if (!invoke(K_RETIRE,slot,i+1)) invoke(K_YIELD,0,0);
    }
}
#endif

#ifdef EXTENDED_CLIENT
#include "../sql/issuer.inc"
#endif

void send_system_report(const SystemReport *r) {
    word tag[]={0,SYSTEM_TICKET};
    send_words(tag,2);
    send_words((const word *)r,sizeof *r/sizeof(word));
}

// The issuer waits for parked actors. The private peer can wait for a
// specific completion. Paired guests only ask for local progress.
static int sample(word want,int tagged,word quiet,int collect) {
    Sample s;
    for (unsigned i=RESIDENTS;i<MEMBERS;i++) s.left[i]=0;
    const ReplyPage *reply=(const ReplyPage *)LINK_UP;
    int empty;
rescan:
    empty=0;
    s.frames=__atomic_load_n(&reply->frames,__ATOMIC_ACQUIRE);
    for (word i=0;i<RESIDENTS;i++) {
        s.left[i]=invoke(K_BALANCE,STACK_SLOT(i),0);
#if defined(DISPLAY_GUEST) || defined(EXTENDED_CLIENT)
        // A retired client stays complete and its slot stays pinned until
        // shutdown. Other actors still sample normally.
        if (!s.left[i] && i && invoke(K_FETCH,STACK_SLOT(i),0)==i+1 &&
            !invoke(K_FETCH,STACK_SLOT(i),1)) s.left[i]=K_EMPTY;
#endif
        if (!s.left[i]) return 0;
        if (s.left[i]==K_EMPTY) {
            s.left[i]=0;
            empty=1;
        }
    }
    // A frame may retire during the scan. Its completion can be the
    // very last wakeup, so re-read here before ever yielding again.
    s.received=__atomic_load_n(&reply->received,__ATOMIC_ACQUIRE);
    if (s.frames!=__atomic_load_n(&reply->frames,__ATOMIC_ACQUIRE))
        goto rescan;
    if (!empty && s.frames<want) return 0;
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
    send_words((const word *)&s,SAMPLE_BYTES(CORES)/sizeof(word));
    if (collect && s.frames>want) {
        word n=reply->len;
        if (n>sizeof reply->bytes) __builtin_trap();
        send_words(&n,1);
        send_words((const word *)reply->bytes,(n+7)/8);
    }
    return 1;
}

void network_sample(const word *msg,word quiet) {
#ifdef EXTENDED_CLIENT
    if (msg[2] || msg[3]) __builtin_trap();  // no host-issued CPU grants
    if (msg[4]==BOOK_CONTROL) account(0);
    else
#endif
#ifdef DISPLAY_GUEST
    if (msg[4]==DISPLAY_RETIRE) {
        word i=msg[3];
        if (!i || i>=RESIDENTS || msg[2]) __builtin_trap();
        word slot=STACK_SLOT(i),receipt[CLERK_WORDS];
        retire_client(i);
        for (word k=0;k<CLERK_WORDS;k++) receipt[k]=invoke(K_FETCH,slot,k);
        send_words(receipt,CLERK_WORDS);
    } else
#endif
    if (msg[4] && msg[4]!=CLIENT_READ) {
        RequestPage *request=(RequestPage *)LINK_STOP;
        word len=(msg[4]&~CLIENT_UPPER)-1;
        if (len>sizeof request->bytes) __builtin_trap();
        receive(request->bytes,len);
        request->command=msg[4];
        __atomic_store_n(&request->seq,msg[1]+1,__ATOMIC_RELEASE);
        invoke(K_SIGNAL,0,0);
    }
#ifndef EXTENDED_CLIENT
    if (msg[2]) {
        word slot=STACK_SLOT(msg[2]-1);
        if (msg[2]>RESIDENTS || !invoke(K_RENEW,slot,msg[3])) __builtin_trap();
        invoke(K_YIELD,slot+1,0);
    }
#endif
    while (!sample(msg[1],1,quiet,msg[4]==CLIENT_READ)) {
        // A ready but throttled actor has no parked balance. Hand the
        // UART back so this same REPL can request an early refill.
        if (system_empty()) {
            word tag[]={0,SYSTEM_BLOCKED};
            send_words(tag,2);
            return;
        }
        invoke(K_YIELD,0,0);
    }
}

// Network roots remain reserved for the entire boot. Return their
// receipts only after shutdown and never recycle them as clerk roots.
_Noreturn void network_stop(int trace) {
    if (trace) {
        __atomic_store_n((word *)LINK_STOP,1,__ATOMIC_RELEASE);
        invoke(K_SIGNAL,0,0);
    }
    word done=0;
#ifdef EXTENDED_CLIENT
    const word billed=(1UL<<1)|(1UL<<3);
    int settled=0;
#endif
    while (done!=(1UL<<RESIDENTS)-1) {
#ifdef EXTENDED_CLIENT
        if (!settled && done==billed) {
            account(1);
            settled=1;
        }
#endif
        for (word i=0;i<RESIDENTS;i++) {
#ifdef EXTENDED_CLIENT
            if (!settled && !(billed&(1UL<<i))) continue;
#endif
            word slot=STACK_SLOT(i);
            Plan *p=&plans[slot];
            if ((done>>i)&1) continue;
            // A live session can end with an unfunded or half-finished
            // actor. Retire its frame without paying for a shutdown turn.
            if (!trace) invoke(K_RETIRE,slot,i+1);
            if (!invoke(K_FETCH,slot,0) ||
                (trace && __atomic_load_n(&p->turn,__ATOMIC_ACQUIRE)!=LOG_READY) ||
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
#ifdef EXTENDED_CLIENT
        if (done==billed && !settled) continue;
#endif
        if (done!=(1UL<<RESIDENTS)-1) invoke(K_YIELD,0,0);
    }
    for (word i=0;i<RESIDENTS;i++) invoke(K_RELEASE,STACK_SLOT(i),0);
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
    if (interactive) system_start(hz);
    state->continuous=interactive;
    if (interactive) period=0;
    if (period>IPI_TIMED && period!=500 && period!=50) __builtin_trap();
    state->ipi=period<=IPI_TIMED;
    if (period==IPI_TIMED) period=500;
    __atomic_store_n(&state->idle_ticks,hz*period/1000000,__ATOMIC_RELEASE);
    for (word i=0;i<RESIDENTS;i++) {
        word size;
        receive(&size,sizeof size);
        if (!size || size>FILE_LIMIT) __builtin_trap();
        receive_image(size);
        word msg[]={i+1,interactive ? 0 : grant_ticks(i,hz),0,0,size};
        // Spread the initial queues across the machine. Normal dispatch
        // rotates each actor after it blocks or spends its quantum.
        place(STACK_SLOT(i),i*(CORES-1)/(RESIDENTS-1),hz,1,0);
        if (!post(msg,interactive ? K_RENEWABLE : K_ONCE,STACK_SLOT(i))) __builtin_trap();
        invoke(K_YIELD,STACK_SLOT(i)+1,0);
        word ack=invoke(K_EVENT,STACK_SLOT(i),0);
        send_words(&ack,1);
        if (ack!=i+1) __builtin_trap();
    }
    invoke(K_YIELD,RELEASE_TICKET,0);
#ifdef EXTENDED_CLIENT
    machine_start(hz);
#endif
    while (!interactive && !__atomic_load_n((word *)LINK_UP,__ATOMIC_ACQUIRE)) invoke(K_YIELD,0,0);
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
        if (request>=SAMPLE_STACK && sample(request-SAMPLE_STACK,0,0,0)) {
            request=0;
            serial_arm(RX_IRQ);
        }
        invoke(K_YIELD,0,0);
    }
}
