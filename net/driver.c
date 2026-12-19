#include "net.h"
#define N 8
#define BUFFER 2048u
struct desc { u64 addr; u32 len; u16 flags, next; };
struct used { u32 id, len; };
struct queue {
    struct desc desc[N];
    u16 flags, avail, ring[N], used_event;
    u16 pad;
    u16 device_flags, used;
    struct used done[N];
    u16 avail_event;
};
_Static_assert(__builtin_offsetof(struct queue,device_flags)%4==0,"used ring alignment");
_Static_assert(sizeof(struct queue)<4096,"one page per ring");

static void trace(u64 value) { call(LOG,value,0,0,0); }
static void require(int good,u64 code) { if (!good) call(0,code,0,0,0); }
static void probe(u64 address) {
    asm volatile("ldr wzr,[%0]"::"r"(address):"memory");
}
static u64 dma(const volatile void *p) { return IOVA+((u64)p-(u64)pool); }
static volatile struct queue *queue(unsigned index) {
    return (volatile struct queue *)(pool+index*4096);
}
static inline u8 *buffer(unsigned id) { return pool+8192+id*STRIDE; }
static unsigned setup(unsigned index) {
    volatile struct queue *q=queue(index);
    wr16(BAR+22,index);
    require(REG16(BAR+24)>=N,10+index);
    wr16(BAR+24,N);
    wr64(BAR+32,dma(q->desc));
    wr64(BAR+40,dma(&q->flags));
    wr64(BAR+48,dma(&q->device_flags));
    unsigned offset=REG16(BAR+30)*4;
    require(offset<4096,12);
    barrier();
    wr16(BAR+28,1);
    return offset;
}
static void post(volatile struct queue *q,u16 id,u64 address,unsigned size,int receive) {
    q->desc[id].addr=address;
    q->desc[id].len=size;
    q->desc[id].flags=receive?2:0;
    u16 a=q->avail;
    q->ring[a%N]=id;
    barrier();
    q->avail=a+1;
    barrier();
}
static void kick(unsigned offset,u16 index) {
    wr16(BAR+0x3000+offset,index);
    barrier();
}
static inline void acknowledge(void) {
    (void)REG8(BAR+0x1000);  // INTx read-to-clear
    barrier();
    call(NOTIFY,3,1,1,0);
}
static void retire(unsigned fault) {
    require(call(REVOKE,1,1,0,0),20);
    probe(BAR);
    probe((u64)pool);
    require(!call(BIND,1,2,3,1),21);
    require(!call(NOTIFY,3,1,0,0),22);
    call(FINISH,fault,0,0,0);
    for (;;) {}
}
void driver(void) {
    probe(BAR);
    probe((u64)pool);
    require(!call(BIND,4,2,3,1),1);
    require(!call(BIND,1,4,3,1),2);
    require(!call(BIND,1,2,3,0),3);
    require(call(BIND,1,2,3,1),4);
    require(!call(NOTIFY,2,1,0,0),5);
    require(!call(REVOKE,2,1,0,0),23);
    require(!call(REVOKE,1,0,0,0),24);
    probe(PROTECTED);
    wr8(BAR+20,0);
    while (REG8(BAR+20)) {}
    wr8(BAR+20,1);
    wr8(BAR+20,3);
    wr32(BAR,0);
    require(REG32(BAR+4)&32,6);
    wr32(BAR+8,0);
    wr32(BAR+12,32);         // VIRTIO_NET_F_MAC
    wr32(BAR,1);
    require((REG32(BAR+4)&3)==3,7);
    wr32(BAR+8,1);
    wr32(BAR+12,3);          // VERSION_1 and ACCESS_PLATFORM
    wr8(BAR+20,11);
    require(REG8(BAR+20)==11,8);
    for (unsigned i=0;i<6;i++) require(REG8(BAR+0x2000+i)==(u8)(0x525400cade01UL>>(40-8*i)),9);
    for (unsigned i=0;i<8*4096;i++) pool[i]=0;
    unsigned rx=setup(0),tx=setup(1);
    volatile struct queue *in=queue(0),*out=queue(1);
#ifdef fence
    // An access-control test against a dedicated, disposable EL1 guard page.
    (void)tx; (void)out;
    post(in,0,PROTECTED,BUFFER,1);
#else
#ifdef tamper
    post(in,0,dma(buffer(0)),BUFFER,1);
#else
    for (u16 i=0;i<DATA_PAGES;i++) post(in,i,dma(buffer(i)),BUFFER,1);
    // Neither a ring page, an oversized frame nor an old epoch is a loan.
    require(call(OFFER,DATA_PAGES,60,1,0)==~0UL,25);
    require(call(OFFER,0,1515,1,0)==~0UL,26);
    require(call(OFFER,0,60,0,0)==~0UL,27);
#endif
#endif
    wr8(BAR+20,15);
    kick(rx,0);
    trace(0xcade);
#ifdef fence
    while (!call(FAULT,0,0,0,0)) {}
    retire(1);
#else
    u16 received=0, sent=0;
    u64 irq=0;
#ifdef tamper
    const unsigned goal=2;
#else
    const unsigned goal=13;
#endif
    while (sent<goal) {
        // Wait for a new GIC notification, then drain the used ring.
        u64 seen=call(NOTIFY,3,1,0,0);
        if (seen==irq) continue;
        irq=seen;
        acknowledge();
        while (received!=in->used) {
            barrier();
            struct used done=in->done[received%N];
            require(done.id<DATA_PAGES && done.len>=HEADER && done.len<=BUFFER,13);
            u8 *frame=buffer(done.id);
            u64 epoch=++received;
            u64 size=call(OFFER,done.id,done.len-HEADER,epoch,0);
#ifdef yield
            if (size==PAUSED) {
                // Poll the rings without taking the packet back. The driver
                // waits for each TX completion before starting another loan.
                require(out->used==sent && (u16)(in->used-received)<DATA_PAGES,35);
                size=call(RESUME_TEST,epoch,0,0,0);
            }
#elif defined(tamper)
            if (size==PAUSED) {
                // The stack has checked ICMP and retained its lease. Try a
                // stale CPU pointer and a fresh device write to the same page.
                asm volatile("strb wzr,[%0]"::"r"(frame+HEADER+42):"memory");
                require(call(RESUME_TEST,epoch-1,0,0,0)==~0UL,28);
                require(call(REVOKE,1,1,0,0)==~0UL,29);
                post(in,0,dma(frame),BUFFER,1);
                kick(rx,0);
                trace(0xbad);
                while (!call(FAULT,0,0,0,0)) {}
                // The event can precede QEMU's final descriptor completion.
                // Keep the page withdrawn through the entire test receive.
                while (in->used==received) {}
                barrier();
                require(in->used==received+1 && in->done[received%N].id==0,34);
                size=call(RESUME_TEST,epoch,0,0,0);
            }
#endif
            require(size<=1514,14);
            if (size) {
                // Same page as RX. Only the VirtIO metadata needs clearing.
                for (unsigned i=0;i<HEADER;i++) frame[i]=0;
                post(out,0,dma(frame),HEADER+size,0);
                kick(tx,1);
                while (out->used==sent) {}
                barrier();
                require(out->done[sent%N].id==0,15);
                sent++;
            }
            if (sent==goal) break;
            post(in,done.id,dma(frame),BUFFER,1);
            kick(rx,0);
        }
    }
    trace(((u64)received<<32)|sent);
#ifdef tamper
    retire(2);
#else
    retire(0);
#endif
#endif
}
