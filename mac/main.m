// One guest desktop. Hosted owner tools start on demand.
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#import <Cocoa/Cocoa.h>
#include <signal.h>
#include "frames.h"

@interface StudioContent : NSView
@end
@implementation StudioContent
- (void)drawRect:(NSRect)rect {
    [NSColor.windowBackgroundColor setFill];
    NSRectFill(rect);
}
@end

@class SpaceWindow, ImageWindow;
@protocol SpaceSession
- (void)requestSpace:(NSArray<NSString *> *)parts from:(SpaceWindow *)source;
- (void)closedSpace:(SpaceWindow *)source;
@end

@interface Studio : NSObject <NSApplicationDelegate,NSTextFieldDelegate,NSWindowDelegate,SpaceSession> {
    BOOL replReady,documentSmoke;
    NSSegmentedControl *selector;
    BOOL guestMode,guestBusy,guestStopped;
    NSUInteger guestTestStep;
    NSAttributedString *otherLog;
    NSString *otherDraft;
    NSMutableArray<NSString *> *otherHistory;
    dispatch_block_t pendingTool;
    NSString *imageRoot,*imageID;
    ImageWindow *painting,*archive;
    NSTask *farm,*reconnect;
    NSFileHandle *wakePublications;
    BOOL farmTest,orbitTest;
    NSString *scenePeer;
    BOOL imageTest,imageReopened,imagePreview;
    unsigned traceWait;
    NSMutableDictionary<NSString *,SpaceWindow *> *documents;
    SpaceWindow *documentSource;
    NSMutableString *documentReply;
    NSUInteger documentStage;
    NSWindow *window;
    NSTextField *entry, *status, *placeholder;
    NSTextView *logView;
    NSImageView *preview;
    NSTask *repl;
    NSFileHandle *input;
    NSURL *session, *home;
    NSMutableArray<NSString *> *history;
    NSInteger position;
    BOOL smoke, started, live, closing, tested, fresh;
    BOOL tour, waiting, browsing;
    NSUInteger lessonIndex, responseStart;
    NSString *nextForm;
    NSArray<NSString *> *lessons;
    NSButton *tourButton, *spacesButton;
    NSImageView *tiles[3];
    NSTextField *captions[3];
    NSTask *controller;
    NSPipe *control;
    uint64_t sequence[3],generation[3],boot,vmPid;
    NSString *initialCommand;
    dispatch_queue_t writer;
}
@end

static NSTextField *label(NSView *parent, NSRect rect, NSString *text, NSFont *font) {
    NSTextField *v=[NSTextField wrappingLabelWithString:text];
    v.frame=rect;
    v.font=font;
    [parent addSubview:v];
    return v;
}
static NSButton *button(NSView *parent, NSRect rect, NSString *text, id target, SEL action) {
    NSButton *b=[NSButton buttonWithTitle:text target:target action:action];
    b.frame=NSInsetRect(rect,5,2);
    b.bordered=NO;
    b.wantsLayer=YES;
    b.layer.cornerRadius=8;
    b.layer.backgroundColor=[NSColor.systemTealColor colorWithAlphaComponent:0.17].CGColor;
    b.attributedTitle=[[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName:NSColor.labelColor}];
    [parent addSubview:b];
    return b;
}
static void stopWithError(NSString *message) {
    fprintf(stderr,"%s\n",message.UTF8String);
    NSAlert *alert=[NSAlert new];
    alert.messageText=@"Cadet could not start";
    alert.informativeText=message;
    [alert runModal];
    [NSApp terminate:nil];
}

