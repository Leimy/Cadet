// One request in flight. Keep the TX page separate from the RX ring.
// The issuer supplies application bytes. The upper actors build the frame.
#include "stack.h"
#define BAR NIC_BAR
#define POOL_VA NIC_POOL
#define DEVICE_MAC 0x020000000001UL
#include "channel.h"
static void require(int ok,u64 code) {
    if (!ok) cadet_reply(-(long)code);
}
#include "virtqueue.h"

long actor(const Startup *start) {
    (void)start;
    const RequestPage *request=(const RequestPage *)LINK_STOP;
    ReplyPage *reply=(ReplyPage *)LINK_UP;
    negotiate();
    unsigned rx=setup(0),tx=setup(1);
    volatile struct queue *in=queue(0),*out=queue(1);
    in->flags=out->flags=0;
    for (unsigned i=0;i<DATA_PAGES;i++) post(in,i,dma(buffer(i)),BUFFER,1);
    wr8(BAR+20,15);
    kick(rx,0);
    __atomic_store_n(&reply->up,1,__ATOMIC_RELEASE);
    unsigned received=0;
    u64 calls=0,sent=0,completed=0;
    Message m;
    for (;;) {
        (void)REG8(BAR+0x1000);
        barrier();
        cadet_rearm();
        if (completed==sent && out->used==(u16)sent &&
            __atomic_load_n(&request->seq,__ATOMIC_ACQUIRE)==sent+1) {
            u64 command=request->command;
            m.kind=command&CLIENT_SPACE ? SPACE : command&CLIENT_UPPER ? UPPER : ECHO;
            m.len=(command&~CLIENT_PORT)-1;
            require(m.len<=sizeof request->bytes,20);
            for (unsigned i=0;i<m.len;i++) m.bytes[i]=request->bytes[i];
            ask(++calls,&m);
            require(m.kind==DATA && m.len>=60 && m.len<=MAX_FRAME,21);
            u8 *buf=buffer(DATA_PAGES);
            for (unsigned i=0;i<HEADER;i++) buf[i]=0;
            for (unsigned i=0;i<m.len;i++) buf[HEADER+i]=m.bytes[i];
            barrier();
            post(out,0,dma(buf),HEADER+m.len,0);
            kick(tx,1);
            sent++;
            continue;
        }
        if ((u16)received!=in->used) {
            barrier();
            struct used item=in->done[received%N];
            require(item.id<DATA_PAGES && item.len>=HEADER && item.len<=BUFFER,22);
            __atomic_store_n(&reply->received,++received,__ATOMIC_RELEASE);
            if (sent!=completed && item.len<=HEADER+MAX_FRAME) {
                m.kind=DATA;
                m.len=item.len-HEADER;
                for (unsigned i=0;i<m.len;i++) m.bytes[i]=buffer(item.id)[HEADER+i];
                ask(++calls,&m);
                if (m.kind==DATA && m.len<=sizeof reply->bytes) {
                    reply->len=m.len;
                    for (unsigned i=0;i<m.len;i++) reply->bytes[i]=m.bytes[i];
                    // The UART returns whole words, including the tail.
                    for (unsigned i=m.len;i%8;i++) reply->bytes[i]=0;
                    __atomic_store_n(&reply->frames,++completed,__ATOMIC_RELEASE);
                }
            }
            post(in,item.id,dma(buffer(item.id)),BUFFER,1);
            kick(rx,0);
            continue;
        }
        cadet_wait();
    }
}
