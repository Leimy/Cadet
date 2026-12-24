// This actor sees just an operation and up to 1472 bytes of data.
#include "channel.h"
#ifdef STATION_SPACE
#include "space-service.h"
#endif

long actor(const Startup *start) {
    (void)start;
    Message m;
    unsigned received=0,replies=0;
#ifdef STATION_SPACE
    u64 storage_seq=0;
#endif
#ifdef PAIR_WORK
    // Test ELF only. Force a preemption inside the first uppercase
    // request. This loop cannot advance while the grant is empty.
    volatile unsigned work=0;
#endif
    for (;;) {
        receive_msg(BELOW_IN,received+1,&m);
        if (m.kind==CLOSE) {
            send_msg(BELOW_OUT,received+1,&m);
            return counts(received,replies);
        }
#ifdef STATION_SPACE
        if (m.kind==SPACE && m.len>SPACE_TAG && m.bytes[0]=='C' && m.bytes[1]=='S' &&
            m.bytes[2]=='1' && m.bytes[3]==' ' && m.bytes[SPACE_TAG-1]==' ') {
            u8 *body=m.bytes+SPACE_TAG;
            unsigned n=reconcile(&storage_seq,body,m.len-SPACE_TAG);
            m.len=SPACE_TAG+(n ? n : text(body,"invalid"));
            m.kind=DATA;
            replies++;
        } else
#endif
        if ((m.kind==ECHO || m.kind==UPPER) && m.len<=1472) {
#ifdef PAIR_WORK
            if (m.kind==UPPER) while (work<10000000) work++;
#endif
            if (m.kind==UPPER)
                for (unsigned i=0;i<m.len;i++)
                    if (m.bytes[i]>='a' && m.bytes[i]<='z') m.bytes[i]-='a'-'A';
            m.kind=DATA;
            replies++;
        } else drop_msg(&m);
        send_msg(BELOW_OUT,++received,&m);
    }
}
