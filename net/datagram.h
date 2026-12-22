#pragma once
// Host-side Ethernet framing shared by the private peer and REPL worker.
static unsigned get16(const byte *p) { return p[0]*256u+p[1]; }
static void set16(byte *p,unsigned n) { p[0]=n/256; p[1]=n%256; }
static unsigned checksum(const byte *p,unsigned n) {
    uint32_t total=0;
    for (unsigned i=0;i<n;i++) {
        total+=p[i]<<((i&1)?0:8);
        if (total>65535) total-=65535;
    }
    return 65535-total;
}
static const byte guest[]={0x52,0x54,0,0xca,0xde,1};
static const byte host[]={2,0,0,0,0,1};
static const byte src[]={192,0,2,1}, dst[]={192,0,2,2};
static unsigned udp_checksum(const byte *frame,unsigned n) {
    byte pseudo[1492];
    memcpy(pseudo,frame+26,8);
    pseudo[8]=0; pseudo[9]=17;
    set16(pseudo+10,n);
    memcpy(pseudo+12,frame+34,n);
    return checksum(pseudo,12+n);
}

static void begin_datagram(byte *p,unsigned seq,unsigned len) {
    unsigned n=8+len;
    memset(p,0,1514);
    memcpy(p,guest,6); memcpy(p+6,host,6);
    set16(p+12,0x800); p[14]=0x45; set16(p+16,20+n);
    set16(p+18,seq); p[22]=55; p[23]=17;
    memcpy(p+26,src,4); memcpy(p+30,dst,4);
    set16(p+24,checksum(p+14,20));
    set16(p+34,40000+seq); set16(p+36,7000+seq%2);
    set16(p+38,n);
}
