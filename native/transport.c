// A single migratable EL0 endpoint owns both directions of the serial
// stream. The host waits for load acknowledgement before reusing FILE_BASE.
#include "port.h"
#include "schedule.h"
#include "serial.h"
#ifdef KEEL_NOTIFICATIONS
extern void network_start(word),network_sample(const word *,word);
extern _Noreturn void network_stop(int);
#endif
static void load_slot(word i) {
#ifdef KEEL_NOTIFICATIONS
    invoke(K_YIELD,i+1,0);
#else
    (void)i;
#endif
}

// Resolve the name at the trusted ingress endpoint. The conditional
// capability in EL1 accepts only indices in the issued range 1..count.
static void select_target(word *msg) {
    RouteNames names;
    receive(&names,sizeof names);
    word n=0,start=0,chosen=0,count=0;
    while (n<sizeof names.target && names.target[n]) n++;
    for (word i=0;i<sizeof names.allowed;i++) {
        char c=names.allowed[i];
        if (c && c!='_') continue;
        count++;
        if (n && n<sizeof names.target && i-start==n) {
            word k=0;
            while (k<n && names.target[k]==names.allowed[start+k]) k++;
            if (k==n) chosen=count;
        }
        if (!c) break;
        start=i+1;
    }
    msg[0]=msg[2];
    msg[2]=chosen;
    msg[3]=count;
}

