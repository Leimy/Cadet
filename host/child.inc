// Interactive test children reuse the same private stream as the desktop.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#define CADET_VZ
#include "../spaces/process.h"
#pragma clang diagnostic pop
#include <sys/resource.h>
#include <libproc.h>

typedef struct { pid_t pid; int fd; } Child;
static Child *child(lua_State *L) {
    Child *c=luaL_checkudata(L,1,"host.child");
    luaL_argcheck(L,c->pid>0,1,"closed child");
    return c;
}
static int dispose(lua_State *L) {
    Child *c=luaL_checkudata(L,1,"host.child");
    if (c->pid>0) {
        if (waitpid(c->pid,NULL,WNOHANG)==0) {
            kill(c->pid,SIGKILL);
            while (waitpid(c->pid,NULL,0)<0 && errno==EINTR) {}
        }
        c->pid=0;
    }
    if (c->fd>=0) { close(c->fd); c->fd=-1; }
    return 0;
}
static int endpoint(lua_State *L, int index) {
    Child *c=luaL_checkudata(L,index,"host.child");
    luaL_argcheck(L,c->fd>=0,index,"closed endpoint");
    return c->fd;
}
static int receive(lua_State *L) {
    int fd=endpoint(L,1);
    lua_Integer n=luaL_checkinteger(L,2);
    luaL_argcheck(L,n>0 && n<=16777216,2,"invalid read size");
    luaL_Buffer b;
    char *buf=luaL_buffinitsize(L,&b,n);
    if (!transfer(fd,buf,n,0)) return luaL_error(L,"short child read");
    luaL_pushresultsize(&b,n);
    return 1;
}
static int send_bytes(lua_State *L) {
    int fd=endpoint(L,1);
    size_t n;
    const char *data=luaL_checklstring(L,2,&n);
    errno=0;
    if (!transfer(fd,(void *)data,n,1)) return luaL_error(L,"short child write: %s",errno?strerror(errno):"timeout");
    return 0;
}
static int finish_input(lua_State *L) {
    if (shutdown(endpoint(L,1),SHUT_WR)) return luaL_error(L,"shutdown: %s",strerror(errno));
    return 0;
}
static int ready(lua_State *L) {
    struct pollfd item={endpoint(L,1),POLLIN,0};
    int timeout=luaL_checkinteger(L,2);
    int n;
    do n=poll(&item,1,timeout); while (n<0 && errno==EINTR);
    if (n<0) return luaL_error(L,"poll: %s",strerror(errno));
    lua_pushboolean(L,n>0);
    return 1;
}
static int child_pid(lua_State *L) {
    lua_pushinteger(L,child(L)->pid);
    return 1;
}
static int wait_child(lua_State *L) {
    Child *c=child(L);
    int seconds=luaL_checkinteger(L,2), status;
    uint64_t end=now()+(uint64_t)seconds*1000000000;
    for (;;) {
        pid_t pid=waitpid(c->pid,&status,WNOHANG);
        if (pid==c->pid) break;
        if (pid<0 && errno!=EINTR) return luaL_error(L,"waitpid: %s",strerror(errno));
        if (now()>=end) { dispose(L); return luaL_error(L,"child timed out"); }
        usleep(1000);
    }
    c->pid=0;
    if (c->fd>=0) { close(c->fd); c->fd=-1; }
    lua_pushinteger(L,WIFEXITED(status)? WEXITSTATUS(status):128+WTERMSIG(status));
    return 1;
}
#ifndef CADET_APP
// Crash injection is restricted to QEMU below the test REPL that sent the marker.
static int crash_guest(lua_State *L) {
    Child *c=child(L);
    pid_t target=luaL_checkinteger(L,2), pid=target;
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (target<=1 || proc_pidpath(target,path,sizeof path)<=0 ||
        !strrchr(path,'/') || strcmp(strrchr(path,'/')+1,"qemu-system-aarch64"))
        return luaL_error(L,"expected test QEMU process");
    for (int i=0;i<5 && pid>1;i++) {
        struct proc_bsdinfo info;
        if (proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,sizeof info)!=sizeof info) break;
        pid=info.pbi_ppid;
        if (pid==c->pid) {
            if (kill(target,SIGKILL)) return luaL_error(L,"guest exited");
            return 0;
        }
    }
    return luaL_error(L,"guest does not belong to test REPL");
}
#endif
static int spawn(lua_State *L) {
    int extra=lua_isnoneornil(L,2)?-1:endpoint(L,2);
    luaL_checktype(L,1,LUA_TTABLE);
    size_t n=lua_rawlen(L,1);
    luaL_argcheck(L,n && n<=512,1,"expected 1..512 arguments");
    char *args[513]={0};
    luaL_checkstack(L,n+8,"command too large");
    for (size_t i=0;i<n;i++) {
        lua_rawgeti(L,1,i+1);
        size_t size;
        args[i]=(char *)luaL_checklstring(L,-1,&size);
        luaL_argcheck(L,strlen(args[i])==size,1,"NUL in argument");
    }
    Child *c=lua_newuserdatauv(L,sizeof *c,0);
    // Only this thread spawns children. Restore CLOEXEC before returning to Lua.
    if (extra>=0 && fcntl(extra,F_SETFD,0)<0) return luaL_error(L,"cannot pass endpoint");
    int err=start_child(args,0,&c->pid,&c->fd);
    if (extra>=0 && fcntl(extra,F_SETFD,FD_CLOEXEC)<0) close(extra);
    if (err) return luaL_error(L,"%s: %s",args[0],strerror(err));
    luaL_setmetatable(L,"host.child");
    return 1;
}
#include "io.inc"
static void endpoints(lua_State *L) {
    if (luaL_newmetatable(L,"host.child")) {
        const luaL_Reg methods[]={{"__gc",dispose},{"close",dispose},{"read",receive},
          {"pid",child_pid},{"send",send_bytes},{"ready",ready},{"finish",finish_input},{"wait",wait_child},
#ifndef CADET_APP
          {"crash",crash_guest},
#endif
          {"fd",descriptor},{"recv",recv_some},{"port",port_number},
          {"accept",accept_link},{"connect",connect_link},{NULL,NULL}};
        luaL_setfuncs(L,methods,0);
        lua_pushvalue(L,-1); lua_setfield(L,-2,"__index");
    }
    lua_pop(L,1);
}
static int children_cpu(lua_State *L) {
    struct rusage r;
    if (getrusage(RUSAGE_CHILDREN,&r)) return luaL_error(L,"getrusage failed");
    lua_pushnumber(L,r.ru_utime.tv_sec+r.ru_stime.tv_sec+(r.ru_utime.tv_usec+r.ru_stime.tv_usec)/1e6);
    return 1;
}
