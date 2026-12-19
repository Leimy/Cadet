#include "net.h"
static const u8 mac[]={0x52,0x54,0,0xca,0xde,1}, ip[]={192,0,2,2};
static unsigned get(const u8 *p) { return (p[0]<<8)|p[1]; }
static void put(u8 *p,unsigned n) { p[0]=n>>8; p[1]=n; }
static int equal(const u8 *a,const u8 *b,unsigned n) {
    for (unsigned i=0;i<n;i++) if (a[i]!=b[i]) return 0;
    return 1;
}
static void copy(u8 *d,const u8 *s,unsigned n) {
    for (unsigned i=0;i<n;i++) d[i]=s[i];
}
static unsigned sum(const u8 *p,unsigned n) {
    unsigned s=0;
    for (;n>=2;n-=2,p+=2) s+=get(p);
    if (n) s+=p[0]<<8;
    while (s>>16) s=(s&65535)+(s>>16);
    return (~s)&65535;
}
// One untagged Ethernet link. IPv4, fixed header, no fragments.
static unsigned validate(const u8 *p,unsigned n) {
    if (n<42 || n>1514) return 0;
    if (get(p+12)==0x806) {
        if (get(p+14)!=1 || get(p+16)!=0x800 || get(p+18)!=0x604 ||
            get(p+20)!=1 || !equal(p+38,ip,4) || !equal(p+6,p+22,6)) return 0;
        return 42;
    }
    if (get(p+12)!=0x800 || !equal(p,mac,6) || p[14]!=0x45 ||
        p[23]!=1 || (get(p+20)&0xbfff) || !equal(p+30,ip,4)) return 0;
    unsigned len=get(p+16);
    if (len<28 || len>n-14 || get(p+34)!=0x800 ||
        sum(p+14,20) || sum(p+34,len-20)) return 0;
    return 14+len;
}

// Rewrite the validated frame in its own page. Leave echo data in place.
static unsigned respond(u8 *q,unsigned size) {
    copy(q,q+6,6);
    copy(q+6,mac,6);
    if (get(q+12)==0x806) {
        put(q+20,2);
        copy(q+32,q+22,10);
        copy(q+22,mac,6);
        copy(q+28,ip,4);
        for (unsigned i=42;i<60;i++) q[i]=0;
        return 60;
    }
    copy(q+30,q+26,4);
    copy(q+26,ip,4);
    q[22]=64;
    put(q+24,0);
    put(q+24,sum(q+14,20));
    put(q+34,0);
    put(q+36,0);
    put(q+36,sum(q+34,size-34));
    while (size<60) q[size++]=0;
    return size;
}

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
        unsigned size=validate(frame,n);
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
