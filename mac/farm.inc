// A paint job owns its own Station, disks and viewer. The desktop's
// document protocol and REPL stay available while the guests run.
- (NSURL *)imagesDirectory {
    NSString *fixture=NSProcessInfo.processInfo.environment[@"CADET_IMAGE_DIR"];
    if (farmTest && fixture) return [NSURL fileURLWithPath:fixture];
    return [[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
             inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Cadet/Images"];
}
- (void)finishFarm:(BOOL)ok output:(NSString *)output {
    farm=nil;
    window.subtitle=ok?@"Mandelbrot saved   ·   Spaces → Open saved image…":@"Mandelbrot stopped";
    if (farmTest) {
        printf("%s\n%s Cadet desktop farm launcher\n",output.UTF8String,ok?"PASS":"FAIL");
        [NSApp terminate:nil];
    } else if (!ok) {
        NSAlert *alert=[NSAlert new];
        alert.messageText=@"Couldn’t finish painting Mandelbrot";
        NSRange problem=[output rangeOfString:@"runtime error:" options:NSBackwardsSearch];
        if (problem.location!=NSNotFound) output=[output substringFromIndex:problem.location];
        alert.informativeText=output.length>1000?[output substringToIndex:1000]:output;
        [alert beginSheetModalForWindow:window completionHandler:nil];
    }
}
- (void)startFarm:(NSString *)peer {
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
    if (farmTest) [args addObject:@"--test"];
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
    window.subtitle=peer.length?@"Painting Mandelbrot   ·   8 local + 32 remote":@"Painting Mandelbrot   ·   8 local";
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
- (void)paintMandelbrot:(id)sender {
    if (farm) { NSBeep(); return; }
    if (farmTest) { [self startFarm:NSProcessInfo.processInfo.environment[@"CADET_TEST_PEER"]]; return; }
    NSAlert *panel=[NSAlert new];
    panel.messageText=@"Paint a Mandelbrot Space";
    panel.informativeText=@"Watch eight workers on this Mac paint a new image. A temporary desktop opens and the image is saved automatically.\n\nFor 40 workers, enter a paired worker Station on your LAN. Cadet contacts it directly to use its 32 workers.";
    NSTextField *peer=[NSTextField textFieldWithString:@"stud1.local"];
    peer.frame=NSMakeRect(0,0,310,24);
    peer.accessibilityLabel=@"Remote worker host";
    panel.accessoryView=peer;
    [panel addButtonWithTitle:@"This Mac"];
    [panel addButtonWithTitle:@"Both Macs"];
    [panel addButtonWithTitle:@"Cancel"];
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse choice){
        if (choice==NSAlertFirstButtonReturn) [self startFarm:nil];
        if (choice==NSAlertSecondButtonReturn) {
            NSString *name=[peer.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (name.length && ![name hasPrefix:@"-"]) [self startFarm:name];
            else [self finishFarm:NO output:@"Enter a host name for the second Mac."];
        }
    }];
}
