// A headless board uses one inherited, length-prefixed Ethernet stream.
// VZ expects a datagram socket. Neither end interprets the frame payload.
static BOOL nodeBytes(int fd, void *data, size_t n, BOOL sending) {
    unsigned char *p=data;
    while (n) {
        ssize_t k=sending?write(fd,p,n):read(fd,p,n);
        if (k<0 && errno==EINTR) continue;
        if (k<=0) return NO;
        p+=k;
        n-=k;
    }
    return YES;
}
static void nodeFrames(int stream,int device) {
    for (;;) {
        struct pollfd inputs[]={{stream,POLLIN,0},{device,POLLIN,0}};
        if (poll(inputs,2,-1)<0) { if (errno==EINTR) continue; break; }
        uint32_t size;
        unsigned char frame[1515];
        if (inputs[0].revents) {
            if (!nodeBytes(stream,&size,4,NO)) break;
            size=ntohl(size);
            if (size<60 || size>1514 || !nodeBytes(stream,frame,size,NO) ||
                send(device,frame,size,0)!=size) break;
        }
        if (inputs[1].revents) {
            ssize_t n=recv(device,frame,sizeof frame,0);
            if (n<60 || n>1514) break;
            size=htonl(n);
            if (!nodeBytes(stream,&size,4,YES) || !nodeBytes(stream,frame,n,YES)) break;
        }
    }
    // The private owner has gone away. Do not leave a detached VM.
    exit(1);
}
static BOOL nodeNIC(VZVirtualMachineConfiguration *c,int stream,BOOL station) {
    int pair[2],type;
    socklen_t n=sizeof type;
    if (stream<3 || getsockopt(stream,SOL_SOCKET,SO_TYPE,&type,&n) || type!=SOCK_STREAM ||
        socketpair(AF_UNIX,SOCK_DGRAM,0,pair)) return NO;
    VZVirtioNetworkDeviceConfiguration *nic=[[VZVirtioNetworkDeviceConfiguration alloc] init];
    nic.MACAddress=[[VZMACAddress alloc] initWithString:station?@"52:54:00:ca:de:01":@"02:00:00:00:00:01"];
    nic.attachment=[[VZFileHandleNetworkDeviceAttachment alloc] initWithFileHandle:
        [[NSFileHandle alloc] initWithFileDescriptor:pair[0] closeOnDealloc:YES]];
    c.networkDevices=@[nic];
    int fd=pair[1];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{ nodeFrames(stream,fd); });
    return YES;
}
