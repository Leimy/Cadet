// Boot-only QEMU virt platform, shared by the native guest profiles.
// No network code runs here after the MMU is enabled.
#include "../kernel/layout.h"
#include "../kernel/notify.h"
#include "route.h"
#include "net.h"
#include "stack.h"

#define GIC 0x08000000UL
#define NIC_IRQ 36
#define UART_IRQ 33
extern u64 uart_l2[];
#define PCI 0x3f008000UL
#define SMMU 0x09050000UL
#define DMA_POOL 0x40400000UL
#define dma_tables ((u64 *)0x40408000UL)
#define streams ((u64 *)0x4040b000UL)
#define events ((volatile u64 *)0x4040c000UL)
#define commands ((u64 *)0x4040d000UL)
#define STATUS 0x4040e000UL
#define LINKS  0x40410000UL

extern void __real_map_policy(u64 *,u64);
extern u64 tables[],report[];
extern _Noreturn void report_failure(u64);
static void check(int ok,u64 code) { if (!ok) report_failure(code); }
#if !defined(FANOUT) || defined(BLOCK_DEVICE)
#include "device.inc"
#endif

#define RW (0x743UL | (1UL<<11) | (3UL<<53)) // EL0, nG, PXN + UXN
#define READ_ONLY (1UL<<7)
#define MMIO (1UL<<2)
static void grant(u64 *root,u64 va,u64 pa,u64 extra) {
    u64 *entry=root+1024+((va>>12)&511);
    check(!*entry,0x701);
    *entry=pa|RW|extra;
}

