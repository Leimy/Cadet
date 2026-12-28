// The tour runs the same Fennel forms a user can type. One block per
// stop, with a title and a short explanation above each single-line form.
- (void)openTour:(id)sender {
    NSWorkspaceOpenConfiguration *config=[NSWorkspaceOpenConfiguration configuration];
    config.createsNewApplicationInstance=YES;
    config.arguments=@[@"--tour"];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:NSBundle.mainBundle.bundleURL
        configuration:config completionHandler:^(NSRunningApplication *app,NSError *error) {
            if (error) dispatch_async(dispatch_get_main_queue(),^{
                [self append:[error.localizedDescription stringByAppendingString:@"\n"]];
            });
        }];
}
- (void)showStep {
    if (!lessons) {
        NSURL *url=[NSBundle.mainBundle URLForResource:@"Tour" withExtension:@"fnl" subdirectory:@"mac"];
        NSString *source=[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
        lessons=[[source stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
                    componentsSeparatedByString:@"\n\n"];
    }
    if (lessonIndex==lessons.count) {
        tourButton.title=@"Finish tour";
        tourButton.action=@selector(closeTour:);
        tourButton.enabled=YES;
        [self append:@"\nTour complete   ·   Try Spaces → prices → Open.\n"
                     "Close this window to discard the tour disks. Try the same ideas in your saved desktop when you're ready.\n>> "];
        entry.placeholderString=@"(c.show :prices)";
        if (smoke) {
            puts("PASS AppKit guided tour");
            printf("%s\n",logView.string.UTF8String);
            [self snapshot];
            [NSApp terminate:nil];
        }
        return;
    }
    NSArray<NSString *> *lines=[lessons[lessonIndex] componentsSeparatedByString:@"\n"];
    if (lines.count!=3 || ![lines[0] hasPrefix:@"; "] || ![lines[1] hasPrefix:@"; "]) {
        stopWithError(@"Could not read the guided tour."); return;
    }
    NSString *title=[NSString stringWithFormat:@"\n%02lu / %02lu    %@\n",lessonIndex+1,lessons.count,
                     [lines[0] substringFromIndex:2]];
    [logView.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:title
        attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:16 weight:NSFontWeightSemibold],
                     NSForegroundColorAttributeName:NSColor.systemTealColor}]];
    NSMutableParagraphStyle *spacing=[NSMutableParagraphStyle new];
    spacing.lineSpacing=3;
    [logView.textStorage appendAttributedString:[[NSAttributedString alloc]
        initWithString:[[lines[1] substringFromIndex:2] stringByAppendingString:@"\n\n"]
        attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:15],
                     NSForegroundColorAttributeName:NSColor.labelColor,
                     NSParagraphStyleAttributeName:spacing}]];
    [self append:[NSString stringWithFormat:@"›  %@\n",lines[2]]];
    entry.placeholderString=@"Press Return to run this step";
    nextForm=lines[2];
    tourButton.enabled=YES;
    if (smoke) [self advance:nil];
}
- (void)closeTour:(id)sender {
    [window performClose:sender];
}
- (void)advance:(id)sender {
    if (!started || waiting || !nextForm) return;
    if (browsing || !replReady || documentReply) return;
    tourButton.enabled=NO;
    [self run:nextForm];
    waiting=YES;
}
- (void)finishedStep {
    NSString *answer=[logView.string substringFromIndex:MIN(responseStart,logView.string.length)];
    waiting=NO;
    if ([answer containsString:@"error:"]) {
        tourButton.enabled=YES;
        [self append:@"\nStep paused. Check the error above or open a fresh tour.\n>> "];
        return;
    }
    nextForm=nil;
    lessonIndex++;
    [self showStep];
}

