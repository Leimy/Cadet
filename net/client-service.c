// Keep the expected reply in this actor's private memory. A failed
// comparison never completes the outstanding application request.
#include "channel.h"

#ifdef CADET_TILES
extern void complete_tile(u8 *packet,u64 length,u64 *used);
#endif

long actor(const Startup *start) {
    (void)start;
    Message m={0};
    u8 expected[1472];
    unsigned length=0,space=0;
    for (u64 seq=1;;seq++) {
        receive_msg(BELOW_IN,seq,&m);
        if ((m.kind==ECHO || m.kind==UPPER) && m.len<=sizeof expected) {
            space=0;
            length=m.len;
            for (unsigned i=0;i<length;i++) {
                u8 c=m.bytes[i];
                expected[i]=m.kind==UPPER && c>='a' && c<='z' ? c-32 : c;
            }
        } else if (m.kind==SPACE && m.len>SPACE_TAG && m.len<=sizeof expected) {
            // A Space response has a different body. Match the full
            // version and request tag, in addition to the UDP port pair.
#ifdef CADET_TILES
            u64 used;
            complete_tile(m.bytes,m.len,&used);
            if (used>1472) __builtin_trap();
            m.len=used;
#endif
            space=1;
            length=SPACE_TAG;
            for (unsigned i=0;i<length;i++) expected[i]=m.bytes[i];
        } else if (m.kind==DATA && (space ? m.len>length && m.len<=1472 : m.len==length)) {
            for (unsigned i=0;i<length;i++)
                if (m.bytes[i]!=expected[i]) { drop_msg(&m); break; }
        } else drop_msg(&m);
        send_msg(BELOW_OUT,seq,&m);
    }
}
