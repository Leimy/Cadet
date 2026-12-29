#import <Cocoa/Cocoa.h>
#import <Virtualization/Virtualization.h>
#include <CommonCrypto/CommonHMAC.h>
#include <arpa/inet.h>
#include <netinet/tcp.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <poll.h>
#include <spawn.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include "worker-wire.inc"
#include "worker-guest.inc"

static NSString *instance,*address;
static NSTextField *publicLabel;
static NSTextField *stateLabel,*detail;
static int cpus;
static void status(NSString *text) {
    fprintf(stderr,"%s\n",text.UTF8String);
    if (stateLabel) dispatch_async(dispatch_get_main_queue(),^{ stateLabel.stringValue=text; });
}
static NSString *directory(NSString *child) {
    require(identifier(child),@"Invalid child");
    return [root stringByAppendingPathComponent:[@"projections" stringByAppendingPathComponent:child]];
}
static NSString *offer(NSString *space,NSString *child) {
    NSString *path=[directory(child) stringByAppendingPathComponent:@"delivery"];
    struct stat st;
    if (lstat(path.fileSystemRepresentation,&st) || !S_ISREG(st.st_mode) || st.st_size>=4096) return nil;
    NSData *data=[NSData dataWithContentsOfFile:path];
    NSDictionary *row=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
    if (![row isKindOfClass:NSDictionary.class] || ![row[@"space"] isEqual:space] ||
        ![row[@"projection"] isEqual:child]) return nil;
    return row[@"state"];
}
static void mark(NSString *space,NSString *child,NSString *state) {
    NSString *dir=directory(child),*path=[dir stringByAppendingPathComponent:@"delivery"];
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"space":space,@"projection":child,@"state":state}
                                                  options:0 error:nil];
    require([data writeToFile:path options:NSDataWritingAtomic error:nil],@"Cannot record delivery");
    for (NSString *target in @[path,dir]) {
        int fd=open(target.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW);
        BOOL ok=fd>=0 && !fsync(fd);
        if (fd>=0) close(fd);
        require(ok,@"Cannot sync delivery");
    }
}
static NSString *localAddress(void) {
    struct ifaddrs *all=NULL;
    require(!getifaddrs(&all),@"No network interface");
    NSString *chosen=nil;
    NSString *preferred=[[NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:@"address"]
        encoding:NSASCIIStringEncoding error:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    for (struct ifaddrs *p=all;p;p=p->ifa_next) {
        if (!p->ifa_addr || p->ifa_addr->sa_family!=AF_INET || !(p->ifa_flags&IFF_UP) ||
            (p->ifa_flags&IFF_LOOPBACK) || strncmp(p->ifa_name,"en",2)) continue;
        NSString *ip=@(inet_ntoa(((struct sockaddr_in *)p->ifa_addr)->sin_addr));
        if (!chosen) chosen=ip;
        if ([ip isEqual:preferred]) { chosen=ip; break; }
    }
    freeifaddrs(all);
    require(chosen && (!preferred.length || [preferred isEqual:chosen]),@"Paired LAN address unavailable. Check your network or pair again.");
    return chosen;
}
static int listener(void) {
    int fd=socket(AF_INET,SOCK_STREAM,0),yes=1;
    struct sockaddr_in a={.sin_len=sizeof a,.sin_family=AF_INET,.sin_port=htons(49741)};
    require(fd>=0 && inet_pton(AF_INET,address.UTF8String,&a.sin_addr)==1,@"LAN unavailable");
    setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&yes,sizeof yes);
    if (bind(fd,(struct sockaddr *)&a,sizeof a) || listen(fd,4)) {
        close(fd); require(NO,@"Port 49741 unavailable. Is another worker running?");
    }
    return fd;
}
static void job(Guest *g,Wire *w,int server,struct sockaddr_in client,BOOL *used) {
    NSDictionary *request=command(w,4000);
    NSString *action=request[@"action"];
    BOOL replay=[action isEqual:@"merge"],query=[action isEqual:@"status"];
    require(query || replay || [action isEqual:@"paint"] || [action isEqual:@"sum"],@"Unknown operation");
    NSMutableDictionary *reply=[@{@"state":@"available",@"station":stationID,@"pid":@(g->pid),
        @"workers":@(cpus==34?32:0),@"cpus":@(cpus),@"paintVersion":@7,@"rays":@4,
        @"mergeVersion":@2,@"rejoinVersion":@2,@"permitVersion":@4,@"instance":instance} mutableCopy];
    if (query && request[@"projection"]) {
        require(identifier(request[@"space"]),@"Invalid parent");
        reply[@"publication"]=offer(request[@"space"],request[@"projection"])?:@"missing";
    }
    if (replay) {
        struct sockaddr_in here={.sin_len=sizeof here,.sin_family=AF_INET};
        inet_pton(AF_INET,address.UTF8String,&here.sin_addr);
        w->datagram=YES;
        w->link=socket(AF_INET,SOCK_DGRAM,0);
        socklen_t len=sizeof here;
        require(w->link>=0 && !bind(w->link,(struct sockaddr *)&here,len) &&
                !getsockname(w->link,(struct sockaddr *)&here,&len),@"UDP unavailable");
        reply[@"port"]=@(ntohs(here.sin_port));
    }
    respond(w,reply);
    if (query) return;
    if (!replay) {
        require(cpus==34,@"This Mac offers recovery only");
        struct sockaddr_in other;
        socklen_t len=sizeof other;
        waitFor(server,-1,nowMS()+5000);
        w->link=accept(server,(struct sockaddr *)&other,&len);
        require(w->link>=0 && client.sin_addr.s_addr==other.sin_addr.s_addr,@"Different peer address");
        tune(w->link);
    }
    NSDictionary *spec=command(w,5000);
    NSString *space=spec[@"space"],*child=spec[@"projection"];
    require(identifier(space),@"Invalid parent");
    NSData *permit=tagBytes(spec[@"permit"]);
    BOOL track=[spec[@"track"] boolValue];
    Word mode=replay?5:[action isEqual:@"sum"]?0:[spec[@"volatile"] boolValue]?3:4;
    require(!track || mode>=4,@"Invalid tracking mode");
    if (replay) {
        require(identifier(child) && ![space isEqual:child],@"Invalid projection");
        if (track) require(offer(space,child)!=nil,@"Unregistered projection");
        NSInteger port=[spec[@"port"] integerValue];
        require(port>=1024 && port<=65535,@"Invalid reply port");
        client.sin_port=htons(port);
        require(!connect(w->link,(struct sockaddr *)&client,sizeof client) &&
                [packet(w,nowMS()+3000) isEqual:bytes(@"open")],@"No parent invitation");
        *used=YES;
        retire(g);
        status(@"Reopening the saved projection…");
        boot(g,child,10);
    }
    putPacket(w,bytes(@"hello"));
    require([packet(w,nowMS()+3000) isEqual:bytes(@"ready")],@"No parent route");
    *used=YES;
    install(g,w,mode,space,permit);
    status(replay?@"Reconciling in the SPARK guest…":@"Running the paired job…");
    phase(g,w,3,mode);
    if (track && !replay) mark(space,g->child,@"pending");
    NSMutableDictionary *ready=[@{@"state":@"ready",@"pid":@(g->pid)} mutableCopy];
    if (track || replay) ready[@"projection"]=g->child;
    respond(w,ready);
    require([command(w,30000)[@"action"] isEqual:@"go"],@"Expected start");
    NSDictionary *report=phase(g,w,4,mode);
    respond(w,report);
    if (!mode) {
        require([command(w,30000)[@"action"] isEqual:@"control"],@"Expected control");
        phase(g,w,5,mode);
        respond(w,@{@"state":@"computed"});
        require([command(w,30000)[@"action"] isEqual:@"report"],@"Expected report");
        words(g,6,0,0,0,0);
        Word count=word(g);
        require(count>0 && count<=240,@"Invalid checksum count");
        NSMutableArray *sums=[NSMutableArray array];
        while (count--) [sums addObject:@(word(g))];
        respond(w,@{@"state":@"control",@"sums":sums});
    }
    words(g,0,0,0,0,0);
    Word refunds[40];
    receiveBytes(g->uart,refunds,sizeof refunds,nowMS()+10000);
    child=g->child;
    retire(g);
    respond(w,@{@"state":@"retired"});
    NSDictionary *ack=command(w,5000);
    require([ack[@"action"] isEqual:@"closed"],@"Waiting for acknowledgement");
    if (track) {
        require([space isEqual:ack[@"space"]] && [child isEqual:ack[@"projection"]],@"Unmatched receipt");
        mark(space,child,@"settled");
        respond(w,@{@"state":@"settled",@"space":space,@"projection":child});
    }
    NSString *result=[NSString stringWithFormat:@"%@ stored   ·   %@ duplicates   ·   %@ superseded",
                      report[@"stored"],report[@"duplicates"],report[@"fenced"]];
    if (detail) dispatch_async(dispatch_get_main_queue(),^{detail.stringValue=result;});
    status(result);
}
static NSData *loadPrivate(NSString *name) {
    NSString *file=[[root stringByAppendingPathComponent:@"runtime"] stringByAppendingPathComponent:name];
    struct stat st;
    require(!lstat(file.fileSystemRepresentation,&st) && S_ISREG(st.st_mode) && st.st_uid==getuid() &&
            !(st.st_mode&077) && st.st_size==32,@"No private pairing. Run the Cadet pairing command on your desktop.");
    NSData *key=[NSData dataWithContentsOfFile:file];
    require(key.length==32,@"Cannot read pairing");
    return key;
}
// Only an explicit enrollment can attach a new writable volume. Normal
// starts fail closed and open the existing identity Space read-only.
static NSString *finalVolume;
static void publishVolume(void) {
    if (!creating) return;
    require(!renamex_np(identityVolume.fileSystemRepresentation,finalVolume.fileSystemRepresentation,RENAME_EXCL),
            @"Could not publish identity Space");
    identityVolume=finalVolume;
    creating=NO;
}
static void volume(BOOL enroll) {
    NSString *runtime=[root stringByAppendingPathComponent:@"runtime"];
    privateDirectory(runtime,enroll);
    identityVolume=[runtime stringByAppendingPathComponent:@"identity.raw"];
    creating=NO;
    struct stat st;
    if (lstat(identityVolume.fileSystemRepresentation,&st)<0 && errno==ENOENT && enroll) {
        creating=YES;
        finalVolume=identityVolume;
        identityVolume=[finalVolume stringByAppendingPathExtension:NSUUID.UUID.UUIDString];
        int fd=open(identityVolume.fileSystemRepresentation,O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW,0600);
        require(fd>=0,@"Cannot provision identity volume");
        BOOL ok=!ftruncate(fd,1048576) && !fsync(fd);
        close(fd);
        if (!ok) unlink(identityVolume.fileSystemRepresentation);
        require(ok,@"Cannot flush identity volume");
    }
    require(!lstat(identityVolume.fileSystemRepresentation,&st) && S_ISREG(st.st_mode) &&
            st.st_uid==getuid() && !(st.st_mode&077) && st.st_size==1048576,@"Missing identity Space");
}
static void enroll(BOOL allowCreate) {
    privateDirectory(root,YES);
    volume(allowCreate);
    parentPin=[NSMutableData dataWithLength:32]; // enrollment has no peer
    Guest g={.lock=-1};
    @try {
        boot(&g,nil,10);
        retire(&g);
        publishVolume();
        puts(stationID.UTF8String);
    } @finally {
        retire(&g);
        if (creating) unlink(identityVolume.fileSystemRepresentation);
    }
}
static void serve(void) {
    privateDirectory(root,YES);
    privateDirectory([root stringByAppendingPathComponent:@"runtime"],NO);
    NSData *key=loadPrivate(@"pair");
    volume(NO);
    parentPin=loadPrivate(@"desktop-v2.pub");
    address=localAddress();
    instance=nonce();
    int guard=privateLock([root stringByAppendingPathComponent:@"running.lock"]),server=-1;
    Guest g={.lock=-1};
    @try {
        server=listener();
        while (!stopping) @autoreleasepool {
            if (!g.pid) {
                status(@"Booting Keel…");
                boot(&g,nil,cpus);
                NSString *name=stationID;
                dispatch_async(dispatch_get_main_queue(),^{publicLabel.stringValue=name;});
                status([NSString stringWithFormat:@"Ready on %@   ·   %d CPUs   ·   %@",address,cpus,
                        cpus==34?@"32 workers":@"recovery only"]);
            }
            require(waitFor(server,g.uart,UINT64_MAX)==server,@"Guest stopped");
            struct sockaddr_in client;
            socklen_t len=sizeof client;
            Wire w={.control=accept(server,(struct sockaddr *)&client,&len),.link=-1};
            if (w.control<0) continue;
            BOOL used=NO;
            @try {
                tune(w.control);
                handshake(&w,key);
                job(&g,&w,server,client,&used);
            } @catch(NSException *e) {
                if (used) status(e.reason);
                else status(@"Ready   ·   Unrecognized request declined");
                if (used) @try { respond(&w,@{@"state":@"failed"}); } @catch(NSException *ignored) {}
            } @finally {
                close(w.control);
                if (w.link>=0) close(w.link);
                if (used) retire(&g);
            }
        }
    } @finally {
        retire(&g);
        if (server>=0) close(server);
        close(guard);
    }
}

