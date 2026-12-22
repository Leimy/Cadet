#pragma once
// Transport and one-shot boot programs use the same serial ELF staging ABI.
static volatile unsigned *const uart=(volatile unsigned *)SERIAL_PAGE;
#ifdef KEEL_NOTIFICATIONS
// QEMU virt PL011. The issuer is the sole owner of this mapping.
// Drain an incoming frame in FIFO bursts. Enable the receive timeout
// alongside RX for short tails and one-byte commands.
enum { RX_IRQ=16, TX_IRQ=32, RX_TIMEOUT=64 };
// HVF requires single-register MMIO stores without base writeback.
static void uart_write(unsigned index,unsigned value) {
    asm volatile("str %w0,[%1]" :: "r"(value),"r"(uart+index) : "memory");
}
static inline void serial_start(void) {
    uart_write(14,0);      // IMSC
    uart_write(13,0);       // lowest FIFO trigger
    uart_write(11,0x70);   // LCR_H, eight data bits
    uart_write(12,0x301);  // CR, UART + RX + TX
    asm volatile("dsb sy" ::: "memory");
}
static word serial_count(void) {
    return invoke(K_INTERRUPTS,K_IRQS,K_ISSUER_LINE);
}
static void serial_arm(unsigned source) {
    uart_write(14,source==RX_IRQ ? source|RX_TIMEOUT : source);
    asm volatile("dsb sy" ::: "memory");
    invoke(K_REARM,0,0);
}
static void serial_wait(unsigned source) {
    unsigned saved=uart[14];
    word seen=serial_count();
    serial_arm(source);
    // Other completions can revisit this frame. Only a device event
    // warrants another status check. The level covers enable races.
    do invoke(K_YIELD,0,0); while (serial_count()==seen);
    uart_write(14,saved);
    asm volatile("dsb sy" ::: "memory");
}
#endif
static void send_words(const word *data,word count) {
    const unsigned char *p=(const unsigned char *)data;
    for (word i=0;i<count*8;i++) {
#ifdef KEEL_NOTIFICATIONS
        while (uart[6]&32) serial_wait(TX_IRQ);
#else
        while (uart[6]&32) {}
#endif
        uart[0]=p[i];
    }
}
static void receive(void *data,word count) {
    unsigned char *p=data;
    for (word i=0;i<count;i++) {
#ifdef KEEL_NOTIFICATIONS
        while (uart[6]&16) serial_wait(RX_IRQ);
#else
        while (uart[6]&16) {}
#endif
        p[i]=uart[0];
    }
}

// Sparse ELF files have large zero-filled alignment gaps. Each zero on
// the wire is followed by an unsigned run length. Decode only into staging.
static void receive_image(word size) {
    unsigned char *file=(unsigned char *)FILE_BASE;
    for (word pos=0;pos<size;) {
        unsigned char byte,count=1;
        receive(&byte,1);
        if (!byte) receive(&count,1);
        if (!count || count>size-pos) __builtin_trap();
        while (count--) file[pos++]=byte;
    }
}

static word post(const word *msg,word kind,word slot) {
    register word x0 asm("x0")=msg[0],x1 asm("x1")=msg[1],x2 asm("x2")=msg[2];
    register word x3 asm("x3")=msg[3],x4 asm("x4")=msg[4],x5 asm("x5")=kind;
    register word x6 asm("x6")=slot;
    register word x8 asm("x8")=K_POST;
    asm volatile("svc #0" : "+r"(x0) : "r"(x1),"r"(x2),"r"(x3),"r"(x4),"r"(x5),"r"(x6),"r"(x8) : "memory");
    return x0;
}
