// Fixed single-core QEMU virt machine. EL1 owns PCI config, GIC and SMMU.
// No packet parsing, queue addresses or VirtIO feature negotiation here.
#include "net.h"
#define PCI 0x3f008000UL           // ECAM 00:01.0, stream ID 8
#define SMMU 0x09050000UL
#define GIC 0x08000000UL
#define UART 0x09000000UL
#define SPI 36
#define IRQ_BIT (1u<<(SPI-32))
#define RAM 0x40080000UL
#define XN (3UL<<53)
#define USER (1UL<<6)
#define RO (1UL<<7)
#define NORMAL 0x703UL
#define DEVICE 0x707UL
#define MARK 0xa5a5a5a55a5a5a5aUL
extern u64 cpu_tables[5][512], streams[512], dma_tables[1536];
extern volatile u64 events[512], sentinel[512];
extern void build_dma(u64 *);
extern u64 bind_grant(u64 state,u64 device,u64 pool_slot,u64 irq,u64 epoch);
extern u64 irq_grant(u64 state,u64 slot,u64 epoch);
extern u64 release_grant(u64 state,u64 device,u64 epoch);
static u64 state, irqs, denied, probes, notified;

static void out(char c) {
    while (REG32(UART+24)&32) {}
    wr32(UART,c);
}
static void logword(char tag,u64 x) {
    out(tag);
    for (int i=60;i>=0;i-=4) {
        unsigned d=(x>>i)&15;
        out(d<10?'0'+d:'a'+d-10);
    }
    out('\n');
}
static _Noreturn void stop(u64 error) {
    logword(error?'E':'Z',error);
    barrier();
    __asm__ volatile("mov x0, #8\nmovk x0,#0x8400,lsl #16\nhvc #0" ::: "x0","memory");
    for (;;) {}
}
static void check(int condition, u64 code) { if (!condition) stop(code); }

static void pci_prepare(void) {
    check(REG32(PCI)==0x10411af4,1);
    wr16(PCI+4,0);               // bus mastering off while binding
    // Require the modern QEMU BAR4 layout, four separate 4 KiB windows.
    unsigned caps=0, ptr=REG8(PCI+0x34);
    for (int i=0;ptr && i<32;i++) {
        check(ptr>=0x40 && !(ptr&3),2);
        u64 p=PCI+ptr;
        if (REG8(p)==9) {
            unsigned kind=REG8(p+3);
            if (kind>=1 && kind<=4) {
                unsigned page=kind==1?0:kind==2?3:kind==3?1:2;
                check(REG8(p+4)==4 && REG32(p+8)==4096*page,0x100+kind);
                if (kind==2) check(REG32(p+16)==4,3);
                caps|=1u<<kind;
            }
        }
        ptr=REG8(p+1);
    }
    check(caps==30,4);
    wr32(PCI+0x20,BAR);
    wr32(PCI+0x24,0);
    wr16(PCI+4,2);
    // Platform provisioning check while bus mastering is still disabled.
    // Do not hand out an endpoint which cannot use translated addresses.
    wr32(BAR,1);
    check(REG32(BAR+4)&2,8);
    wr32(BAR,0);
}

static void protect_dma(void) {
    logword('H',REG32(SMMU));
    check((REG32(SMMU)&1) && !REG32(SMMU+0x24),5);
    for (unsigned i=0;i<512;i++) {
        streams[i]=0;
        events[i]=0;
        sentinel[i]=MARK;
    }
    build_dma(dma_tables);
    // Linear table, 64 streams. Only PCI RID 8 has a valid STE.
    // Stage 2, AArch64 4 KiB granule, level 1 start, 39 input bits,
    // 40 output bits, WBWA inner-shareable walks, VMID 1, record faults.
    u64 *ste=&streams[8*8];
    ste[2]=1 | (0x23559UL<<32) | (1UL<<51) | (1UL<<58);
    ste[3]=(u64)dma_tables;
    ste[0]=1 | (6<<1);
    barrier();
    wr32(SMMU+0x44,(1u<<31)|(1u<<20)); // GBPA.UPDATE | ABORT
    wr64(SMMU+0x80,(u64)streams);
    wr32(SMMU+0x88,6);
    wr64(SMMU+0xa0,(u64)events | 5);
    wr32(SMMU+0x20,5);              // SMMUEN | EVENTQEN
    barrier();
    check(REG32(SMMU+0x24)==5,6);
}

