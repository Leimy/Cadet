// Serializes ticks and REPL turns on one private, full-duplex worker link.
// stdin lifetime belongs to AppKit. EOF asks the guest for final receipts.
#include <stdio.h>
#include <stdlib.h>
#include <sys/file.h>
#include <sys/un.h>
#include <sys/time.h>
#include <time.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include "../spaces/process.h"

static int worker, listener, client=-1;
static int clock_ms(lua_State *L) {
    lua_pushinteger(L,clock_gettime_nsec_np(CLOCK_MONOTONIC)/1000000);
    return 1;
}
static int receive(lua_State *L) {
    size_t n=luaL_checkinteger(L,1);
    char buf[4096];
    if(n>sizeof buf || !transfer(worker,buf,n,0)) return luaL_error(L,"desktop disconnected");
    lua_pushlstring(L,buf,n);
    return 1;
}
static int output(lua_State *L) {
    int fd=(int)lua_tointeger(L,lua_upvalueindex(1));
    size_t n;
    const char *data=luaL_checklstring(L,1,&n);
    if(!transfer(fd,(void *)data,n,1)) return luaL_error(L,"desktop write failed");
    return 0;
}
static int reply(lua_State *L) {
    size_t n;
    const char *data=luaL_checklstring(L,1,&n);
    if(client<0) return luaL_error(L,"no pending command");
    transfer(client,(void *)data,n,1);
    close(client); client=-1;
    return 0;
}
static int wait_message(lua_State *L) {
    int ms=(int)luaL_checkinteger(L,1);
    struct pollfd p[]={{0,POLLIN,0},{listener,POLLIN,0},{worker,POLLIN,0}};
    int n;
    do n=poll(p,3,ms); while(n<0 && errno==EINTR);
    if(n<0 || p[2].revents) return luaL_error(L,"guest worker stopped");
    if(p[0].revents) return 0;
    if(!n) { lua_pushliteral(L,""); return 1; }
    client=accept(listener,NULL,NULL);
    if(client<0) return luaL_error(L,"console unavailable");
    char header[256],buf[4048];
    for(unsigned i=0;i<sizeof header-1;i++) {
        if(!transfer(client,header+i,1,0)) break;
        if(header[i]!='\n') continue;
        header[i]=0;
        unsigned size;
        unsigned port;
        if(sscanf(header,"udp %u %u",&port,&size)==2) {
            if((port!=7000 && port!=7001) || size>1472 || !transfer(client,buf,size,0)) break;
            lua_pushstring(L,header);
            lua_pushlstring(L,buf,size);
            return 2;
        }
        if(sscanf(header,"prompt %u",&size)==1) {
            if(size>2048 || (size && !transfer(client,buf,size,0))) break;
            lua_pushstring(L,header);
            lua_pushlstring(L,buf,size);
            return 2;
        }
        if(sscanf(header,"volume %u",&size)==1) {
            if(size<80 || size>sizeof buf || !transfer(client,buf,size,0)) break;
            lua_pushstring(L,header);
            lua_pushlstring(L,buf,size);
            return 2;
        }
        lua_pushstring(L,header);
        return 1;
    }
    close(client); client=-1;
    lua_pushliteral(L,""); return 1;
}
static int serve(void) {
    const char *path=getenv("CADET_LIVE"), *dir=getenv("CADET_HOME");
    struct sockaddr_un addr={.sun_family=AF_UNIX};
    if(!path || strlen(path)>=sizeof addr.sun_path || !dir) return 1;
    strcpy(addr.sun_path,path);
    int lock=open(dir,O_RDONLY|O_CLOEXEC);
    if(lock<0 || flock(lock,LOCK_EX|LOCK_NB)) { fprintf(stderr,"Desktop already open\n");return 1; }
    listener=socket(AF_UNIX,SOCK_STREAM,0);
    if(listener<0 || fcntl(listener,F_SETFD,FD_CLOEXEC) ||
       bind(listener,(struct sockaddr *)&addr,sizeof addr) || listen(listener,4))return 1;
    pid_t pid;
    char *args[]={"../MacOS/store","display",getenv("CADET_LEDGER_DISK"),"vz",getenv("CADET_CPUS"),NULL};
    if(start_child(args,1,&pid,&worker)) return 1;
    lua_State *L=luaL_newstate();
    luaL_openlibs(L);
    lua_register(L,"receive",receive);
    lua_register(L,"wait_message",wait_message);
    lua_register(L,"reply",reply);
    lua_register(L,"clock_ms",clock_ms);
    lua_pushinteger(L,worker);lua_pushcclosure(L,output,1);lua_setglobal(L,"send");
    lua_pushinteger(L,1);lua_pushcclosure(L,output,1);lua_setglobal(L,"present");
    int rc=luaL_dofile(L,"mac/live.lua");
    if(rc) fprintf(stderr,"Cadet: %s\n",lua_tostring(L,-1));
    lua_close(L);
    close(worker);
    int status;
    if(waitpid(pid,&status,0)!=pid || !WIFEXITED(status) || WEXITSTATUS(status))rc=1;
    close(listener);
    close(lock);
    return rc;
}
int main(void) {
    signal(SIGPIPE,SIG_IGN);
    return serve();
}
