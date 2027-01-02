// Mac test adapter only. libslirp connects a loopback listener to the
// guest's private Ethernet. No application parsing or guest memory access.
#include <arpa/inet.h>
#include <errno.h>
#include <poll.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>
#include <libslirp.h>

static struct pollfd fds[128];
static int nfds;
static int64_t now(void *unused) {
    return (int64_t)clock_gettime_nsec_np(CLOCK_MONOTONIC);
}
static void transfer(int fd, void *p, size_t n) {
    while (n) {
        ssize_t k = fd ? write(fd,p,n) : read(fd,p,n);
        if (k < 0 && errno == EINTR) continue;
        if (k <= 0) exit(k < 0);
        p = (char *)p + k;
        n -= k;
    }
}
static ssize_t emit(const void *data,size_t n,void *unused) {
    if (n > 1514 || n < 14) return -1;
    uint32_t header = htonl(n);
    transfer(1,&header,4);
    transfer(1,(void *)data,n);
    return n;
}
static void note(void *unused) {}
static void track(int fd,void *unused) {}
static void error(const char *msg,void *unused) { fprintf(stderr,"%s\n",msg); }
static int add(int fd,int events,void *unused) {
    if (nfds == 128) exit(2);
    fds[nfds]=(struct pollfd){fd,((events&SLIRP_POLL_IN)?POLLIN:0) |
        ((events&SLIRP_POLL_OUT)?POLLOUT:0) | ((events&SLIRP_POLL_PRI)?POLLPRI:0),0};
    return nfds++;
}
static int revents(int i,void *unused) {
    short r=fds[i].revents;
    return ((r&POLLIN)?SLIRP_POLL_IN:0) | ((r&POLLOUT)?SLIRP_POLL_OUT:0) |
        ((r&POLLPRI)?SLIRP_POLL_PRI:0) | ((r&POLLERR)?SLIRP_POLL_ERR:0) |
        ((r&POLLHUP)?SLIRP_POLL_HUP:0);
}
int main(int argc,char **argv) {
    int port=argc==2?atoi(argv[1]):0;
    if (port<1024 || port>65535) return 2;
    SlirpConfig cfg={.version=6,.restricted=1,.in_enabled=true,
        .disable_dhcp=true,.disable_dns=true,.disable_host_loopback=true};
    inet_pton(AF_INET,"192.0.2.0",&cfg.vnetwork);
    inet_pton(AF_INET,"255.255.255.0",&cfg.vnetmask);
    inet_pton(AF_INET,"192.0.2.1",&cfg.vhost);
    inet_pton(AF_INET,"192.0.2.2",&cfg.vdhcp_start);
    SlirpCb cb={.send_packet=emit,.clock_get_ns=now,.guest_error=error,.notify=note,
        .register_poll_socket=track,.unregister_poll_socket=track};
    Slirp *s=slirp_new(&cfg,&cb,NULL);
    struct in_addr local={htonl(INADDR_LOOPBACK)};
    if (!s || slirp_add_hostfwd(s,0,local,port,cfg.vdhcp_start,8080)<0) {
        fprintf(stderr,"Cannot forward 127.0.0.1:%d\n",port);
        return 1;
    }
    char ready=1;
    transfer(1,&ready,1);
    for (;;) {
        nfds=1;
        fds[0]=(struct pollfd){0,POLLIN,0};
        uint32_t ms=UINT32_MAX;
        slirp_pollfds_fill_socket(s,&ms,add,NULL);
        if (poll(fds,nfds,(int)ms)<0) {
            if (errno==EINTR) continue;
            return 1;
        }
        slirp_pollfds_poll(s,0,revents,NULL);
        if (fds[0].revents) {
            uint32_t len;
            unsigned char frame[1514];
            transfer(0,&len,4);
            len=ntohl(len);
            if (len<14 || len>sizeof frame) return 2;
            transfer(0,frame,len);
            slirp_input(s,frame,(int)len);
        }
    }
}
