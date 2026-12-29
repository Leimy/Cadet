// A paint job owns its own Station, disks and viewer. The desktop's
// document protocol and REPL stay available while the guests run.
- (NSURL *)imagesDirectory {
    NSString *fixture=NSProcessInfo.processInfo.environment[@"CADET_IMAGE_DIR"];
    if (farmTest && fixture) return [NSURL fileURLWithPath:fixture];
    return [[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
             inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Cadet/Images"];
}
// A paired Station owns its own queue. Preserve the desktop-only
// fallback for installations without a login service.
- (void)checkPublications {
    if (!live || tour || smoke || imageID) return;
    if (farmTest && !NSProcessInfo.processInfo.environment[@"CADET_IMAGE_DIR"]) return;
    if (!farmTest && [NSFileManager.defaultManager fileExistsAtPath:
        [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents/org.cadet.station.reconcile.plist"]]) return;
    NSError *error=nil;
    if (reconnect.running && [wakePublications writeData:[@"scan\n" dataUsingEncoding:NSASCIIStringEncoding]
                                                   error:&error]) return;
    NSBundle *app=NSBundle.mainBundle;
    NSPipe *wake=[NSPipe pipe];
    reconnect=[NSTask new];
    reconnect.executableURL=[app URLForAuxiliaryExecutable:@"host-fnl"];
    reconnect.currentDirectoryURL=app.resourceURL;
    reconnect.arguments=@[@"linda/reconnect.fnl",self.imagesDirectory.path];
    reconnect.environment=@{@"PATH":@"/usr/bin:/bin:/usr/sbin:/sbin",
                            @"TMPDIR":NSTemporaryDirectory(),@"HOME":NSHomeDirectory()};
    reconnect.standardInput=wake;
    if ([reconnect launchAndReturnError:&error]) wakePublications=wake.fileHandleForWriting;
    else NSLog(@"Cadet could not start image reconciliation. %@",error.localizedDescription);
}
- (void)finishFarm:(BOOL)ok output:(NSString *)output {
    [self checkPublications];
    farm=nil;
    window.subtitle=ok?@"Image saved   ·   Spaces → Open saved image…":@"Render stopped";
    if (farmTest) {
        printf("%s\n%s Cadet desktop farm launcher\n",output.UTF8String,ok?"PASS":"FAIL");
        [NSApp terminate:nil];
    } else if (!ok) {
        NSAlert *alert=[NSAlert new];
        alert.messageText=@"Couldn’t finish rendering the image";
        NSRange problem=[output rangeOfString:@"runtime error:" options:NSBackwardsSearch];
        if (problem.location!=NSNotFound) output=[output substringFromIndex:problem.location];
        alert.informativeText=output.length>1000?[output substringToIndex:1000]:output;
        [alert beginSheetModalForWindow:window completionHandler:nil];
    }
}
- (void)startFarm:(NSString *)peer view:(NSString *)view scene:(NSString *)scene {
    if (farm) return;
    NSBundle *app=NSBundle.mainBundle;
    NSURL *folder=[self imagesDirectory];
    NSError *error=nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES
              attributes:@{NSFilePosixPermissions:@0700} error:&error]) {
        [self finishFarm:NO output:error.localizedDescription]; return;
    }
    NSMutableArray *args=[@[@"linda/image.fnl",@"--accel",@"vz",@"--open"] mutableCopy];
    if (peer.length) [args addObject:peer];
    if (scene) [args addObjectsFromArray:@[@"--scene",scene]];
    if (view) [args addObjectsFromArray:@[@"--view",view]];
    if (farmTest) {
        [args addObject:@"--test"];
        if ([NSProcessInfo.processInfo.arguments containsObject:@"--volatile"]) [args addObject:@"--volatile"];
    }
    NSMutableDictionary *env=[@{@"PATH":@"/usr/bin:/bin:/usr/sbin:/sbin",
        @"TMPDIR":NSTemporaryDirectory(),@"HOME":NSHomeDirectory(),
        @"CADET_IMAGE_APP":app.bundlePath,@"CADET_IMAGE_DIR":folder.path} mutableCopy];
    farm=[NSTask new];
    farm.executableURL=[app URLForAuxiliaryExecutable:@"host-fnl"];
    farm.arguments=args;
    farm.currentDirectoryURL=app.resourceURL;
    farm.environment=env;
    farm.standardInput=NSFileHandle.fileHandleWithNullDevice;
    // A file keeps the job independent of the launching desktop's lifetime.
    NSURL *url=[session URLByAppendingPathComponent:@"paint.log"];
    if (![NSData.data writeToURL:url options:NSDataWritingAtomic error:&error]) {
        [self finishFarm:NO output:error.localizedDescription]; return;
    }
    NSFileHandle *log=[NSFileHandle fileHandleForWritingToURL:url error:&error];
    if (!log) { [self finishFarm:NO output:error.localizedDescription]; return; }
    farm.standardOutput=log;
    farm.standardError=log;
    if (![farm launchAndReturnError:&error]) {
        [self finishFarm:NO output:error.localizedDescription]; return;
    }
    window.subtitle=peer.length?@"Rendering   ·   8 local + 32 remote":@"Rendering   ·   8 local";
    NSTask *task=farm;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        [task waitUntilExit];
        [log closeFile];
        NSData *data=[NSData dataWithContentsOfURL:url];
        NSString *report=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        dispatch_async(dispatch_get_main_queue(),^{
            [self finishFarm:task.terminationStatus==0 output:report?:@"No report from launcher."];
        });
    });
}
- (void)chooseFarm:(NSString *)view source:(NSWindow *)source {
    if (farm) {
        NSAlert *busy=[NSAlert new];
        busy.messageText=@"A render is still running";
        busy.informativeText=@"Try again when the current Space has been saved.";
        [busy beginSheetModalForWindow:source completionHandler:nil];
        return;
    }
    if (farmTest) {
        [self startFarm:NSProcessInfo.processInfo.environment[@"CADET_TEST_PEER"]
                   view:NSProcessInfo.processInfo.environment[@"CADET_TEST_VIEW"] scene:nil];
        return;
    }
    NSAlert *panel=[NSAlert new];
    panel.messageText=view?@"Paint this region in a new Space?":@"Paint a Mandelbrot Space";
    panel.informativeText=view?
        @"The workers will compute a new 640 × 480 image. This Space stays open and unchanged. Choose eight local workers or include 32 from a paired Station.":@"Watch eight workers on this Mac paint a new image. A temporary desktop opens and the image is saved automatically.\n\nFor 40 workers, enter a paired worker Station on your LAN. Cadet contacts it directly to use its 32 workers.";
    NSTextField *peer=[NSTextField textFieldWithString:@"stud1.local"];
    peer.frame=NSMakeRect(0,0,310,24);
    peer.accessibilityLabel=@"Remote worker host";
    panel.accessoryView=peer;
    [panel addButtonWithTitle:@"This Mac"];
    [panel addButtonWithTitle:@"Both Macs"];
    [panel addButtonWithTitle:@"Cancel"];
    [panel beginSheetModalForWindow:source completionHandler:^(NSModalResponse choice){
        if (choice==NSAlertFirstButtonReturn) [self startFarm:nil view:view scene:nil];
        if (choice==NSAlertSecondButtonReturn) {
            NSString *name=[peer.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (name.length && ![name hasPrefix:@"-"]) [self startFarm:name view:view scene:nil];
            else [self finishFarm:NO output:@"Enter a host name for the second Mac."];
        }
    }];
}
- (void)traceOrbit:(id)sender {
    if (farm || documentReply) { NSBeep(); return; }
    if (orbitTest) {
        scenePeer=NSProcessInfo.processInfo.environment[@"CADET_TEST_PEER"] ?: @"";
        NSArray *args=NSProcessInfo.processInfo.arguments;
        [self requestSpace:@[@"orbit",[args containsObject:@"--orrery"]?@"orrery":
                                     [args containsObject:@"--fourth"]?@"fourth":@"relit"] from:nil];
        return;
    }
    NSAlert *panel=[NSAlert new];
    panel.messageText=@"Raytrace Orbit";
    panel.informativeText=@"Compare a scene with a saved fork. Try orrery for 217 editable spheres, fourth to add one sphere or relit to move the light. The first orrery run creates the object Spaces on disk and may take a moment.";
    NSView *form=[[NSView alloc] initWithFrame:NSMakeRect(0,0,320,70)];
    NSTextField *draft=[NSTextField textFieldWithString:@"fourth"];
    NSTextField *peer=[NSTextField textFieldWithString:@"stud1.local"];
    draft.frame=NSMakeRect(100,40,215,24);
    peer.frame=NSMakeRect(100,6,215,24);
    label(form,NSMakeRect(0,42,98,20),@"Scene fork",[NSFont systemFontOfSize:13]);
    label(form,NSMakeRect(0,8,98,20),@"Worker host",[NSFont systemFontOfSize:13]);
    [form addSubview:draft]; [form addSubview:peer];
    panel.accessoryView=form;
    [panel addButtonWithTitle:@"This Mac"];
    [panel addButtonWithTitle:@"Both Macs"];
    [panel addButtonWithTitle:@"Cancel"];
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse choice) {
        if (choice!=NSAlertFirstButtonReturn && choice!=NSAlertSecondButtonReturn) return;
        NSString *host=[peer.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (choice==NSAlertSecondButtonReturn && (!host.length || [host hasPrefix:@"-"])) {
            [self finishFarm:NO output:@"Enter a paired worker host."]; return;
        }
        self->scenePeer=choice==NSAlertFirstButtonReturn?@"":host;
        self->window.subtitle=@"Preparing scene and object Spaces…";
        [self requestSpace:@[@"orbit",draft.stringValue] from:nil];
    }];
}
- (void)paintMandelbrot:(id)sender { [self chooseFarm:nil source:window]; }
- (void)enableZoom:(ImageWindow *)image {
    __weak Studio *weak=self;
    image.canvas.zoom=^(NSString *view, NSWindow *source) {
        [weak chooseFarm:view source:source];
    };
}