// Disposable VZ boots, no listener and no real pairing or user disks.
static void exercise(void) {
    root=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    privateDirectory(root,YES);
    fixture=YES;
    parentPin=bytes(nonce());
    NSString *space=nonce(),*challenge=[nonce() stringByAppendingString:nonce()];
    NSData *key=bytes(nonce());
    NSString *prefix=[NSString stringWithFormat:@"cadet/worker/1/%@/permit/5",challenge];
    for (int trial=0;trial<5;trial++) @autoreleasepool {
        Guest g={.lock=-1};
        @try {
            volume(trial==0);
            boot(&g,nil,10);
            require(stationID.length==64,@"Missing public key");
            Wire w={.key=key,.challenges=challenge};
            NSData *tag=mac(trial==4?bytes(nonce()):key,prefix,bytes([space stringByAppendingString:g.child]));
            if (trial==3) w.challenges=[nonce() stringByAppendingString:nonce()];
            if (trial==2) g.child=nonce();
            BOOL allowed=admit(&g,&w,5,trial==1?nonce():space,tag,asset(@"reconcile.elf"));
            require(allowed==(trial==0),@"Permit check failed");
        } @finally { retire(&g); }
        publishVolume();
    }
    int fd=open(identityVolume.fileSystemRepresentation,O_RDWR|O_NOFOLLOW);
    unsigned char b;
    require(fd>=0 && pread(fd,&b,1,480)==1,@"Read disposable Space");
    b ^= 1;
    require(pwrite(fd,&b,1,480)==1 && !fsync(fd),@"Change disposable Space");
    close(fd);
    Guest broken={.lock=-1};
    BOOL rejected=NO;
    @try { boot(&broken,nil,10); }
    @catch (NSException *err) { rejected=[err.reason isEqual:@"Guest refused the identity Space"]; }
    @finally { retire(&broken); }
    require(rejected,@"Damaged Space did not fail closed");
    unlink(identityVolume.fileSystemRepresentation);
    rmdir([root stringByAppendingPathComponent:@"runtime"].fileSystemRepresentation);
    rmdir([root stringByAppendingPathComponent:@"projections"].fileSystemRepresentation);
    rmdir(root.fileSystemRepresentation);
    puts("PASS stable X25519 identity across five paired Keel boots, corrupt Space rejected, HMAC interoperability, wrong parent, child, session and key rejected");
}

