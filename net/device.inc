// Fixed virt PCI function and SMMU boot sequence shared by both boards.
// Runs at EL1 with stage 1 off and the device unable to DMA until bound.
extern void build_dma(u64 *,u64);
static void pci_prepare(void) {
#ifdef BLOCK_DEVICE
    check(REG32(PCI)==0x10421af4,1);
#else
    check(REG32(PCI)==0x10411af4,1);
#endif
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

static void protect_dma(u64 board) {
    check((REG32(SMMU)&1) && !REG32(SMMU+0x24),5);
    for (unsigned i=0;i<512;i++) {
        streams[i]=0;
        events[i]=0;
    }
    build_dma(dma_tables,board);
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
    wr64(SMMU+0x90,(u64)commands | 5);
    wr32(SMMU+0x20,13);             // SMMUEN | EVENTQEN | CMDQEN
    barrier();
    check(REG32(SMMU+0x24)==13,6);
}
