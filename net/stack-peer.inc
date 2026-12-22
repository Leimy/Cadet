// Independent Ethernet peer for the four-CPU image. Only the host knows
// test counts. The guest runs until the host closes the service over UART.
#include "stack.h"
#define KEEL_NOTIFICATIONS
#include "../native/route.h"

#ifdef __APPLE__
#include <libproc.h>
#include <sys/resource.h>
#include <mach/mach_time.h>
// Measure only the QEMU child during the quiet interval. Darwin reports
// task CPU in Mach absolute time units, including all its vCPU threads.
static uint64_t qemu_cpu_ns(void) {
    struct rusage_info_v0 usage;
    mach_timebase_info_data_t scale;
    check(!mach_timebase_info(&scale),"Mach timebase");
    check(!proc_pid_rusage(child,RUSAGE_INFO_V0,(rusage_info_t *)&usage),"QEMU CPU time");
    return (usage.ri_user_time+usage.ri_system_time)*scale.numer/scale.denom;
}
#endif

static uint64_t serial_word(int fd) {
    uint64_t value;
    transfer(fd,&value,sizeof value,0);
    return value;
}

static void load_actor(int fd,unsigned index,const char *name) {
    char path[128];
    snprintf(path,sizeof path,"build/net/stack/%s.elf",name);
    FILE *file=fopen(path,"rb");
    check(file!=NULL,"actor ELF");
    byte image[65536],encoded[131072];
    uint64_t size=fread(image,1,sizeof image,file);
    check(size>0 && fgetc(file)==EOF && !ferror(file),"ELF length");
    fclose(file);
    unsigned n=0;
    for (unsigned i=0;i<size;) {
        encoded[n++]=image[i++];
        if (!image[i-1]) {
            unsigned count=1;
            while (i<size && !image[i] && count<255) { count++; i++; }
            encoded[n++]=count;
        }
    }
    transfer(fd,&size,8,1);
    transfer(fd,encoded,n,1);
    check(serial_word(fd)==index+1,"load acknowledgement");
}

static unsigned udp_checksum(const byte *frame,unsigned n) {
    byte pseudo[1492];
    memcpy(pseudo,frame+26,8);
    pseudo[8]=0; pseudo[9]=17;
    set16(pseudo+10,n);
    memcpy(pseudo+12,frame+34,n);
    return checksum(pseudo,12+n);
}

static unsigned make_datagram(byte *p,unsigned seq,unsigned len) {
    unsigned n=8+len;
    memset(p,0,1514);
    memcpy(p,guest,6); memcpy(p+6,host,6);
    set16(p+12,0x800); p[14]=0x45; set16(p+16,20+n);
    set16(p+18,seq); p[22]=55; p[23]=17;
    memcpy(p+26,src,4); memcpy(p+30,dst,4);
    set16(p+24,checksum(p+14,20));
    set16(p+34,40000+seq); set16(p+36,7000+seq%2);
    set16(p+38,n);
    for (unsigned k=0;k<len;k++) p[42+k]=(k*31+seq*17+97)&255;
    // Exercise both meanings of zero in the IPv4 UDP checksum field.
    if (seq==2) {
        check(len==2,"checksum sample");
        set16(p+42,0);
        set16(p+42,udp_checksum(p,n));
        check(!udp_checksum(p,n),"computed zero");
    }
    unsigned sum=udp_checksum(p,n);
    if (seq!=1) set16(p+40,sum?sum:65535);
    // Nonzero Ethernet padding must stay out of application data.
    if (34+n<60) memset(p+34+n,0xa5,60-34-n);
    return 34+n<60 ? 60 : 34+n;
}

static uint64_t host_ns(void) {
    struct timespec t;
    check(!clock_gettime(CLOCK_MONOTONIC,&t),"monotonic clock");
    return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;
}

static uint64_t verify_datagram(unsigned seq,unsigned len,const char *text) {
    byte p[1514],r[1514];
    unsigned sent=make_datagram(p,seq,len);
    if (text) {
        memcpy(p+42,text,len);
        set16(p+40,0);
        unsigned sum=udp_checksum(p,8+len);
        set16(p+40,sum?sum:65535);
        send_frame(p,sent);
    }
    unsigned got=receive(r);
    uint64_t arrived=host_ns();
    check_link(r);
    check(got==sent && get16(r+12)==0x800 && r[14]==0x45 && r[23]==17 &&
          r[22]==64 && !checksum(r+14,20) && get16(r+16)==28+len &&
          !memcmp(r+26,dst,4) && !memcmp(r+30,src,4),"UDP IPv4 envelope");
    check(get16(r+34)==7000+seq%2 && get16(r+36)==40000+seq &&
          get16(r+38)==8+len && get16(r+40) && !udp_checksum(r,8+len),"UDP reply header");
    if (seq==2) check(get16(r+40)==65535,"encoded checksum zero");
    for (unsigned i=0;i<len;i++) {
        unsigned want=p[42+i];
        if (seq%2 && want>='a' && want<='z') want-=32;
        check(r[42+i]==want,"application result");
    }
    for (unsigned i=42+len;i<got;i++) check(!r[i],"Ethernet padding");
    if (text) printf("UDP 192.0.2.2:%u replied (%u bytes) %.*s\n",get16(r+34),len,(int)len,r+42);
    return arrived;
}