@interface Station : NSObject<NSApplicationDelegate>
@property(strong) NSWindow *window;
@property BOOL running;
@end
@implementation Station
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    self.window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,490,244)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    self.window.title=@"Cadet Station";
    NSView *v=self.window.contentView;
    NSTextField *title=[NSTextField labelWithString:@"Cadet Station"];
    title.font=[NSFont systemFontOfSize:25 weight:NSFontWeightSemibold];
    title.frame=NSMakeRect(24,180,400,36); [v addSubview:title];
    stateLabel=[NSTextField wrappingLabelWithString:@"Starting…"];
    stateLabel.frame=NSMakeRect(25,117,443,51); stateLabel.selectable=YES;
    stateLabel.font=[NSFont systemFontOfSize:15]; [v addSubview:stateLabel];
    detail=[NSTextField labelWithString:@"Waiting for your paired Cadet desktop"];
    detail.frame=NSMakeRect(25,94,440,24); detail.textColor=NSColor.secondaryLabelColor;
    [v addSubview:detail];
    publicLabel=[NSTextField labelWithString:@""];
    publicLabel.frame=NSMakeRect(25,72,446,20); publicLabel.selectable=YES;
    publicLabel.font=[NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    publicLabel.toolTip=@"Station public key (X25519)"; [v addSubview:publicLabel];
    NSTextField *hint=[NSTextField wrappingLabelWithString:@"Guest data encrypted. Job metadata visible.\nQuit to stop the guest and close the listener."];
    hint.frame=NSMakeRect(25,22,336,44); hint.textColor=NSColor.secondaryLabelColor;
    [v addSubview:hint];
    NSButton *quit=[NSButton buttonWithTitle:@"Quit Station" target:NSApp action:@selector(terminate:)];
    quit.frame=NSMakeRect(352,28,116,34); [v addSubview:quit];
    NSMenu *menu=[NSMenu new],*app=[NSMenu new];
    [app addItemWithTitle:@"Quit Cadet Station" action:@selector(terminate:) keyEquivalent:@"q"];
    [menu addItemWithTitle:@"Station" action:nil keyEquivalent:@""].submenu=app;
    NSApp.mainMenu=menu;
    [self.window center]; [self.window makeKeyAndOrderFront:nil]; [NSApp activate];
    self.running=YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        @autoreleasepool {
            @try { serve(); } @catch(NSException *e) { status(e.reason); }
            dispatch_async(dispatch_get_main_queue(),^{
                self.running=NO;
                detail.stringValue=@"Station offline";
                if (stopping) [NSApp replyToApplicationShouldTerminate:YES];
            });
        }
    });
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    if (!self.running) return NSTerminateNow;
    stopping=1;
    return NSTerminateLater;
}
@end
int main(int argc,char **argv) {
    @autoreleasepool {
        umask(077);
        signal(SIGPIPE,SIG_IGN);
        root=[NSHomeDirectory() stringByAppendingPathComponent:@".cadet-worker"];
        resources=NSBundle.mainBundle.resourcePath;
        cpus=VZVirtualMachineConfiguration.maximumAllowedCPUCount>=34?34:10;
        if (argc==2 && (!strcmp(argv[1],"--identity") || !strcmp(argv[1],"--public"))) {
            @try { enroll(!strcmp(argv[1],"--identity")); } @catch(NSException *e) { fprintf(stderr,"%s\n",e.reason.UTF8String); return 1; }
            return 0;
        }
        if (argc==2 && !strcmp(argv[1],"--check")) {
            @try { exercise(); } @catch(NSException *e) { status(e.reason); return 1; }
            return 0;
        }
        Station *app=[Station new];
        [NSApplication sharedApplication].delegate=app;
        [NSApp run];
    }
    return 0;
}
