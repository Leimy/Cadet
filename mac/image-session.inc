- (void)openArchive:(id)sender {
    NSOpenPanel *panel=[NSOpenPanel openPanel];
    panel.directoryURL=[self imagesDirectory];
    panel.message=@"Select a saved Mandelbrot.tiles document.";
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse result){
        if (result!=NSModalResponseOK) return;
        NSURL *url=panel.URL;
        NSNumber *regular=nil;
        [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
        if (!regular.boolValue || ![url.pathExtension isEqual:@"tiles"]) {
            [self append:@"Choose a .tiles document.\n"]; return;
        }
        [self->archive close];
        self->archive=[[ImageWindow alloc] initWithPath:url.path identity:nil];
        [self enableZoom:self->archive];
        [self->archive showWindow:nil];
    }];
}
- (void)openPainting:(id)sender {
    if (!painting) {
        NSString *file=[session URLByAppendingPathComponent:@"ctl.tiles"].path;
        painting=[[ImageWindow alloc] initWithPath:file identity:imageID];
        [self enableZoom:painting];
        painting.activityPath=[imageRoot stringByAppendingPathComponent:@"Workers.json"];
        if (imageTest) {
            __weak Studio *weak=self;
            painting.advance=^(NSUInteger count){ [weak checkPainting:count path:file]; };
        }
    }
    [painting showWindow:sender];
}
- (void)checkPainting:(NSUInteger)count path:(NSString *)path {
    if (!imageReopened && count>=20 && count<200) {
        imageReopened=YES;
        printf("Closed native image after %lu tiles\n",count);
        [painting close];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/4),dispatch_get_main_queue(),^{
            NSMenu *menu=[self spaceMenu:@"[\"mandelbrot\"]"];
            [self openSpace:[menu itemWithTitle:@"mandelbrot"].submenu.itemArray.firstObject];
            printf("Reopened native image with %lu tiles\n",self->painting.canvas.position);
        });
    }
    NSString *output=NSProcessInfo.processInfo.environment[@"CADET_PREVIEW"];
    if (output && !imagePreview && count>=128 && count<240) {
        imagePreview=YES;
        [painting capture:[output stringByAppendingString:@".live.png"] withWorkers:YES];
    }
    if (count!=240) return;
    if (output && ![NSFileManager.defaultManager fileExistsAtPath:painting.activityPath] && traceWait++<50) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/10),dispatch_get_main_queue(),^{
            [self checkPainting:count path:path];
        });
        return;
    }
    if (output && [NSFileManager.defaultManager fileExistsAtPath:painting.activityPath]) {
        [painting chart:nil];
        if (!painting.canvas.activity) return;
        [painting capture:[output stringByAppendingString:@".timeline.png"] withWorkers:NO];
        [painting chart:nil];
        puts("PASS worker timeline");
    }
    if (output) {
        [painting capture:output withWorkers:NO];
        ImageWindow *saved=[[ImageWindow alloc] initWithPath:path identity:nil];
        [saved readTiles];
        if (saved.canvas.position!=240 || ![saved.identity isEqual:imageID]) return;
        [saved replay:nil];
        if (saved.canvas.position!=0) return;
        [saved latest:nil];
        if (saved.canvas.position!=240) return;
        puts("PASS saved document, replay and latest");
        if (saved.canvas.view.span==viewGrid) {
            __block NSString *crop=nil;
            saved.canvas.zoom=^(NSString *view,NSWindow *source) { crop=view; };
            NSPoint points[]={{340,240},{260,180},{260,180}};
            NSEventType types[]={NSEventTypeLeftMouseDown,NSEventTypeLeftMouseDragged,NSEventTypeLeftMouseUp};
            for (int i=0;i<3;i++) {
                NSEvent *event=[NSEvent mouseEventWithType:types[i]
                    location:[saved.canvas convertPoint:points[i] toView:nil] modifierFlags:0
                    timestamp:0 windowNumber:saved.window.windowNumber context:nil eventNumber:i clickCount:1 pressure:1];
                if (!i) [saved.canvas mouseDown:event];
                else if (i==1) {
                    [saved.canvas mouseDragged:event];
                    [saved capture:[output stringByAppendingString:@".selection.png"] withWorkers:NO];
                } else [saved.canvas mouseUp:event];
            }
            if (![crop isEqual:@"6815744_6291456_2097152"]) return;
            puts("PASS drag to 8x viewport");
        }
        [[NSData dataWithContentsOfFile:path] writeToFile:[output stringByAppendingString:@".tiles"] atomically:YES];
    }
    [self run:@"(let [s (c.info :mandelbrot) n (c.network)] (assert (and (accumulate [seen false _ name (ipairs (c.spaces))] (or seen (= name :mandelbrot))) (= s.completed 240) (= n.boot (. (c.display) :boot)) (> n.nic_irqs 0) (> n.frames 239) (= 1280 (length (. (c.get :mandelbrot :tuple-1) :pixels))) (not (pcall c.put :mandelbrot :x 9)))) (print (.. :native- :passed) n.frames n.nic_irqs))"];
}
