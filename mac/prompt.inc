// Plain UTF-8 goes straight to the desktop controller. Guest input never
// enters the Mac Fennel reader, even when the evaluator stops or times out.
- (NSString *)guestReply:(NSData *)line {
    struct sockaddr_un addr={.sun_family=AF_UNIX};
    NSString *path=controller.environment[@"CADET_LIVE"];
    if (!path || ![path getFileSystemRepresentation:addr.sun_path maxLength:sizeof addr.sun_path]) return nil;
    int fd=socket(AF_UNIX,SOCK_STREAM,0);
    if (fd<0) return nil;
    struct timeval timeout={12,0};
    NSMutableData *packet=[[[NSString stringWithFormat:@"prompt %lu\n",(unsigned long)line.length]
                             dataUsingEncoding:NSASCIIStringEncoding] mutableCopy];
    [packet appendData:line];
    BOOL ok=!setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof timeout) &&
            !setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof timeout) &&
            !connect(fd,(struct sockaddr *)&addr,sizeof addr);
    for (NSUInteger i=0;ok && i<packet.length;) {
        ssize_t n=write(fd,(const char *)packet.bytes+i,packet.length-i);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) ok=NO; else i+=n;
    }
    char buf[4096];
    size_t used=0;
    while (ok && used<sizeof buf) {
        ssize_t n=read(fd,buf+used,sizeof buf-used);
        if (n<0 && errno==EINTR) continue;
        if (n<0) ok=NO;
        if (n<=0) break;
        used+=n;
    }
    close(fd);
    if (!ok || used<3 || used>4080) return nil;
    return [[NSString alloc] initWithBytes:buf length:used encoding:NSUTF8StringEncoding] ?:
           [[NSString alloc] initWithBytes:buf length:used encoding:NSISOLatin1StringEncoding];
}

- (void)submitGuest:(NSString *)form {
    if (guestBusy || guestStopped || closing || (form && !selector.enabled)) return;
    NSData *line=[(form ? [form stringByAppendingString:@"\n"] : @"") dataUsingEncoding:NSUTF8StringEncoding];
    if (line.length>2048) {
        [self append:@"Input exceeds 2,047 bytes.\n>> "];
        return;
    }
    if (form) {
        [self append:[form stringByAppendingString:@"\n"]];
        if (form.length) [history addObject:form];
        position=history.count;
    }
    guestBusy=YES;
    selector.enabled=entry.enabled=NO;
    dispatch_async(writer, ^{
        NSString *reply=[self guestReply:line];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->closing) return;
            self->guestBusy=NO;
            self->selector.enabled=YES;
            [self append:reply ?: @"The guest did not reply. Reopen Cadet and check saved changes.\n"];
            self->guestStopped=![reply hasSuffix:@">> "] && ![reply hasSuffix:@".. "];
            self->entry.enabled=!self->guestStopped;
            [self->window makeFirstResponder:self->entry];
            if (self->smoke) [self testGuest:reply];
        });
    });
}

// Each side retains its own transcript, unfinished input and history.
- (void)selectPrompt:(id)sender {
    BOOL wantGuest=selector.selectedSegment==0;
    if (guestMode==wantGuest) return;
    if (guestBusy || waiting || browsing || documentReply || (!guestMode && !replReady)) {
        selector.selectedSegment=guestMode?0:1;
        NSBeep();
        return;
    }
    NSAttributedString *saved=[logView.textStorage copy];
    [logView.textStorage setAttributedString:otherLog ?: [[NSAttributedString alloc] initWithString:@""]];
    otherLog=saved;
    NSString *draft=entry.stringValue;
    entry.stringValue=otherDraft ?: @"";
    otherDraft=draft;
    NSMutableArray *commands=history;
    history=otherHistory ?: [NSMutableArray new];
    otherHistory=commands;
    position=history.count;
    guestMode=wantGuest;
    entry.placeholderString=guestMode?@"(c.help)":@"(c.station)";
    entry.enabled=guestMode?!guestStopped:replReady;
    [logView scrollRangeToVisible:NSMakeRange(logView.string.length,0)];
    [window makeFirstResponder:entry];
    if (!guestMode && !input) [self launchRepl];
}

// Existing document and browser actions use the desktop owner API.
// Start that helper only when a Mac tool is actually selected.
- (void)macTool:(dispatch_block_t)action {
    if (guestBusy || pendingTool || !controller.running || (guestMode && !selector.enabled)) { NSBeep(); return; }
    if (guestMode) {
        selector.selectedSegment=1;
        [self selectPrompt:nil];
    }
    if (!started) pendingTool=[action copy];
    else action();
}

- (void)testGuest:(NSString *)reply {
    if (!reply || guestStopped) return;
    if (tested) {
        if (!guestMode || ![reply isEqual:@"42\n>> "] ||
            ![logView.string containsString:@"Keel desktop actor"] ||
            [logView.string containsString:@"session-survived"]) return;
        puts("PASS AppKit guest function survived Mac tools and live vsock restart");
        [NSApp terminate:nil];
        return;
    }
    if (repl.running) return;
    NSArray *expected=@[@"Keel desktop actor", @"Saved function", @"42\n>> ", @":frames"];
    NSArray *commands=@[@"(fn twice [n] (* 2 n))", @"(twice 21)", @"(c.display)"];
    if (![reply containsString:expected[guestTestStep]]) return;
    if (guestTestStep==commands.count) {
        puts("PASS AppKit guest Fennel, saved function and display snapshot before hosted tools");
        selector.selectedSegment=1;
        [self selectPrompt:nil];
        return;
    }
    entry.stringValue=commands[guestTestStep++];
    [self submit:entry];
}
