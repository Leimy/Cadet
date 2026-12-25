// One run of the split-root SPARK painter. The host never runs the supplied ELF.
#import <Virtualization/Virtualization.h>
#include <unistd.h>
#include <poll.h>
#include <errno.h>

static void fail(NSString *reason) {
    fprintf(stderr, "Cadet: %s\n", reason.UTF8String);
    exit(1);
}
enum { Width=384, Height=240, Slot=65536, Limit=32764 };
static NSURL *boot, *destination;
static VZVirtualMachine *vm;
static VZVirtioSocketListener *listener;
static VZVirtioSocketConnection *channel;
static NSMutableData *frame;

static NSData *install(unsigned theme) {
    NSMutableData *image = [NSMutableData dataWithContentsOfFile:@"build/display/vz.img"];
    if (image.length <= Slot+Limit+4 ||
        memcmp((char *)image.bytes+Slot,(char[Limit+4]){0},Limit+4))
        fail(@"Bad Keel template");
    // Match display/painter.ld. Exactly one read-only, position-independent segment.
    uint8_t elf[65537];
    size_t n=fread(elf,1,sizeof elf,stdin);
    const uint8_t ident[]={0x7f,'E','L','F',2,1,1};
    const uint16_t kind[]={2,183,1,0};
    const uint16_t sizes[]={64,56,1};
    uint64_t length;
    if (ferror(stdin) || n<120 || n>65536) fail(@"Invalid painter length");
    memcpy(&length,elf+96,8);
    const uint64_t program[]={0x500000001ULL,4096,0,0,length,length,4096};
    if (memcmp(elf,ident,sizeof ident) || memcmp(elf+16,kind,sizeof kind) ||
        memcmp(elf+24,(uint64_t[]){0,64},16) || memcmp(elf+52,sizes,sizeof sizes) ||
        memcmp(elf+64,program,sizeof program) || length<4 || length>Limit || length+4096>n)
        fail(@"Expected a single AArch64 painter segment");
    memcpy((char *)image.mutableBytes+Slot,elf+4096,length);
    memcpy((char *)image.mutableBytes+Slot+Limit,&theme,4);
    return image;
}
static void receiveAll(int fd, void *p, size_t length) {
    while (length) {
        ssize_t n=read(fd,p,length);
        if (n<0 && errno==EINTR) continue;
        if (n<0 && errno==EAGAIN) {
            struct pollfd event={fd,POLLIN,0};
            if (poll(&event,1,5000)>0) continue;
        }
        if (n<=0) fail(@"Incomplete vsock frame");
        p=(char *)p+n;
        length-=n;
    }
}
static void receiveFrame(int fd) {
    NSMutableData *pixels=[NSMutableData dataWithLength:Width*Height*4];
    for (uint32_t y=0;y<Height;y++) {
        uint8_t tag;
        uint32_t rect[5];
        receiveAll(fd,&tag,1);
        receiveAll(fd,rect,sizeof rect);
        if (tag!='y' || memcmp(rect,(uint32_t[]){0,0,y,Width,y+1},sizeof rect))
            fail(@"Invalid surface rectangle");
        uint8_t *row=(uint8_t *)pixels.mutableBytes+4*Width*y;
        receiveAll(fd,row,4*Width);
        for (int i=3;i<4*Width;i+=4) if (row[i]!=255) fail(@"Invalid opacity");
    }
    uint8_t flush;
    receiveAll(fd,&flush,1);
    if (flush!='v') fail(@"Missing frame flush");
    dispatch_async(dispatch_get_main_queue(), ^{
        frame=pixels;
        if (write(fd,"\006",1)!=1) fail(@"Cannot acknowledge frame");
    });
}
@interface Host : NSObject <VZVirtualMachineDelegate,VZVirtioSocketListenerDelegate>
@end
@implementation Host
- (BOOL)listener:(VZVirtioSocketListener *)sender shouldAcceptNewConnection:(VZVirtioSocketConnection *)connection
        fromSocketDevice:(VZVirtioSocketDevice *)device {
    if (channel) return NO;
    channel=connection;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        receiveFrame(connection.fileDescriptor);
    });
    return YES;
}
- (void)guestDidStopVirtualMachine:(VZVirtualMachine *)machine {
    NSError *error=nil;
    if (!frame) fail(@"Keel stopped before delivering a frame");
    if (![frame writeToURL:destination options:NSDataWritingAtomic error:&error])
        fail(error.localizedDescription);
    exit(0);
}
- (void)virtualMachine:(VZVirtualMachine *)machine didStopWithError:(NSError *)e {
    fail(e.localizedDescription);
}
@end
static Host *owner;
static void cleanup(void) { if (boot) unlink(boot.fileSystemRepresentation); }

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc!=4) return 2;
        NSUInteger theme=[@[@"dusk",@"night",@"dawn"] indexOfObject:@(argv[1])];
        if (theme==NSNotFound) return 2;
        NSData *image=install((unsigned)theme);
        destination=[NSURL fileURLWithPath:@(argv[2])];
        boot=[NSURL fileURLWithPath:[@(argv[3]) stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        NSError *error=nil;
        if (![image writeToURL:boot options:NSDataWritingWithoutOverwriting error:&error])
            fail(error.localizedDescription);
        atexit(cleanup);
        VZVirtualMachineConfiguration *c=[VZVirtualMachineConfiguration new];
        c.CPUCount=1;
        c.memorySize=1ULL<<30;
        c.bootLoader=[[VZLinuxBootLoader alloc] initWithKernelURL:boot];
        c.socketDevices=@[[[VZVirtioSocketDeviceConfiguration alloc] init]];
        if (![c validateWithError:&error]) fail(error.localizedDescription);
        vm=[[VZVirtualMachine alloc] initWithConfiguration:c];
        owner=[Host new];
        vm.delegate=owner;
        listener=[VZVirtioSocketListener new];
        listener.delegate=owner;
        VZVirtioSocketDevice *device=(VZVirtioSocketDevice *)vm.socketDevices.firstObject;
        [device setSocketListener:listener forPort:9004];
        [vm startWithCompletionHandler:^(NSError *e){ if (e) fail(e.localizedDescription); }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,10*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
            fail(@"Keel did not complete the frame within ten seconds");
        });
        dispatch_main();
    }
}
