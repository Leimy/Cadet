// Guest EL0 endpoints. Only these two roots have the PL011 page.
// CPU 1 owns receive, CPU 3 owns transmit. The kernel transports words.
#include "port.h"
#include "../kernel/layout.h"
#include "route.h"
#include "../kernel/ipc.h"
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

static word post(const word *msg,word conditional) {
    register word x0 asm("x0")=msg[0],x1 asm("x1")=msg[1],x2 asm("x2")=msg[2];
    register word x3 asm("x3")=msg[3],x4 asm("x4")=msg[4],x5 asm("x5")=conditional;
    register word x8 asm("x8")=K_POST;
    asm volatile("svc #0" : "+r"(x0) : "r"(x1),"r"(x2),"r"(x3),"r"(x4),"r"(x5),"r"(x8) : "memory");
    return x0;
}
static void input(void) {
    for (;;) {
        word msg[5];
        receive(msg,sizeof msg);
        if (!msg[0] || !msg[4] || msg[4]>FILE_LIMIT)
            for (;;) invoke(K_STOP,0,0);
        word conditional=msg[0]==ROUTE_TICKET;
        if (conditional) select_target(msg);
        receive((void *)FILE_BASE,msg[4]);
        while (!post(msg,conditional)) {}
        if (conditional) {
            unsigned char withdraw;
            receive(&withdraw,1);
            if (withdraw) invoke(K_WITHDRAW,msg[0],0);
        }
    }
}

static void output(void) {
    word hello[]={NATIVE_HELLO,invoke(K_CLOCK,0,0),183};
    send_words(hello,3);
    for (;;) {
        word event;
        do { event=invoke(K_EVENT,0,0); } while (!event);
        word ack=event==~0UL ? 0 : event;
        send_words(&ack,1);
        word receipt[6];
        do { receipt[0]=invoke(K_FETCH,0,0); } while (!receipt[0]);
        for (word i=1;i<6;i++) receipt[i]=invoke(K_FETCH,i,0);
        if (invoke(K_FETCH,6,0)) {
            switch (receipt[1]) {
            case K_ALLOW: receipt[1]=ROUTE_ALLOWED; break;
            case K_DENY: receipt[1]=ROUTE_DENIED; break;
            case K_REVOKED: receipt[1]=ROUTE_REVOKED; break;
            case K_TIMEOUT: receipt[1]=ROUTE_EXHAUSTED; break;
            case K_REJECTED: receipt[1]=ROUTE_INVALID; break;
            default: receipt[1]=ROUTE_FAULT;
            }
        }
        invoke(K_RELEASE,0,0);
        send_words(receipt,6);
    }
}
void client(word cpu) {
    if (cpu==1) input();
    if (cpu==3) output();
    for (;;) invoke(K_OFFER,0,0);
}
