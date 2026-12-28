// An image document has no write path to the Station. The controller and
// Fennel prompt share an append-only session projection. Never evaluate it.
@interface ImageBackground : NSView
@end
@implementation ImageBackground
- (void)drawRect:(NSRect)rect {
    [[NSColor colorWithSRGBRed:.045 green:.075 blue:.12 alpha:1] setFill];
    NSRectFill(rect);
}
@end

static const NSInteger viewGrid=1<<24;
typedef struct { NSInteger x,y,span; } ImageView;

static BOOL parseView(NSString *layout,ImageView *view) {
    NSString *base=@"mandelbrot_640_480_32_40_row_ocean62";
    *view=(ImageView){0,0,viewGrid};
    if ([layout isEqual:base]) return YES;
    if (![layout hasPrefix:[base stringByAppendingString:@"_"]]) return NO;
    NSArray<NSString *> *v=[[layout substringFromIndex:base.length+1] componentsSeparatedByString:@"_"];
    if (v.count!=3) return NO;
    for (NSString *s in v) {
        if (s.length>8 || ![s isEqual:@(s.integerValue).stringValue] || s.integerValue<0) return NO;
    }
    *view=(ImageView){v[0].integerValue,v[1].integerValue,v[2].integerValue};
    return view->span>=viewGrid/1024 && view->x+view->span<=viewGrid && view->y+view->span<=viewGrid;
}

@interface ImageCanvas : NSView
@property ImageView view;
@property NSPoint anchor;
@property NSRect crop;
@property BOOL trackingCrop;
@property(nonatomic,copy) void (^zoom)(NSString *view, NSWindow *source);
@property NSInteger selected;
@property BOOL owners;
@property BOOL orbit;
@property(nonatomic,strong) NSDictionary *activity;
@property NSUInteger position;
@property (nonatomic,strong) NSMutableArray<NSDictionary *> *tiles;
@property (nonatomic,copy) void (^inspect)(void);
@end

