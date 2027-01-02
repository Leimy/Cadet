// Host bindings for trusted Fennel tools and the Mac farm launcher.
#import <Foundation/Foundation.h>
#include <sys/event.h>
#include <sys/wait.h>
#include <spawn.h>
#include <fcntl.h>
#include <time.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>

extern char **environ;
#if __MAC_OS_X_VERSION_MIN_REQUIRED >= 260000
#define change_dir posix_spawn_file_actions_addchdir
#else
#define change_dir posix_spawn_file_actions_addchdir_np
#endif
static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC); }
static int clock_ns(lua_State *L) { lua_pushinteger(L, now()); return 1; }

static void push_file(lua_State *L, FILE *f) {
    rewind(f);
    luaL_Buffer buffer;
    luaL_buffinit(L, &buffer);
    char part[8192];
    size_t n;
    while ((n=fread(part,1,sizeof part,f))) luaL_addlstring(&buffer,part,n);
    luaL_pushresult(&buffer);
}

// Keep both streams separate. Temp files also allow a child to write more
// than a pipe buffer while the parent sleeps waiting for the exit event.
static int run(lua_State *L) {
    luaL_checktype(L,1,LUA_TTABLE);
    size_t n=lua_rawlen(L,1);
    luaL_argcheck(L,n && n<=512,1,"expected 1..512 arguments");
    int timeout=luaL_checkinteger(L,2);
    luaL_argcheck(L,timeout>0 && timeout<=3600,2,"timeout out of range");
    const char *dir=luaL_optstring(L,3,".");
    size_t len=0;
    const char *input=luaL_optlstring(L,4,"",&len);
    char *args[513]={0};
    luaL_checkstack(L,n+8,"command too large");
    for (size_t i=0;i<n;i++) {
        lua_rawgeti(L,1,i+1);
        size_t size;
        args[i]=(char *)luaL_checklstring(L,-1,&size);
        luaL_argcheck(L,strlen(args[i])==size,1,"NUL in argument");
    }
    FILE *in=tmpfile(), *out=tmpfile(), *err=tmpfile();
    int queue=kqueue(), status=0, rc=0;
    pid_t pid;
    uint64_t start=0, elapsed=0;
    if (!in || !out || !err || queue<0 || fwrite(input,1,len,in)!=len || fflush(in)) {
        rc=errno; goto done;
    }
    // Keep the private capture handles out of descendants.
    if (fcntl(fileno(in),F_SETFD,FD_CLOEXEC)<0 || fcntl(fileno(out),F_SETFD,FD_CLOEXEC)<0 ||
        fcntl(fileno(err),F_SETFD,FD_CLOEXEC)<0) { rc=errno; goto done; }
    rewind(in);
    posix_spawn_file_actions_t actions;
    if ((rc=posix_spawn_file_actions_init(&actions))) goto done;
    if (!(rc=change_dir(&actions,dir)) &&
        !(rc=posix_spawn_file_actions_adddup2(&actions,fileno(in),0)) &&
        !(rc=posix_spawn_file_actions_adddup2(&actions,fileno(out),1)) &&
        !(rc=posix_spawn_file_actions_adddup2(&actions,fileno(err),2))) {
        start=now();
        rc=posix_spawnp(&pid,args[0],&actions,NULL,args,environ);
    }
    posix_spawn_file_actions_destroy(&actions);
    if (rc) goto done;
    struct kevent event;
    EV_SET(&event,pid,EVFILT_PROC,EV_ADD|EV_ONESHOT,NOTE_EXIT,0,NULL);
    if (kevent(queue,&event,1,NULL,0,NULL)<0 && errno!=ESRCH) rc=errno;
    uint64_t deadline=start+(uint64_t)timeout*1000000000;
    while (!rc) {
        pid_t got=waitpid(pid,&status,WNOHANG);
        if (got==pid) break;
        if (got<0 && errno!=EINTR) { rc=errno; break; }
        int64_t left=(int64_t)deadline-(int64_t)now();
        if (left<=0) { rc=ETIMEDOUT; break; }
        struct timespec limit={left/1000000000,left%1000000000};
        if (kevent(queue,NULL,0,&event,1,&limit)<0 && errno!=EINTR) rc=errno;
    }
    elapsed=now()-start;
    if (rc) {
        kill(pid,SIGKILL);
        while (waitpid(pid,&status,0)<0 && errno==EINTR) {}
    } else {
        push_file(L,out);
        lua_pushnumber(L,elapsed/1000000.0);
        lua_pushinteger(L,WIFEXITED(status)? WEXITSTATUS(status):128+WTERMSIG(status));
        push_file(L,err);
    }
done:
    if (queue>=0) close(queue);
    if (in) fclose(in);
    if (out) fclose(out);
    if (err) fclose(err);
    if (rc) return luaL_error(L,"%s: %s",args[0],strerror(rc));
    return 4;
}

