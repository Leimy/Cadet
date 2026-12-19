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
int answer(const u8 *p,unsigned n,u8 *q) {
    if (n<42 || n>1514) return 0;
    copy(q,p+6,6);
    copy(q+6,mac,6);
    copy(q+12,p+12,2);
    if (get(p+12)==0x806) {
        if (get(p+14)!=1 || get(p+16)!=0x800 || get(p+18)!=0x604 ||
            get(p+20)!=1 || !equal(p+38,ip,4) || !equal(p+6,p+22,6)) return 0;
        copy(q+14,p+14,6);
        put(q+20,2);
        copy(q+22,mac,6);
        copy(q+28,ip,4);
        copy(q+32,p+22,10);
        for (unsigned i=42;i<60;i++) q[i]=0;
        return 60;
    }
    if (get(p+12)!=0x800 || !equal(p,mac,6) || p[14]!=0x45 ||
        p[23]!=1 || (get(p+20)&0xbfff) || !equal(p+30,ip,4)) return 0;
    unsigned len=get(p+16);
    if (len<28 || len>n-14 || get(p+34)!=0x800 ||
        sum(p+14,20) || sum(p+34,len-20)) return 0;
    copy(q+14,p+14,len);
    copy(q+26,ip,4);
    copy(q+30,p+26,4);
    q[22]=64;
    put(q+24,0);
    put(q+24,sum(q+14,20));
    put(q+34,0);
    put(q+36,0);
    put(q+36,sum(q+34,len-20));
    unsigned size=14+len;
    while (size<60) q[size++]=0;
    return size;
}
