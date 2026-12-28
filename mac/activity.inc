// The trace is a separate observation. Tile ownership always comes from
// the image Space. Missing or inconsistent timing metadata cannot change it.
static NSDictionary *workerTrace(NSString *path,NSString *space,NSArray *tiles) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSDictionary *info=[fm attributesOfItemAtPath:path error:nil];
    if (![info.fileType isEqual:NSFileTypeRegular] || info.fileSize>32768 || tiles.count!=240) return nil;
    NSData *data=[NSData dataWithContentsOfFile:path];
    if (!data.length || data.length>32768) return nil;
    NSDictionary *trace=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![trace isKindOfClass:NSDictionary.class] || ![space isEqual:trace[@"id"]]) return nil;
    NSMutableDictionary *owners=[NSMutableDictionary dictionary];
    for (NSDictionary *t in tiles) owners[t[@"key"]]=t[@"worker"];
    for (NSString *name in @[@"local",@"peer"]) {
        NSDictionary *part=trace[name];
        if (!part && [name isEqual:@"peer"]) continue;
        if (![part isKindOfClass:NSDictionary.class] || ![part[@"trace"] isKindOfClass:NSArray.class]) return nil;
        int width=[name isEqual:@"peer"]?32:8;
        for (NSString *key in @[@"seconds",@"peak",@"mean"]) {
            NSNumber *v=part[key];
            if (![v isKindOfClass:NSNumber.class] || !isfinite(v.doubleValue) || v.doubleValue<0) return nil;
        }
        double seconds=[part[@"seconds"] doubleValue];
        if (seconds<=0 || seconds>120 || [part[@"peak"] intValue]>width || [part[@"mean"] doubleValue]>width) return nil;
        for (NSArray *row in part[@"trace"]) {
            if (![row isKindOfClass:NSArray.class] || row.count!=4) return nil;
            for (id n in row) if (![n isKindOfClass:NSNumber.class]) return nil;
            int lane=[row[1] intValue],a=[row[2] intValue],b=[row[3] intValue];
            if (lane<1 || lane>width || a<0 || b<=a || b>seconds*10000+1 ||
                ![owners[row[0]] isEqual:[name stringByAppendingString:@(lane).stringValue]]) return nil;
            [owners removeObjectForKey:row[0]];
        }
    }
    return owners.count?nil:trace;
}
static void chartText(NSString *s,int x,int y,int size,NSColor *ink) {
    [s drawAtPoint:NSMakePoint(x,y) withAttributes:@{NSForegroundColorAttributeName:ink,
        NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightMedium]}];
}
static void drawActivity(NSDictionary *trace) {
    NSColor *quiet=[NSColor colorWithWhite:.72 alpha:1];
    double span=MAX([trace[@"peer"][@"seconds"] doubleValue],[trace[@"local"][@"seconds"] doubleValue]);
    int top=6;
    for (int g=0;g<2;g++) {
        NSDictionary *part=trace[g?@"peer":@"local"];
        if (!part) continue;
        NSColor *ink=hostColor(g);
        int lanes=g?32:8,step=trace[@"peer"]?9:36;
        chartText([NSString stringWithFormat:@"%@    ·    peak %d    ·    average %.2f    ·    %.3f s",
            g?@"Remote":@"Local",[part[@"peak"] intValue],[part[@"mean"] doubleValue],
            [part[@"seconds"] doubleValue]],14,top,14,ink);
        top+=26;
        for (int i=0;i<lanes;i++) {
            [[NSColor colorWithSRGBRed:.105 green:.17 blue:(i/4)%2?.26:.235 alpha:1] setFill];
            NSRectFill(NSMakeRect(40,top+i*step,582,step-1));
            if (i==0 || (i+1)%4==0) chartText(@(i+1).stringValue,12,top+i*step-3,11,quiet);
        }
        for (int i=0;i<=4;i++) {
            [[NSColor colorWithSRGBRed:.21 green:.27 blue:.36 alpha:1] setFill];
            NSRectFill(NSMakeRect(40+145.5*i,top,1,lanes*step));
        }
        [ink setFill];
        for (NSArray *row in part[@"trace"]) {
            double a=[row[2] doubleValue],b=[row[3] doubleValue];
            NSRectFill(NSMakeRect(floor(40+582*a/(10000*span)),top+([row[1] intValue]-1)*step,
                                  MAX(1,round(582*(b-a)/(10000*span))),step-2));
        }
        top+=lanes*step+6;
    }
    for (int i=0;i<=4;i++)
        chartText([NSString stringWithFormat:@"%.0f ms",250*span*i],i==4?575:36+145*i,top,11,quiet);
    chartText(@"Each row is a worker. Time starts at each guest’s own GO signal.",14,456,13,quiet);
}
