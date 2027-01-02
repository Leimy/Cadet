// Default to the worker's private Ethernet peer. The two-guest harness
// can instead pass one end of an already connected local socket to QEMU.
#include <arpa/inet.h>
typedef uint8_t byte;
#include "../net/datagram.h"
#include "../sql/book.h"
static BookReply account_reply;
static int wire=-1;
static int paired,initiator;
typedef struct { word size; char elf[FILE_LIMIT]; } ResidentImage;
// A single worker serializes both sets of commands. Each set has its
// own frame sequence, pending request, boot images and grants.
typedef struct {
    word packets;
    const char *names[MEMBERS];
    ResidentImage images[MEMBERS];
    NetworkReport report;
} Residents;
static Residents primary={.names={"nic","ipv4","udp","application"}};
static Residents uplink={.names={"nic","ipv4","udp","application"}};
static Residents *group=&primary;
#define DESKTOP_NET 0x4341444554554450UL
static word selector(void) { return group==&uplink ? DESKTOP_NET : NETWORK_TICKET; }
static word cpus=MIN_CPUS;
static int display_mode,sql_mode,sql_retired,network_only,guest_book;
// A resident passes the endpoint exclusively to QEMU so the owner
// observes EOF if the guest dies. Other sessions retain the test peer.
static int network_session(void) { return guest_book || wire>=0; }
static word retired_view[MEMBERS][CLERK_WORDS],view_generation[MEMBERS];
#define DISPLAY_SPACE (1UL<<24)
typedef struct { word reason,input; char program[48],surface[48],image[16]; } Selection;
static Selection selection;
static struct { Selection choice; char actor[48]; word ticks,attempt; } startup[MEMBERS];
_Static_assert(sizeof selection==128,"display launch result");
static int from_space[MEMBERS];
static int view_loaded(unsigned i) { return from_space[i]; }
static char view_name[MEMBERS][41];
static word view_id(unsigned i) { return view_generation[i]<<32 | (i+1); }
static const char *disk_path,*desktop_volume;
static int peripheral(void) { return display_mode || disk_path!=NULL; }
static unsigned residents=MEMBERS;

