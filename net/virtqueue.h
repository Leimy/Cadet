#pragma once
// Modern virtio-net split queues in the driver's private DMA pool.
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

#ifdef APPLE_VZ
// VZ offers VERSION_1 without ACCESS_PLATFORM. Device addresses are GPAs.
// The guest's 8-page pool is mapped only into this pinned actor.
#define DMA_BASE 0x70400000UL
#define PLATFORM_FEATURES 1
#define NET_FEATURES 0x28u  // VZ needs MTU in addition to MAC
#else
#define DMA_BASE IOVA
#define PLATFORM_FEATURES 3
#define NET_FEATURES 32u
#endif
static u64 dma(const volatile void *p) { return DMA_BASE+((u64)p-(u64)pool); }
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

static void negotiate(void) {
    wr8(BAR+20,0);
    while (REG8(BAR+20)) {}
    wr8(BAR+20,1);
    wr8(BAR+20,3);
    wr32(BAR,0);
    require((REG32(BAR+4)&NET_FEATURES)==NET_FEATURES,6);
    wr32(BAR+8,0);
    wr32(BAR+12,NET_FEATURES);
    wr32(BAR,1);
    require((REG32(BAR+4)&3)==PLATFORM_FEATURES,7);
    wr32(BAR+8,1);
    wr32(BAR+12,PLATFORM_FEATURES);
    wr8(BAR+20,11);
    require(REG8(BAR+20)==11,8);
#ifndef DEVICE_MAC
#define DEVICE_MAC 0x525400cade01UL
#endif
    for (unsigned i=0;i<6;i++) require(REG8(BAR+0x2000+i)==(u8)(DEVICE_MAC>>(40-8*i)),9);
#ifdef APPLE_VZ
    require(REG16(BAR+0x200a)>=1500,13);
#endif
    for (unsigned i=0;i<8*4096;i++) pool[i]=0;
}
