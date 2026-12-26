// Private stream to a child, close-on-exec in both directions. The live
// worker uses stdin as a duplex control channel. QEMU uses stdio as serial.
#pragma once
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

static int start_child(char **args,int worker,pid_t *pid,int *fd) {
    int pair[2],yes=1;
    if (socketpair(AF_UNIX,SOCK_STREAM,0,pair)) return errno;
    setsockopt(pair[0],SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof yes);
    fcntl(pair[0],F_SETFD,FD_CLOEXEC);
    posix_spawn_file_actions_t a;
    int err=posix_spawn_file_actions_init(&a);
    if (!err) {
        err=posix_spawn_file_actions_addclose(&a,pair[0]);
        if (!err) err=posix_spawn_file_actions_adddup2(&a,pair[1],0);
        if (!err) err=worker ? posix_spawn_file_actions_addopen(&a,1,"/dev/null",O_WRONLY,0)
                             : posix_spawn_file_actions_adddup2(&a,pair[1],1);
        if (!err) err=posix_spawn_file_actions_addclose(&a,pair[1]);
        if (!err) err=posix_spawnp(pid,args[0],&a,NULL,args,environ);
        posix_spawn_file_actions_destroy(&a);
    }
    close(pair[1]);
    if (err) close(pair[0]);
    else *fd=pair[0];
    return err;
}
#ifndef CADET_VZ
static int start_qemu(int hvf,char *image,unsigned cpus,pid_t *pid,int *fd) {
    char count[16];
    snprintf(count,sizeof count,"%u",cpus);
    char *args[]={"qemu-system-aarch64","-machine","virt,gic-version=3","-smp",count,
        "-m","1G","-nodefaults","-display","none","-nic","none","-no-reboot",
        "-serial","stdio","-cpu",hvf?"host":"cortex-a53","-accel",hvf?"hvf":"tcg",
        "-kernel",image,NULL};
    return start_child(args,0,pid,fd);
}
#endif
static int transfer(int fd,void *data,size_t size,int writing) {
    char *p=data;
    while (size) {
        struct pollfd stream={fd,writing ? POLLOUT : POLLIN,0};
        int ready=poll(&stream,1,5000);
        if (ready<0 && errno==EINTR) continue;
        if (ready<=0) return 0;
        ssize_t n=writing ? write(fd,p,size) : read(fd,p,size);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) return 0;
        p+=n;
        size-=n;
    }
    return 1;
}
static void stop_qemu(pid_t pid,int fd,int idle) {
    if (pid<=0) return;
    kill(pid,SIGCONT);
    uint64_t quit[5]={0};
    if (idle && write(fd,quit,sizeof quit)==sizeof quit) {
        struct pollfd stream={fd,POLLIN,0};
        poll(&stream,1,1000);
    }
    if (waitpid(pid,NULL,WNOHANG)==0) {
        kill(pid,SIGTERM);
        while (waitpid(pid,NULL,0)<0 && errno==EINTR) {}
    }
    close(fd);
}
