// The app owns a single controller. The controller serializes one REPL and
// the desktop frame clock on one guest link, including final grant receipts.
- (void)setupDesktop:(NSView *)v font:(NSFont *)heading {
    label(v,NSMakeRect(22,490,400,30),tour?@"Guided tour    /    Temporary guest":@"Keel   /   Live desktop",heading).autoresizingMask=NSViewMinYMargin;
    status=label(v,NSMakeRect(22,468,415,24),@"Starting Keel…",[NSFont systemFontOfSize:13]);
    status.autoresizingMask=NSViewMinYMargin;
    status.textColor=NSColor.secondaryLabelColor;
    for (int i=0;i<3;i++) {
        tiles[i]=[[NSImageView alloc] initWithFrame:NSZeroRect];
        tiles[i].imageScaling=NSImageScaleProportionallyUpOrDown;
        tiles[i].wantsLayer=YES;
        tiles[i].layer.cornerRadius=8;
        tiles[i].layer.masksToBounds=YES;
        [v addSubview:tiles[i]];
        captions[i]=label(v,NSZeroRect,@"",[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium]);
    }
    button(v,NSMakeRect(16,20,102,34),@"Actors",self,@selector(inspect:));
    spacesButton=button(v,NSMakeRect(118,20,105,34),@"Spaces",self,@selector(inspect:));
    button(v,NSMakeRect(223,20,92,34),@"Guide",self,@selector(guide:));
    tourButton=button(v,NSMakeRect(315,20,129,34),tour?@"Run step":@"Guided tour",self,
                      tour?@selector(advance:):@selector(openTour:));
    tourButton.enabled=!tour;
    tourButton.layer.backgroundColor=[NSColor.systemTealColor colorWithAlphaComponent:0.36].CGColor;
    tourButton.toolTip=tour?@"Evaluate the next Fennel form":@"Open a temporary guest with its own disks";
}
- (void)layoutTiles {
    CGFloat area=window.contentView.bounds.size.height-130;
    int count=0;
    for(int i=0;i<3;i++) if(!tiles[i].hidden) count++;
    if (!count) return;
    CGFloat step=area/count, height=MIN(258,step-32), width=height*1.6;
    CGFloat top=area+56;
    for(int i=0;i<3;i++) {
        if(tiles[i].hidden) continue;
        captions[i].frame=NSMakeRect(22,top-22,420,20);
        tiles[i].frame=NSMakeRect(22+(416-width)/2,top-24-height,width,height);
        top-=step;
    }
}
- (void)windowDidResize:(NSNotification *)notification {
    if(live) [self layoutTiles];
}
- (void)updateDesktop:(NSData *)data {
    const Update *u=data.bytes;
    if (boot && (vmPid!=u->pid || (boot!=u->boot && !controller.environment[@"CADET_WARM_DIR"]))) {
        [self append:@"Unexpected change of guest identity\n"];
        return;
    }
    if (boot && boot!=u->boot) {
        for(int i=0;i<3;i++) { sequence[i]=0; tiles[i].image=nil; }
    }
    boot=u->boot;
    vmPid=u->pid;
    status.stringValue=[NSString stringWithFormat:@"%llu CPUs   ·   VM %llu   ·   %@",u->cpus,u->pid,
        u->displayCredit?@"Display funded":@"Refuel :display"];
    for(int i=0;i<3;i++) {
        const Tile *t=&u->tiles[i];
        BOOL hidden=!t->surface[0];
        if (hidden || generation[i]!=t->generation) {
            sequence[i]=0;
            tiles[i].image=nil;
        }
        captions[i].hidden=tiles[i].hidden=hidden;
        if (hidden) continue;
        generation[i]=t->generation;
        if (t->seq>sequence[i]) {
            tiles[i].image=renderTile(t);
            sequence[i]=t->seq;
        }
        captions[i].stringValue=[NSString stringWithFormat:@":%.40s  /  :%.40s   ·   %.15s   ·   CPU %llu   ·   %llu",
            t->name,t->surface,t->state,t->cpu,t->seq];
    }
    [self layoutTiles];
    if(smoke && !tour && !tested && (!selector || replReady) && sequence[0]>=2 && sequence[1]>5 && tiles[0].image && tiles[1].image
       && [logView.string containsString:@"remaining_us"]
       && [logView.string containsString:@"session-survived"]
       && ![logView.string containsString:@"error:"]) {
        if (controller.environment[@"CADET_WARM_DIR"])
            puts("PASS AppKit REPL global, stale clock handle and fresh drawings after kernel replacement");
        else puts("PASS AppKit REPL global and stale kill after live vsock restart");
        tested=YES;
        printf("PASS persistent Keel boot %llu, pid %llu, %llu CPUs, clock %llu, simulation %llu\n",
               boot,vmPid,u->cpus,sequence[0],sequence[1]);
        [self snapshot];
        if (selector) {
            selector.selectedSegment=0;
            [self selectPrompt:nil];
            if (guestMode) [self submitGuest:@"(twice 21)"];
        } else [NSApp terminate:nil];
    }
}
- (BOOL)launchDesktop:(NSMutableDictionary *)env {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSBundle *app=NSBundle.mainBundle;
    NSError *error=nil;
    NSString *count=NSProcessInfo.processInfo.environment[@"CADET_CPUS"] ?: @"4";
    if(count.integerValue<4 || count.integerValue>16) {
        stopWithError(@"Choose between 4 and 16 virtual CPUs."); return NO;
    }
    env[@"CADET_CPUS"]=@(count.integerValue).stringValue;
    env[@"CADET_VZ"]=@"1";
    NSArray *args=NSProcessInfo.processInfo.arguments;
    if ([args containsObject:@"--kernel-lab"]) {
        NSString *path=NSProcessInfo.processInfo.environment[@"CADET_WARM_DIR"];
        if (!path.isAbsolutePath || [args containsObject:@"--station"] || tour || imageID) {
            stopWithError(@"Start a local test with mac/kernel-lab.sh"); return NO;
        }
        env[@"CADET_WARM_DIR"]=path;
        env[@"CADET_WARM_IMAGE"]=[path stringByAppendingPathComponent:@"desktop.img"];
        window.title=@"Cadet    /    Kernel lab    /    Temporary disks";
    }
    NSUInteger route=[args indexOfObject:@"--station"];
    if (!tour && route!=NSNotFound) {
        if (route+1>=args.count) { stopWithError(@"Use --station HOST"); return NO; }
        env[@"CADET_STATION"]=args[route+1];
        status.stringValue=[@"Connecting to " stringByAppendingString:args[route+1]];
        NSString *agent=NSProcessInfo.processInfo.environment[@"SSH_AUTH_SOCK"];
        if (agent) env[@"SSH_AUTH_SOCK"]=agent;
        window.title=[@"Cadet    /    Station    /    " stringByAppendingString:args[route+1]];
    }
    if (imageID) {
        env[@"CADET_STATION"]=@"image.local";
        env[@"CADET_IMAGE_ID"]=imageID;
        if ([NSProcessInfo.processInfo.arguments containsObject:@"--orbit"]) env[@"CADET_ORBIT"]=@"1";
        env[@"CADET_IMAGE_SOCKET"]=[imageRoot stringByAppendingPathComponent:@"control"];
        window.title=@"Cadet    /    Temporary image desktop";
    }
    env[@"CADET_HOME"]=home.path;
    env[@"CADET_LIVE"]=[session URLByAppendingPathComponent:@"ctl"].path;
    env[@"CADET_IMAGES"]=session.path;
    env[@"CADET_DESKTOP_PHYSICS_MS"]=env[@"CADET_BOOT_MS"]=@"150";
    env[@"TMPDIR"]=session.path;
    NSURL *ledger=[home URLByAppendingPathComponent:@"sponsors.raw"];
    NSURL *collection=[home URLByAppendingPathComponent:@"spaces.raw"];
    NSURL *marker=[home URLByAppendingPathComponent:@"installed"];
    if (![fm fileExistsAtPath:marker.path]) {
        for (NSURL *url in @[ledger,collection]) {
            if ([fm fileExistsAtPath:url.path]) continue;
            NSString *name=url==ledger?@"sponsors":@"collection";
            NSURL *src=[app URLForResource:name withExtension:@"raw" subdirectory:@"build/vz"];
            NSData *contents=src?[NSData dataWithContentsOfURL:src]:nil;
            if (contents.length!=1048576 || ![contents writeToURL:url options:NSDataWritingWithoutOverwriting error:&error]) {
                stopWithError(error.localizedDescription ?: @"Missing disk template");return NO;
            }
        }
        if (![[NSData data] writeToURL:marker options:NSDataWritingAtomic error:&error]) {
            stopWithError(error.localizedDescription);return NO;
        }
    }
    for (NSURL *url in @[ledger,collection]) {
        if ([fm attributesOfItemAtPath:url.path error:nil].fileSize!=1048576) {
            stopWithError([@"Missing or incomplete desktop disk. Restore " stringByAppendingString:url.path]);return NO;
        }
    }
    env[@"CADET_LEDGER_DISK"]=ledger.path;
    env[@"CADET_COLLECTION_DISK"]=collection.path;
    controller=[NSTask new];
    controller.currentDirectoryURL=app.resourceURL;
    controller.executableURL=[app URLForAuxiliaryExecutable:@"controller"];
    controller.environment=env;
    NSPipe *frames=[NSPipe pipe];
    control=[NSPipe pipe];
    controller.standardInput=control;
    controller.standardOutput=frames;
    if (![controller launchAndReturnError:&error]) { stopWithError(error.localizedDescription); return NO; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSMutableData *pending=[NSMutableData data];
        BOOL first=YES;
        for (;;) @autoreleasepool {
            NSData *part=frames.fileHandleForReading.availableData;
            if (!part.length) break;
            [pending appendData:part];
            while(pending.length>=sizeof(Update)) {
                NSData *frame=[pending subdataWithRange:NSMakeRange(0,sizeof(Update))];
                [pending replaceBytesInRange:NSMakeRange(0,sizeof(Update)) withBytes:NULL length:0];
                BOOL launch=first;
                first=NO;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self updateDesktop:frame];
                    if(launch && !self->closing) [self launchRepl];
                });
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->closing) {
                self->entry.enabled=NO;
                self->status.stringValue=@"Desktop stopped";
                [self append:env[@"CADET_STATION"]?
                    @"Station desktop stopped. Check the receiver, key-based SSH and UDP connectivity.\n":
                    @"Keel stopped. Check the CPU count and that this desktop is open only once.\n"];
            }
        });
    });
    return YES;
}
