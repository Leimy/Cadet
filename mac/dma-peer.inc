// Compiled only for the disposable two-execution test. A fresh connection
// is required after device reset. Never echo bytes from the old stream.
static void trialIO(int fd,uint64_t *word,BOOL sending) {
    char *p=(char *)word;
    size_t left=sizeof *word;
    while (left) {
        struct pollfd f={fd,sending?POLLOUT:POLLIN,0};
        if (poll(&f,1,5000)<=0) exit(3);
        ssize_t n=sending?write(fd,p,left):read(fd,p,left);
        if (n<0 && (errno==EAGAIN || errno==EINTR)) continue;
        if (n<=0) { fprintf(stderr,"Trial stream ended during %s\n",sending?"send":"read"); exit(4); }
        left-=n;
        p+=n;
    }
}
static BOOL trialConnection(VZVirtioSocketConnection *conn) {
    static unsigned generation;
    unsigned g=++generation;
    if (g>2) return NO;
    static VZVirtioSocketConnection *first;
    if (g==1) first=conn;
    else if (first==conn) exit(9);
    channel=conn;
    int fd=conn.fileDescriptor, previous=first.fileDescriptor;
    fprintf(stderr,"VZ connection %u, guest port %u\n",g,conn.sourcePort);
    if (conn.sourcePort!=49151+g) exit(8);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        uint64_t word;
        if (g==1) {
            trialIO(fd,&word,NO);
            fprintf(stderr,"VirtIO vsock features[63:32]=0x%llx ACCESS_PLATFORM=%u\n",
                    (unsigned long long)word,(unsigned)((word>>1)&1));
            trialIO(fd,&word,NO);
            if (word!=0xa11ce001) exit(5);
            // Not ordering evidence. The guest independently checks the
            // used index before and after the late completion.
            usleep(100000);
            word=0x1122334455667788ULL;
            trialIO(fd,&word,YES);
            fprintf(stderr,"Late payload sent to first connection\n");
        } else {
            trialIO(fd,&word,NO);
            fprintf(stderr,"Second driver marker %llx\n",(unsigned long long)word);
            if (word!=0xa11ce002) exit(6);
            fprintf(stderr,"PASS driver fault, collection, late completion, quarantine, reset, scrub and stale identity rejection\n");
            // A device reset need not destroy the host socket. Try sending
            // stale bytes before the new request even if the device drops them.
            word=0x1122334455667788ULL;
            ssize_t sent=write(previous,&word,sizeof word);
            fprintf(stderr,"Old host stream accepted %zd bytes after reset\n",sent);
            usleep(20000);
            word=0xaabbccddeeff9911ULL;
            trialIO(fd,&word,YES);
            trialIO(fd,&word,NO);
            fprintf(stderr,"Stale packets discarded by replacement: %llu\n",(unsigned long long)word);
            trialIO(fd,&word,NO);
            if (word!=0xaabbccddeeff9911ULL) exit(7);
            puts("PASS fresh driver, fresh stream in same VM");
            exit(0);
        }
    });
    return YES;
}