#ifndef CADET_VZ
// The collection owns one dedicated image. Only create a missing file.
// QEMU supplies a block device, never a host filesystem or a SQL connection.
static int start_disk(int hvf) {
    const off_t mb=1024*1024,capacity=sql_mode ? 2*mb : mb;
    int fd=open(disk_path,O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    if (fd>=0) {
        if (ftruncate(fd,capacity) || fsync(fd)) die("cannot allocate block image");
    } else if (errno==EEXIST) fd=open(disk_path,O_RDWR|O_NOFOLLOW|O_NONBLOCK);
    struct stat st;
    if (fd<0 || fstat(fd,&st) || !S_ISREG(st.st_mode) || st.st_nlink!=1)
        die("expected a dedicated block image");
    if (sql_mode && st.st_size==mb) {
        // Grow only a recognized old Cadet SQL image, preserving its
        // application and rollback journal exactly in the lower extent.
        word magic;
        if (pread(fd,&magic,sizeof magic,0)!=sizeof magic || magic!=0x3153465654444343ULL ||
            ftruncate(fd,capacity) || fsync(fd)) die("cannot extend Cadet SQLite image");
    } else if (st.st_size!=capacity) die("wrong block image size");
    close(fd);
    char path[PATH_MAX],drive[PATH_MAX+80],count[16];
    snprintf(count,sizeof count,"%u",(unsigned)cpus);
    if (!realpath(disk_path,path) || strchr(path,',')) die("invalid block image path");
    snprintf(drive,sizeof drive,"if=none,id=programs,format=raw,cache=writeback,file=%s",path);
    char *args[]={"qemu-system-aarch64","-machine","virt,gic-version=3,highmem=off,iommu=smmuv3",
        "-smp",count,"-m","1G","-nodefaults","-display","none","-no-reboot","-nic","none",
        "-serial","stdio","-cpu",hvf?"host":"cortex-a53","-accel",hvf?"hvf":"tcg",
        "-drive",drive,"-device","virtio-blk-pci,addr=1.0,drive=programs,iommu_platform=on,"
        "disable-legacy=on,vectors=0","-kernel",
        sql_mode ? "build/sql/board.img" : "build/disk/board.img",
        NULL,NULL,NULL};
    if (sql_mode) {
        // Preload the trusted ELF segments without changing any CPU's PC.
        unsigned n=sizeof args/sizeof *args;
        args[n-3]="-device";
        args[n-2]="loader,file=build/sql/engine.elf";
    }
    return start_child(args,0,&guest_pid,&guest_fd);
}

static int apple_desktop(void) { return 0; }
static int start_network(int hvf) {
    int link[2],yes=1;
    const char *role=getenv("CADET_PAIR_ROLE"),*fd=getenv("CADET_PAIR_FD");
    // Only the launcher can supply the desktop's connected NIC endpoint.
    if (display_mode) {
        fd=getenv("CADET_DESKTOP_FD");
        role=fd ? "client" : NULL;
    }
    if (role || fd) {
        if (!role || !fd || (strcmp(role,"client") && strcmp(role,"server")))
            die("invalid pair endpoint");
        paired=1;
        initiator=!strcmp(role,"client");
        word n=integer(fd);
        struct sockaddr_un peer;
        socklen_t size=sizeof peer;
        if (n<3 || n>INT32_MAX || getpeername(n,(struct sockaddr *)&peer,&size) ||
            peer.sun_family!=AF_UNIX) die("expected a connected local Ethernet relay");
        link[0]=(int)n;
        link[1]=dup(link[0]);
        if (link[1]<0) return errno;
    } else if (socketpair(AF_UNIX,SOCK_STREAM,0,link)) return errno;
    if (fcntl(link[0],F_SETFD,FD_CLOEXEC) ||
        setsockopt(link[0],SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof yes)) die("private Ethernet socket");
    if (display_mode && !paired) {
        struct timeval limit={5,0};
        if (setsockopt(link[0],SOL_SOCKET,SO_RCVTIMEO,&limit,sizeof limit))
            die("desktop Ethernet timeout");
    }
    char backend[64],device[160],count[16];
    snprintf(count,sizeof count,"%u",(unsigned)cpus);
    snprintf(backend,sizeof backend,"socket,id=link,fd=%d",link[1]);
    snprintf(device,sizeof device,"virtio-net-pci,addr=1.0,netdev=link,mac=%s,"
             "iommu_platform=on,disable-legacy=on,vectors=0",
             (display_mode || initiator) ? "02:00:00:00:00:01" : "52:54:00:ca:de:01");
    char *args[]={"qemu-system-aarch64","-machine","virt,gic-version=3,highmem=off,iommu=smmuv3",
        "-smp",count,"-m","1G","-nodefaults","-display","none","-no-reboot",
        "-serial","stdio","-cpu",hvf?"host":"cortex-a53","-accel",hvf?"hvf":"tcg",
        "-netdev",backend,"-device",device,"-kernel",
        display_mode?"build/display/desktop.img":network_only?"build/display/live.img":"build/native/guest.img",
        NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL};
    char drive[PATH_MAX+80],book[PATH_MAX+80];
    if (display_mode) {
        struct stat st;
        if (!desktop_volume || *desktop_volume!='/' || strchr(desktop_volume,',') ||
            strlen(desktop_volume)>=PATH_MAX || stat(desktop_volume,&st) || !S_ISREG(st.st_mode) ||
            st.st_size!=1024*1024) die("expected a private desktop ledger volume");
        snprintf(drive,sizeof drive,"if=none,id=desk,format=raw,cache=writeback,file=%s",desktop_volume);
        unsigned n=sizeof args/sizeof *args-13;
        args[n++]="-drive"; args[n++]=drive;
        args[n++]="-device";
        args[n++]="virtio-blk-pci,addr=2.0,drive=desk,iommu_platform=on,disable-legacy=on,vectors=0";
        const char *data=getenv("CADET_COLLECTION_DISK");
        if (!data || *data!='/' || strchr(data,',') || strlen(data)>=PATH_MAX ||
            stat(data,&st) || !S_ISREG(st.st_mode) || st.st_size!=1024*1024)
            die("expected a private desktop Space volume");
        snprintf(book,sizeof book,"if=none,id=spaces,format=raw,cache=writeback,file=%s",data);
        args[n++]="-drive"; args[n++]=book;
        args[n++]="-device";
        args[n++]="virtio-blk-pci,addr=3.0,drive=spaces,iommu_platform=on,disable-legacy=on,vectors=0";
    } else if (guest_book) {
        const char *path=getenv("CADET_STATION_BOOK");
        if (!paired || initiator || !path || *path!='/' || strchr(path,',') || strlen(path)>=PATH_MAX)
            die("invalid Station ledger");
        snprintf(book,sizeof book,"if=none,id=book,format=raw,cache=writeback,file=%s",path);
        const char *volume=getenv("CADET_STATION_VOLUME");
        if (!volume || *volume!='/' || strchr(volume,',') || strlen(volume)>=PATH_MAX)
            die("invalid Station volume");
        snprintf(drive,sizeof drive,"if=none,id=state,format=raw,cache=writeback,file=%s",volume);
        unsigned n=sizeof args/sizeof *args-13;
        args[n++]="-drive"; args[n++]=drive;
        args[n++]="-device";
        args[n++]="virtio-blk-pci,addr=2.0,drive=state,iommu_platform=on,disable-legacy=on,vectors=0";
        args[n++]="-device"; args[n++]="loader,file=build/net/initial/space.elf";
        args[n++]="-drive"; args[n++]=book;
        args[n++]="-device";
        args[n++]="virtio-blk-pci,addr=3.0,drive=book,iommu_platform=on,disable-legacy=on,vectors=0";
        args[n++]="-device"; args[n]="loader,file=build/net/initial/book.elf";
    }
    int err=start_child(args,0,&guest_pid,&guest_fd);
    close(link[1]);
    if (err || guest_book) close(link[0]);
    else wire=link[0];
    return err;
}

#else
static int apple_desktop(void) { return 1; }
static word replacement[5];
static int start_desktop(void) {
    char n[16];
    snprintf(n,sizeof n,"%llu",(unsigned long long)cpus);
    char *collection=getenv("CADET_COLLECTION_DISK");
    if (!collection || !desktop_volume) die("missing VZ volumes");
    paired=initiator=getenv("CADET_STATION")!=NULL;
    char *image=getenv("CADET_WARM_IMAGE");
    if (image && paired) die("warm desktop requires a local board");
    char *args[]={"../MacOS/machine",n,image ? image : "build/vz/desktop.img",(char *)desktop_volume,collection,NULL};
    return start_child(args,0,&guest_pid,&guest_fd);
}
#endif

static void start_actors(void) {
    const char *names[]={"nic","ipv4","udp","service"};
    if (sql_mode) {
        residents=4;
        group->names[0]="hub";
        group->names[1]="sqlite";
        group->names[2]="book";
        group->names[3]="front";
    } else if (disk_path) {
        residents=3;
        group->names[0]="driver";
        group->names[1]="editor";
        group->names[2]="volume";
    } else if (display_mode) {
        residents=4;
        group->names[3]=NULL; // empty until the first successful installation
        group->names[0]="display";
        group->names[1]="clock";
        group->names[2]="simulation";
    }
    if (paired && !initiator && !getenv("CADET_PAIR_STATION")) names[APPLICATION_SLOT]="busy";
    word hello[3],option=display_mode ? REPL_STACK-1 : REPL_STACK,ack;
    if (guest_book) option=REPL_STACK-2;
    if (!transfer(guest_fd,hello,sizeof hello,0) || hello[0]!=STACK_HELLO ||
        hello[1]!=cpus || !hello[2] || !transfer(guest_fd,&option,sizeof option,1))
        die("network bootstrap or online CPU count mismatch");
    if (display_mode) {
        // Only a boot identity and the requested auto-funding profile go in.
        const char *profile=getenv("CADET_BOOT_MS");
        word ms=profile ? integer(profile) : 0;
        if (ms!=0 && ms!=20 && ms!=50 && ms!=150) die("invalid desktop profile");
        word start[]={boot_id,ms};
        if (!transfer(guest_fd,start,sizeof start,1) ||
            !transfer(guest_fd,&ack,8,0) || ack!=9 ||
            !transfer(guest_fd,&ack,8,0) || ack!=10) die("desktop storage bootstrap failed");
        if (!transfer(guest_fd,&ack,8,0) || ack!=1) die("invalid desktop-boot display program");
        if (apple_desktop()) {
            word online=paired;
            if (!transfer(guest_fd,&online,8,1)) die("missing VZ board selection");
        }
        if (!apple_desktop() || paired) for (unsigned i=0;i<MEMBERS;i++)
            if (!transfer(guest_fd,&ack,8,0) || ack!=i+5) die("invalid desktop-boot network program");
        if (!transfer(guest_fd,startup,sizeof startup,0) ||
            !transfer(guest_fd,&ack,8,0) || ack!=STACK_READY) die("desktop startup failed");
        for (unsigned i=0;i<MEMBERS;i++) {
            if (startup[i].choice.reason) continue;
            if (!startup[i].actor[0] || startup[i].actor[40]) die("invalid boot name");
            strcpy(view_name[i],startup[i].actor);
            primary.names[i]=view_name[i];
            from_space[i]=1;
            primary.report.sample.left[i]=primary.report.grants[i].ticks=startup[i].ticks;
            primary.report.grants[i].id=startup[i].attempt;
        }
        return;
    }
    if (option==REPL_STACK-2) {
        byte seed[16];
        arc4random_buf(seed,sizeof seed);
        if (!transfer(guest_fd,seed,sizeof seed,1)) die("missing Station seed");
    }
    for (unsigned i=0;i<residents;i++) {
        char path[128];
        if (sql_mode && (i==1 || i==2)) snprintf(path,sizeof path,"build/sql/start.elf");
        else if (disk_path) snprintf(path,sizeof path,"build/disk/%s.elf",group->names[i]);
        else if (guest_book && i==APPLICATION_SLOT)
            snprintf(path,sizeof path,"build/net/initial/station.elf");
        else snprintf(path,sizeof path,"build/net/%s/%s%s.elf",network_only?"initial":"stack",initiator ? "client-" : "",names[i]);
        FILE *f=fopen(path,"rb");
        if (!f) die("missing resident actor, rebuild the boot profile");
        word size=group->images[i].size=fread(group->images[i].elf,1,FILE_LIMIT,f);
        if (!size || fgetc(f)!=EOF || ferror(f)) die("bad network actor");
        fclose(f);
        if (!transfer(guest_fd,&size,8,1) || !send_image(group->images[i].elf,size) ||
            !transfer(guest_fd,&ack,8,0) || ack!=i+1) die("network actor load failed");
    }
    if (guest_book) {
        FILE *f=fopen("build/net/initial/book-entry.elf","rb");
        if (!f) die("missing bookkeeper entry");
        static char entry[FILE_LIMIT];
        word size=fread(entry,1,sizeof entry,f);
        if (!size || fgetc(f)!=EOF || ferror(f)) die("invalid bookkeeper entry");
        fclose(f);
        word profile=getenv("CADET_TEST_STARVE") ? 1 : getenv("CADET_TEST_FARM") ? 2 : 0;
        if (!transfer(guest_fd,&size,8,1) || !send_image(entry,size) ||
            !transfer(guest_fd,&profile,8,1)) die("bookkeeper load failed");
    }
    group=&primary;
    if (!transfer(guest_fd,&ack,8,0) || ack!=STACK_READY) die("network startup failed");
}

#include "network.inc"

// Pull a bounded guest report, never a storage request.
static int volume_report(unsigned action) {
    byte body[256];
    word count,msg[5]={selector(),0,0,action,STORE_MAILBOX};
    if (!guest_book || action>4)
        die("not a resident Station");
    return transfer(guest_fd,msg,sizeof msg,1) && transfer(guest_fd,&count,8,0) &&
           count<=sizeof body && (!count || transfer(guest_fd,body,(count+7)&~7UL,0)) &&
           io(0,&count,8,1) && (!count || io(0,body,count,1));
}

// In paired mode the worker can only submit application bytes over
// the UART. It neither reads nor writes QEMU's Ethernet stream.
static int client_request(word hz,int collect,unsigned port,unsigned len) {
    byte payload[1472];
    if (!collect && !io(0,payload,len,0)) return 0;
    if (!initiator || (collect && !group->report.pending)) {
        word empty=NO_PACKET;
        return io(0,&empty,sizeof empty,1);
    }
    if (!collect) {
        if (group->report.pending || blocked_actor()<MEMBERS) return blocked_reply();
        group->report.pending=1;
        network_command(hz,0,0,(len+1)|(port==7001 ? CLIENT_UPPER : 0),payload,len);
        return blocked_reply();
    }
    network_command(hz,0,0,CLIENT_READ,NULL,0);
    if (group->report.blocked || group->report.sample.frames==group->packets) return blocked_reply();
    word n;
    if (!transfer(guest_fd,&n,sizeof n,0) || n>sizeof payload ||
        !transfer(guest_fd,payload,(n+7)&~7UL,0)) die("missing guest application reply");
    group->packets++;
    group->report.pending=0;
    return io(0,&n,sizeof n,1) && io(0,payload,n,1);
}

// Only these bytes travel over Ethernet. Validate the envelope and return
// exactly the application payload received, including any embedded zeros.
static int datagram(word hz,int resume,unsigned port,unsigned len) {
    if ((port!=7000 && port!=7001) || len>1472) die("bad UDP request");
    if (paired) return client_request(hz,resume,port,len);
    byte p[1514],r[1514];
    static unsigned previous_port,previous_len;
    if (resume) {
        if (!group->report.pending) {
            word empty=NO_PACKET;
            return io(0,&empty,sizeof empty,1);
        }
        port=previous_port;
        len=previous_len;
        if (group->report.blocked) sample_network(hz,0,0);
    }
    unsigned seq=100+2*(group->packets%10000)+(port-7000),size=len+42<60 ? 60 : len+42;
    uint32_t n=htonl(size);
    if (!resume) {
        begin_datagram(p,seq,len);
        if (!io(0,p+42,len,0)) return 0;
        if (group->report.pending || blocked_actor()<MEMBERS) return blocked_reply();
        previous_port=port;
        previous_len=len;
        unsigned sum=udp_checksum(p,len+8);
        set16(p+40,sum ? sum : 65535);
        if (!transfer(wire,&n,4,1) || !transfer(wire,p,size,1)) die("network send failed");
        group->report.pending=1;
        sample_network(hz,0,0);
    }
    if (group->report.blocked || group->report.sample.frames==group->packets) return blocked_reply();
    if (!transfer(wire,&n,4,0) ||
        ntohl(n)!=size || !transfer(wire,r,size,0)) die("network actor did not reply");
    if (memcmp(r,host,6) || memcmp(r+6,guest,6) || get16(r+12)!=0x800 || r[14]!=0x45 ||
        get16(r+16)!=28+len || r[23]!=17 || checksum(r+14,20) ||
        memcmp(r+26,dst,4) || memcmp(r+30,src,4) || get16(r+34)!=port ||
        get16(r+36)!=40000+seq || get16(r+38)!=len+8 || !get16(r+40) || udp_checksum(r,len+8))
        die("invalid guest datagram");
    group->packets++;
    group->report.pending=0;
    word count=len;
    return io(0,&count,sizeof count,1) && io(0,r+42,len,1);
}

static void finish_actors(word hz) {
    word stop[5]={0},seen=0;
    word returned[MEMBERS]={0};
#ifdef CADET_VZ
    if (replacement[1]) memcpy(stop,replacement,sizeof stop);
#endif
    if (!transfer(guest_fd,stop,sizeof stop,1)) die("guest disconnected before retirement, outstanding grants held");
    unsigned count=residents;
    if (display_mode)
        for (unsigned i=1;i<residents;i++) if (!view_loaded(i)) count--;
    for (unsigned k=0;k<count;k++) {
        if (sql_mode && k==2) {
            BookReply ack;
            if (!transfer(guest_fd,&ack,sizeof ack,0) || ack.status!=B_OK)
                die("guest ledger did not confirm retirement, check holds");
        }
        word r[CLERK_WORDS];
        if (!transfer(guest_fd,r,sizeof r,0) || !(unsigned)r[0] || (unsigned)r[0]>residents)
            die("missing resident receipt");
        unsigned i=(unsigned)r[0]-1;
        if (r[0]!=view_id(i)) die("stale final receipt");
        if (sql_mode) {
            if (r[1] || (seen&(1UL<<i)) || (k<2)!=(i==1 || i==3))
                die("invalid SQL retirement receipt");
            seen|=1UL<<i;
            continue;
        }
        if (display_mode && retired_view[i][0]) {
            if ((seen&(1UL<<i)) || memcmp(r,retired_view[i],sizeof r))
                die("retired view receipt changed");
            seen|=1UL<<i;
            continue; // returned when the view was killed
        }
        word left=group->report.sample.left[i];
        if (seen&(1UL<<i) || r[1] || r[5]>left ||
            (left && r[7]!=ACTOR_ID(STACK_SLOT(i))) ||
            r[4]!=group->report.grants[i].ticks-r[5])
            die("invalid resident receipt");
        returned[i]=r[5];
        seen|=1UL<<i;
    }
    if (display_mode && (!apple_desktop() || paired)) {
        // The guest retires the four network executions after the views.
        for (unsigned i=0;i<MEMBERS;i++) {
            word r[CLERK_WORDS];
            if (!transfer(guest_fd,r,sizeof r,0) || r[0]!=i+5 || r[1] ||
                r[7]!=28+2*i || r[5]>uplink.report.sample.left[i] ||
                r[4]!=uplink.report.grants[i].ticks-r[5])
                die("invalid desktop network receipt");
        }
    }
    // All frames have retired. Return every unused allowance atomically.
    if (guest_book) {
        word receipt;
        if (!transfer(guest_fd,&receipt,8,0) || receipt<2)
            die("guest sponsor settlement unconfirmed");
    } else if (!sql_mode && !display_mode) {
        exec("BEGIN IMMEDIATE");
        for (unsigned i=0;i<MEMBERS;i++)
            if (group->report.sample.left[i]) settle_network(i,returned[i],hz);
        exec("COMMIT");
    }
#ifdef CADET_VZ
    if (replacement[1]) return; // drain receipts, keep the same VM connection
#endif
    int status;
    if (waitpid(guest_pid,&status,0)!=guest_pid || !WIFEXITED(status) || WEXITSTATUS(status))
        die("resident guest exit");
    if (wire>=0) close(wire);
    close(guest_fd);
    guest_pid=0;
}