// Give the shared boot call a stable target across device manifests.
__attribute__((section(".text.bootmap")))
void __wrap_map_policy(u64 *first,u64 base) {
    __real_map_policy(first,base);
    check(report[1]==1,0x702);
    // Each resident role has a dedicated root, including across restarts.
    _Static_assert(STACK_SLOT(MEMBERS)==RUN_SLOTS && RUN_SLOTS+SERVICE_SLOTS==CONTEXTS,
                   "boot manifest changed");
    _Static_assert(FIRST_IMAGE+CONTEXTS*(2*WINDOW+STACK_SIZE)<=DMA_POOL,"DMA pool overlap");
    u64 *actors[MEMBERS];
    for (unsigned i=0;i<MEMBERS;i++) actors[i]=(u64 *)EXTRA_ROOT(ACTOR_ID(STACK_SLOT(i)));
    // Only the issuer can execute its extra bootstrap text page.
    extern char issuer_text[];
    u64 code=(u64)issuer_text;
    u64 *leaf=tables+1024+((code>>12)&511);
    check(!*leaf,0x706);
    *leaf=code|0x7c3UL|(1UL<<11)|(1UL<<53);
    // Budget policy is a read-only EL0 page for the two resident services.
    extern char runtime_text[];
    code=(u64)runtime_text;
    for (unsigned i=0;i<2;i++) {
        leaf=tables+3*512*i+1024+((code>>12)&511);
        check(!*leaf,0x707);
        *leaf=code|0x7c3UL|(1UL<<11)|(1UL<<53);
    }
    // EL1 alone can mask and unmask the peripheral interrupts.
    check(!uart_l2[GIC>>21],0x705);
    uart_l2[GIC>>21]=GIC|0x0060000000000705UL;
    notices.distributor=GIC;
    notices.lines[K_ACTOR_LINE].id=NIC_IRQ;
    notices.lines[K_ACTOR_LINE].owner=STACK_SLOT(0)+1; // one-based driver slot
    notices.lines[K_ISSUER_LINE].id=UART_IRQ;
    for (unsigned k=0;k<K_LINES;k++) {
        unsigned id=notices.lines[k].id;
        wr32(GIC+0x84,REG32(GIC+0x84)|(1u<<(id-32)));
        wr8(GIC+0x400+id,0xc0); // below the virtual timer's priority
        wr64(GIC+0x6000+id*8,0);
    }
#if !defined(FANOUT) || defined(BLOCK_DEVICE)
    pci_prepare();
    protect_dma(1);
    check(dma_tables[0]==(u64)(dma_tables+512)+3 &&
          dma_tables[513]==(u64)(dma_tables+1024)+3,0x703);
    for (unsigned p=0;p<8;p++) {
        u64 pa=DMA_POOL+p*STRIDE;
        check(dma_tables[1024+p]==(pa|0x7ff),0x704);
        grant(actors[0],NIC_POOL+p*STRIDE,pa,0);
    }
    for (unsigned p=0;p<4;p++) grant(actors[0],NIC_BAR+p*STRIDE,BAR+p*STRIDE,MMIO);
#endif
    // No reply body or unused tail is published from an earlier owner.
    for (unsigned j=0;j<2*STRIDE/8;j++) ((u64 *)STATUS)[j]=0;
    grant(tables,LINK_STOP,STATUS+STRIDE,0);
    grant(actors[0],LINK_STOP,STATUS+STRIDE,READ_ONLY);
    grant(actors[0],LINK_UP,STATUS,0);
    grant(tables,LINK_UP,STATUS,READ_ONLY);
    // The common page builder maps the first six pages. Only the dispatcher
    // and launcher can see the extended interval records.
    _Static_assert(SCHEDULE_PAGES==39 && POLICY_PAGE+SCHEDULE_PAGES*STRIDE<=FILE_BASE &&
                   0x40416000UL+(SCHEDULE_PAGES-6)*STRIDE<=BANK_PA(0),
                   "schedule overlaps staging or recovery");
    for (unsigned i=6;i<SCHEDULE_PAGES;i++) {
        u64 pa=0x40416000UL+(i-6)*STRIDE;
        for (unsigned j=0;j<STRIDE/8;j++) ((u64 *)pa)[j]=0;
        grant(tables,POLICY_PAGE+i*STRIDE,pa,0);
        grant(tables+3*512,POLICY_PAGE+i*STRIDE,pa,0);
    }
#ifdef DISPLAY_GUEST
    // Only the issuer can save or replay the two original display ELFs.
    // This private scratch block is RW/NX and absent from all client roots.
    check(!tables[512+4],0x70b);
    tables[512+4]=DISPLAY_CACHE|(RW&~2UL);
#endif
#ifdef FANOUT
#ifdef EXTENDED_CLIENT
    // Two SQLite instances share code. Copy the ELF's initialized data
    // before either can run, then map private writable blocks at the same VA.
    for (unsigned j=0;j<0x200000/8;j++)
        ((u64 *)0x40c00000UL)[j]=((u64 *)0x40a00000UL)[j];
    for (unsigned i=1;i<=2;i++) {
        u64 *l2=actors[i]+512;
        check(!l2[4] && !l2[5],0x70a);
        l2[4]=0x40800000UL|((RW|READ_ONLY)&~(2UL|(1UL<<54)));
        l2[5]=(i==1 ? 0x40a00000UL : 0x40c00000UL)|(RW&~2UL);
    }
    // Device -> billed front end -> query engine. The other device
    // endpoint goes straight to the machine's private bookkeeper.
    const unsigned clients[]={3,2,1};
#else
    const unsigned clients[]={1,2};
#endif
    // Each client has its own pages at identical virtual addresses.
    // No client has device or DMA mappings.
    for (unsigned i=0;i<sizeof clients/sizeof *clients;i++) {
        unsigned port=i!=0,src=i==2 ? 3 : 0,dst=clients[i];
        notices.bell[STACK_SLOT(src)].peer[port]=STACK_SLOT(dst)+1;
        notices.bell[STACK_SLOT(dst)].peer[0]=STACK_SLOT(src)+1;
        u64 out=LINKS+2*i*STRIDE,in=out+STRIDE;
        for (unsigned j=0;j<2*STRIDE/8;j++) ((u64 *)out)[j]=0;
        grant(actors[src],port ? ABOVE_OUT : BELOW_OUT,out,0);
        grant(actors[src],port ? ABOVE_IN : BELOW_IN,in,READ_ONLY);
        grant(actors[dst],BELOW_IN,out,READ_ONLY);
        grant(actors[dst],BELOW_OUT,in,0);
#ifdef DISPLAY_GUEST
        // The trusted issuer clears the shared pages between occupants.
        // Neither client gains any new mapping.
        grant(tables,DISPLAY_LINKS+2*i*STRIDE,out,0);
        grant(tables,DISPLAY_LINKS+(2*i+1)*STRIDE,in,0);
#endif
        // Check the final leaf permissions before enabling translation.
        u64 *leaf=actors[dst]+1024;
        check(leaf[(BELOW_IN>>12)&511]==(out|RW|READ_ONLY) &&
              leaf[(BELOW_OUT>>12)&511]==(in|RW) &&
              !leaf[(ABOVE_IN>>12)&511] && !leaf[(ABOVE_OUT>>12)&511] &&
              !leaf[(LINK_UP>>12)&511] && !leaf[(LINK_STOP>>12)&511],0x708);
        for (unsigned p=NIC_POOL;p<LINK_UP;p+=STRIDE)
            check(!leaf[(p>>12)&511],0x709);
    }
#if defined(BLOCK_DEVICE) && !defined(EXTENDED_CLIENT)
    // Close the triangle with an independent client-to-service channel.
    // Only root 0 can submit DMA. Only root 1 writes the second input of 2.
    for (unsigned i=0;i<2;i++) {
        u64 pa=LINKS+(4+i)*STRIDE;
        for (unsigned j=0;j<STRIDE/8;j++) ((u64 *)pa)[j]=0;
        grant(actors[1+i],ABOVE_OUT,pa,0);
        grant(actors[2-i],ABOVE_IN,pa,READ_ONLY);
        notices.bell[STACK_SLOT(1+i)].peer[1]=STACK_SLOT(2-i)+1;
    }
#endif
#else
    for (unsigned i=0;i<MEMBERS-1;i++) {
        notices.bell[STACK_SLOT(i)].peer[1]=STACK_SLOT(i)+2;
        notices.bell[STACK_SLOT(i+1)].peer[0]=STACK_SLOT(i)+1;
        u64 up=LINKS+2*i*STRIDE,down=up+STRIDE;
        for (unsigned j=0;j<STRIDE/8;j++) {
            ((u64 *)up)[j]=0;
            ((u64 *)down)[j]=0;
        }
        grant(actors[i],ABOVE_OUT,up,0);
        grant(actors[i+1],BELOW_IN,up,READ_ONLY);
        grant(actors[i+1],BELOW_OUT,down,0);
        grant(actors[i],ABOVE_IN,down,READ_ONLY);
    }
#endif
#if !defined(FANOUT) || defined(BLOCK_DEVICE)
    barrier();
    wr16(PCI+4,0x006);  // INTx, memory and bus mastering enabled
#endif
    barrier();
}
