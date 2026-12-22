// Ethernet peer outside the guest. No TAP, LAN, raw sockets or host IP stack.
#include <arpa/inet.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>
#include <time.h>
typedef uint8_t byte;
static int wire;
static pid_t child;
static void cleanup(void) {
    if (child>0) { kill(child,SIGKILL); waitpid(child,NULL,0); }
}
static void check(int ok,const char *what) {
    if (!ok) { fprintf(stderr,"peer failed at %s\n",what); exit(1); }
}
static void transfer(int fd,void *buf,size_t n,int output) {
    byte *p=buf;
    while (n) {
        struct pollfd event={fd,output?POLLOUT:POLLIN,0};
        int r=poll(&event,1,4000);
        if (r<0 && errno==EINTR) continue;
        check(r>0,fd==wire?"Ethernet timeout":"UART timeout");
        ssize_t k=output?write(fd,p,n):read(fd,p,n);
        if (k<0 && errno==EINTR) continue;
        check(k>0,fd==wire?"Ethernet closed":"UART closed");
        p+=k;
        n-=(size_t)k;
    }
}
static void send_frame(byte *p,unsigned n) {
    uint32_t size=htonl(n);
    transfer(wire,&size,4,1);
    transfer(wire,p,n,1);
}
static unsigned receive(byte *p) {
    uint32_t size;
    transfer(wire,&size,4,0);
    size=ntohl(size);
    check(size>=42 && size<=1514,"frame size");
    transfer(wire,p,size,0);
    return size;
}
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
static void check_link(const byte *p) {
    check(!memcmp(p,host,6) && !memcmp(p+6,guest,6),"MAC addresses");
}
static void arp_test(int negative) {
    byte p[1514]={0},r[1514];
    memset(p,255,6); memcpy(p+6,host,6);
    set16(p+12,0x806); set16(p+14,1); set16(p+16,0x800); set16(p+18,0x604);
    set16(p+20,1); memcpy(p+22,host,6); memcpy(p+28,src,4); memcpy(p+38,dst,4);
    send_frame(p,60);
    if (negative) return;
    receive(r);
    check_link(r);
    check(get16(r+12)==0x806 && get16(r+20)==2 && !memcmp(r+22,guest,6)
        && !memcmp(r+28,dst,4) && !memcmp(r+32,host,6) && !memcmp(r+38,src,4),"ARP");
    puts("ARP 192.0.2.2 is at 52:54:00:ca:de:01");
}

