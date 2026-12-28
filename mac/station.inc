// LAN carrier for the existing resident Station protocol (net/resident.fnl).
// The host forwards opaque Ethernet frames, never builds an application reply.
#include <arpa/inet.h>
#include <CommonCrypto/CommonHMAC.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>

enum { Part=1200, MaxFrame=1514, Tag=32, Header=11 };
static NSTask *controlTask;
static int controlIn,controlOut,lan;
static unsigned char attachment[16];
static NSString *peerPath,*identity;
static uint64_t sent,received;

static BOOL reportPeer(BOOL failed) {
    NSString *state=[NSString stringWithFormat:@"%@ %llu %d\n",identity,
                     (unsigned long long)sent,failed];
    return [state writeToFile:peerPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static id controlLine(void) {
    unsigned char buf[1024];
    uint64_t start=clock_gettime_nsec_np(CLOCK_MONOTONIC);
    for (size_t n=0;n<sizeof buf;n++) {
        struct pollfd p={controlOut,POLLIN,0};
        uint64_t elapsed=(clock_gettime_nsec_np(CLOCK_MONOTONIC)-start)/1000000;
        if (elapsed>=10000 || poll(&p,1,(int)(10000-elapsed))<=0 ||
            read(controlOut,buf+n,1)!=1) return nil;
        if (buf[n]=='\n') return [NSJSONSerialization JSONObjectWithData:
            [NSData dataWithBytes:buf length:n] options:0 error:NULL];
    }
    return nil;
}
static void authenticate(const char *direction,const unsigned char *body,size_t n,unsigned char *tag) {
    unsigned char data[7+Header+Part];
    size_t prefix=strlen(direction);
    memcpy(data,direction,prefix);
    memcpy(data+prefix,body,n);
    CCHmac(kCCHmacAlgSHA256,attachment,sizeof attachment,data,prefix+n,tag);
}
static BOOL transmitPacket(unsigned char *packet,size_t size) {
    authenticate("request",packet+Tag,size,packet);
    return send(lan,packet,Tag+size,0)==(ssize_t)(Tag+size);
}
static ssize_t receivePacket(unsigned char *body) {
    unsigned char packet[Tag+Header+Part+1],expected[Tag];
    ssize_t n=recv(lan,packet,sizeof packet,0);
    if (n<=Tag || n>=sizeof packet) return 0;
    authenticate("reply",packet+Tag,n-Tag,expected);
    if (timingsafe_bcmp(packet,expected,Tag)) return 0;
    memcpy(body,packet+Tag,n-Tag);
    return n-Tag;
}
static const char *phase="host";
static NSArray *remoteRoute(NSString *host) {
    if (!host.length || host.length>253 ||
        [host rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"].invertedSet].location!=NSNotFound ||
        [host hasPrefix:@"-"]) return nil;
    controlTask=[NSTask new];
    controlTask.executableURL=[NSURL fileURLWithPath:@"/usr/bin/ssh"];
    controlTask.arguments=@[@"-4",@"-T",@"-oBatchMode=yes",@"-oConnectTimeout=8",@"--",host,
        // Executed by the remote resident host. No local interpreter.
        @"cd \"$HOME/.cadet-station/runtime\" && build/policy/host-fnl net/resident.fnl attach"];
    NSPipe *in=[NSPipe pipe],*out=[NSPipe pipe];
    controlTask.standardInput=in;
    controlTask.standardOutput=out;
    if (![controlTask launchAndReturnError:NULL]) return nil;
    controlIn=in.fileHandleForWriting.fileDescriptor;
    controlOut=out.fileHandleForReading.fileDescriptor;
    phase="SSH attachment";
    return controlLine();
}
// A private Station on this Mac uses the same carrier without an SSH proxy.
static BOOL attachStation(NSString *host) {
    const char *local=getenv("CADET_IMAGE_SOCKET");
    NSArray *address;
    if (local) {
        phase="local Station attachment";
        struct sockaddr_un endpoint={.sun_family=AF_UNIX};
        if (strlcpy(endpoint.sun_path,local,sizeof endpoint.sun_path)>=sizeof endpoint.sun_path) return NO;
        controlIn=controlOut=socket(AF_UNIX,SOCK_STREAM,0);
        if (controlIn<0 || connect(controlIn,(void *)&endpoint,sizeof endpoint)) return NO;
        address=@[@"127.0.0.1",@"127.0.0.1"];
    } else address=remoteRoute(host);
    if (![address isKindOfClass:NSArray.class] || address.count!=2 ||
        ![address[0] isKindOfClass:NSString.class] || ![address[1] isKindOfClass:NSString.class]) return NO;
    phase="UDP bind";
    struct sockaddr_in src={.sin_family=AF_INET},dst={.sin_family=AF_INET};
    socklen_t len=sizeof src;
    lan=socket(AF_INET,SOCK_DGRAM,0);
    if (lan<0 || inet_pton(AF_INET,[address[0] UTF8String],&src.sin_addr)!=1 ||
        inet_pton(AF_INET,[address[1] UTF8String],&dst.sin_addr)!=1 ||
        bind(lan,(void *)&src,sizeof src) || getsockname(lan,(void *)&src,&len) ||
        dprintf(controlIn,local?"{\"action\":\"attach\",\"client\":\"127.0.0.1\",\"server\":\"127.0.0.1\",\"port\":%u}\n":"%u\n",ntohs(src.sin_port))<0) return NO;
    phase="route reservation";
    NSDictionary *route=controlLine();
    if (![route isKindOfClass:NSDictionary.class] || ![route[@"port"] isKindOfClass:NSNumber.class] ||
        ![route[@"result"] isKindOfClass:NSString.class] ||
        ![route[@"token"] isKindOfClass:NSString.class]) return NO;
    phase="UDP connect";
    int port=[route[@"port"] intValue];
    dst.sin_port=htons(port);
    if (port<=0 || port>65535 || connect(lan,(void *)&dst,sizeof dst)) return NO;
    const char *key=[route[@"token"] UTF8String];
    if (strlen(key)!=32 || strspn(key,"0123456789abcdef")!=32) return NO;
    for (int i=0;i<16;i++) if (sscanf(key+2*i,"%2hhx",&attachment[i])!=1) return NO;
    phase="Station identity";
    unsigned long long boot; unsigned cpus;
    if (sscanf([route[@"result"] UTF8String],"ready\t%llu\t%*u\t%u",&boot,&cpus)!=2 ||
        !boot || cpus<4 || cpus>36) return NO;
    identity=[NSString stringWithFormat:@"%@ b%024llx %u",host,boot,cpus];
    peerPath=[@(getenv("CADET_LIVE")) stringByAppendingString:@".station"];
    phase="UDP handshake";
    unsigned char hello[Tag+5],answer[Header+Part];
    memcpy(hello+Tag,"hello",5);
    for (int i=0;i<3;i++) {
        struct pollfd p={lan,POLLIN,0};
        if (transmitPacket(hello,5) && poll(&p,1,1000)>0 &&
            receivePacket(answer)==5 && !memcmp(answer,"ready",5)) return reportPeer(NO);
    }
    return NO;
}
static BOOL outbound(int fd) {
    unsigned char frame[MaxFrame+1],packet[Tag+Header+Part];
    ssize_t n=recv(fd,frame,sizeof frame,0);
    if (n<60 || n>MaxFrame || sent==UINT64_MAX || sent!=received) return NO;
    uint64_t index=__builtin_bswap64(sent);
    uint16_t size=htons(n);
    memcpy(packet+Tag,&index,8);
    memcpy(packet+Tag+8,&size,2);
    for (int off=0;off<n;off+=Part) {
        int count=MIN(n-off,Part);
        packet[Tag+10]=off/Part;
        memcpy(packet+Tag+Header,frame+off,count);
        if (!transmitPacket(packet,Header+count)) return NO;
    }
    sent++;
    return reportPeer(NO);
}
static BOOL inbound(int fd) {
    static unsigned char frame[MaxFrame];
    static unsigned mask,length;
    unsigned char packet[Header+Part];
    ssize_t n=receivePacket(packet);
    if (n<=Header || received>=sent) return YES;
    uint64_t index; uint16_t size;
    memcpy(&index,packet,8);
    memcpy(&size,packet+8,2);
    size=ntohs(size);
    unsigned part=packet[10],off=Part*part;
    if (__builtin_bswap64(index)!=received || size<60 || size>MaxFrame ||
        (length && length!=size) || off>=size || n-Header!=MIN(Part,size-off) ||
        (mask & (1u<<part))) return YES;
    memcpy(frame+off,packet+Header,n-Header);
    length=size;
    mask|=1u<<part;
    if (mask!=(length>Part?3:1)) return YES;
    if (send(fd,frame,length,0)!=length) return NO;
    length=mask=0;
    received++;
    return YES;
}
static void forwardFrames(int fd) {
    NSString *done=getenv("CADET_IMAGE_SOCKET")?[peerPath stringByAppendingString:@".done"]:nil;
    uint64_t last=clock_gettime_nsec_np(CLOCK_MONOTONIC);
    for (;;) @autoreleasepool {
        struct pollfd f[]={{fd,POLLIN,0},{lan,POLLIN,0},{controlOut,POLLIN,0}};
        if (done && [NSFileManager.defaultManager fileExistsAtPath:done]) {
            close(controlIn);
            close(lan);
            close(fd);
            return;
        }
        if (poll(f,3,done?200:30000)<0) { if (errno==EINTR) continue; break; }
        if (f[2].revents || ((f[0].revents|f[1].revents)&(POLLHUP|POLLERR|POLLNVAL)) ||
            ((f[0].revents&POLLIN) && !outbound(fd)) ||
            ((f[1].revents&POLLIN) && !inbound(fd))) break;
        uint64_t now=clock_gettime_nsec_np(CLOCK_MONOTONIC);
        if (!done && now-last>=30000000000ULL) {
            if (write(controlIn,"alive\n",6)!=6) break;
            last=now;
        }
    }
    if (done) close(controlIn);
    reportPeer(YES);
    if (controlTask.running) [controlTask terminate];
    close(fd);
    close(lan);
}
static BOOL configureStation(VZVirtualMachineConfiguration *c,NSString *host) {
    @autoreleasepool { if (!attachStation(host)) return NO; }
    int pair[2];
    if (socketpair(AF_UNIX,SOCK_DGRAM,0,pair)) return NO;
    VZVirtioNetworkDeviceConfiguration *nic=[[VZVirtioNetworkDeviceConfiguration alloc] init];
    nic.MACAddress=[[VZMACAddress alloc] initWithString:@"02:00:00:00:00:01"];
    nic.attachment=[[VZFileHandleNetworkDeviceAttachment alloc] initWithFileHandle:
        [[NSFileHandle alloc] initWithFileDescriptor:pair[0] closeOnDealloc:YES]];
    c.networkDevices=@[nic];
    int fd=pair[1];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{ forwardFrames(fd); });
    return YES;
}