static void decision(word *r) {
    switch (r[1]) {
    case K_ALLOW: r[1]=ROUTE_ALLOWED; break;
    case K_DENY: r[1]=ROUTE_DENIED; break;
    case K_REVOKED: r[1]=ROUTE_REVOKED; break;
    case K_TIMEOUT: r[1]=ROUTE_EXHAUSTED; break;
    case K_REJECTED: r[1]=ROUTE_INVALID; break;
    default: r[1]=ROUTE_FAULT;
    }
    send_words(r,6);
}
// Keep both services usable while their replacement loads in a spare slot.
static void retire(word i,word why) {
    word n=i-RUN_SLOTS,id=state->service[n].id;
    invoke(K_RETIRE,i,id);
    if (invoke(K_FETCH,i,0)!=id) __builtin_trap();
    word outcome=invoke(K_FETCH,i,1);
    if (outcome==K_TIMEOUT) why=DEPLETED;
    else if (outcome==K_DEADLINE) why=DEADLINE;
    else if (outcome==K_FAULT) why=FAILED;
    word report[]={0,POLICY_BILL,id,why,invoke(K_FETCH,i,4),invoke(K_FETCH,i,5),
                   state->service[n].calls,state->service[n].failed_at,
                   state->service[n].successor,invoke(K_FETCH,i,3),state->service[n].last_start};
    invoke(K_RELEASE,i,0);
    state->service[n].id=state->service[n].successor=state->service[n].last_start=0;
    __atomic_store_n(&state->service[n].failed_at,0,__ATOMIC_RELAXED);
    send_words(report,sizeof report/sizeof *report);
}
static void failures(void) {
    for (word n=0;n<SERVICE_SLOTS;n++)
        if (__atomic_load_n(&state->service[n].failed_at,__ATOMIC_ACQUIRE))
            retire(n+RUN_SLOTS,FAILED);
}
static void install(word *msg,const unsigned char *occupied) {
    word incoming=msg[2],i=0,backup=msg[0]==BACKUP_TICKET;
    word scope=msg[3]>>8;
    if (scope>CORES) __builtin_trap();
    Pair *pair=&state->pair[scope];
    msg[3]&=255;
    if (incoming) {
        if (!msg[4] || msg[4]>FILE_LIMIT) __builtin_trap();
        receive_image(msg[4]);
        failures();
        word n=0;
        while (n<SERVICE_SLOTS && state->service[n].id) n++;
        if (n==SERVICE_SLOTS || !msg[3] || msg[3]>250) __builtin_trap();
        i=n+RUN_SLOTS;
        state->service[n].limit=state->hz*msg[3]/1000;
        state->service[n].id=incoming;
        state->service[n].calls=0;
        msg[0]=incoming;
        msg[1]=state->hz*msg[1]/1000;
        msg[2]=msg[3]=0;
        if (!post(msg,K_SERVICE,i)) __builtin_trap();
        load_slot(i);
        while (!invoke(K_EVENT,i,0)) invoke(K_YIELD,0,0);
    }
    while (!acquire(pair)) invoke(K_YIELD,0,0);
    failures();
    word *target=backup ? &pair->backup : &pair->current;
    word old=*target;
    word previous=old ? state->service[old-RUN_SLOTS].id : 0;
    word status=backup ? (incoming ? STANDBY : DISARMED) : (incoming ? INSTALLED : BUILTIN);
    if (i && invoke(K_FETCH,i,0)) {
        retire(i,BAD_IMAGE);
        status=BAD_IMAGE;
    } else {
        if (old) retire(old,RETIRED);
        *target=i;
        if (!backup) __atomic_store_n(&pair->enabled,!!i,__ATOMIC_RELEASE);
        if (!backup && !i && pair->backup) {
            retire(pair->backup,RETIRED);
            pair->backup=0;
        }
    }
    word at,live=0;
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(at));
    unlock(pair);
    for (word k=0;k<LIVE_SLOTS;k++)
        if (occupied[k] && !invoke(K_FETCH,k,0)) live++;
    word ack[]={0,POLICY_ACK,incoming,status,previous,at,live};
    send_words(ack,7);
}
void transport(word cpus) {
    _Static_assert(RUN_SLOTS+SERVICE_SLOTS<=CONTEXTS,"host and transport capacity");
    word hz=invoke(K_CLOCK,0,0);
#ifdef KEEL_NOTIFICATIONS
    __atomic_store_n(&state->cpus,cpus,__ATOMIC_RELEASE);
    network_start(hz);
    word seen=serial_count();
    serial_arm(RX_IRQ);
#else
    (void)cpus;
    state->hz=hz;
#endif
    word hello[]={NATIVE_HELLO,hz,183};
    send_words(hello,3);
    unsigned char occupied[LIVE_SLOTS]={0},ack[LIVE_SLOTS]={0},conditional[LIVE_SLOTS]={0};
    word cursor=0,control=0;
    for (;;) {
        // A failed service publishes its own receipt. Never wait for
        // another CPU's decision just to process serial traffic.
        failures();
        for (word i=0;i<LIVE_SLOTS;i++) {
            if (!occupied[i]) continue;
            if (occupied[i]==2) {
                // The ledger can settle while the missing CPU is still
                // away. Its private pages cannot be reused until it traps.
                if (invoke(K_RELEASE,i,0)) occupied[i]=0;
                continue;
            }
            if (!ack[i]) {
                word event=invoke(K_EVENT,i,0);
                if (!event) continue;
                word ticket=event==~0UL ? 0 : event;
                send_words(&ticket,1);
                ack[i]=1;
            }
            word receipt[CLERK_WORDS];
            receipt[0]=invoke(K_FETCH,i,0);
            if (!receipt[0]) continue;
            for (word k=1;k<CLERK_WORDS;k++) receipt[k]=invoke(K_FETCH,i,k);
            Plan *p=&plans[i];
            if (receipt[1]!=K_REJECTED &&
                (__atomic_load_n(&p->turn,__ATOMIC_ACQUIRE)!=LOG_READY ||
                 __atomic_load_n(&p->readers,__ATOMIC_ACQUIRE))) continue;
            // The last clerk receipt lets the host park an idle guest.
            // A failure during this scan must reach SQLite first, even if
            // its fallback clerk ran to completion in just a few ticks.
            failures();
            word retired=invoke(K_RELEASE,i,0);
            if (conditional[i]) decision(receipt);
            else {
                word tag=~receipt[0];
                send_words(&tag,1);
                send_words(receipt,CLERK_WORDS);
                send_words(&p->count,1);
                send_words((const word *)p->log,p->count*(sizeof(Slice)/sizeof(word)));
                if (p->loss.generation) {
                    p->loss.retired=retired;
                    send_words((const word *)&p->loss,sizeof(Loss)/sizeof(word));
                }
            }
            occupied[i]=retired ? 0 : 2;
        }
#ifdef KEEL_NOTIFICATIONS
        if (serial_count()==seen) {
            invoke(K_YIELD,0,0);
            continue;
        }
        // Later bytes may also interrupt. Attribute the preceding
        // idle interval to the start of this command.
        word quiet=invoke(K_INTERRUPTS,K_QUIET,K_ISSUER_LINE);
        if (uart[6]&16) {
            seen=serial_count();
            serial_arm(RX_IRQ);
            continue;
        }
#else
        if (uart[6]&16) {
            invoke(K_YIELD,0,0);
            continue;
        }
#endif
        if (control) {
            unsigned char withdraw;
            receive(&withdraw,1);
            if (withdraw) invoke(K_WITHDRAW,1,control);
            control=0;
        } else {
            word msg[5];
            receive(msg,sizeof msg);
            if (msg[0]==POLICY_TICKET || msg[0]==BACKUP_TICKET) {
                install(msg,occupied);
            } else if (msg[0]==CAPACITY_TICKET) {
                word pinned=0;
                for (word k=0;k<LIVE_SLOTS;k++)
                    if (occupied[k]==2) pinned|=1UL<<k;
                send_words(&pinned,1);
#ifdef KEEL_NOTIFICATIONS
            } else if (msg[0]==NETWORK_TICKET) {
                network_sample(msg,quiet);
            } else if (msg[0]==SYSTEM_TICKET) {
                system_request(msg,quiet);
#endif
            } else if (msg[0]==RELEASE_TICKET) {
#ifdef KEEL_NOTIFICATIONS
                state->delay_ms=msg[1];
                state->grace_ms=msg[2];
                invoke(K_YIELD,RELEASE_TICKET,0);
#else
                release_group(msg[1],msg[2]);
#endif
            } else if (!msg[0] || !msg[4] || msg[4]>FILE_LIMIT) {
#ifdef KEEL_NOTIFICATIONS
                network_stop(0);
#else
                for (;;) invoke(K_STOP,0,0);
#endif
            } else {
                word route=msg[0]==ROUTE_TICKET;
                word i=route ? 1 : 0;
                while (i<LIVE_SLOTS && occupied[i]) i++;
                if (i==LIVE_SLOTS) __builtin_trap();
                if (route) {
                    select_target(msg);
                    control=msg[0];
                }
                receive_image(msg[4]);
                cursor++;
                // Leave the board's serial interrupt destination free to
                // handle withdrawal during a one-turn supervisor call.
                word target=route ? 1+(cursor-1)%(CORES-1) : cursor;
                place(i,target,hz,msg[1]&DEFER,route);
                msg[1]=hz*(msg[1]&~DEFER)/1000;
                occupied[i]=1;
                ack[i]=0;
                conditional[i]=route;
                if (!post(msg,route ? K_CONDITIONAL : K_ONCE,i)) __builtin_trap();
                load_slot(i);
#ifndef KEEL_NOTIFICATIONS
                invoke(K_YIELD,0,0);
#endif
            }
        }
#ifdef KEEL_NOTIFICATIONS
        // Ignore any interrupts used to fill this frame. A queued next
        // command reasserts the level once the controller is rearmed.
        seen=serial_count();
        serial_arm(RX_IRQ);
#endif
    }
}
