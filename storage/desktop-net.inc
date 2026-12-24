// Private point-to-point peer for a *guest initiated* request. Only a
// complete UDP frame emitted by the VirtIO device triggers this response.
// The console receives the bytes validated and collected by the guest.
static word answered;
static void answer_frame(unsigned port,unsigned length) {
    byte frame[1514];
    uint32_t n;
    unsigned size=length+42<60 ? 60 : length+42;
    if (!io(wire,&n,4,0) || ntohl(n)!=size || !io(wire,frame,size,0))
        die("missing desktop datagram");
    unsigned source=get16(frame+34);
    if (memcmp(frame,guest,6) || memcmp(frame+6,host,6) || get16(frame+12)!=0x800 ||
        frame[14]!=0x45 || get16(frame+16)!=28+length || frame[23]!=17 ||
        checksum(frame+14,20) || memcmp(frame+26,src,4) || memcmp(frame+30,dst,4) ||
        source!=40000+(group->packets+1)%20000 || get16(frame+36)!=port ||
        get16(frame+38)!=length+8 || !get16(frame+40) || udp_checksum(frame,length+8))
        die("invalid desktop datagram");
    memcpy(frame,host,6);
    memcpy(frame+6,guest,6);
    memcpy(frame+26,dst,4);
    memcpy(frame+30,src,4);
    // Swapping the addresses leaves the IPv4 checksum unchanged.
    set16(frame+34,port);
    set16(frame+36,source);
    if (port==7001) for (unsigned i=42;i<42+length;i++)
        if (frame[i]>='a' && frame[i]<='z') frame[i]-='a'-'A';
    set16(frame+40,0);
    unsigned sum=udp_checksum(frame,length+8);
    set16(frame+40,sum ? sum : 65535);
    if (!io(wire,&n,4,1) || !io(wire,frame,size,1)) die("desktop peer unavailable");
    answered++;
}

// Slots 9..15 on the private display console. An empty grant always
// returns control to the desktop, including midway through a packet.
static int desktop_network(word hz,Refuel r,word op,word epoch) {
    static unsigned port,length;
    const word submitted=NO_PACKET-1;
    byte body[1472];
    word size=NO_PACKET;
    GrantReply receipt={0};
    NetworkReport *report=&uplink.report;
    Sample *s=&report->sample;
    if (r.slot>15 || (op!=DIRECT && op!=GIVE)) die("invalid desktop network operation");
    if (r.slot>=10 && r.slot<14) {
        r.slot-=10;
        resident_grant(hz,&r,op,epoch,&receipt);
    } else {
        resident_grant(hz,NULL,DIRECT,1,NULL);
        int collect=r.slot==15;
        if (r.slot==14) {
            unsigned len=r.ms&0xffff;
            if (len>sizeof body || (r.ms>>16)>(paired ? 2u : 1u)) die("invalid desktop UDP length");
            if (len && !io(0,body,len,0)) return 0;
            if (!report->pending && blocked_actor()==MEMBERS) {
                port=7000+(r.ms>>16);
                length=len;
                report->pending=1;
                network_command(hz,0,0,(len+1)|(r.ms&CLIENT_PORT),body,len);
                collect=1;
            } else size=BLOCKED;
        }
        if (collect && report->pending) {
            size=BLOCKED;
            // The desktop guest's CLIENT_READ waits for a completed frame.
            // A remote peer may never answer. Use the nonblocking sample
            // above and only collect a reply the guest has already validated.
            if (paired && s->frames==group->packets) {
                if (r.slot==14 && blocked_actor()==MEMBERS) size=submitted;
            } else if (blocked_actor()==MEMBERS || s->frames>group->packets) {
                if (!paired && answered==group->packets) answer_frame(port,length);
                network_command(hz,0,0,CLIENT_READ,NULL,0);
                if (s->frames>group->packets) {
                    if (!io(guest_fd,&size,8,0) || size>sizeof body || (port!=7002 && size!=length) ||
                        !io(guest_fd,body,(size+7)&~7UL,0))
                        die("invalid desktop application reply");
                    group->packets++;
                    report->pending=0;
                }
            }
        }
    }
    word header[]={report->status,report->attempt,receipt.epoch,boot_id,report->pending,
                   s->frames,s->received,s->interrupts,paired ? 0 : answered,size,s->serial,s->timed};
    if (!io(0,header,sizeof header,1) || !io(0,s->ipi,cpus*8,1)) return 0;
    for (unsigned i=0;i<MEMBERS;i++) {
        Funding *g=&report->grants[i];
        word row[]={s->left[i],g->id,g->ticks};
        if (!io(0,row,sizeof row,1) || !io(0,g->sponsor,sizeof g->sponsor,1)) return 0;
    }
    return size>sizeof body || io(0,body,size,1);
}