void prepare(void) {
    logword('K',1);
    pci_prepare();
    protect_dma();
    // INTx level interrupt to affinity 0, initially disabled.
    wr32(GIC+0x84,REG32(GIC+0x84)|IRQ_BIT);
    wr8(GIC+0x400+SPI,0x80);
    wr64(GIC+0x6000+SPI*8,0);
    for (int i=0;i<5;i++)
        for (int j=0;j<512;j++) cpu_tables[i][j]=0;
    u64 (*t)[512]=cpu_tables;
    t[0][0]=(u64)t[1]|3;
    t[0][1]=(u64)t[2]|3;
    t[2][0]=(u64)t[3]|3;
    t[1][BAR>>21]=(u64)t[4]|3;
    for (unsigned i=0;i<512;i++)
        if (i==GIC>>21 || i==UART>>21 || i==PCI>>21)
            t[1][i]=(i*0x200000UL) | XN | 0x705;
    for (unsigned i=0;i<26;i++) {
        if (i==18 || i==19) continue;
        u64 flags= i<4 ? RO | (1UL<<54) :
                   i<18 ? XN :
                   i<24 ? USER | RO | (1UL<<53) : USER | XN;
        t[3][128+i]=(RAM+i*4096) | NORMAL | flags;
    }
    barrier();
}

static void maps(int on) {
    for (unsigned i=0;i<4;i++)
        cpu_tables[4][i]=on ? (BAR+i*4096)|DEVICE|USER|XN : 0;
    for (unsigned i=0;i<8;i++)
        cpu_tables[3][128+26+i]=on ? (u64)&pool[i*4096]|NORMAL|USER|XN : 0;
    __asm__ volatile("dsb ishst\ntlbi vmalle1\ndsb ish\nisb" ::: "memory");
}

void interrupt(void) {
    u64 id;
    __asm__ volatile("mrs %0,icc_iar1_el1":"=r"(id));
    if (id==1023) return;
    check(id==SPI && state==1,0x200+id);
    wr32(GIC+0x184,IRQ_BIT);
    barrier();
    ++irqs;
    __asm__ volatile("msr icc_eoir1_el1,%0\nisb" :: "r"(id) : "memory");
}
static int intact(void) {
    barrier();
    for (unsigned i=0;i<512;i++) if (sentinel[i]!=MARK) return 0;
    return 1;
}
void trap(u64 esr,u64 far,u64 *r) {
    if ((esr>>26)==0x24) {
        // Only skip the expected read probes in the test program.
        u64 pc;
        __asm__ volatile("mrs %0, elr_el1":"=r"(pc));
        static const u64 expected[]={BAR,(u64)pool,PROTECTED,BAR,(u64)pool};
        check(probes<5 && !(esr&64) && far==expected[probes] &&
              state==(probes<2 ? 0 : probes==2 ? 1 : 2),0x300);
        __asm__ volatile("msr elr_el1,%0" :: "r"(pc+4));
        probes++;
        return;
    }
    if (esr!=0x56000000) { logword('F',far); stop(esr); }
    u64 a=r[0],b=r[1],c=r[2],d=r[3];
    r[0]=0;
    switch (r[8]) {
    case BIND:
        if (!bind_grant(state,a,b,c,d)) { denied++; break; }
        maps(1);
        state=1;
        wr16(PCI+4,6);
        wr32(GIC+0x104,IRQ_BIT);
        barrier();
        r[0]=1;
        break;
    case NOTIFY:
        if (!irq_grant(state,a,b)) { denied++; break; }
        // Read until an interrupt has been delivered, then use c=1
        // to rearm after EL0 has acknowledged the PCI ISR register.
        r[0]=irqs;
        if (c && irqs!=notified) {
            notified=irqs;
            wr32(GIC+0x104,IRQ_BIT);
            barrier();
        }
        break;
    case REVOKE:
        if (!release_grant(state,a,b)) { denied++; break; }
        wr32(GIC+0x184,IRQ_BIT);
        wr16(PCI+4,0);
        barrier();
        check(!(REG16(PCI+4)&6),7);
        maps(0);
        state=2;
        r[0]=1;
        break;
    case LOG: logword('U',a); break;
    case FAULT:
        barrier();
        r[0]=events[0];
        break;
    case FINISH:
        logword('I',irqs);
        logword('D',denied);
        logword('P',probes);
        logword('S',events[0]);
        logword('W',events[1]);
        logword('A',events[2]);
        logword('G',intact());
        check(state==2 && probes==5 && denied==8 && intact(),0x400);
        if (a) check((events[0]&255)==0x10 && (events[0]>>32)==8 &&
                     (events[1]&((1UL<<39)|(1UL<<35)))==(1UL<<39) &&
                     events[2]==PROTECTED,0x401);
        else check(!events[0] && irqs && notified,0x402);
        stop(0);
    default: stop(0x500+a);
    }
}