enum { GOOD_UDP=18, BAD_UDP=4, BAD_IP=2 };
static void udp_test(void) {
    byte p[1514];
    // Follow each drop with a valid pair. An unexpected response cannot
    // be mistaken for either reply because the source ports differ.
    for (unsigned seq=0;seq<GOOD_UDP;seq+=2) {
        unsigned k=seq/2;
        if (k<BAD_UDP+BAD_IP) {
            unsigned size=make_datagram(p,100+k,7);
            switch (k) {
            case 0: p[42]^=1; break;
            case 1: set16(p+38,16); set16(p+40,0); break;
            case 2: set16(p+36,9999); set16(p+40,0); break;
            case 3: set16(p+34,0); set16(p+40,0); break;
            case 4: set16(p+20,0x2000); break;
            case 5: p[22]=0; break;
            }
            set16(p+24,0); set16(p+24,checksum(p+14,20));
            send_frame(p,size);
        }
        unsigned len=seq<4 ? seq : seq*11;
        unsigned second=seq+2==GOOD_UDP ? 1472 : len+1;
        unsigned n=make_datagram(p,seq,len);
        send_frame(p,n);
        n=make_datagram(p,seq+1,second);
        send_frame(p,n);
        verify_datagram(seq,len,NULL);
        verify_datagram(seq+1,second,NULL);
    }
    printf("UDP 7000 echo, 7001 uppercase: %u replies, %u drops, payloads 0..1472 bytes\n",
           GOOD_UDP,BAD_UDP+BAD_IP);
}

static Sample sample_accounts(int fd,unsigned retired) {
    byte request=SAMPLE_STACK+retired;
    Sample s;
    transfer(fd,&request,1,1);
    transfer(fd,&s,sizeof s,0);
    return s;
}

// A frame can be visible to the peer before its TX interrupt has run.
// Require two stable parked readings before STARTING an idle interval.
// Include trailing work in the preceding exchange. Never retry or trim
// an idle measurement after it begins.
static Sample settled(int fd,unsigned retired) {
    Sample a=sample_accounts(fd,retired);
    for (int i=0;i<5;i++) {
        check(poll(NULL,0,2)==0,"TX drain");
        Sample b=sample_accounts(fd,retired);
        if (a.interrupts==b.interrupts && !memcmp(a.left,b.left,sizeof a.left) &&
            !memcmp(a.ipi,b.ipi,sizeof a.ipi)) return b;
        a=b;
    }
    check(0,"failed to reach quiet link");
    return a;
}

static void charge(const char *label,Sample before,Sample after,unsigned mask) {
    unsigned long ticks[2]={0,0};
    check(after.at>before.at && after.interrupts>=before.interrupts,"sample order");
    for (unsigned i=0;i<MEMBERS;i++) {
        check(after.left[i] && before.left[i]>=after.left[i],"grant conservation");
        unsigned long delta=before.left[i]-after.left[i];
        if (!!delta!=((mask>>i)&1))
            fprintf(stderr,"%s actor %u changed by %lu ticks, %lu NIC interrupts\n",
                    label,i,delta,after.interrupts-before.interrupts);
        check(!!delta==((mask>>i)&1),"unexpected payer");
        ticks[i==APPLICATION_SLOT]+=delta;
    }
    check(mask ? after.interrupts>before.interrupts : after.interrupts==before.interrupts,
          "interrupt delivery");
    if (!mask) check(!memcmp(before.ipi,after.ipi,sizeof before.ipi),"IPI during silence");
    printf("%-16s IRQs %lu  interface %lu ticks  application %lu ticks\n",
           label,after.interrupts-before.interrupts,ticks[0],ticks[1]);
}

