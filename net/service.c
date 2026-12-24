// UDP delivers one operation and at most 1472 bytes. The resident build
// also owns the private SQLite extension and a block endpoint.
#include "channel.h"
#ifdef STATION_SPACE
void station_open(void);
unsigned reconcile(u8 *body,unsigned n);
__attribute__((section(".text.main_entry"),noreturn))
void sql_main(const Startup *start) {
    station_open();
    cadet_reply(actor(start));
}
#endif

long actor(const Startup *start) {
    (void)start;
    Message m;
    unsigned received=0,replies=0;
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
            unsigned n=reconcile(body,m.len-SPACE_TAG);
            m.len=SPACE_TAG+n;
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
