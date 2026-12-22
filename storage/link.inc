// The live worker owns one private Ethernet socket alongside the UART.
// No host interface, forwarding rule or externally reachable listener.
#include <arpa/inet.h>
typedef uint8_t byte;
#include "../net/datagram.h"
static int wire=-1;
static word packets;
static const char *actor_names[]={"nic","ipv4","udp","application"};
static struct { word size; char elf[FILE_LIMIT]; } images[MEMBERS];
static NetworkReport net;

static int start_network(int hvf) {
    int link[2],yes=1;
    if (socketpair(AF_UNIX,SOCK_STREAM,0,link)) return errno;
    if (fcntl(link[0],F_SETFD,FD_CLOEXEC) ||
        setsockopt(link[0],SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof yes)) die("private Ethernet socket");
    char net[64];
    snprintf(net,sizeof net,"socket,id=link,fd=%d",link[1]);
    char *args[]={"qemu-system-aarch64","-machine","virt,gic-version=3,highmem=off,iommu=smmuv3",
        "-smp","4","-m","1G","-nodefaults","-display","none","-no-reboot",
        "-serial","stdio","-cpu",hvf?"host":"cortex-a53","-accel",hvf?"hvf":"tcg",
        "-netdev",net,"-device","virtio-net-pci,addr=1.0,netdev=link,mac=52:54:00:ca:de:01,"
        "iommu_platform=on,disable-legacy=on,vectors=0","-kernel","build/native/guest.img",NULL};
    int err=start_child(args,0,&guest_pid,&guest_fd);
    close(link[1]);
    if (err) close(link[0]);
    else wire=link[0];
    return err;
}

static void start_actors(void) {
    const char *names[]={"nic","ipv4","udp","service"};
    word hello[3],option=REPL_STACK,ack;
    if (!transfer(guest_fd,hello,sizeof hello,0) || hello[0]!=STACK_HELLO ||
        hello[1]!=4 || !hello[2] || !transfer(guest_fd,&option,sizeof option,1))
        die("expected four-CPU network bootstrap");
    for (unsigned i=0;i<MEMBERS;i++) {
        char path[128];
        snprintf(path,sizeof path,"build/net/stack/%s.elf",names[i]);
        FILE *f=fopen(path,"rb");
        if (!f) die("missing network actor, run ./native/build.sh");
        word size=images[i].size=fread(images[i].elf,1,FILE_LIMIT,f);
        if (!size || fgetc(f)!=EOF || ferror(f)) die("bad network actor");
        fclose(f);
        if (!transfer(guest_fd,&size,8,1) || !send_image(images[i].elf,size) ||
            !transfer(guest_fd,&ack,8,0) || ack!=i+1) die("network actor load failed");
    }
    if (!transfer(guest_fd,&ack,8,0) || ack!=STACK_READY) die("network startup failed");
}

#include "network.inc"

// Only these bytes travel over Ethernet. Validate the envelope and return
// exactly the application payload received, including any embedded zeros.
static int datagram(word hz,int resume,unsigned port,unsigned len) {
    if ((port!=7000 && port!=7001) || len>1472) die("bad UDP request");
    byte p[1514],r[1514];
    static unsigned previous_port,previous_len;
    if (resume) {
        if (!net.pending) {
            word empty=NO_PACKET;
            return io(0,&empty,sizeof empty,1);
        }
        port=previous_port;
        len=previous_len;
    }
    unsigned seq=100+2*(packets%10000)+(port-7000),size=len+42<60 ? 60 : len+42;
    uint32_t n=htonl(size);
    if (!resume) {
        begin_datagram(p,seq,len);
        if (!io(0,p+42,len,0)) return 0;
        if (net.pending || blocked_actor()<MEMBERS) return blocked_reply();
        previous_port=port;
        previous_len=len;
        unsigned sum=udp_checksum(p,len+8);
        set16(p+40,sum ? sum : 65535);
        if (!transfer(wire,&n,4,1) || !transfer(wire,p,size,1)) die("network send failed");
        net.pending=1;
        sample_network(hz,0,0);
    }
    if (net.sample.frames==packets) return blocked_reply();
    if (!transfer(wire,&n,4,0) ||
        ntohl(n)!=size || !transfer(wire,r,size,0)) die("network actor did not reply");
    if (memcmp(r,host,6) || memcmp(r+6,guest,6) || get16(r+12)!=0x800 || r[14]!=0x45 ||
        get16(r+16)!=28+len || r[23]!=17 || checksum(r+14,20) ||
        memcmp(r+26,dst,4) || memcmp(r+30,src,4) || get16(r+34)!=port ||
        get16(r+36)!=40000+seq || get16(r+38)!=len+8 || !get16(r+40) || udp_checksum(r,len+8))
        die("invalid guest datagram");
    packets++;
    net.pending=0;
    word count=len;
    return io(0,&count,sizeof count,1) && io(0,r+42,len,1);
}

static void finish_actors(word hz) {
    word stop[5]={0},seen=0;
    word returned[MEMBERS]={0};
    if (!transfer(guest_fd,stop,sizeof stop,1)) die("cannot stop network actors");
    for (unsigned k=0;k<MEMBERS;k++) {
        word r[CLERK_WORDS];
        if (!transfer(guest_fd,r,sizeof r,0) || !r[0] || r[0]>MEMBERS)
            die("missing network receipt");
        unsigned i=r[0]-1;
        word left=net.sample.left[i];
        if (seen&(1UL<<i) || r[1] || r[5]>left ||
            (left && r[7]!=ACTOR_ID(STACK_SLOT(i))) ||
            r[4]!=net.grants[i].ticks-r[5])
            die("invalid network receipt");
        returned[i]=r[5];
        seen|=1UL<<i;
    }
    // All frames have retired. Return every unused allowance atomically.
    exec("BEGIN IMMEDIATE");
    for (unsigned i=0;i<MEMBERS;i++)
        if (net.sample.left[i]) settle_network(i,returned[i],hz);
    exec("COMMIT");
    int status;
    if (waitpid(guest_pid,&status,0)!=guest_pid || !WIFEXITED(status) || WEXITSTATUS(status))
        die("network guest exit");
    close(wire);
    close(guest_fd);
    guest_pid=0;
}
