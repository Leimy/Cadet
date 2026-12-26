#import <Virtualization/Virtualization.h>
#include <unistd.h>
#include <fcntl.h>
static void check(NSError *e) {
    if (e) { fprintf(stderr,"Cadet VM: %s\n",e.localizedDescription.UTF8String); exit(1); }
}
#include <errno.h>
#include <poll.h>
#include <signal.h>
static VZVirtioSocketConnection *channel;
static VZVirtioSocketListener *listener;
#ifdef CADET_DMA_TRIAL
#include "dma-peer.inc"
#else
static void pump(int from,int to) {
    char buf[16384];
    for (;;) {
        struct pollfd r={from,POLLIN,0};
        if (poll(&r,1,-1)<0 && errno==EINTR) continue;
        ssize_t n=read(from,buf,sizeof buf);
        if (n<0 && (errno==EAGAIN || errno==EINTR)) continue;
        if (n<=0) exit(0);
        for(ssize_t i=0;i<n;) {
            struct pollfd w={to,POLLOUT,0};
            if (poll(&w,1,-1)<0 && errno==EINTR) continue;
            ssize_t k=write(to,buf+i,n-i);
            if(k<0 && (errno==EAGAIN || errno==EINTR)) continue;
            if(k<=0) exit(1);
            i+=k;
        }
    }
}
#endif
@interface Machine : NSObject <VZVirtualMachineDelegate,VZVirtioSocketListenerDelegate>
@end
@implementation Machine
- (BOOL)listener:(VZVirtioSocketListener *)sender shouldAcceptNewConnection:(VZVirtioSocketConnection *)conn
 fromSocketDevice:(VZVirtioSocketDevice *)device {
#ifdef CADET_DMA_TRIAL
    return trialConnection(conn);
#else
    if (channel) return NO;
    channel=conn;
    // Retain the stream through final actor settlement.
    int fd=conn.fileDescriptor;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{ pump(fd,1); });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{ pump(0,fd); });
    return YES;
#endif
}
- (void)guestDidStopVirtualMachine:(VZVirtualMachine *)vm { exit(0); }
- (void)virtualMachine:(VZVirtualMachine *)vm didStopWithError:(NSError *)error { check(error); }
@end
static Machine *owner;
static VZVirtualMachine *machine;
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 5) return 2;
        VZVirtualMachineConfiguration *c = [VZVirtualMachineConfiguration new];
        c.CPUCount = atoi(argv[1]);
        if (c.CPUCount<4 || c.CPUCount>16 || c.CPUCount>VZVirtualMachineConfiguration.maximumAllowedCPUCount)
            return 2;
        c.memorySize = 1ULL<<30;
        // The boot grant contains the configured PE count. Never mutate the signed image.
        NSMutableData *image=[NSMutableData dataWithContentsOfFile:@(argv[2])];
        if (image.length!=0x1180000) return 2;
        ((uint64_t *)image.mutableBytes)[0x20000/8+6]=c.CPUCount;
        NSURL *boot=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        if (![image writeToURL:boot atomically:YES]) return 1;
        c.bootLoader = [[VZLinuxBootLoader alloc] initWithKernelURL:boot];
        c.socketDevices=@[[[VZVirtioSocketDeviceConfiguration alloc] init]];
        NSMutableArray *disks = [NSMutableArray new];
        NSError *error = nil;
        for (int i=3;i<=4;i++) {
            VZDiskImageStorageDeviceAttachment *disk = [[VZDiskImageStorageDeviceAttachment alloc]
                initWithURL:[NSURL fileURLWithPath:@(argv[i])] readOnly:NO
                cachingMode:VZDiskImageCachingModeAutomatic
                synchronizationMode:VZDiskImageSynchronizationModeFsync error:&error];
            check(error);
            [disks addObject:[[VZVirtioBlockDeviceConfiguration alloc] initWithAttachment:disk]];
        }
        c.storageDevices = disks;
        if (![c validateWithError:&error]) check(error);
        owner = [Machine new];
        machine = [[VZVirtualMachine alloc] initWithConfiguration:c];
        machine.delegate = owner;
        signal(SIGPIPE,SIG_IGN);
#ifdef CADET_DMA_TRIAL
        alarm(12);
#endif
        listener=[VZVirtioSocketListener new];
        listener.delegate=owner;
        [(VZVirtioSocketDevice *)machine.socketDevices.firstObject setSocketListener:listener forPort:9004];
        [machine startWithCompletionHandler:^(NSError *e){ unlink(boot.fileSystemRepresentation); check(e); }];
        dispatch_main();
    }
}
