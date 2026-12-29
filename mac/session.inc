// One VM-lifetime session. Only the serial queue touches stdin, stdout or
// the retained batch. A new connection interrupts the old socket wait.
// Keep each connection alive until its handler has stopped using the fd.
static dispatch_queue_t streams;
static int wake[2];
static uint32_t latest;
enum { MaxWords = 474, MaxRead = 32 };
typedef struct {
    uint64_t sequence, words, data[MaxWords];
} Request;
typedef struct {
    uint64_t sequence, size;
    uint8_t data[MaxRead];
} Answer;
static Request previous;
static Answer answer;
static BOOL testStaleReply;

static BOOL ready(int fd, short events) {
    struct pollfd waits[]={{wake[0],POLLIN,0},{fd,events,0}};
    while (poll(waits,2,-1)<0) if (errno!=EINTR) exit(1);
    return !waits[0].revents;
}
static BOOL socketBytes(int fd,void *bytes,size_t n,BOOL sending) {
    char *p=bytes;
    while (n) {
        if (!ready(fd,sending?POLLOUT:POLLIN)) return NO;
        ssize_t k=sending?write(fd,p,n):read(fd,p,n);
        if (k<0 && (errno==EAGAIN || errno==EINTR)) continue;
        if (k<=0) return NO;
        p+=k;
        n-=k;
    }
    return YES;
}
static void session(int fd) {
    char signal;
    if (read(wake[0],&signal,1)!=1) exit(1);
    for (;;) {
        Request q={0};
        if (!socketBytes(fd,&q,16,NO)) return;
        if (!q.sequence || q.words>MaxWords) exit(2);
        size_t n=q.words*8;
        if (n && !socketBytes(fd,q.data,n,NO)) return;
        if (q.sequence==previous.sequence) {
            // The last acknowledgement may have died with the driver.
            if (memcmp(&q,&previous,16+n)) exit(2);
        } else {
            if (q.sequence!=previous.sequence+1) exit(2);
#ifdef CADET_ONLY_WORKER
            // The guest requests its one unlock grant at the UDP launch
            // boundary. Preserve exactly-once console retries. No host
            // interpreter, argument, temporary file or log sees this word.
            if (!unlockSent && n==8 && q.data[0]==0x4341444554494431ULL) {
                if (write(1,q.data,8)!=8) exit(1);
                unlockRequested=YES;
                answer.size=0;
            } else if (unlockRequested && !n) {
                volumeUnlock(answer.data);
                answer.size=32;
                unlockRequested=NO;
                unlockSent=YES;
            } else
#endif
            if (n) {
                // Finish delivery to the worker even if the socket retires.
                const char *p=(const char *)q.data;
                while(n) {
                    ssize_t k=write(1,p,n);
                    if (k<0 && errno==EINTR) continue;
                    if (k<=0) exit(1);
                    p+=k;
                    n-=k;
                }
                answer.size=0;
            } else {
                // Read a bounded prefix exactly once. A retry receives
                // those same bytes even if there is more input waiting.
                ssize_t k;
                do {
                    if (!ready(0,POLLIN)) return;
                    k=read(0,answer.data,MaxRead);
                } while (k<0 && errno==EINTR);
                if (k<=0) exit(k<0);
                answer.size=k;
            }
            answer.sequence=q.sequence;
            previous=q;
        }
        if (testStaleReply && answer.size) {
            // Disposable boot test. The worker has already supplied input.
            // Leave the retained answer intact for a replacement driver.
            testStaleReply=NO;
            Answer stale=answer;
            stale.sequence--;
            if (!socketBytes(fd,&stale,16+stale.size,YES)) return;
        } else if (!socketBytes(fd,&answer,16+answer.size,YES)) return;
    }
}
static BOOL acceptStream(VZVirtioSocketConnection *conn) {
    if (conn.sourcePort<49152 || conn.sourcePort>65535 || conn.sourcePort<=latest) return NO;
    latest=conn.sourcePort;
    if (write(wake[1],"!",1)!=1) exit(1);
    dispatch_async(streams,^{
        VZVirtioSocketConnection * __attribute__((objc_precise_lifetime)) stream=conn;
        session(stream.fileDescriptor);
    });
    return YES;
}