static void push_value(lua_State *L,id v) {
    luaL_checkstack(L,4,"JSON nesting");
    if ([v isKindOfClass:NSDictionary.class]) {
        lua_newtable(L);
        for (NSString *key in v) {
            push_value(L,v[key]);
            lua_setfield(L,-2,key.UTF8String);
        }
    } else if ([v isKindOfClass:NSArray.class]) {
        lua_newtable(L);
        int i=0;
        for (id item in v) { push_value(L,item); lua_rawseti(L,-2,++i); }
    } else if ([v isKindOfClass:NSString.class]) lua_pushstring(L,[v UTF8String]);
    else if ([v isKindOfClass:NSNumber.class]) {
        if (CFGetTypeID((__bridge CFTypeRef)v)==CFBooleanGetTypeID()) lua_pushboolean(L,[v boolValue]);
        else if (CFNumberIsFloatType((__bridge CFNumberRef)v)) lua_pushnumber(L,[v doubleValue]);
        else lua_pushinteger(L,[v longLongValue]);
    } else lua_pushnil(L);
}
static int json(lua_State *L) {
    size_t n;
    const char *bytes=luaL_checklstring(L,1,&n);
    @autoreleasepool {
        NSError *error=nil;
        id root=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes length:n] options:0 error:&error];
        if (!root) return luaL_error(L,"invalid JSON: %s",error.localizedDescription.UTF8String);
        push_value(L,root);
    }
    return 1;
}
#include "child.inc"

static int host(lua_State *L) {
    const luaL_Reg methods[]={{"run",run},{"now",clock_ns},{"json",json},{"spawn",spawn},{"cpu",children_cpu},{NULL,NULL}};
    endpoints(L);
    luaL_newlib(L,methods);
    luaL_setfuncs(L,io_methods,0);
    return 1;
}
int main(int argc,char **argv) {
    @autoreleasepool {
        lua_State *L=luaL_newstate();
        if (!L) return 1;
        luaL_openlibs(L);
        luaL_requiref(L,"host",host,0);
        lua_pop(L,1);
        lua_newtable(L);
#ifdef CADET_LUA_ENTRY
        // AOT harnesses run without loading the Fennel compiler on the host.
        lua_pushliteral(L,CADET_LUA_ENTRY); lua_rawseti(L,-2,0);
        for (int i=1;i<argc;i++) { lua_pushstring(L,argv[i]); lua_rawseti(L,-2,i); }
        lua_setglobal(L,"arg");
        int error=luaL_dofile(L,CADET_LUA_ENTRY);
#else
        lua_pushliteral(L,"build/policy/fennel"); lua_rawseti(L,-2,0);
        lua_pushliteral(L,"--no-fennelrc"); lua_rawseti(L,-2,1);
        for (int i=1;i<argc;i++) { lua_pushstring(L,argv[i]); lua_rawseti(L,-2,i+1); }
        lua_setglobal(L,"arg");
        int error=luaL_dofile(L,"build/policy/fennel");
#endif
        if (error) fprintf(stderr,"%s\n",lua_tostring(L,-1));
        lua_close(L);
        return error?1:0;
    }
}