static NSColor *hostColor(BOOL remote) {
    return remote?[NSColor colorWithSRGBRed:1 green:.71 blue:.39 alpha:1]:
                  [NSColor colorWithSRGBRed:.25 green:.87 blue:.81 alpha:1];
}
#include "activity.inc"
@implementation ImageCanvas
- (BOOL)isFlipped { return YES; }
- (void)mouseDown:(NSEvent *)e {
    if (self.activity) return;
    self.anchor=[self convertPoint:e.locationInWindow fromView:nil];
    self.trackingCrop=NSPointInRect(self.anchor,self.bounds);
    self.crop=NSZeroRect;
}
- (void)mouseDragged:(NSEvent *)e {
    if (!self.trackingCrop || !self.zoom || !self.view.span || self.activity) return;
    NSPoint p=[self convertPoint:e.locationInWindow fromView:nil];
    CGFloat dx=p.x-self.anchor.x,dy=p.y-self.anchor.y;
    CGFloat scale=MAX(fabs(dx)/640,fabs(dy)/480);
    self.crop=NSZeroRect;
    if (scale>=.015 && self.view.span>viewGrid/1024) {
        scale=MIN(1,MAX(scale,viewGrid/(1024.0*self.view.span)));
        CGFloat w=640*scale,h=480*scale;
        CGFloat x=MIN(640-w,MAX(0,self.anchor.x-(dx<0?w:0)));
        CGFloat y=MIN(480-h,MAX(0,self.anchor.y-(dy<0?h:0)));
        self.crop=NSMakeRect(x,y,w,h);
    }
    self.needsDisplay=YES;
}
- (void)mouseUp:(NSEvent *)e {
    if (!self.trackingCrop) return;
    self.trackingCrop=NO;
    NSRect r=self.crop;
    self.crop=NSZeroRect;
    self.needsDisplay=YES;
    if (self.activity) return;
    if (NSIsEmptyRect(r)) {
        self.selected=(int)(self.anchor.x/32)+20*(int)(self.anchor.y/40);
        self.inspect();
    } else if (self.zoom && r.size.width<640) {
        ImageView v=self.view;
        NSInteger span=lround(v.span*r.size.width/640);
        NSInteger x=v.x+MIN(v.span-span,lround(v.span*r.origin.x/640));
        NSInteger y=v.y+MIN(v.span-span,lround(v.span*r.origin.y/480));
        self.zoom([NSString stringWithFormat:@"%ld_%ld_%ld",x,y,span],self.window);
    }
}
- (void)drawRect:(NSRect)rect {
    [[NSColor colorWithSRGBRed:.05 green:.09 blue:.15 alpha:1] setFill];
    NSRectFill(self.bounds);
    if (self.activity) { drawActivity(self.activity); return; }
    [[NSColor colorWithSRGBRed:.10 green:.16 blue:.24 alpha:1] setFill];
    for (int i=0;i<240;i++) NSRectFill(NSMakeRect(i%20*32+1,i/20*40+1,30,38));
    for (NSUInteger i=0;i<self.position;i++) {
        NSDictionary *tile=self.tiles[i];
        NSInteger k=[tile[@"key"] integerValue];
        NSRect r=NSMakeRect(k%20*32,k/20*40,32,40);
        [(NSImage *)tile[@"image"] drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationCopy
            fraction:1 respectFlipped:YES hints:nil];
        if (!self.owners) continue;
        NSColor *ink=hostColor([tile[@"remote"] boolValue]);
        [[ink colorWithAlphaComponent:.25] setFill]; NSRectFillUsingOperation(r,NSCompositingOperationSourceOver);
        [ink set]; NSFrameRectWithWidth(r,1);
        [[NSColor colorWithWhite:.06 alpha:1] setFill];
        NSRectFill(NSInsetRect(r,5,12));
        NSString *lane=tile[@"lane"];
        [lane drawAtPoint:NSMakePoint(r.origin.x+(lane.length==1?12:9),r.origin.y+13)
            withAttributes:@{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightBold],
                             NSForegroundColorAttributeName:ink}];
    }
    if (self.orbit) {
        [[NSColor colorWithWhite:.03 alpha:1] setFill]; NSRectFill(NSMakeRect(318,0,4,480));
    }
    if (!NSIsEmptyRect(self.crop)) {
        NSBezierPath *shade=[NSBezierPath bezierPathWithRect:self.bounds];
        [shade appendBezierPathWithRect:self.crop];
        shade.windingRule=NSWindingRuleEvenOdd;
        [[NSColor colorWithWhite:0 alpha:.5] setFill]; [shade fill];
        [NSColor.whiteColor set]; NSFrameRectWithWidth(self.crop,2);
        NSString *factor=[NSString stringWithFormat:@"  %.2f×  ",640.0*viewGrid/(self.crop.size.width*self.view.span)];
        [factor drawAtPoint:NSMakePoint(MIN(550,self.crop.origin.x),MAX(0,self.crop.origin.y-22))
             withAttributes:@{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:14 weight:NSFontWeightBold],
                              NSBackgroundColorAttributeName:NSColor.blackColor,
                              NSForegroundColorAttributeName:hostColor(NO)}];
        return;
    }
    NSInteger k=self.selected;
    if (k>=0) {
        [NSColor.whiteColor set];
        NSFrameRectWithWidth(NSMakeRect(k%20*32+1,k/20*40+1,30,38),2);
    }
}
@end

@interface ImageWindow : NSWindowController <NSWindowDelegate>
@property(nonatomic,readonly) ImageCanvas *canvas;
@property(nonatomic,readonly) NSString *identity;
@property(nonatomic,copy) NSString *activityPath;
@property(nonatomic,copy) void (^advance)(NSUInteger count);
- (instancetype)initWithPath:(NSString *)file identity:(NSString *)space;
@end

