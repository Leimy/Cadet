// A single migratable EL0 endpoint owns both directions of the serial
// stream. The host waits for load acknowledgement before reusing FILE_BASE.
#include "port.h"
#include "schedule.h"
static volatile unsigned *const uart=(volatile unsigned *)SERIAL_PAGE;
static void send_words(const word *data,word count) {
    const unsigned char *p=(const unsigned char *)data;
    for (word i=0;i<count*8;i++) {
        while (uart[6]&32) {}
        uart[0]=p[i];
    }
}
static void receive(void *data,word count) {
    unsigned char *p=data;
    for (word i=0;i<count;i++) {
        while (uart[6]&16) {}
        p[i]=uart[0];
    }
}

// Sparse ELF files have large zero-filled alignment gaps. Each zero on
// the wire is followed by an unsigned run length. Decode only into staging.
static void receive_image(word size) {
    unsigned char *file=(unsigned char *)FILE_BASE;
    for (word pos=0;pos<size;) {
        unsigned char byte,count=1;
        receive(&byte,1);
        if (!byte) receive(&count,1);
        if (!count || count>size-pos) __builtin_trap();
        while (count--) file[pos++]=byte;
    }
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

static word post(const word *msg,word kind,word slot) {
    register word x0 asm("x0")=msg[0],x1 asm("x1")=msg[1],x2 asm("x2")=msg[2];
    register word x3 asm("x3")=msg[3],x4 asm("x4")=msg[4],x5 asm("x5")=kind;
    register word x6 asm("x6")=slot;
    register word x8 asm("x8")=K_POST;
    asm volatile("svc #0" : "+r"(x0) : "r"(x1),"r"(x2),"r"(x3),"r"(x4),"r"(x5),"r"(x6),"r"(x8) : "memory");
    return x0;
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
    word n=i-LIVE_SLOTS,id=state->service[n].id;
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
            retire(n+LIVE_SLOTS,FAILED);
}
static void install(word *msg,const unsigned char *occupied) {
    word incoming=msg[2],i=0,backup=msg[0]==BACKUP_TICKET;
    word scope=msg[3]>>8;
    if (scope>=POLICY_SCOPES) __builtin_trap();
    Pair *pair=&state->pair[scope];
    msg[3]&=255;
    if (incoming) {
        if (!msg[4] || msg[4]>FILE_LIMIT) __builtin_trap();
        receive_image(msg[4]);
        failures();
        word n=0;
        while (n<SERVICE_SLOTS && state->service[n].id) n++;
        if (n==SERVICE_SLOTS || !msg[3] || msg[3]>250) __builtin_trap();
        i=n+LIVE_SLOTS;
        state->service[n].limit=state->hz*msg[3]/1000;
        state->service[n].id=incoming;
        state->service[n].calls=0;
        msg[0]=incoming;
        msg[1]=state->hz*msg[1]/1000;
        msg[2]=msg[3]=0;
        if (!post(msg,K_SERVICE,i)) __builtin_trap();
        while (!invoke(K_EVENT,i,0)) invoke(K_YIELD,0,0);
    }
    while (!acquire(pair)) invoke(K_YIELD,0,0);
    failures();
    word *target=backup ? &pair->backup : &pair->current;
    word old=*target;
    word previous=old ? state->service[old-LIVE_SLOTS].id : 0;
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
void transport(void) {
    _Static_assert(POLICY_SCOPES==CORES+1,"one local pair per CPU");
    _Static_assert(LIVE_SLOTS+SERVICE_SLOTS==CONTEXTS,"host and transport capacity");
    word hz=invoke(K_CLOCK,0,0);
    state->hz=hz;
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
        if (!(uart[6]&16)) {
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
                    continue;
                }
                if (msg[0]==CAPACITY_TICKET) {
                    word pinned=0;
                    for (word k=0;k<LIVE_SLOTS;k++)
                        if (occupied[k]==2) pinned|=1UL<<k;
                    send_words(&pinned,1);
                    continue;
                }
                if (msg[0]==RELEASE_TICKET) {
                    release_group(msg[1],msg[2]);
                    continue;
                }
                if (!msg[0] || !msg[4] || msg[4]>FILE_LIMIT)
                    for (;;) invoke(K_STOP,0,0);
                word route=msg[0]==ROUTE_TICKET;
                word i=route ? 1 : 0;
                while (i<LIVE_SLOTS && occupied[i]) i++;
                if (i==LIVE_SLOTS) __builtin_trap();
                if (route) {
                    select_target(msg);
                    control=msg[0];
                }
                receive_image(msg[4]);
                place(i,++cursor,hz,msg[1]&DEFER,route);
                msg[1]=hz*(msg[1]&~DEFER)/1000;
                occupied[i]=1;
                ack[i]=0;
                conditional[i]=route;
                if (!post(msg,route ? K_CONDITIONAL : K_ONCE,i)) __builtin_trap();
            }
        }
        invoke(K_YIELD,0,0);
    }
}
