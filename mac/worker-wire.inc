// Paired transport for the desktop's channel.fnl and carrier.fnl.
// Only the Keel guests interpret Ethernet payloads. Each connection owns
// fresh challenges, independent sequence numbers and its own frame key.
static void require(BOOL ok, NSString *reason) {
    if (!ok) @throw [NSException exceptionWithName:@"Station" reason:reason userInfo:nil];
}
static NSData *bytes(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
static NSString *hex(NSData *d) {
    const unsigned char *p=d.bytes;
    NSMutableString *s=[NSMutableString string];
    for (NSUInteger i=0;i<d.length;i++) [s appendFormat:@"%02x",p[i]];
    return s;
}
static NSString *nonce(void) {
    unsigned char b[16]; arc4random_buf(b,sizeof b);
    return hex([NSData dataWithBytes:b length:sizeof b]);
}
static BOOL identifier(id name) {
    return [name isKindOfClass:NSString.class] && [name length]==32 &&
        [name rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet].location==NSNotFound;
}
static NSData *tagBytes(NSString *s) {
    require([s isKindOfClass:NSString.class] && s.length==64,@"Missing authentication tag");
    uint8_t raw[32];
    for (int i=0;i<64;i++) {
        int x=[s characterAtIndex:i];
        require((x>='a' && x<='f') || (x>='0' && x<='9'),@"Invalid tag");
        int v=x>='a'?x-'a'+10:x-'0';
        if (i%2) raw[i/2]|=v; else raw[i/2]=v<<4;
    }
    return [NSData dataWithBytes:raw length:32];
}
static NSData *mac(NSData *key, NSString *prefix, NSData *body) {
    NSMutableData *msg=[bytes(prefix) mutableCopy];
    if (body) [msg appendData:body];
    unsigned char tag[32];
    CCHmac(kCCHmacAlgSHA256,key.bytes,key.length,msg.bytes,msg.length,tag);
    return [NSData dataWithBytes:tag length:32];
}
static uint64_t nowMS(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC)/1000000; }
static _Atomic int stopping;
static int waitFor(int fd, int other, uint64_t limit) {
    while (!stopping && nowMS()<limit) {
        struct pollfd items[]={{fd,POLLIN,0},{other,POLLIN,0}};
        int n=poll(items,other<0?1:2,200);
        if (n<0 && errno==EINTR) continue;
        require(n>=0,@"Socket unavailable");
        if (n) return items[0].revents?fd:other;
    }
    require(NO,stopping?@"Stopped":@"Peer or guest timed out");
    return -1;
}
static void transmit(int fd, const void *data, size_t length) {
    const char *p=data;
    while (length) {
        ssize_t k=write(fd,p,length);
        if (k<0 && errno==EINTR) continue;
        require(k>0,@"Connection interrupted");
        length-=k; p+=k;
    }
}
static void sendData(int fd,NSData *body) { transmit(fd,body.bytes,body.length); }
static void receiveBytes(int fd,void *dst,size_t length,uint64_t until) {
    char *p=dst;
    while (length) {
        waitFor(fd,-1,until);
        ssize_t k=read(fd,p,length);
        if (k<0 && errno==EINTR) continue;
        require(k>0,@"Connection closed");
        length-=k; p+=k;
    }
}
static NSString *line(int fd,int maximum,int ms) {
    uint64_t end=nowMS()+ms;
    char buf[512];
    for (int i=0;i<maximum;i++) {
        receiveBytes(fd,buf+i,1,end);
        if (buf[i]=='\n') {
            NSString *s=[[NSString alloc] initWithBytes:buf length:i encoding:NSASCIIStringEncoding];
            require(s!=nil,@"Invalid control encoding");
            return s;
        }
    }
    require(NO,@"Control line too long");
    return nil;
}
static void tune(int fd) {
    struct timeval limit={5,0};
    setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&limit,sizeof limit);
    int yes=1;
    setsockopt(fd,IPPROTO_TCP,TCP_NODELAY,&yes,sizeof yes);
}
typedef struct {
    int control,link;
    BOOL datagram;
    uint64_t rx,tx,frames;
    NSString *session,*challenges;
    NSData *key,*token;
} Wire;
static void handshake(Wire *w,NSData *key) {
    NSString *fresh=nonce();
    sendData(w->control,bytes([fresh stringByAppendingString:@"\n"]));
    NSString *peer=line(w->control,33,4000);
    require(identifier(peer),@"Invalid peer challenge");
    w->challenges=[fresh stringByAppendingString:peer];
    w->session=[@"cadet/worker/1/" stringByAppendingString:w->challenges];
    w->key=key;
    w->token=mac(key,[w->session stringByAppendingString:@"/ethernet"],nil);
}
static NSDictionary *command(Wire *w,int ms) {
    NSString *s=line(w->control,512,ms);
    require(s.length>64,@"Unsigned message");
    NSData *tag=tagBytes([s substringToIndex:64]),*body=bytes([s substringFromIndex:64]);
    NSString *prefix=[NSString stringWithFormat:@"%@desktop%llu/",w->session,++w->rx];
    require(!timingsafe_bcmp(tag.bytes,mac(w->key,prefix,body).bytes,32),@"Pairing or command sequence rejected");
    id obj=[NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
    require([obj isKindOfClass:NSDictionary.class],@"Invalid command");
    return obj;
}
static void respond(Wire *w,NSDictionary *reply) {
    NSData *body=[NSJSONSerialization dataWithJSONObject:reply options:0 error:nil];
    require(body && body.length<16319,@"Invalid reply");
    NSString *prefix=[NSString stringWithFormat:@"%@worker%llu/",w->session,++w->tx];
    NSMutableData *out=[bytes(hex(mac(w->key,prefix,body))) mutableCopy];
    [out appendData:body]; [out appendData:bytes(@"\n")];
    sendData(w->control,out);
}
static void putPacket(Wire *w, NSData *packet) {
    NSMutableData *data=[mac(w->token,@"request",packet) mutableCopy];
    [data appendData:packet];
    if (w->datagram) {
        require(send(w->link,data.bytes,data.length,0)==(ssize_t)data.length,@"UDP link lost");
    } else {
        uint16_t n=htons(data.length);
        transmit(w->link,&n,2); sendData(w->link,data);
    }
}
static NSData *packet(Wire *w,uint64_t end) {
    uint8_t raw[1244];
    while (YES) {
        ssize_t size;
        if (w->datagram) {
            waitFor(w->link,-1,end);
            size=recv(w->link,raw,sizeof raw,0);
            require(size>0,@"UDP reply unavailable");
            if (size<=32 || size>=sizeof raw) continue;
        } else {
            uint16_t n;
            receiveBytes(w->link,&n,2,end); size=ntohs(n);
            require(size>32 && size<sizeof raw,@"Invalid carrier length");
            receiveBytes(w->link,raw,size,end);
        }
        NSData *part=[NSData dataWithBytes:raw+32 length:size-32];
        if (!timingsafe_bcmp(raw,mac(w->token,@"reply",part).bytes,32)) return part;
        require(w->datagram,@"Frame authentication failed");
    }
}
static void checkRecord(const uint8_t *frame,unsigned n,uint64_t index,BOOL reply) {
    const uint8_t *port=frame+(reply?34:36);
    require(n>=78 && port[0]*256+port[1]==7003,@"Expected paired guest port");
    if (!index) {
        require(n==94 && memcmp(frame+42,"CK2-",4),@"Guest refused Station identity");
        require(!memcmp(frame+42,reply?"CK2!":"CK2?",4),@"Expected guest handshake");
    } else {
        uint32_t sequence;
        memcpy(&sequence,frame+43,4);
        require(n>=80 && frame[42]==(reply?0xd2:0xd1) && ntohl(sequence)==index,@"Expected encrypted guest record");
    }
}
static void relayFrame(Wire *w,int nic,uint64_t end) {
    uint32_t size;
    receiveBytes(nic,&size,4,end);
    unsigned length=ntohl(size);
    uint8_t frame[1514];
    require(length>=60 && length<=sizeof frame,@"Bad guest frame");
    receiveBytes(nic,frame,length,end);
    checkRecord(frame,length,w->frames,NO);
    uint64_t index=CFSwapInt64HostToBig(w->frames);
    for (unsigned pos=0;pos<length;pos+=1200) {
        unsigned char header[11];
        memcpy(header,&index,8);
        header[8]=length>>8; header[9]=length; header[10]=pos/1200;
        NSMutableData *piece=[NSMutableData dataWithBytes:header length:11];
        [piece appendBytes:frame+pos length:MIN(length-pos,1200)];
        putPacket(w,piece);
    }
    unsigned seen=0,total=0;
    do {
        NSData *piece=packet(w,end);
        const unsigned char *p=piece.bytes;
        if (piece.length<11 || memcmp(&index,p,8)) continue;
        unsigned n=p[8]*256+p[9], offset=p[10]*1200;
        if (n<60 || n>sizeof frame || (total && total!=n) || offset>=n ||
            piece.length!=11+MIN(n-offset,1200) || (seen & (1u<<p[10]))) continue;
        total=n;
        memcpy(frame+offset,p+11,piece.length-11);
        seen|=1u<<p[10];
    } while (seen!=(total>1200?3:1));
    checkRecord(frame,total,w->frames,YES);
    size=htonl(total);
    transmit(nic,&size,4); transmit(nic,frame,total);
    w->frames++;
}