static void sleep_test(int fd,uint64_t hz,Sample start) {
    // Stay silent longer than either sponsor's entire allocation.
    check(poll(NULL,0,350)==0,"idle interval");
    Sample idle=sample_accounts(fd,0);
    check(idle.at-start.at>hz*INTERFACE_MS/1000,"guest idle longer than grant");
    charge("quiet link",start,idle,0);
    check(idle.serial==start.serial+1 && !idle.timed && idle.serial_quiet>hz/4,
          "one UART IRQ after four untimed waits");
    printf("All four parked for %.1f ms of guest time, common WFI %.1f ms, UART %lu, timed waits %lu\n",
           1000.*(idle.at-start.at)/hz,1000.*idle.serial_quiet/hz,idle.serial-start.serial,idle.timed);

    // The very first input is an unsolicited, checksummed datagram.
    // The peer already knows the destination MAC on this private wire.
    byte p[1514];
    unsigned n=make_datagram(p,100,11);
    set16(p+36,9999);
    set16(p+40,0);
    unsigned sum=udp_checksum(p,19);
    set16(p+40,sum?sum:65535);
    check(!poll(NULL,0,120),"quiet before standalone NIC wake");
    send_frame(p,n);
    check(!poll(NULL,0,30),"let NIC wake the guest without serial input");
    Sample drop=sample_accounts(fd,1);
    check(drop.nic_quiet>hz/12 && drop.serial==idle.serial+1,"NIC woke four idle CPUs");
    printf("NIC woke guest after %.1f ms of common WFI\n",1000.*drop.nic_quiet/hz);
    charge("unbound UDP 9999",idle,drop,7);
    // The first request cannot complete until another frame retires.
    // Queue the second byte while the level is masked, with no timer
    // or further serial input to rescue a missed wake.
    byte queued[]={SAMPLE_STACK+2,SAMPLE_STACK+2};
    transfer(fd,queued,sizeof queued,1);
    struct pollfd pending={fd,POLLIN,0};
    check(!poll(&pending,1,80),"premature balance reply");
    arp_test(0);
    Sample pair[2];
    transfer(fd,pair,sizeof pair,0);
    Sample arp=pair[1];
    check(pair[0].serial==drop.serial+1 && arp.serial==pair[0].serial+1 &&
          pair[0].at<arp.at,"two serial commands across a pending sample");
    charge("ARP",drop,arp,3);
    check(!poll(NULL,0,100),"quiet before UDP echo");
    verify_datagram(101,12,"hello, Keel!");
    Sample app=settled(fd,3);
    charge("bound UDP 7001",arp,app,15);
    check(poll(NULL,0,100)==0,"return to idle");
    Sample end=sample_accounts(fd,3);
    charge("quiet again",app,end,0);
    check(end.serial_quiet>hz/20 && !end.timed,"return to four untimed waits");
}

enum { WARM=3, BURST=32 };
static void benchmark(int fd,const char *test,uint64_t hz,uint64_t period) {
    int large=!strcmp(test,"large"),spaced=!strcmp(test,"spaced");
    unsigned len=large ? 1472 : 64, depth=large ? 2 : 1;
    unsigned size[BURST],issued=0;
    byte frame[BURST][1514];
    uint64_t sent[BURST],received[BURST];
    for (unsigned i=0;i<BURST;i++) size[i]=make_datagram(frame[i],100+2*i,len);
    arp_test(0);
    for (unsigned i=0;i<WARM;i++) {
        send_frame(frame[i],size[i]);
        verify_datagram(100+2*i,len,NULL);
    }
    Sample before=settled(fd,1+WARM);
    if (!strcmp(test,"idle")) {
#ifdef __APPLE__
        uint64_t cpu=qemu_cpu_ns();
#endif
        check(!poll(NULL,0,900),"idle pause");
#ifdef __APPLE__
        printf("IDLE_CPU_NS %llu\n",(unsigned long long)(qemu_cpu_ns()-cpu));
#endif
        Sample rested=sample_accounts(fd,1+WARM);
        charge("quiet link",before,rested,0);
        check(rested.at-before.at>=hz*8/10,"guest idle interval");
        check(period ? rested.timed>before.timed : !rested.timed && rested.serial_quiet>=hz*8/10,
              "maintenance timer control");
        printf("IDLE_WAITS %lu %lu\n",rested.timed-before.timed,(unsigned long)(rested.serial_quiet*1000000/hz));
        before=rested;
    }
    // Time from send through the complete Ethernet reply. Keep setup,
    // UART sampling and output out of the timed burst.
    for (unsigned i=0;i<BURST;i++) {
        while (issued<i+depth && issued<BURST) {
            if (spaced) check(!poll(NULL,0,10),"message interval");
            sent[issued]=host_ns();
            send_frame(frame[issued],size[issued]);
            issued++;
        }
        received[i]=verify_datagram(100+2*i,len,NULL);
        check(received[i]>sent[i],"positive round trip");
    }
    Sample after=sample_accounts(fd,1+WARM+BURST);
    unsigned long ipis=0;
    for (unsigned i=0;i<4;i++) {
        check(after.ipi[i]>=before.ipi[i],"IPI counter order");
        ipis+=after.ipi[i]-before.ipi[i];
    }
    check(!!ipis==(period<=IPI_TIMED),"IPI delivery during burst");
    printf("BURST %llu %lu\n",(unsigned long long)(received[BURST-1]-sent[0]),ipis);
    for (unsigned i=0;i<BURST;i++)
        printf("RTT %llu\n",(unsigned long long)(received[i]-sent[i]));
}

