// Private VZ console, matching the EL0 farm's bounded message format.
// No path, executable, CPU grant or network destination comes from a job.
typedef uint64_t Word;
typedef struct {
    pid_t pid;
    int uart,nic,lock;
    Word hz;
    NSString *folder,*child;
    BOOL disposable;
} Guest;
static NSString *root,*resources;
static NSData *parentPin;
static NSString *identityVolume;
static BOOL creating,fixture;
static NSString *stationID;
static void status(NSString *text);
static int privateLock(NSString *path) {
    int fd=open(path.fileSystemRepresentation,O_CREAT|O_WRONLY|O_NOFOLLOW|O_CLOEXEC,0600);
    if (fd<0 || flock(fd,LOCK_EX|LOCK_NB)) {
        if (fd>=0) close(fd);
        require(NO,@"Station or disk already in use");
    }
    return fd;
}
static void privateDirectory(NSString *dir,BOOL create) {
    if (create) mkdir(dir.fileSystemRepresentation,0700);
    struct stat st;
    require(!lstat(dir.fileSystemRepresentation,&st) && S_ISDIR(st.st_mode) &&
            !(st.st_mode&077) && st.st_uid==getuid(),@"Expected a private Station directory");
}
static void retire(Guest *g) {
    if (g->pid>0) {
        close(g->uart); close(g->nic);
        // VZ terminates on console or private NIC EOF, even during a guest wait.
        int result;
        for (int i=0;;i++) {
            pid_t p=waitpid(g->pid,&result,WNOHANG);
            if (p==g->pid || (p<0 && errno!=EINTR)) break;
            if (i==100) kill(g->pid,SIGKILL);
            usleep(10000);
        }
        g->pid=0;
    }
    if (g->disposable && g->folder) {
        for (NSString *name in @[@"shared.raw",@"shared.provisioned",@"running.lock"])
            unlink([g->folder stringByAppendingPathComponent:name].fileSystemRepresentation);
        rmdir(g->folder.fileSystemRepresentation);
    }
    if (g->lock>=0) close(g->lock);
    g->lock=-1; g->folder=nil; g->disposable=NO;
}
static NSData *asset(NSString *name) {
    NSData *data=[NSData dataWithContentsOfFile:[resources stringByAppendingPathComponent:name]];
    require(data.length>0 && data.length<=65536,@"Missing bundled actor");
    return data;
}
static void sendImage(int fd,NSData *data) {
    const uint8_t *p=data.bytes;
    NSMutableData *encoded=[NSMutableData data];
    for (NSUInteger i=0;i<data.length;) {
        NSUInteger n=1;
        if (p[i]==0) {
            while (n<255 && i+n<data.length && !p[i+n]) ++n;
            const uint8_t run[]={0,(uint8_t)n};
            [encoded appendBytes:run length:2];
        } else {
            while (i+n<data.length && p[i+n]) ++n;
            [encoded appendBytes:p+i length:n];
        }
        i+=n;
    }
    sendData(fd,encoded);
}
static void words(Guest *g,Word a,Word b,Word c,Word d,Word e) {
    Word msg[]={a,b,c,d,e};
    transmit(g->uart,msg,sizeof msg);
}
static Word word(Guest *g) {
    Word value;
    receiveBytes(g->uart,&value,8,nowMS()+15000);
    return value;
}
static void boot(Guest *g,NSString *saved,int cpus) {
    NSString *dir=[root stringByAppendingPathComponent:@"projections"];
    privateDirectory(dir,YES);
    g->child=saved?:nonce();
    require(identifier(g->child),@"Unknown Space");
    g->folder=[dir stringByAppendingPathComponent:g->child];
    if (!saved) {
        require(!mkdir(g->folder.fileSystemRepresentation,0700),@"Cannot create a private projection");
        g->disposable=YES;
    }
    privateDirectory(g->folder,NO);
    g->lock=privateLock([g->folder stringByAppendingPathComponent:@"running.lock"]);
    NSString *volume=[g->folder stringByAppendingPathComponent:@"shared.raw"];
    if (!saved) {
        int fd=open(volume.fileSystemRepresentation,O_CREAT|O_EXCL|O_WRONLY,0600);
        BOOL ok=fd>=0 && !ftruncate(fd,1048576) && !fsync(fd);
        if (fd>=0) close(fd);
        require(ok && [NSData.data writeToFile:[g->folder stringByAppendingPathComponent:@"shared.provisioned"]
                            options:NSDataWritingWithoutOverwriting error:nil],@"Cannot provision guest disk");
    }
    struct stat st;
    require(!lstat(volume.fileSystemRepresentation,&st) && S_ISREG(st.st_mode) &&
            st.st_uid==getuid() && st.st_size==1048576,@"Missing projection volume");
    int a[2],b[2];
    require(!socketpair(AF_UNIX,SOCK_STREAM,0,a),@"Cannot create console");
    if (socketpair(AF_UNIX,SOCK_STREAM,0,b)) {
        close(a[0]); close(a[1]); require(NO,@"Cannot create NIC");
    }
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions,a[1],0);
    posix_spawn_file_actions_adddup2(&actions,a[1],1);
    posix_spawn_file_actions_adddup2(&actions,b[1],3);
    posix_spawn_file_actions_addinherit_np(&actions,2);
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr,POSIX_SPAWN_CLOEXEC_DEFAULT);
    NSString *program=[NSBundle.mainBundle pathForAuxiliaryExecutable:@"machine"];
    NSString *image=[resources stringByAppendingPathComponent:@"paired.img"];
    char count[8]; snprintf(count,sizeof count,"%d",cpus);
    char *args[]={(char *)program.fileSystemRepresentation,count,(char *)image.fileSystemRepresentation,
                  "-",(char *)volume.fileSystemRepresentation,"3",(char *)identityVolume.fileSystemRepresentation,
                  fixture?(creating?"test-create":"test"):(creating?"create":"open"),NULL};
    char *env[]={"PATH=/usr/bin:/bin",NULL};
    pid_t pid;
    int rc=posix_spawn(&pid,args[0],&actions,&attr,args,env);
    posix_spawnattr_destroy(&attr); posix_spawn_file_actions_destroy(&actions);
    close(a[1]); close(b[1]);
    if (rc) { close(a[0]); close(b[0]); require(NO,@"Could not start Virtualization helper"); }
    g->pid=pid; g->uart=a[0]; g->nic=b[0];
    tune(g->uart); tune(g->nic);
    require(word(g)==cpus,@"Guest CPU count mismatch");
    g->hz=word(g);
    require(g->hz>=10000 && g->hz<=100000000 && word(g)==1,@"Expected paired Keel guest");
    Word i=0;
    for (NSString *name in @[@"nic",@"ipv4",@"udp",@"service"]) {
        NSData *data=asset([NSString stringWithFormat:@"client-%@.elf",name]);
        Word size=data.length;
        BOOL udp=[name isEqual:@"udp"];
        Word extension=0;
        if (udp) transmit(g->uart,&extension,8);
        transmit(g->uart,&size,8);
        sendImage(g->uart,data);
        if (udp) {
            require(word(g)==0x4341444554494431ULL,@"Missing identity request");
            require(parentPin.length==32,@"Missing peer pin");
            sendData(g->uart,parentPin);
            Word mode=creating;
            transmit(g->uart,&mode,8);
        }
        require(word(g)==++i,@"Guest network actor failed");
    }
    for (i=1;i<=4;i++) {
        words(g,-9,0,i,g->hz,0);
        Word sample[16];
        receiveBytes(g->uart,sample,sizeof sample,nowMS()+15000);
        require(sample[1]==(Word)-9 && sample[3+i]>0,@"Guest network grant failed");
    }
    // Read the public key computed by the same actor that opens the link.
    for (int attempt=0;attempt<100;attempt++) {
        words(g,7,0,0,0,0);
        Word ready=word(g);
        require(ready!=2,@"Guest refused the identity Space");
        if (ready==1) {
            uint8_t publicKey[32];
            receiveBytes(g->uart,publicKey,32,nowMS()+5000);
            NSString *name=hex([NSData dataWithBytes:publicKey length:32]);
            require(!stationID || [stationID isEqual:name],@"Station identity changed");
            stationID=name;
            return;
        }
        usleep(1000);
    }
    require(NO,@"Guest identity unavailable");
}
static BOOL admit(Guest *g, Wire *w, Word mode, NSString *space, NSData *permit, NSData *elf) {
    words(g,3,mode==5?8:32,40,elf.length,mode);
    sendData(g->uart,bytes(space));
    if (mode>=4) sendData(g->uart,bytes(g->child));
    sendData(g->uart,w->key);
    sendData(g->uart,bytes(w->challenges));
    sendData(g->uart,permit);
    return word(g)==1;
}
static void install(Guest *g,Wire *w,Word mode,NSString *space,NSData *permit) {
    NSData *elf=asset(mode==5?@"reconcile.elf":@"policy-entry.elf");
    require(admit(g,w,mode,space,permit,elf),@"Keel guest rejected the job permit");
    if (mode==4) g->disposable=NO;
    sendImage(g->uart,elf);
    if (mode>=4) {
        NSData *journal=asset(@"projection-entry.elf");
        require(journal.length<=65535,@"Oversized journal entry");
        uint16_t size=journal.length;
        transmit(g->uart,&size,2);
        sendImage(g->uart,journal);
    }
}
static NSDictionary *phase(Guest *g,Wire *w,Word op,Word mode) {
    uint64_t start=w->frames,end=nowMS()+75000;
    if (op!=3) words(g,op,0,0,0,0);
    while (waitFor(g->uart,g->nic,end)==g->nic) {
        @autoreleasepool { relayFrame(w,g->nic,MIN(end,nowMS()+12000)); }
    }
    Word result=word(g);
    if (result==(Word)-1)
        require(NO,[NSString stringWithFormat:@"Guest stopped at step %llu",word(g)]);
    require(result==(op==3?1:op+1),@"Unexpected guest phase");
    Word m[11];
    receiveBytes(g->uart,m,sizeof m,end);
    require(m[1]+(op==3)==w->frames-start && m[4]<=240,@"Guest traffic mismatch");
    if (op!=4) return nil;
    require(word(g)==0,@"Worker cannot reassign tickets");
    Word packed=mode?word(g):0;
    Word batches=packed&255, merges=(packed>>8)&255, stored=(packed>>16)&255;
    Word duplicates=(packed>>24)&255, fenced=(packed>>32)&255, retried=packed>>56;
    if (mode==5)
        require((packed>>48&255)==1 && (packed>>40&255)==stored+duplicates+fenced &&
                m[1]==1+batches+retried && !m[4] && !m[5] && !m[7],@"Incomplete guest replay");
    else if (mode) require(m[4]==stored+duplicates+fenced,@"Incomplete guest publication");
    NSMutableArray *trace=[NSMutableArray array],*spans=[NSMutableArray array];
    if (mode) {
        for (Word i=0;i<m[4];i++) {
            Word v=word(g);
            [trace addObject:@[@(v&255),@((v>>8)&63),@((v>>14)&0x1ffffff),@(v>>39)]];
        }
        Word n=word(g);
        require(n<=batches,@"Invalid guest timeline");
        while (n--) {
            Word v=word(g);
            [spans addObject:@[@(v>>50),@(v&0x1ffffff),@((v>>25)&0x1ffffff)]];
        }
    }
    double hz=g->hz;
    NSMutableDictionary *report=[@{@"state":@"done",@"moves":@0,@"reclaimed":@[],
        @"requests":@(m[1]),@"tiles":@(m[4]),@"waves":@(m[5]),@"peak":@(m[6]),
        @"time":@(m[0]/hz),@"waiting":@(m[2]/hz),@"policy":@(m[3]/hz),
        @"charge":@(m[7]/hz),@"common":@(m[8]/hz),@"first":@(m[9]/hz),@"last":@(m[10]/hz),
        @"batches":@(batches),@"merges":@(merges),@"stored":@(stored),@"duplicates":@(duplicates),
        @"fenced":@(fenced),@"retried":@(retried),@"trace":trace,@"spans":spans} mutableCopy];
    if (mode>=4) report[@"projection"]=g->child;
    if (mode==5) report[@"engine"]=@"spark";
    return report;
}
