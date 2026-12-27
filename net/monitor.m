// Render a duet.fnl event snapshot to opaque BGRA for drawterm's ARGB32 screen.
// Cocoa provides fonts and offscreen drawing. Only drawterm owns a window.
#import <Cocoa/Cocoa.h>

enum { Night=0x10212A, Card=0x19313D, Line=0x34505B, Grey=0xABC2C8,
       Text=0xF0F7F7, Mint=0x76E4BD, Gold=0xFFC377, Sky=0x84CCFF };

static NSColor *ink(int rgb) {
    return [NSColor colorWithSRGBRed:(rgb>>16)/255.0 green:((rgb>>8)&255)/255.0
                                blue:(rgb&255)/255.0 alpha:1];
}
static void box(int x,int y,int w,int h,int color) {
    [ink(color) setFill];
    NSRectFill(NSMakeRect(x,640-y-h,w,h));
}
static void text(int x,int y,int size,int color,NSString *str) {
    NSFont *font = size<=15 ? [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightMedium]
                            : [NSFont systemFontOfSize:size weight:NSFontWeightSemibold];
    [str drawAtPoint:NSMakePoint(x,640-y-size*1.2)
      withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:ink(color)}];
}
static void node(int top,NSString *label,NSDictionary *n,int accent) {
    box(40,top,880,142,Card);
    int cpus=[n[@"cpus"] intValue];
    text(60,top+16,21,Text,label);
    if (!cpus) {
        text(60,top+66,15,Grey,@"Connecting...");
        return;
    }
    text(60,top+53,29,accent,[NSString stringWithFormat:@"%d vCPUs",cpus]);
    text(60,top+103,14,Grey,n[@"closed"] ? @"Settled" : @"Connected");
    text(238,top+19,14,Grey,@"CLERK RECEIPTS");
    for (int i=0;i<cpus;i++)
        box(238+(i%18)*19,top+52+(i/18)*20,15,15,n[@"clerk"] ? accent : Line);
    if (n[@"clerk"])
        text(238,top+104,14,Text,[NSString stringWithFormat:@"%d × 42   /   %.2f µs billed",
                                  cpus,[n[@"clerk"] doubleValue]/1000]);
    text(625,top+19,14,Grey,@"ALL CPUs IDLE");
    text(625,top+52,26,Text,n[@"idle"] ? [NSString stringWithFormat:@"%.1f ms",
        [n[@"idle"] doubleValue]/1000] : @"—");
    text(625,top+104,14,Grey,n[@"alarms"] ?
         [NSString stringWithFormat:@"Timed waits   %@",n[@"alarms"]] : @"Awaiting sample");
}
static void render(NSDictionary *s) {
    BOOL complete = s[@"client"][@"closed"] && s[@"server"][@"closed"];
    box(0,0,960,640,Night);
    box(40,41,8,32,Mint);
    text(64,33,36,Text,@"Keel");
    text(156,47,15,Grey,@"CADET   /   UDP BETWEEN GUESTS");
    text(766,47,15,complete ? Mint : Sky,complete ? @"SESSION ENDED" : @"LIVE SESSION");
    node(110,@"Sender",s[@"client"],Sky);
    node(266,@"Receiver",s[@"server"],Mint);
    text(40,445,15,Grey,@"RECEIVER DISPATCH");
    text(356,445,15,Grey,@"APPLICATION");
    text(672,445,15,Grey,@"UDP REPLIES");
    text(40,476,23,Text,s[@"debit"] ? @"Refueled" : @"No refill observed");
    text(356,476,23,Text,s[@"app"] ?: @"Awaiting request");
    text(672,476,23,Text,[NSString stringWithFormat:@"%@ of 2 collected",s[@"replies"]]);
    if (s[@"debit"])
        text(40,516,14,Mint,[NSString stringWithFormat:@"%@ reserve ticks",s[@"debit"]]);
    if (s[@"app"]) text(356,516,14,Gold,@"First grant spent  1 ms");
    if (s[@"lost"]) text(672,516,14,Gold,@"Test packet dropped");
    box(40,564,880,1,Line);
    text(40,589,14,Grey,@"Each lit square is a verified clerk result on one vCPU.");
    text(779,589,14,Grey,@"9P / dev/draw");
}
int main(int argc,char **argv) {
    @autoreleasepool {
        if (argc!=4) return 2;
        int w=atoi(argv[1]),h=atoi(argv[2]);
        if (w<1 || h<1 || w>4096 || h>4096) return 2;
        NSData *raw=[NSData dataWithBytes:argv[3] length:strlen(argv[3])];
        NSDictionary *state=[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil];
        if (!state) return 2;
        CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx=CGBitmapContextCreate(NULL,w,h,8,4*w,space,
            kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little);
        CGColorSpaceRelease(space);
        if (!ctx) return 1;
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO]];
        box(0,640-h,w,h,Night);
        double scale=MIN(w/960.,h/640.);
        CGContextTranslateCTM(ctx,(w-960*scale)/2,(h-640*scale)/2);
        CGContextScaleCTM(ctx,scale,scale);
        render(state);
        [NSGraphicsContext setCurrentContext:nil];
        if (state[@"server"][@"closed"] && state[@"client"][@"closed"]) {
            CGImageRef image=CGBitmapContextCreateImage(ctx);
            NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithCGImage:image];
            CGImageRelease(image);
            NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            if (![png writeToFile:@"build/net/pair.png" atomically:YES]) return 1;
        }
        size_t n=fwrite(CGBitmapContextGetData(ctx),4,w*h,stdout);
        CGContextRelease(ctx);
        return n==(size_t)w*h ? 0 : 1;
    }
}
