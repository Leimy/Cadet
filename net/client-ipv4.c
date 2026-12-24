// A fixed, directly connected peer. Only this actor knows its Ethernet address.
#include "channel.h"
#include "checksum.h"
static const u8 local[]={2,0,0,0,0,1},remote[]={0x52,0x54,0,0xca,0xde,1};
static const u8 addresses[]={192,0,2,1,192,0,2,2};

long actor(const Startup *start) {
    (void)start;
    Message m,segment;
    u64 calls=0;
    unsigned id=0;
    for (u64 seq=1;;seq++) {
        receive_msg(BELOW_IN,seq,&m);
        u8 *p=m.bytes;
        if ((m.kind==ECHO || m.kind==UPPER || m.kind==SPACE) && m.len<=1472) {
            segment.kind=m.kind;
            segment.len=8+m.len;
            copy(segment.bytes,addresses,8);
            copy(segment.bytes+8,p,m.len);
            ask(++calls,&segment);
            if (segment.kind!=DATA || segment.len<8 || segment.len>1480) __builtin_trap();
            copy(p,remote,6);
            copy(p+6,local,6);
            put(p+12,0x800);
            put(p+14,0x4500);
            put(p+16,20+segment.len);
            put(p+18,++id);
            put(p+20,0x4000);
            put(p+22,0x4011);
            put(p+24,0);
            copy(p+26,addresses,8);
            put(p+24,sum(p+14,20));
            copy(p+34,segment.bytes,segment.len);
            m.kind=DATA;
            m.len=34+segment.len;
            while (m.len<60) p[m.len++]=0;
        } else if (m.kind==DATA && m.len>=42 && equal(p,local,6) &&
                   equal(p+6,remote,6) && get(p+12)==0x800 && p[14]==0x45 &&
                   get(p+16)>=28 && get(p+16)<=m.len-14 && !(get(p+20)&0xbfff) &&
                   p[22] && p[23]==17 && !sum(p+14,20) &&
                   equal(p+26,addresses+4,4) && equal(p+30,addresses,4)) {
            m.len=get(p+16)-12;
            copy(p,p+26,m.len);
            ask(++calls,&m);
        } else drop_msg(&m);
        send_msg(BELOW_OUT,seq,&m);
    }
}