static void ping_test(int negative,int tamper,int serial) {
    arp_test(negative);
    if (negative) return;
    byte p[1514],r[1514];
    for (unsigned seq=1;seq<=(tamper ? 1u : 12u);seq++) {
        unsigned payload=seq==12?1472:37+seq, len=28+payload;
        memset(p,0,sizeof p);
        memcpy(p,guest,6); memcpy(p+6,host,6); set16(p+12,0x800);
        p[14]=0x45; set16(p+16,len); set16(p+18,seq);
        p[22]=50; p[23]=1; memcpy(p+26,src,4); memcpy(p+30,dst,4);
        set16(p+24,checksum(p+14,20));
        p[34]=8; set16(p+38,0xcade); set16(p+40,seq);
        for (unsigned i=0;i<payload;i++) p[42+i]=(i*37+seq)&255;
        set16(p+36,checksum(p+34,payload+8));
        if (!tamper && seq==1) { p[36]^=1; send_frame(p,len+14); p[36]^=1; }
        if (seq==2) { p[24]^=1; send_frame(p,len+14); p[24]^=1; }
        if (seq==3) send_frame(p,36);
        send_frame(p,len+14);
        if (tamper) {
            char signal[19]={0};
            transfer(serial,signal,18,0);
            printf("UART %s",signal);
            check(!strcmp(signal,"U0000000000000bad\n"),"after validation");
            // A different frame arrives while the IP actor is paused.
            p[42]^=0xff;
            send_frame(p,len+14);
            p[42]^=0xff;
        }
        unsigned got=receive(r);
        check_link(r);
        check(got==len+14 && get16(r+12)==0x800 && r[14]==0x45 && get16(r+16)==len
              && r[23]==1 && !memcmp(r+26,dst,4) && !memcmp(r+30,src,4)
              && !checksum(r+14,20),"IPv4");
        check(!get16(r+34) && !checksum(r+34,len-20) && !memcmp(r+38,p+38,payload+4),"echo");
        printf("%u bytes from 192.0.2.2  icmp_seq=%u  ttl=%u\n",len-20,seq,r[22]);
    }
}
#include "stack-peer.inc"
int main(int argc,char **argv) {
    int request=argc==5 && !strcmp(argv[2],"udp") &&
        (!strcmp(argv[3],"7000") || !strcmp(argv[3],"7001")) && strlen(argv[4])<=1472;
    int bench=argc==5 && !strcmp(argv[2],"bench") &&
        (!strcmp(argv[3],"ipi") || !strcmp(argv[3],"ipi500") ||
         !strcmp(argv[3],"500") || !strcmp(argv[3],"50")) &&
        (!strcmp(argv[4],"small") || !strcmp(argv[4],"large") ||
         !strcmp(argv[4],"idle") || !strcmp(argv[4],"spaced"));
    int suite=argc==3 && (!strcmp(argv[2],"fence") || !strcmp(argv[2],"echo") ||
        !strcmp(argv[2],"yield") || !strcmp(argv[2],"unbound") ||
        !strcmp(argv[2],"tamper") || !strcmp(argv[2],"stack") || !strcmp(argv[2],"sleep"));
    check((request || suite || bench) && (!strcmp(argv[1],"hvf") || !strcmp(argv[1],"tcg")),
          "use hvf|tcg stack|sleep, udp 7000|7001 MESSAGE (max 1472 bytes), "
          "or bench ipi|ipi500|500|50 small|large|idle|spaced");
    int negative=!strcmp(argv[2],"fence"), unbound=!strcmp(argv[2],"unbound");
    int tamper=!strcmp(argv[2],"tamper");
    int yielding=!strcmp(argv[2],"yield");
    int sleeping=!strcmp(argv[2],"sleep");
    int stack=request || bench || sleeping || !strcmp(argv[2],"stack");
    int link[2], uart[2];
    check(socketpair(AF_UNIX,SOCK_STREAM,0,link)==0,"private Ethernet");
    check((stack ? socketpair(AF_UNIX,SOCK_STREAM,0,uart) : pipe(uart))==0,"UART");
    signal(SIGPIPE,SIG_IGN);
    setvbuf(stdout,NULL,_IONBF,0);
    child=fork();
    check(child>=0,"fork");
    if (!child) {
        close(link[0]); close(uart[0]);
        if (stack) check(dup2(uart[1],0)==0,"stdin");
        check(dup2(uart[1],1)==1,"stdout"); close(uart[1]);
        char net[80],image[80];
        snprintf(net,sizeof net,"socket,id=link,fd=%d",link[1]);
        snprintf(image,sizeof image,"build/net/%s.img",stack?"stack":unbound?"echo":argv[2]);
        execlp("qemu-system-aarch64","qemu-system-aarch64",
            "-machine","virt,gic-version=3,highmem=off,iommu=smmuv3",
            "-smp",stack?"4":"1","-cpu",
            !strcmp(argv[1],"hvf")?"host":"cortex-a53","-accel",argv[1],
            "-m","1G","-nodefaults","-display","none","-no-reboot",
            "-netdev",net,"-device",unbound ?
            "virtio-net-pci,addr=1.0,netdev=link,mac=52:54:00:ca:de:01,iommu_platform=off,disable-legacy=on,vectors=0" :
            "virtio-net-pci,addr=1.0,netdev=link,mac=52:54:00:ca:de:01,iommu_platform=on,disable-legacy=on,vectors=0",
            "-serial","stdio","-kernel",image,(char *)0);
        _exit(127);
    }
    atexit(cleanup);
    close(link[1]); close(uart[1]); wire=link[0];
    if (stack) {
        unsigned period=0;
        if (bench && strcmp(argv[3],"ipi"))
            period=!strcmp(argv[3],"ipi500") ? IPI_TIMED : atoi(argv[3]);
        stack_session(uart[0],request ? argv[4] : NULL,request ? atoi(argv[3]) : 0,sleeping,
                      bench ? argv[4] : NULL,period);
        int status;
        check(waitpid(child,&status,0)==child,"stack waitpid");
        child=0;
        check(WIFEXITED(status) && !WEXITSTATUS(status),"stack exit");
        puts(sleeping ? "PASS sleeping actors, IRQ wake and two sponsor accounts" :
             request ? "PASS native UDP exchange" : "PASS four EL0 actors, ARP, ICMP, UDP, application and per-actor grants");
        return 0;
    }
    uint64_t report[256]={0};
    unsigned ready=0;
    for (;;) {
        char line[19]={0};
        transfer(uart[0],line,18,0);
        unsigned tag=(unsigned char)line[0];
        uint64_t n=strtoull(line+1,NULL,16);
        printf("UART %s",line);
        if (unbound && tag=='E' && n==8) { report[tag]=n; break; }
        check(line[17]=='\n' && tag!='E',"guest");
        report[tag]=n;
        if (tag=='U' && n==0xcade) { ready++; ping_test(negative,tamper,uart[0]); }
        if (tag=='Z') break;
    }
    int status;
    check(waitpid(child,&status,0)==child,"waitpid");
    child=0;
    check(WIFEXITED(status) && WEXITSTATUS(status)==0,"QEMU");
    if (unbound) {
        check(!ready && report['E']==8,"unsafe transport refused");
        puts("PASS refused endpoint without ACCESS_PLATFORM");
        return 0;
    }
    check(ready==1,"driver startup");
    check(report['D']==8 && report['P']==5 && report['G']==1,"capabilities");
    if (negative) check(report['S']==0x800000010ULL && report['A']==0x4008f000,"SMMU fault");
    else if (tamper) {
        check(report['I'] && report['U']==(2ULL<<32|2) &&
              report['S']==0x800000010ULL && report['A']==0x202000 &&
              report['L']==2 && report['C']==6 && report['T']==4 &&
              report['B']==1 && report['R']==5,"exclusive access");
    } else {
        check(report['I']>0 && !report['S'] && report['U']==(16ULL<<32|13),"queues");
        // Each voluntary yield adds two dispatches and no page transfers.
        check(report['L']==16 && report['C']==(yielding?56:32) && report['T']==32 &&
              !report['B'] && report['R']==20,"loans");
    }
    puts(negative?"PASS blocked DMA and guard intact":
         tamper?"PASS post-validation CPU and DMA writes blocked, original echo intact":
         yielding?"PASS 12/12 echoes and 3 drops, 16 in-place loans, 12 yields":
         "PASS 12/12 echoes and 3 drops, 16 in-place loans");
    return 0;
}