static void stack_session(int fd,const char *text,unsigned port,int sleeping,
                          const char *test,uint64_t period) {
    const char *names[]={"nic","ipv4","udp","service"};
    check(serial_word(fd)==STACK_HELLO && serial_word(fd)==4,"four-CPU bootstrap");
    uint64_t hz=serial_word(fd);
    check(hz>0,"guest clock");
    transfer(fd,&period,sizeof period,1);
    for (unsigned i=0;i<MEMBERS;i++) load_actor(fd,i,names[i]);
    check(serial_word(fd)==STACK_READY,"NIC ready");
    puts("Four network actors running");
    Sample start=sample_accounts(fd,0);
    if (test) benchmark(fd,test,hz,period);
    else if (sleeping) sleep_test(fd,hz,start);
    else if (text) {
        arp_test(0);
        verify_datagram(100+port-7000,(unsigned)strlen(text),text);
    } else {
        ping_test(0,0,fd);
        udp_test();
    }
    int suite=!test && !sleeping && !text;
    unsigned good=test ? WARM+BURST : suite ? GOOD_UDP : 1;
    unsigned udp=good+(suite ? BAD_UDP : sleeping ? 1 : 0);
    unsigned total=udp+(suite ? 16+BAD_IP : 1);
    unsigned replies=good+(suite ? 13 : 1);
    const unsigned rx[]={total,total,udp,good};
    const unsigned tx[]={replies,replies,good,good};
    Sample drained=sample_accounts(fd,total);
    check(drained.interrupts>start.interrupts,"hardware wake");
    check(drained.serial>start.serial && (!!drained.timed==!!period),"serial wake and wait mode");
    if (suite) for (unsigned i=0;i<4;i++) check(drained.ipi[i]>start.ipi[i],"IPI on every CPU");
    printf("SGI 1 received by CPU 0..3: %lu %lu %lu %lu\n",
           drained.ipi[0],drained.ipi[1],drained.ipi[2],drained.ipi[3]);
    byte stop=STOP_STACK;
    transfer(fd,&stop,1,1);
    unsigned long spent[2]={0,0},left[2]={0,0};
    const unsigned asid[]={6,4,8,10};
    unsigned seen=0,cpu_mask=0;
    Slice log[MEMBERS*MAX_SLICES];
    unsigned entries=0;
    for (unsigned k=0;k<MEMBERS;k++) {
        uint64_t r[CLERK_WORDS];
        transfer(fd,r,sizeof r,0);
        check(r[0]>=1 && r[0]<=MEMBERS,"actor receipt");
        unsigned i=r[0]-1;
        check(!(seen&(1u<<i)) && !r[1] && r[7]==asid[i],"one reply per address space");
        seen|=1u<<i;
        check((r[2]>>32)==rx[i] && (uint32_t)r[2]==tx[i],"per-layer counts");
        uint64_t count=serial_word(fd),elapsed=0,last=0;
        check(count && count<=MAX_SLICES,"slice count");
        for (unsigned j=0;j<count;j++) {
            Slice s;
            transfer(fd,&s,sizeof s,0);
            check(s.cpu<4 && s.start>=last && s.end>=s.start &&
                  (!j ? s.start==r[8] : 1) && (j+1<count || s.cpu==r[6]),"actor interval");
            for (unsigned u=0;u<entries;u++)
                if (log[u].cpu==s.cpu) check(s.end<=log[u].start || s.start>=log[u].end,
                                              "overlapping turns on one CPU");
            log[entries++]=s;
            cpu_mask|=1u<<s.cpu;
            elapsed+=s.end-s.start;
            last=s.end;
        }
        check(last==r[9] && elapsed==r[4] && r[4]+r[5]==grant_ticks(i,hz),"actor credit");
        check(grant_ticks(i,hz)>=start.left[i] && start.left[i]>=drained.left[i] &&
              drained.left[i]>=r[5],"parked receipts");
        spent[i==APPLICATION_SLOT]+=r[4];
        left[i==APPLICATION_SLOT]+=r[5];
        printf("%-7s ASID %2u  received %2u  replied %2u  turns %2llu  CPU %.3f ms\n",
               names[i],asid[i],rx[i],tx[i],(unsigned long long)count,1000.*elapsed/hz);
    }
    check(cpu_mask==15,"activity on all four CPUs");
    check(spent[0]+left[0]==hz*INTERFACE_MS/1000 &&
          spent[1]+left[1]==hz*APPLICATION_MS/1000,"sponsor conservation");
    printf("INTx %lu  interface %lu spent + %lu returned  application %lu spent + %lu returned (ticks)\n",
           drained.interrupts,spent[0],left[0],spent[1],left[1]);
}
