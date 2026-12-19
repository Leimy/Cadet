// Bidirectional UART for the two live recovery fixtures. Lua handles the
// records as each line arrives. Only a stored final event releases the report.
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>
#include <lua.h>
#include <lauxlib.h>

int run_guest(lua_State *L) {
    const char *accel=luaL_checkstring(L,1);
    int trial=luaL_checkinteger(L,2);
    luaL_checktype(L,3,LUA_TFUNCTION);
    luaL_argcheck(L,!strcmp(accel,"hvf") || !strcmp(accel,"tcg"),1,"expected hvf or tcg");
    luaL_argcheck(L,trial==1 || trial==2,2,"expected 1 or 2");
    int pair[2];
    if (socketpair(AF_UNIX,SOCK_STREAM,0,pair)) return luaL_error(L,"UART socketpair");
    pid_t pid=fork();
    if (!pid) {
        close(pair[0]);
        if (dup2(pair[1],0)<0 || dup2(pair[1],1)<0) _exit(126);
        close(pair[1]);
        alarm(10);
        execlp("qemu-system-aarch64","qemu-system-aarch64",
            "-machine","virt,gic-version=3","-smp","4","-m","1G",
            "-nodefaults","-display","none","-nic","none","-no-reboot",
            "-serial","stdio","-cpu",!strcmp(accel,"hvf")?"host":"cortex-a53",
            "-accel",accel,"-kernel",trial==1?"build/relief/live-a.img":"build/relief/live-b.img",
            (char *)0);
        _exit(127);
    }
    close(pair[1]);
    if (pid<0) { close(pair[0]); return luaL_error(L,"fork guest"); }
    FILE *uart=fdopen(pair[0],"r");
    char line[64];
    int failed=!uart, callback_error=0;
    while (!failed && fgets(line,sizeof line,uart)) {
        size_t n=strlen(line);
        if (!n || line[n-1]!='\n') { failed=1; break; }
        lua_pushvalue(L,3);
        lua_pushlstring(L,line,n-1);
        if (lua_pcall(L,1,1,0)) { failed=callback_error=1; break; }
        if (lua_toboolean(L,-1) && write(pair[0],"!",1)!=1) failed=1;
        lua_pop(L,1);
    }
    if (uart) { failed |= ferror(uart); fclose(uart); }
    else close(pair[0]);
    if (failed) kill(pid,SIGKILL);
    int status;
    pid_t result;
    do result=waitpid(pid,&status,0); while (result<0 && errno==EINTR);
    if (callback_error) return lua_error(L);
    if (failed || result!=pid || !WIFEXITED(status) || WEXITSTATUS(status))
        return luaL_error(L,"guest or serial stream failed");
    return 0;
}
