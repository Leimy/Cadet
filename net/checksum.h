#pragma once
#include "net.h"
// SPARK receive check on a private Message.bytes with IPv4 addresses.
extern unsigned udp_length(const u8 bytes[1514],unsigned size,unsigned require_sum);
static inline unsigned get(const u8 *p) { return (p[0]<<8)|p[1]; }
static inline void put(u8 *p,unsigned n) { p[0]=n>>8; p[1]=n; }
static inline int equal(const u8 *a,const u8 *b,unsigned n) {
    for (unsigned i=0;i<n;i++) if (a[i]!=b[i]) return 0;
    return 1;
}
static inline void copy(u8 *d,const u8 *s,unsigned n) {
    for (unsigned i=0;i<n;i++) d[i]=s[i];
}
static inline unsigned finish_sum(const u8 *p,unsigned n,unsigned s) {
    for (;n>=2;n-=2,p+=2) s+=get(p);
    if (n) s+=p[0]<<8;
    while (s>>16) s=(s&65535)+(s>>16);
    return (~s)&65535;
}
static inline unsigned sum(const u8 *p,unsigned n) {
    return finish_sum(p,n,0);
}