@implementation ImageWindow {
    NSString *path;
    NSData *palette;
    NSFileHandle *stream;
    NSMutableData *tail;
    NSTimer *reader,*player;
    NSTextField *heading,*second,*subtitle,*total,*local,*peer,*detail,*recent,*mode;
    NSButton *play,*toggle,*timeline;
    NSSlider *slider;
    NSProgressIndicator *bar;
    BOOL following,failed,offline;
    BOOL seen[240];
    NSUInteger last;
}
- (NSTextField *)field:(NSString *)title frame:(NSRect)rect size:(int)size {
    NSTextField *t=label(self.window.contentView,rect,title,[NSFont systemFontOfSize:size weight:NSFontWeightMedium]);
    t.textColor=NSColor.secondaryLabelColor;
    return t;
}
- (instancetype)initWithPath:(NSString *)file identity:(NSString *)space {
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,910,622)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    self=[super initWithWindow:w];
    if (!self) return nil;
    path=file;
    _activityPath=[file.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Workers.json"];
    offline=space==nil;
    _identity=space;
    palette=[NSData dataWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"ocean62" withExtension:@"rgb"]];
    if (palette.length!=192) return nil;
    w.title=@"Mandelbrot    /    Image Space";
    w.releasedWhenClosed=NO;
    w.delegate=self;
    w.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    w.contentView=[[ImageBackground alloc] initWithFrame:w.contentView.bounds];
    [w center];
    NSView *v=w.contentView;
    heading=label(v,NSMakeRect(22,570,370,36),@"Mandelbrot",[NSFont systemFontOfSize:26 weight:NSFontWeightSemibold]);
    timeline=button(v,NSMakeRect(500,570,165,32),@"Worker timeline",self,@selector(chart:));
    timeline.toolTip=@"Inspect worker start and finish times after all tiles arrive.";
    subtitle=[self field:@"Waiting for the Station…" frame:NSMakeRect(24,550,640,22) size:13];
    mode=[self field:@"" frame:NSMakeRect(683,566,205,27) size:15];
    mode.textColor=hostColor(NO);
    _canvas=[[ImageCanvas alloc] initWithFrame:NSMakeRect(24,64,640,480)];
    _canvas.tiles=[NSMutableArray array];
    _canvas.selected=-1;
    _canvas.toolTip=@"Click to inspect a tile. Drag a rectangle to render a new Space.";
    __weak ImageWindow *weak=self;
    _canvas.inspect=^{ [weak refresh]; };
    [v addSubview:_canvas];
    [self field:@"PUBLISHED TILES" frame:NSMakeRect(684,515,204,22) size:12];
    total=label(v,NSMakeRect(682,469,214,46),@"",[NSFont monospacedDigitSystemFontOfSize:32 weight:NSFontWeightMedium]);
    bar=[[NSProgressIndicator alloc] initWithFrame:NSMakeRect(685,451,198,14)];
    bar.indeterminate=NO; bar.maxValue=240; [v addSubview:bar];
    local=[self field:@"" frame:NSMakeRect(684,409,208,26) size:15];
    local.textColor=hostColor(NO);
    peer=[self field:@"" frame:NSMakeRect(684,380,208,26) size:15];
    peer.textColor=hostColor(YES);
    toggle=[NSButton checkboxWithTitle:@"Show workers" target:self action:@selector(overlay:)];
    toggle.frame=NSMakeRect(685,347,198,28); [v addSubview:toggle];
    [self field:@"LATEST RESULTS" frame:NSMakeRect(684,296,204,24) size:12];
    recent=[self field:@"" frame:NSMakeRect(684,184,218,108) size:13];
    recent.font=[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    recent.textColor=NSColor.labelColor;
    [self field:@"INSPECT" frame:NSMakeRect(684,147,204,22) size:12];
    detail=[self field:@"" frame:NSMakeRect(684,54,202,88) size:14];
    detail.textColor=NSColor.labelColor;
    play=button(v,NSMakeRect(19,14,94,38),@"Replay",self,@selector(replay:));
    play.toolTip=@"Show saved tiles in revision order without running the workers.";
    slider=[NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:self action:@selector(scrub:)];
    slider.frame=NSMakeRect(121,21,429,25); [v addSubview:slider];
    button(v,NSMakeRect(562,14,107,38),@"Latest",self,@selector(latest:));
    [self field:@"640 × 480    ·    32 × 40 tiles" frame:NSMakeRect(684,19,212,24) size:13];
    following=YES;
    tail=[NSMutableData data];
    [self refresh];
    return self;
}
- (void)windowWillClose:(NSNotification *)n {
    [reader invalidate]; reader=nil;
    [player invalidate]; player=nil;
}
- (void)showWindow:(id)sender {
    [super showWindow:sender];
    if (!reader && !failed && _canvas.tiles.count<240) {
        __weak ImageWindow *weak=self;
        reader=[NSTimer scheduledTimerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *t){ [weak readTiles]; }];
        [self readTiles];
    }
}
- (BOOL)accept:(NSString *)line {
    NSArray<NSString *> *parts=[line componentsSeparatedByString:@" "];
    if (!last) {
        ImageView view={0};
        if (parts.count!=3 || ![parts[0] isEqual:@"CadetImage1"] ||
            parts[1].length!=32 || [parts[1] rangeOfCharacterFromSet:
            [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet].location!=NSNotFound ||
            (_identity && ![_identity isEqual:parts[1]])) return NO;
        NSString *prefix=@"rays_640_480_32_40_row_orbit62_";
        if ([parts[2] hasPrefix:prefix]) {
            NSArray<NSString *> *v=[[parts[2] substringFromIndex:prefix.length] componentsSeparatedByString:@"_"];
            if (v.count!=4 && (v.count<6 || v.count>518)) return NO;
            for (NSUInteger i=4;i<v.count;i++) {
                NSInteger n=v[i].integerValue;
                if (n<0 || n>(i<6?256:3*(1LL<<54)-1) || ![v[i] isEqual:@(n).stringValue]) return NO;
            }
            if (v.count>=6 && v.count!=6+(NSUInteger)(v[4].integerValue+v[5].integerValue)) return NO;
            for (NSUInteger i=0;i<4;i++) {
                NSInteger n=v[i].integerValue;
                if (n<(i%2?7:0) || n>12 || ![v[i] isEqual:@(n).stringValue]) return NO;
            }
            palette=[NSData dataWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"orbit62" withExtension:@"rgb"]];
            if (palette.length!=192) return NO;
            _canvas.orbit=YES;
            _canvas.zoom=nil;
            _canvas.toolTip=@"Click a tile to inspect its ticket, worker and revision.";
            self.window.title=@"Orbit    /    Raytraced scene comparison";
            heading.frame=NSMakeRect(24,573,300,27);
            NSString *(^caption)(NSString *,NSUInteger)=^NSString *(NSString *title, NSUInteger i) {
                NSInteger count=v.count==4?3:v[4+i].integerValue;
                return [NSString stringWithFormat:@"%@ · %ld %@ · Light %@",title,(long)count,
                        count==1?@"sphere":@"spheres",v[2*i]];
            };
            timeline.frame=NSMakeRect(522,570,143,32);
            heading.font=[NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
            heading.stringValue=caption(@"Parent",0);
            second=label(self.window.contentView,NSMakeRect(348,573,174,27),caption(@"Fork",1),heading.font);
        } else if (!parseView(parts[2],&view)) return NO;
        _canvas.view=view;
        _identity=parts[1];
        last=241;
        return YES;
    }
    if (parts.count!=4 || parts[3].length!=1280 || parts[1].length>9) return NO;
    NSInteger key=parts[0].integerValue,rev=parts[1].integerValue;
    NSString *owner=parts[2];
    BOOL remote=[owner hasPrefix:@"peer"];
    if (!remote && ![owner hasPrefix:@"local"]) return NO;
    NSInteger lane=[owner substringFromIndex:remote?4:5].integerValue;
    if (key<0 || key>=240 || seen[key] || rev<=(NSInteger)last || lane<1 || lane>(remote?32:8) ||
        ![parts[0] isEqual:@(key).stringValue] || ![parts[1] isEqual:@(rev).stringValue] ||
        ![owner isEqual:[(remote?@"peer":@"local") stringByAppendingString:@(lane).stringValue]]) return NO;
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:32 pixelsHigh:40
        bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:96 bitsPerPixel:24];
    const char *bytes=parts[3].UTF8String;
    const unsigned char *colors=palette.bytes;
    const char *alphabet="0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    for (int i=0;i<1280;i++) {
        const char *pos=strchr(alphabet,bytes[i]);
        if (!pos || !bytes[i]) return NO;
        memcpy(bitmap.bitmapData+i*3,colors+(pos-alphabet)*3,3);
    }
    NSImage *image=[[NSImage alloc] initWithSize:NSMakeSize(32,40)];
    [image addRepresentation:bitmap];
    seen[key]=YES; last=rev;
    [_canvas.tiles addObject:@{@"image":image,@"key":@(key),@"rev":@(rev),@"remote":@(remote),
        @"lane":@(lane).stringValue,@"worker":owner}];
    return YES;
}
- (void)readTiles {
    if (!stream) stream=[NSFileHandle fileHandleForReadingAtPath:path];
    if (!stream && !offline) return;
    NSError *error=nil;
    NSData *more=[stream readDataUpToLength:327681 error:&error];
    if (!more.length && !error && !offline) return;
    if (more.length) [tail appendData:more];
    failed=error || tail.length>327680;
    NSData *nl=[@"\n" dataUsingEncoding:NSASCIIStringEncoding];
    NSUInteger start=0;
    while (!failed && start<tail.length) {
        NSRange range=[tail rangeOfData:nl options:0 range:NSMakeRange(start,tail.length-start)];
        if (range.location==NSNotFound) break;
        NSUInteger len=range.location-start;
        if (len>(last?1320:9400) || ![self accept:[[NSString alloc] initWithBytes:(const char *)tail.bytes+start
              length:len encoding:NSASCIIStringEncoding]]) failed=YES;
        start=range.location+1;
    }
    [tail replaceBytesInRange:NSMakeRange(0,start) withBytes:NULL length:0];
    if (tail.length>(last?1320:9400) || (offline && (_canvas.tiles.count!=240 || tail.length))) failed=YES;
    if (_canvas.tiles.count==240 || failed) {
        [reader invalidate]; reader=nil;
        [stream closeFile]; stream=nil;
    }
    if (following) _canvas.position=_canvas.tiles.count;
    [self refresh];
    if (self.advance && !failed) self.advance(_canvas.tiles.count);
}
- (void)refresh {
    NSUInteger n=_canvas.position,count=_canvas.tiles.count,there=0;
    NSString *selection=@"Click a tile to inspect it.\nDrag to zoom into a new Space.";
    if (_canvas.orbit) selection=@"Click a tile in either scene to inspect its worker and revision.";
    if (_canvas.view.span==viewGrid/1024) selection=@"Maximum zoom. Click a tile to inspect it.";
    NSMutableString *lines=[NSMutableString string];
    for (NSUInteger i=0;i<n;i++) {
        NSDictionary *t=_canvas.tiles[i];
        if ([t[@"remote"] boolValue]) there++;
        NSInteger k=[t[@"key"] integerValue];
        if (i+6>=n) [lines insertString:[NSString stringWithFormat:@"#%-3ld  %-7s  r%@\n",
            k+1,[t[@"worker"] UTF8String],t[@"rev"]] atIndex:0];
        if (k==_canvas.selected) selection=[NSString stringWithFormat:@"Ticket %ld\n%@   ·   Revision %@\nPublished %lu of 240",
                                           k+1,t[@"worker"],t[@"rev"],i+1];
    }
    detail.stringValue=selection;
    recent.stringValue=lines;
    if (_identity && last) subtitle.stringValue=[NSString stringWithFormat:@"%@    ·    Space   %@     ·     Revision %lu",
        _canvas.orbit?@"Orbit":[NSString stringWithFormat:@"%.2f×",(double)viewGrid/_canvas.view.span],_identity,
        n?[_canvas.tiles[n-1][@"rev"] unsignedIntegerValue]:241UL];
    if (failed) subtitle.stringValue=offline?@"Choose a complete .tiles export.":@"The link stopped. Reopen this Space from the Station volume.";
    mode.stringValue=failed?@"Stream stopped":player?@"Replay":!following?@"Paused":count==240?@"Complete":@"Live";
    total.stringValue=[NSString stringWithFormat:@"%lu / 240",n];
    bar.doubleValue=n;
    local.stringValue=[NSString stringWithFormat:@"Local     ·     %lu",n-there];
    peer.stringValue=[NSString stringWithFormat:@"Remote     ·     %lu",there];
    slider.maxValue=MAX(1,count); slider.integerValue=n; slider.enabled=count>0;
    play.enabled=count>0;
    timeline.enabled=count==240 && !failed;
    if (_canvas.activity) {
        slider.enabled=play.enabled=toggle.enabled=NO;
        mode.stringValue=@"Worker timeline";
        detail.stringValue=@"Bars show elapsed time inside tile routines, including preemption. Gaps include Station waits.";
    }
    play.title=player?@"Pause":n==count?@"Replay":@"Play";
    _canvas.needsDisplay=YES;
}
- (void)capture:(NSString *)file withWorkers:(BOOL)owners {
    if (owners) {
        [toggle performClick:nil];
        _canvas.selected=[_canvas.tiles.lastObject[@"key"] integerValue];
        [self refresh];
    }
    NSView *v=self.window.contentView;
    NSBitmapImageRep *rep=[v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES];
    if (owners) {
        _canvas.selected=-1;
        [toggle performClick:nil];
    }
}
- (void)chart:(id)sender {
    if (_canvas.activity) {
        _canvas.activity=nil;
        timeline.title=@"Worker timeline";
        toggle.enabled=YES;
    } else {
        NSDictionary *data=workerTrace(_activityPath,_identity,_canvas.tiles);
        if (!data) { subtitle.stringValue=@"Waiting for Workers.json. Older exports have no timing data."; return; }
        [self latest:nil];
        _canvas.activity=data;
        timeline.title=@"Back to image";
    }
    [self refresh];
}
- (void)overlay:(NSButton *)b { _canvas.owners=(b.state==NSControlStateValueOn); [self refresh]; }
- (void)scrub:(id)sender {
    [player invalidate]; player=nil; following=NO;
    _canvas.position=MIN(slider.integerValue,_canvas.tiles.count);
    [self refresh];
}
- (void)latest:(id)sender {
    if (_canvas.activity) [self chart:nil];
    [player invalidate]; player=nil; following=YES;
    _canvas.position=_canvas.tiles.count; [self refresh];
}
- (void)replay:(id)sender {
    if (player) { [self scrub:nil]; return; }
    if (_canvas.position==_canvas.tiles.count) _canvas.position=0;
    following=NO;
    __weak ImageWindow *weak=self;
    player=[NSTimer scheduledTimerWithTimeInterval:.05 repeats:YES block:^(NSTimer *timer){
        ImageWindow *w=weak;
        if (w.canvas.position<w.canvas.tiles.count) w.canvas.position++;
        if (w.canvas.position==w.canvas.tiles.count) [w latest:nil];
        else [w refresh];
    }];
    [self refresh];
}
@end