// Only accept collection labels. Never turn an arbitrary REPL response
// into executable code. Menu actions use a fixed verb and one label.
- (NSMenu *)spaceMenu:(NSString *)answer {
    NSMenu *menu=[[NSMenu alloc] initWithTitle:@"Spaces"];
    NSRegularExpression *labels=[NSRegularExpression regularExpressionWithPattern:
        @"\"((?:ns_)?[a-z][a-z0-9-]{0,39})\"" options:0 error:nil];
    // Keep individual objects reachable without burying the rest of the
    // desktop under hundreds of names. Preserve the actual menu targets.
    NSMutableDictionary<NSNumber *,NSMenu *> *groups=[NSMutableDictionary dictionary];
    NSMenu *beads=nil;
    NSArray *matches=[labels matchesInString:answer options:0 range:NSMakeRange(0,answer.length)];
    for (NSTextCheckingResult *match in matches) {
        NSString *name=[answer substringWithRange:[match rangeAtIndex:1]];
        BOOL ns=[name hasPrefix:@"ns_"];
        BOOL liveView=(imageID && ([name isEqual:@"render"] || [name isEqual:@"mandelbrot"])) || [name isEqual:@"station"] || [name isEqual:@"outputs"];
        NSString *symbol=ns?@"person.crop.square":liveView?@"waveform":@"square.stack";
        NSMenu *target=menu;
        if (matches.count>40 && [name hasPrefix:@"bead-"]) {
            NSInteger n=[name substringFromIndex:5].integerValue;
            if (n>=1 && n<=256) {
                if (!beads) {
                    beads=[[NSMenu alloc] initWithTitle:@"Orbit beads"];
                    [menu addItemWithTitle:beads.title action:nil keyEquivalent:@""].submenu=beads;
                }
                NSInteger start=((n-1)/24)*24+1;
                if (!groups[@(start)]) {
                    NSString *range=[NSString stringWithFormat:@"%ld–%ld",(long)start,(long)MIN(start+23,256)];
                    groups[@(start)]=[[NSMenu alloc] initWithTitle:range];
                    NSInteger index=0;
                    for (NSNumber *key in groups) if (key.integerValue<start) index++;
                    [beads insertItemWithTitle:range action:nil keyEquivalent:@"" atIndex:index].submenu=groups[@(start)];
                }
                target=groups[@(start)];
            }
        }
        NSMenuItem *item=[target addItemWithTitle:name action:nil keyEquivalent:@""];
        item.image=[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:
                    ns?@"Actor bindings":liveView?@"Live view":@"Saved Space"];
        NSMenu *actions=[[NSMenu alloc] initWithTitle:name];
        item.submenu=actions;
        NSArray *verbs=(ns || liveView || [name isEqual:@"ledger"])?@[@"Open",@"Info"]:@[@"Open",@"Info",@"Fork…"];
        for (NSString *verb in verbs) {
            NSMenuItem *choice=[actions addItemWithTitle:verb action:@selector(openSpace:) keyEquivalent:@""];
            choice.target=self;
            choice.representedObject=name;
        }
    }
    [menu insertItem:NSMenuItem.separatorItem atIndex:0];
    NSMenuItem *example=[menu insertItemWithTitle:@"New quote example" action:@selector(quoteExample:) keyEquivalent:@"" atIndex:0];
    example.target=self;
    [menu insertItemWithTitle:@"Open saved image…" action:@selector(openArchive:) keyEquivalent:@"" atIndex:1].target=self;
    if (live && !tour && !imageID) {
        [menu insertItemWithTitle:@"Paint Mandelbrot…" action:@selector(paintMandelbrot:) keyEquivalent:@"" atIndex:1].target=self;
        [menu insertItemWithTitle:@"Raytrace Orbit…" action:@selector(traceOrbit:) keyEquivalent:@"" atIndex:1].target=self;
    }
    return menu;
}
- (void)openSpace:(NSMenuItem *)choice {
    NSString *name=choice.representedObject;
    if ([choice.title isEqual:@"Open"]) {
        if (imageID && ([name isEqual:@"render"] || [name isEqual:@"mandelbrot"])) { [self openPainting:nil]; return; }
        [self requestSpace:@[@"open",name] from:nil];
        return;
    }
    if ([choice.title isEqual:@"Fork…"]) {
        if (entry.stringValue.length) { [self append:@"Finish the current command before preparing a fork.\n"]; return; }
        entry.stringValue=[NSString stringWithFormat:@"(c.fork :%@ :my-copy)",name];
        [window makeFirstResponder:entry];
        [entry.currentEditor setSelectedRange:[entry.stringValue rangeOfString:@"my-copy" options:NSBackwardsSearch]];
        return;
    }
    [self run:[NSString stringWithFormat:@"(c.info :%@)",name]];
}
- (void)showSpaces {
    browsing=NO;
    NSString *answer=[logView.string substringFromIndex:MIN(responseStart,logView.string.length)];
    NSMenu *menu=[self spaceMenu:answer];
    if (smoke) {
        if ([menu itemWithTitle:@"timepiece"] && [menu itemWithTitle:@"outputs"] &&
            [menu itemWithTitle:@"ns_clock"]) puts("PASS Spaces menu");
        [self showStep];
    } else if (menu.numberOfItems) {
        [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,spacesButton.bounds.size.height)
                                inView:spacesButton];
    }
}
