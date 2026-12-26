// Host-facing view of mac/live.lua's bounded presentation record.
// The guest emits packed vectors. Only the final rasterization is on macOS.
typedef struct {
    char name[48], surface[48], state[16];
    uint64_t seq, cpu, generation, commands[72];
} Tile;
typedef struct {
    uint64_t pid, cpus, boot, displayCredit, frames;
    Tile tiles[3];
} Update;
_Static_assert(sizeof(Update)==2176,"desktop record size");

static NSImage *renderTile(const Tile *tile) {
    NSMutableData *data=[NSMutableData dataWithLength:384*240*4];
    uint32_t *pixels=data.mutableBytes;
    for (unsigned i=0;i<384*240;i++) pixels[i]=0xff000000;
    for (int i=0;i<72;i++) {
        uint64_t v=tile->commands[i];
        if (!v) continue;
        int x=v&511,y=(v>>9)&255,end=(v>>17)&511,bottom=(v>>26)&255;
        if ((v>>61) || ((v>>34)&3) || x>=end || end>384 || y>=bottom || bottom>240) return nil;
        uint32_t ink=0xff000000|((v>>36)&0xffffff);
        int w=end-x;
        if ((v>>60) && (w!=bottom-y || (w&1) || w>40)) return nil;
        for (int j=y;j<bottom;j++) {
            int span=w;
            if (v>>60) {
                int dy=2*(j-y)+1-w;
                span=((int)sqrt(w*w-dy*dy)+1)/2;
            }
            int a=(v>>60)?x+w/2-span:x, b=(v>>60)?x+w/2+span:end;
            for (int k=a;k<b;k++) pixels[j*384+k]=ink;
        }
    }
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGColorSpaceRef color=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=CGImageCreate(384,240,8,32,384*4,color,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst,
                                  provider,NULL,false,kCGRenderingIntentDefault);
    NSImage *result=[[NSImage alloc] initWithCGImage:image size:NSMakeSize(384,240)];
    CGImageRelease(image);
    CGColorSpaceRelease(color);
    CGDataProviderRelease(provider);
    return result;
}
