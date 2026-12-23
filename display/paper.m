// Hosted text and window chrome only. Guest pixels arrive in raw BGRA.
#import <Cocoa/Cocoa.h>
#include <stdio.h>

enum { ink=0x163538, dim=0x486365, green=0x08765E, mint=0xA6F1C7,
       paper=0xFDFCF4, white=0xF8FFF5, teal=0x104646, edge=0x9CBDB1 };

static NSColor *color(int rgb) {
    return [NSColor colorWithSRGBRed:(rgb>>16)/255.0 green:((rgb>>8)&255)/255.0
                                blue:(rgb&255)/255.0 alpha:1];
}
static int w,h;
static void box(int x,int y,int width,int height,int c) {
    [color(c) setFill];
    NSRectFill(NSMakeRect(x,h-y-height,width,height));
}
static NSFont *mono(int pt) {
    return [NSFont monospacedSystemFontOfSize:pt weight:NSFontWeightMedium];
}
static void label(int x,int y,int pt,int c,NSString *str) {
    NSFont *font=pt==22 ? [NSFont systemFontOfSize:pt weight:NSFontWeightBold]
                        : mono(pt);
    [str drawAtPoint:NSMakePoint(x,h-y-pt*1.2)
      withAttributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:color(c)}];
}
static int draw(NSDictionary *s) {
    w=[s[@"w"] intValue];
    h=[s[@"h"] intValue];
    if (w<1 || h<1 || w>4096 || h>4096) return 1;
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(NULL,w,h,8,4*w,space,
        kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!ctx) return 1;
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO]];
    box(0,0,w,h,paper);
    BOOL side = w>=770 && h>=586;
    BOOL paused = [s[@"needsDisplay"] boolValue];
    NSString *resume = @"(c.refuel :display :desktop 250)";
    int sep = side ? w-416 : w;
    int panes=(int)[s[@"surfaces"] count];
    if (panes<2 || panes>3) return 1;
    int pitch=(h-46)/panes, scale=side ? MIN(48,(pitch-(panes==3 ? 38 : 30))/5) : 0;
    int tw=scale*8, th=scale*5, left=sep+(416-tw)/2;
    box(0,0,w,46,teal);
    label(17,9,22,white,@"Cadet");
    if (sep>=300 || ![s[@"controls"] count]) label(109,15,14,mint,@"Fennel");
    if (![s[@"controls"] count] || sep>412)
        label(sep-([s[@"controls"] count] ? 212 : 116),15,13,white,s[@"mode"]);
    box(0,46,9,h-80,0xD0E1D4);
    box(1,[s[@"thumb"] intValue],7,26,0x719D8C);
    int i=0;
    for (NSArray *row in s[@"rows"]) {
        int y=59+21*i++;
        if ([row[1] boolValue]) {
            box(19,y+1,3,17,0x42AA84);
        }
        int c=[row[1] boolValue] ? ink : green;
        if (i-1==[s[@"cursorRow"] intValue]) {
            NSString *prefix=s[@"before"];
            CGFloat advance=[prefix sizeWithAttributes:@{NSFontAttributeName:mono(15)}].width;
            int x=31+(int)ceil(advance);
            label(31,y,15,c,prefix);
            box(x+1,y,2,19,green);
            label(x+4,y,15,c,s[@"after"]);
        } else label(31,y,15,c,row[0]);
    }
    if (side) {
        if (paused) {
            box(sep,0,416,46,0x853D20);
            label(sep+16,5,13,white,@"Drawing paused. Click to fund :display.");
            label(sep+16,23,14,white,resume);
        } else {
            box(sep,0,416,46,0x153C40);
            label(sep+16,15,14,mint,@"Keel   /   SPARK");
            if ([s[@"meter"] length]) label(w-192,15,13,white,s[@"meter"]);
            else label(w-108,15,14,white,@"VSOCK 9004");
        }
        box(sep,46,416,h-46,0xDDEDE5);
        box(sep,46,1,h-46,edge);
        for (int n=0;n<panes;n++) {
            int top=46+n*pitch;
            NSArray *meta=s[@"surfaces"][n];
            label(sep+16,top+7,14,ink,meta[0]);
            label(w-92,top+7,13,[meta[1] isEqual:@"active"] ? green : 0x9F4924,meta[1]);
            box(left-1,top+29,tw+2,th+2,edge);
            box(left,top+30,tw,th,0xC9DFD6);
            if ([meta[1] length]==0)
                label(sep+124,top+20+th/2,13,dim,@"Waiting for a frame");
        }
    }
    box(0,h-34,sep,34,0xDFEDE1);
    if (paused) {
        label(17,h-25,13,0x853D20,side ? @"Check credit with (c.balance :desktop)" : resume);
    } else {
        label(17,h-25,13,dim,sep>545 ? @"Return  run     ↑ ↓  history     Click  recall     ^D  exit"
                                      : @"Return  run    ↑ ↓  history    ^D  exit");
    }
    // The hosted controls stay on the console side. The guest's pictures
    // below are still copied byte for byte into the drawing panes.
    for (NSArray *item in s[@"controls"]) {
        int x=[item[0] intValue], y=[item[1] intValue];
        int width=[item[2] intValue], height=[item[3] intValue];
        int pt=[item[6] intValue];
        NSString *title=item[7];
        if (width) {
            box(x,y,width,height,[item[4] intValue]);
            if (!pt) continue;
            while (pt>8 && [title sizeWithAttributes:@{NSFontAttributeName:mono(pt)}].width>width-4) pt--;
            CGFloat advance=[title sizeWithAttributes:@{NSFontAttributeName:mono(pt)}].width;
            x+=(width-(int)ceil(advance))/2;
            y+=(height-pt-3)/2;
        }
        label(x,y,pt,[item[5] intValue],title);
    }
    [NSGraphicsContext setCurrentContext:nil];
    unsigned char *data=CGBitmapContextGetData(ctx);
    for (int n=0;n<panes;n++) {
        if (![s[@"surfaces"][n][1] length]) continue;
        unsigned char row[384*4];
        int top=76+n*pitch, dest=0;
        for (int y=0;y<240;y++) {
            if (fread(row,1,sizeof row,stdin)!=sizeof row) return 1;
            // Consume every native row even when the panel is hidden.
            if (dest>=th || y!=dest*240/th) continue;
            unsigned char *out=data+4*((top+dest++)*w+left);
            if (tw==384) memcpy(out,row,sizeof row);
            else for (int x=0;x<tw;x++) memcpy(out+4*x,row+4*(x*384/tw),4);
        }
    }
    if ([s[@"save"] boolValue]) {
        CGImageRef image=CGBitmapContextCreateImage(ctx);
        NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithCGImage:image];
        CGImageRelease(image);
        NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        NSString *path=[s[@"funding"] boolValue] ? @"build/display/funding.png" :
                       [s[@"meter"] length] ? @"build/display/live.png" : @"build/display/terminal.png";
        if (![png writeToFile:path atomically:YES]) return 1;
    }
    size_t count=fwrite(data,4,w*h,stdout);
    fflush(stdout);
    CGContextRelease(ctx);
    return count==(size_t)w*h ? 0 : 1;
}

int main(void) {
    uint32_t size;
    @autoreleasepool {
        uint32_t cell=ceil([@"M" sizeWithAttributes:@{NSFontAttributeName:mono(15)}].width);
        fwrite(&cell,sizeof cell,1,stdout);
        fflush(stdout);
    }
    while (fread(&size,sizeof size,1,stdin)==1) @autoreleasepool {
        if (size>1024*1024) return 1;
        NSMutableData *json=[NSMutableData dataWithLength:size];
        if (fread(json.mutableBytes,1,size,stdin)!=size) return 1;
        NSDictionary *state=[NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
        if (!state || draw(state)) return 1;
    }
    return 0;
}
