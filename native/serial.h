#pragma once
// Transport and one-shot boot programs use the same serial ELF staging ABI.
static volatile unsigned *const uart=(volatile unsigned *)SERIAL_PAGE;
static void send_words(const word *data,word count) {
    const unsigned char *p=(const unsigned char *)data;
    for (word i=0;i<count*8;i++) {
        while (uart[6]&32) {}
        uart[0]=p[i];
    }
}
static void receive(void *data,word count) {
    unsigned char *p=data;
    for (word i=0;i<count;i++) {
        while (uart[6]&16) {}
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
