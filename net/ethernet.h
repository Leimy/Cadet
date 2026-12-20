#pragma once
#include "net.h"
static const u8 mac[]={0x52,0x54,0,0xca,0xde,1}, ip[]={192,0,2,2};
#include "checksum.h"
// One untagged Ethernet link. IPv4, fixed header, no fragments.
static unsigned validate(const u8 *p,unsigned n,int udp) {
    if (n<42 || n>1514) return 0;
    if (get(p+12)==0x806) {
        if (get(p+14)!=1 || get(p+16)!=0x800 || get(p+18)!=0x604 ||
            get(p+20)!=1 || !equal(p+38,ip,4) || !equal(p+6,p+22,6)) return 0;
        return 42;
    }
    if (get(p+12)!=0x800 || !equal(p,mac,6) || p[14]!=0x45 ||
        !p[22] || (get(p+20)&0xbfff) || !equal(p+30,ip,4)) return 0;
    unsigned len=get(p+16);
    if (len<28 || len>n-14 || sum(p+14,20)) return 0;
    if (udp && p[23]==17) return 14+len;
    if (p[23]!=1 || get(p+34)!=0x800 || sum(p+34,len-20)) return 0;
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
    put(q+16,size-14);
    put(q+24,0);
    put(q+24,sum(q+14,20));
    if (q[23]==1) {
        put(q+34,0);
        put(q+36,0);
        put(q+36,sum(q+34,size-34));
    }
    while (size<60) q[size++]=0;
    return size;
}
