// A REPL owns one QEMU child and a private full duplex serial connection.
// No listening port. Stop idle vCPUs between round trips.
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>
#include <lua.h>
#include <lauxlib.h>
#include "../native/layout.h"

extern char **environ;
static int serial=-1;
static pid_t child;
static pthread_t reader;
static char reply[48];
static int pending,received,idle,native;
static void join_reader(void) {
    if (pending) {
        pthread_join(reader,NULL);
        idle=received;
    }
    pending=0;
}
static void shutdown_guest(void) {
    join_reader();
    if (child>0) {
        kill(child,SIGCONT);
        // Ticket zero requests a normal PSCI power-off. Fall back to
        // terminating our child if the serial path has already failed.
        uint64_t quit[5]={0};
        if (idle && write(serial,quit,sizeof quit)==sizeof quit) {
            struct pollfd fd={serial,POLLIN,0};
            poll(&fd,1,1000);
        }
        if (waitpid(child,NULL,WNOHANG)==0) {
            kill(child,SIGTERM);
            while (waitpid(child,NULL,0)<0 && errno==EINTR) {}
        }
        child=0;
    }
    if (serial>=0) close(serial);
    serial=-1;
    idle=0;
}
static int disconnect_guest(lua_State *L) {
    (void)L;
    shutdown_guest();
    return 0;
}
static int transfer(void *data,size_t size,int writing) {
    char *p=data;
    while (size) {
        struct pollfd fd={serial,writing ? POLLOUT : POLLIN,0};
        int ready=poll(&fd,1,5000);
        if (ready<0 && errno==EINTR) continue;
        if (ready<=0) return 0;
        ssize_t n=writing ? write(serial,p,size) : read(serial,p,size);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) return 0;
        p+=n;
        size-=n;
    }
    return 1;
}
static int lost(lua_State *L) {
    shutdown_guest();
    return luaL_error(L,"guest disconnected or timed out");
}
// Receive even while the user types. Keep Lua and all journal activity
// on the REPL thread. Joining the reader makes the completed packet visible.
static void *read_reply(void *unused) {
    (void)unused;
    received=transfer(reply,sizeof reply,0);
    kill(child,SIGSTOP);
    return NULL;
}
static int connect_guest(lua_State *L) {
    const char *mode=luaL_checkstring(L,1);
    int hvf=!strcmp(mode,"hvf");
    if (!hvf && strcmp(mode,"tcg")) return luaL_error(L,"choose :hvf or :tcg");
    if (child) return luaL_error(L,"already connected");
    native=lua_toboolean(L,2);
    char *image=native ? "build/native/guest.img" : "build/formula/live.img";
    if (access(image,R_OK))
        return luaL_error(L,"run %s first",native?"./native/build.sh":"./formula/build.sh");
    int pair[2];
    if (socketpair(AF_UNIX,SOCK_STREAM,0,pair)) return luaL_error(L,"serial socketpair failed");
    int yes=1;
    setsockopt(pair[0],SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof yes);
    char *args[]={"qemu-system-aarch64","-machine","virt,gic-version=3","-smp","4",
        "-m","1G","-nodefaults","-display","none","-nic","none","-no-reboot",
        "-serial","stdio","-cpu",hvf?"host":"cortex-a53","-accel",hvf?"hvf":"tcg",
        "-kernel",image,NULL};
    posix_spawn_file_actions_t a;
    posix_spawn_file_actions_init(&a);
    posix_spawn_file_actions_addclose(&a,pair[0]);
    posix_spawn_file_actions_adddup2(&a,pair[1],0);
    posix_spawn_file_actions_adddup2(&a,pair[1],1);
    posix_spawn_file_actions_addclose(&a,pair[1]);
    int err=posix_spawnp(&child,args[0],&a,NULL,args,environ);
    posix_spawn_file_actions_destroy(&a);
    close(pair[1]);
    serial=pair[0];
    if (err) {
        child=0;
        shutdown_guest();
        return luaL_error(L,"QEMU startup failed: %s",strerror(err));
    }
    uint64_t hello[3];
    if (!transfer(hello,native?24:16,0) || !hello[1] ||
        (native ? hello[0]!=0x434144455403 || hello[2]!=183 : hello[0]!=0x434144455401))
        return lost(L);
    idle=1;
    kill(child,SIGSTOP);
    lua_pushinteger(L,hello[1]);
    lua_pushinteger(L,child);
    if (native) lua_pushliteral(L,"aarch64");
    return native ? 3 : 2;
}
static int send_job(lua_State *L) {
    size_t size;
    const char *packet=luaL_checklstring(L,1,&size);
    if (!child || pending || size<=40 || size>40+(native?FILE_LIMIT:448))
        return luaL_error(L,"bad guest request");
    idle=0;
    kill(child,SIGCONT);
    if (!transfer((void *)packet,size,1)) return lost(L);
    if (pthread_create(&reader,NULL,read_reply,NULL)) return lost(L);
    pending=1;
    return 0;
}
static int collect(lua_State *L) {
    if (!pending) return luaL_error(L,"no guest reply expected");
    join_reader();
    if (!received) return lost(L);
    lua_pushlstring(L,reply,sizeof reply);
    return 1;
}
void guest_api(lua_State *L) {
    atexit(shutdown_guest);
    lua_register(L,"connect_guest",connect_guest);
    lua_register(L,"send_job",send_job);
    lua_register(L,"collect_guest",collect);
    lua_register(L,"disconnect_guest",disconnect_guest);
}