#include "document.inc"
#include "image.inc"
@implementation Studio
- (void)setupWindow {
    NSMenu *bar=[NSMenu new];
    NSMenu *app=[NSMenu new];
    [app addItemWithTitle:@"Quit Cadet" action:@selector(terminate:) keyEquivalent:@"q"];
    [bar addItemWithTitle:@"Cadet" action:nil keyEquivalent:@""].submenu=app;
    NSMenu *edit=[[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [bar addItemWithTitle:@"Edit" action:nil keyEquivalent:@""].submenu=edit;
    NSApp.mainMenu=bar;
    window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,996,544)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    window.title=tour?@"Cadet    /    Guided tour    /    Temporary desktop":live?@"Cadet    /    Apple Virtualization":@"Cadet    /    Keel Studio";
    window.contentMinSize=NSMakeSize(900,500);
    window.releasedWhenClosed=NO;
    window.contentView=[[StudioContent alloc] initWithFrame:window.contentView.bounds];
    NSView *v=window.contentView;
    NSFont *heading=[NSFont systemFontOfSize:18 weight:NSFontWeightSemibold];
    NSFont *mono=[NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
    if (live) [self setupDesktop:v font:heading];
    else {
    label(v,NSMakeRect(22,490,395,30),@"Keel   /   SPARK painter",heading).autoresizingMask=NSViewMinYMargin;
    preview=[[NSImageView alloc] initWithFrame:NSMakeRect(22,217,416,260)];
    preview.autoresizingMask=NSViewMinYMargin;
    preview.imageScaling=NSImageScaleProportionallyUpOrDown;
    preview.wantsLayer=YES;
    preview.layer.backgroundColor=NSColor.underPageBackgroundColor.CGColor;
    preview.layer.cornerRadius=9;
    preview.layer.masksToBounds=YES;
    [v addSubview:preview];
    placeholder=label(v,NSMakeRect(22,330,416,32),@"Choose a palette below to draw",
                      [NSFont systemFontOfSize:16 weight:NSFontWeightMedium]);
    placeholder.alignment=NSTextAlignmentCenter;
    placeholder.textColor=NSColor.secondaryLabelColor;
    placeholder.autoresizingMask=NSViewMinYMargin;
    status=label(v,NSMakeRect(22,184,416,23),@"Starting Fennel…",[NSFont systemFontOfSize:13]);
    status.textColor=NSColor.secondaryLabelColor;
    status.autoresizingMask=NSViewMinYMargin;
    NSArray *themes=@[@"Dawn",@"Dusk",@"Night"];
    for (int i=0;i<3;i++) {
        NSButton *b=button(v,NSMakeRect(17+142*i,143,142,36),themes[i],self,@selector(draw:));
        b.autoresizingMask=NSViewMinYMargin;
    }
    label(v,NSMakeRect(22,80,412,54),@"Choose a palette to run :artist on Keel.\nInspect its program and surface in the REPL.",
          [NSFont systemFontOfSize:14]).autoresizingMask=NSViewMinYMargin;
    button(v,NSMakeRect(16,20,139,34),@"Bindings",self,@selector(inspect:));
    button(v,NSMakeRect(158,20,139,34),@"Spaces",self,@selector(inspect:));
    button(v,NSMakeRect(300,20,144,34),@"Guide",self,@selector(guide:));
    }
    label(v,NSMakeRect(462,490,252,30),guestMode?@"Fennel":live?@"Fennel   /   Mac tools":@"Fennel   /   Local Spaces",heading).autoresizingMask=NSViewMinYMargin;
    if (guestMode) {
        selector=[NSSegmentedControl segmentedControlWithLabels:@[@"Keel guest",@"Mac tools"]
                     trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(selectPrompt:)];
        selector.frame=NSMakeRect(725,490,249,30);
        selector.autoresizingMask=NSViewMinYMargin|NSViewMinXMargin;
        selector.selectedSegment=0;
        selector.enabled=NO;
        selector.toolTip=@"Keel saves named functions in the VM. Mac tools run as your Mac account.";
        spacesButton.toolTip=@"Browse desktop Spaces with Mac tools";
        [v addSubview:selector];
    }
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(462,70,512,407)];
    scroll.hasVerticalScroller=YES;
    scroll.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    logView=[[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
    logView.editable=NO;
    logView.autoresizingMask=NSViewWidthSizable;
    logView.textContainerInset=NSMakeSize(10,10);
    logView.textContainer.widthTracksTextView=YES;
    logView.font=mono;
    scroll.documentView=logView;
    [v addSubview:scroll];
    entry=[[NSTextField alloc] initWithFrame:NSMakeRect(462,23,431,28)];
    entry.font=mono;
    entry.placeholderString=guestMode?@"(c.help)":@"(c.station)";
    entry.autoresizingMask=NSViewWidthSizable;
    entry.usesSingleLineMode=YES;
    entry.target=self;
    entry.action=@selector(submit:);
    entry.delegate=self;
    [v addSubview:entry];
    button(v,NSMakeRect(897,18,82,37),@"Run",self,@selector(submit:)).autoresizingMask=NSViewMinXMargin;
    if (live) {
        window.delegate=self;
        [window setContentSize:NSMakeSize(1020,MIN(684,NSScreen.mainScreen.visibleFrame.size.height-60))];
    }
    [window center];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:entry];
    [NSApp activateIgnoringOtherApps:YES];
}
- (void)append:(NSString *)s {
    NSTextStorage *store=logView.textStorage;
    [store appendAttributedString:[[NSAttributedString alloc] initWithString:s
        attributes:@{NSFontAttributeName:logView.font,NSForegroundColorAttributeName:NSColor.textColor}]];
    if (store.length>250000) [store deleteCharactersInRange:NSMakeRange(0,store.length-180000)];
    [logView scrollRangeToVisible:NSMakeRange(store.length,0)];
}
#include "prompt.inc"
- (void)run:(NSString *)command {
    if (!repl.running || !input) return;
    if (waiting || browsing || documentReply) return;
    for (SpaceWindow *doc in documents.allValues) [doc invalidate];
    if (command!=nextForm) [self append:[command stringByAppendingString:@"\n"]];
    responseStart=logView.string.length;
    if (command.length) [history addObject:command];
    position=history.count;
    [self sendForm:command];
    [window makeFirstResponder:entry];
}
- (void)sendForm:(NSString *)command {
    replReady=NO;
    dispatch_async(writer, ^{
        NSError *error=nil;
        NSData *line=[[command stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        if (![self->input writeData:line error:&error]) dispatch_async(dispatch_get_main_queue(), ^{
            [self append:error.localizedDescription];
        });
    });
}
- (void)draw:(NSButton *)sender {
    status.stringValue=@"Booting a fresh Keel guest…";
    [self run:[NSString stringWithFormat:@"(c.draw :artist :%@)",sender.title.lowercaseString]];
}
- (void)inspect:(NSButton *)sender {
    if (guestMode) {
        if ([sender.title isEqual:@"Actors"]) [self submitGuest:@"(c.display)"];
        else [self macTool:^{ [self inspect:sender]; }];
        return;
    }
    if ([sender.title isEqual:@"Actors"]) { [self run:@"(c.display)"]; return; }
    if (waiting || browsing || !replReady || documentReply || !started) return;
    [self run:[sender.title isEqual:@"Bindings"] ? @"(c.bindings :artist)" : @"(c.spaces)"];
    browsing=live;
}
#include "farm.inc"
#include "image-session.inc"
#include "tour.inc"
#include "document-session.inc"
- (void)guide:(id)sender {
    if (guestMode) { [self submitGuest:@"(c.help)"]; return; }
    [self append:[NSString stringWithContentsOfURL:[NSBundle.mainBundle URLForResource:(live?@"Desktop":@"Guide") withExtension:@"txt" subdirectory:(live?@"mac":nil)]
                                         encoding:NSUTF8StringEncoding error:nil]];
    [window makeFirstResponder:entry];
}
- (void)submit:(id)sender {
    if (waiting || browsing || documentReply) return;
    if (!entry.enabled) return;
    NSString *s=entry.stringValue;
    if (guestMode) {
        if ([s lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=2047) entry.stringValue=@"";
        [self submitGuest:s];
        return;
    }
    if (tour && !s.length && nextForm) { [self advance:nil]; return; }
    entry.stringValue=@"";
    [self run:s];
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)sel {
    if (sel!=@selector(moveUp:) && sel!=@selector(moveDown:)) return NO;
    position=MAX(0,MIN((NSInteger)history.count,position+(sel==@selector(moveUp:)?-1:1)));
    entry.stringValue=position<history.count ? history[position] : @"";
    return YES;
}
- (void)refresh {
    NSFileManager *fm=NSFileManager.defaultManager;
    for (NSURL *item in [fm contentsOfDirectoryAtURL:session includingPropertiesForKeys:nil options:0 error:nil]) {
        if (![item.pathExtension isEqual:@"bgra"]) continue;
        NSURL *snapshot=[session URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        if (![fm moveItemAtURL:item toURL:snapshot error:nil]) continue;
        NSData *data=[NSData dataWithContentsOfURL:snapshot];
        [fm removeItemAtURL:snapshot error:nil];
        if (data.length!=384*240*4) continue;
        CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
        CGColorSpaceRef color=CGColorSpaceCreateDeviceRGB();
        CGImageRef image=CGImageCreate(384,240,8,32,384*4,color,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst,
                                      provider,NULL,false,kCGRenderingIntentDefault);
        preview.image=[[NSImage alloc] initWithCGImage:image size:NSMakeSize(384,240)];
        CGImageRelease(image);
        CGColorSpaceRelease(color);
        CGDataProviderRelease(provider);
        status.stringValue=[NSString stringWithFormat:@":%@    ·    384 × 240    ·    Keel guest completed",
                            item.lastPathComponent.stringByDeletingPathExtension];
        placeholder.hidden=YES;
    }
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    signal(SIGPIPE,SIG_IGN);
    history=[NSMutableArray new];
    documents=[NSMutableDictionary dictionary];
    writer=dispatch_queue_create("cadet.input",DISPATCH_QUEUE_SERIAL);
    live=![NSProcessInfo.processInfo.arguments containsObject:@"--studio"];
    tour=live && [NSProcessInfo.processInfo.arguments containsObject:@"--tour"];
    NSArray *launchArgs=NSProcessInfo.processInfo.arguments;
    guestMode=live && !tour && ![launchArgs containsObject:@"--documents"]
        && ![launchArgs containsObject:@"--image-space"] && ![launchArgs containsObject:@"--mandelbrot"]
        && ![launchArgs containsObject:@"--farm-test"] && ![launchArgs containsObject:@"--kernel-lab"];
    [self setupWindow];
    NSFileManager *fm=NSFileManager.defaultManager;
    NSError *error=nil;
    smoke=[NSProcessInfo.processInfo.arguments containsObject:@"--smoke"];
    documentSmoke=live && smoke && [NSProcessInfo.processInfo.arguments containsObject:@"--documents"];
    session=[[NSURL fileURLWithPath:@"/private/tmp"] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSDictionary *private=@{NSFilePosixPermissions:@0700};
    if (![fm createDirectoryAtURL:session withIntermediateDirectories:NO attributes:private error:&error]) {
        stopWithError(error.localizedDescription); return;
    }
    NSArray *args=NSProcessInfo.processInfo.arguments;
    NSUInteger at=[args indexOfObject:@"--image-space"];
    if (at==NSNotFound) at=[args indexOfObject:@"--mandelbrot"];
    if (at!=NSNotFound) {
        if (!live || tour || smoke || at+1>=args.count || [args containsObject:@"--station"]) {
            stopWithError(@"Use --image-space with the image Station directory."); return;
        }
        imageRoot=args[at+1];
        imageID=[NSString stringWithContentsOfFile:[imageRoot stringByAppendingPathComponent:@"space"]
                                         encoding:NSASCIIStringEncoding error:nil];
        if (imageID.length!=32 || [imageID rangeOfCharacterFromSet:[NSCharacterSet
            characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet].location!=NSNotFound) {
            stopWithError(@"Missing image Space identity."); return;
        }
        imageTest=[args containsObject:@"--image-test"];
        [self openPainting:nil];
    }
    farmTest=live && !tour && !imageID && [args containsObject:@"--farm-test"];
    orbitTest=farmTest && [args containsObject:@"--orbit"];
    home=(smoke || tour || imageID || farmTest || [args containsObject:@"--kernel-lab"])?session:[[fm URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject
                       URLByAppendingPathComponent:(live?@"Cadet/Desktop":@"Cadet/Studio")];
    NSURL *spaces=[home URLByAppendingPathComponent:@"Spaces"];
    if (![fm createDirectoryAtURL:home withIntermediateDirectories:YES attributes:private error:&error]) {
        stopWithError(error.localizedDescription); return;
    }
    fresh=![fm fileExistsAtPath:spaces.path];
    NSBundle *app=NSBundle.mainBundle;
    repl=[NSTask new];
    repl.executableURL=[app URLForAuxiliaryExecutable:(live?@"live-repl":@"cadet-repl")];
    repl.currentDirectoryURL=app.resourceURL;
    repl.arguments=@[live?home.path:spaces.path];
    NSMutableDictionary *env=[@{@"HOME":NSHomeDirectory(),@"TERM":@"dumb",@"PATH":@"/usr/bin:/bin:/usr/sbin:/sbin",
        @"TMPDIR":NSTemporaryDirectory(),@"KEEL_TOOLS":[home URLByAppendingPathComponent:@"Compiler"].path} mutableCopy];
    if (live) {
        entry.enabled=NO;
        if (![self launchDesktop:env]) return;
    } else env[@"CADET_STUDIO"]=session.path;
    repl.environment=env;
    [self checkPublications];
    if (!live) [self launchRepl];
    if (smoke || imageTest) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(imageTest?55:20)*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
        fprintf(stderr,"No drawing\n%s\n",self->logView.string.UTF8String);
        [NSApp terminate:nil];
    });
}
- (void)launchRepl {
    NSError *error=nil;
    if (guestMode) {
        [self append:@"Named functions persist here. Try (c.help) or (c.display).\nChoose Mac tools for desktop commands and documents.\n"];
        [self submitGuest:nil];
        return;
    }
    entry.enabled=YES;
    [window makeFirstResponder:entry];
    NSPipe *commands=[NSPipe pipe], *output=[NSPipe pipe];
    repl.standardInput=commands;
    repl.standardOutput=output;
    repl.standardError=output;
    input=commands.fileHandleForWriting;
    if (![repl launchAndReturnError:&error]) { stopWithError(error.localizedDescription); return; }
    initialCommand=imageID?
        @"(do (c.deposit :viewer 800 :startup) (each [_ name (ipairs [:nic :ipv4 :udp :application])] (assert (= :funded (. (c.refuel name :viewer 200) :status)))) (c.info :render))"
        :live && smoke && controller.environment[@"CADET_WARM_DIR"]?
        @"(global remembered (c.display :clock))\n(c.fork :keel :mine)\n(c.kernel :mine 5)\n"
         "(assert (= :accepted (. (c.upgrade :mine) :status)))\n"
         "(when (= :stale (c.kill remembered)) (print (.. :session- :survived)))\n(c.display)"
        :live && smoke?
        @"(global remembered (c.vsock))\n(assert (= :restarted (c.kill remembered)))\n"
         "(assert (= :stale (c.kill remembered)))\n"
         "(when (= (+ 1 remembered.generation) (. (c.vsock) :generation)) (print (.. :session- :survived)))\n(c.display)"
        :live?@"(c.bindings :clock)":fresh?@"(c.draw :artist :dawn)":@"(c.bindings :artist)";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSFileHandle *pipe=output.fileHandleForReading;
        NSMutableData *pending=[NSMutableData data];
        for (;;) @autoreleasepool {
            NSData *part=pipe.availableData;
            if (!part.length) break;
            [pending appendData:part];
            NSString *text=[[NSString alloc] initWithData:pending encoding:NSUTF8StringEncoding];
            if (!text && pending.length<65536 && ((const uint8_t *)pending.bytes)[pending.length-1]>=128) continue;
            if (!text) text=[[NSString alloc] initWithData:pending encoding:NSISOLatin1StringEncoding];
            pending.length=0;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self->documentReply) { [self receiveDocument:text]; return; }
                [self append:text];
                self->replReady=[self->logView.string hasSuffix:@">> "];
                if (!self->started && [self->logView.string hasSuffix:@">> "]) {
                    self->started=YES;
                    if(!self->live) self->status.stringValue=self->fresh?@"Starting Keel…":@"Ready    ·    Local Spaces reopened";
                    if (self->pendingTool) {
                        dispatch_block_t action=self->pendingTool;
                        self->pendingTool=nil;
                        action();
                    } else if (self->farmTest) {
                        NSMenuItem *paint=[[self spaceMenu:@"[]"] itemWithTitle:self->orbitTest?@"Raytrace Orbit…":@"Paint Mandelbrot…"];
                        [NSApp sendAction:paint.action to:paint.target from:paint];
                    } else if (self->documentSmoke) [self quoteExample:nil];
                    else if (self->tour && self->smoke) [self inspect:self->spacesButton];
                    else if (self->tour) [self showStep];
                    else {
                        if (self->imageID)
                            [self append:@"\nTemporary image desktop. Try (c.info :render), (c.get :render :image) or (c.network). Reopen from Spaces → render → Open.\n>> "];
                        else if (self->controller.environment[@"CADET_WARM_DIR"] && !self->smoke)
                            [self append:@"\nTemporary kernel lab. Build a replacement in Terminal with ./mac/warm-build.sh --desktop 5.\n"
                                          "Then enter (c.fork :keel :mine), (c.kernel :mine 5) and (c.upgrade :mine) one at a time.\n>> "];
                        else if (self->live && !self->smoke)
                            [self append:@"\nNew here? Click Guided tour for a temporary desktop.\n"
                                          "Try Spaces → New quote example to review a stale calculation. These bindings tell the clock where to find its program, input and surface.\n>> "];
                        [self run:self->initialCommand];
                    }
                } else if ([self->logView.string hasSuffix:@">> "]) {
                    if (self->waiting) [self finishedStep];
                    else if (self->browsing) [self showSpaces];
                }
                if (self->imageTest && [self->logView.string containsString:@"native-passed"]) {
                    printf("%s\n",self->logView.string.UTF8String);
                    puts("PASS native image Space");
                    [NSApp terminate:nil];
                    return;
                }
                if ([text containsString:@"error:"]) self->status.stringValue=@"See the REPL for details";
                if(!self->live) [self refresh];
                if (!self->live && self->smoke && self->preview.image && [self->logView.string containsString:@"92160"]) {
                    [self snapshot];
                    puts("PASS AppKit → Fennel → Keel → vsock → NSImage");
                    [NSApp terminate:nil];
                }
            });
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->entry.enabled=NO;
            self->status.stringValue=@"Session ended. Reopen Cadet to start again.";
        });
    });
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
- (void)snapshot {
    NSString *path=NSProcessInfo.processInfo.environment[@"CADET_PREVIEW"];
    if (path) {
        NSView *v=window.contentView;
        NSBitmapImageRep *rep=[v bitmapImageRepForCachingDisplayInRect:v.bounds];
        [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
        [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
    }
}
#include "desktop.inc"
- (void)windowWillClose:(NSNotification *)notification {
    if (notification.object==window && (documents.count || painting || archive)) [NSApp terminate:nil];
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    if (!controller.running) return NSTerminateNow;
    closing=YES;
    pendingTool=nil;
    entry.enabled=NO;
    status.stringValue=@"Settling guest grants…";
    [control.fileHandleForWriting closeFile];
    [controller waitUntilExit];
    if(controller.terminationStatus!=0) fprintf(stderr,"Desktop settlement unconfirmed\n");
    else if(smoke || imageTest) puts("PASS guest retirement and grant settlement");
    return NSTerminateNow;
}
- (void)applicationWillTerminate:(NSNotification *)note {
    [wakePublications closeFile];
    [input closeFile];
    if (repl.running) [repl terminate];
    if (session) [NSFileManager.defaultManager removeItemAtURL:session error:nil];
}
@end
int main(void) {
    @autoreleasepool {
        NSApplication *app=NSApplication.sharedApplication;
        Studio *delegate=[Studio new];
        app.delegate=delegate;
        [app run];
        (void)delegate;
    }
    return 0;
}
