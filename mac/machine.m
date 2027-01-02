#import <Virtualization/Virtualization.h>
#include <unistd.h>
#include <fcntl.h>
static void check(NSError *e) {
    if (e) { fprintf(stderr,"Cadet VM: %s\n",e.localizedDescription.UTF8String); exit(1); }
}
#include <errno.h>
#include <poll.h>
#include <signal.h>
static VZVirtioSocketListener *listener;
#ifdef CADET_DMA_TRIAL
static VZVirtioSocketConnection *channel;
#include "dma-peer.inc"
#else
#ifdef CADET_ONLY_WORKER
#include "unlock.inc"
#endif
#include "session.inc"
#ifndef CADET_ONLY_WORKER
#include "station.inc"
#else
#include <arpa/inet.h>
#include <sys/socket.h>
#endif
#include "node.inc"
#endif
@interface Machine : NSObject <VZVirtualMachineDelegate,VZVirtioSocketListenerDelegate>
@end
@implementation Machine
- (BOOL)listener:(VZVirtioSocketListener *)sender shouldAcceptNewConnection:(VZVirtioSocketConnection *)conn
 fromSocketDevice:(VZVirtioSocketDevice *)device {
#ifdef CADET_DMA_TRIAL
    return trialConnection(conn);
#else
    return acceptStream(conn);
#endif
}
- (void)guestDidStopVirtualMachine:(VZVirtualMachine *)vm { exit(0); }
- (void)virtualMachine:(VZVirtualMachine *)vm didStopWithError:(NSError *)error { check(error); }
@end
static Machine *owner;
static VZVirtualMachine *machine;
int main(int argc, char **argv) {
    @autoreleasepool {
#ifdef CADET_ONLY_WORKER
        if (argc!=8) return 2;
        BOOL node=YES;
        createVolume=!strcmp(argv[7],"create") || !strcmp(argv[7],"test-create");
        fixtureVolume=!strcmp(argv[7],"test") || !strcmp(argv[7],"test-create");
        if (!createVolume && !fixtureVolume && strcmp(argv[7],"open")) return 2;
#else
        BOOL node=argc==6;
#endif
        if (argc!=5 && !node) return 2;
        BOOL worker=node && !strcmp(argv[3],"-");
        VZVirtualMachineConfiguration *c = [VZVirtualMachineConfiguration new];
        c.CPUCount = atoi(argv[1]);
        if (c.CPUCount<4 || c.CPUCount>(node?36:16) || c.CPUCount>VZVirtualMachineConfiguration.maximumAllowedCPUCount)
            return 2;
        c.memorySize = 1ULL<<30;
        // The boot grant contains the configured PE count. Never mutate the signed image.
        NSMutableData *image=[NSMutableData dataWithContentsOfFile:@(argv[2])];
        if (image.length!=0x1180000 && (node || image.length!=0x1580000)) return 2;
        ((uint64_t *)image.mutableBytes)[0x20000/8+6]=c.CPUCount;
#ifndef CADET_DMA_TRIAL
#ifdef CADET_ONLY_WORKER
        if (!nodeNIC(c,atoi(argv[5]),!worker)) return 2;
        ((uint64_t *)image.mutableBytes)[0x20000/8+7]=1; // vsock follows disk three
        c.entropyDevices=@[[[VZVirtioEntropyDeviceConfiguration alloc] init]];
#else
        const char *station=getenv("CADET_STATION");
        if (node) {
            if (!nodeNIC(c,atoi(argv[5]),!worker)) return 2;
        } else if (station) {
            signal(SIGPIPE,SIG_IGN);
            if (!configureStation(c,@(station))) {
                fprintf(stderr,"Could not attach to Cadet Station on %s during %s.\n",station,phase);
                return 1;
            }
            ((uint64_t *)image.mutableBytes)[0x20000/8+4]=7;
        }
#endif
#endif
        NSURL *boot=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        if (![image writeToURL:boot atomically:YES]) return 1;
        c.bootLoader = [[VZLinuxBootLoader alloc] initWithKernelURL:boot];
        c.socketDevices=@[[[VZVirtioSocketDeviceConfiguration alloc] init]];
        NSMutableArray *disks = [NSMutableArray new];
        NSError *error = nil;
        // Image workers have a blank first disk and a projection on disk two.
        NSMutableArray<NSURL *> *blanks=[NSMutableArray array];
        for (int i=3;i<=4;i++) {
            NSURL *url=[NSURL fileURLWithPath:@(argv[i])];
            BOOL blank=worker && !strcmp(argv[i],"-");
            if (blank) {
                url=[boot URLByAppendingPathExtension:@(i).stringValue];
                if (![[NSMutableData dataWithLength:1048576] writeToURL:url options:NSDataWritingWithoutOverwriting error:&error]) check(error);
                [blanks addObject:url];
            }
            VZDiskImageStorageDeviceAttachment *disk = [[VZDiskImageStorageDeviceAttachment alloc]
                initWithURL:url readOnly:blank
                cachingMode:VZDiskImageCachingModeAutomatic
                synchronizationMode:VZDiskImageSynchronizationModeFsync error:&error];
            check(error);
            [disks addObject:[[VZVirtioBlockDeviceConfiguration alloc] initWithAttachment:disk]];
        }
#ifdef CADET_ONLY_WORKER
        NSURL *volume=[NSURL fileURLWithPath:@(argv[6])];
        VZDiskImageStorageDeviceAttachment *identity=[[VZDiskImageStorageDeviceAttachment alloc]
            initWithURL:volume readOnly:!createVolume cachingMode:VZDiskImageCachingModeAutomatic
            synchronizationMode:VZDiskImageSynchronizationModeFsync error:&error];
        check(error);
        [disks addObject:[[VZVirtioBlockDeviceConfiguration alloc] initWithAttachment:identity]];
#endif
        c.storageDevices = disks;
        if (![c validateWithError:&error]) check(error);
        owner = [Machine new];
        machine = [[VZVirtualMachine alloc] initWithConfiguration:c];
        machine.delegate = owner;
        signal(SIGPIPE,SIG_IGN);
#ifdef CADET_DMA_TRIAL
        alarm(12);
#else
        if (pipe(wake)) return 1;
        testStaleReply=getenv("CADET_TEST_STALE_REPLY")!=NULL;
        streams=dispatch_queue_create("cadet.session",DISPATCH_QUEUE_SERIAL);
#endif
        listener=[VZVirtioSocketListener new];
        listener.delegate=owner;
        [(VZVirtioSocketDevice *)machine.socketDevices.firstObject setSocketListener:listener forPort:9004];
        [machine startWithCompletionHandler:^(NSError *e){
            unlink(boot.fileSystemRepresentation);
            for (NSURL *url in blanks) unlink(url.fileSystemRepresentation);
            check(e);
        }];
        dispatch_main();
    }
}
