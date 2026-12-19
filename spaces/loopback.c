// A host-only transport for the Space experiment. One bounded request per
// connection, framed by half-close. The child owns the only copy of the log.
#include <arpa/inet.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>

static struct sockaddr_in addr;
enum { MAX_MSG=512 };
static int checked(int rc, const char *where) {
    if (rc < 0) { perror(where); exit(1); }
    return rc;
}

static void send_all(int fd, const char *p, size_t n) {
    if (n > MAX_MSG) exit(1);
    while (n) {
        ssize_t r=send(fd,p,n,0);
        if (r<0 && errno==EINTR) continue;
        if (r<=0) { perror("send"); exit(1); }
        p+=r; n-=(size_t)r;
    }
}
static size_t read_all(int fd, char *p) {
    size_t n=0;
    for (;;) {
        ssize_t r=recv(fd,p+n,MAX_MSG+1-n,0);
        if (r<0 && errno==EINTR) continue;
        if (r<0) { perror("recv"); exit(1); }
        if (!r) return n;
        n+=(size_t)r;
        if (n>MAX_MSG) exit(1);
    }
}
static int dial(void) {
    int fd=checked(socket(AF_INET,SOCK_STREAM,0),"socket");
    checked(connect(fd,(struct sockaddr *)&addr,sizeof addr),"connect");
    return fd;
}
static int exchange(lua_State *L) {
    size_t n;
    const char *p=luaL_checklstring(L,1,&n);
    if (!n || n>MAX_MSG) return luaL_error(L,"invalid message length");
    int fd=dial();
    send_all(fd,p,n);
    checked(shutdown(fd,SHUT_WR),"shutdown");
    char buf[MAX_MSG+1];
    size_t got=read_all(fd,buf);
    close(fd);
    if (got) lua_pushlstring(L,buf,got); else lua_pushnil(L);
    return 1;
}
static void serve(int listener) {
    lua_State *L=luaL_newstate();
    luaL_openlibs(L);
    if (luaL_dofile(L,"spaces/space.lua")) {
        fprintf(stderr,"%s\n",lua_tostring(L,-1));
        exit(1);
    }
    for (;;) {
        int fd=checked(accept(listener,NULL,NULL),"accept");
        char buf[MAX_MSG+1];
        size_t n=read_all(fd,buf);
        if (!n) { close(fd); break; }
        // Test a lost acknowledgement after a successful publication.
        int drop=buf[0]=='!';
        lua_pushvalue(L,1);
        lua_pushlstring(L,buf+drop,n-drop);
        if (lua_pcall(L,1,1,0)) { fprintf(stderr,"%s\n",lua_tostring(L,-1)); exit(1); }
        const char *reply=luaL_checklstring(L,-1,&n);
        if (!drop) send_all(fd,reply,n);
        lua_pop(L,1);
        close(fd);
    }
    lua_close(L);
}
int main(void) {
    signal(SIGPIPE,SIG_IGN);
    int listener=checked(socket(AF_INET,SOCK_STREAM,0),"socket");
    addr.sin_family=AF_INET;
    addr.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
    checked(bind(listener,(struct sockaddr *)&addr,sizeof addr),"bind loopback");
    socklen_t len=sizeof addr;
    checked(getsockname(listener,(struct sockaddr *)&addr,&len),"getsockname");
    checked(listen(listener,4),"listen");
    pid_t pid=checked(fork(),"fork");
    alarm(8);
    if (!pid) { serve(listener); close(listener); _exit(0); }
    close(listener);
    lua_State *L=luaL_newstate();
    luaL_openlibs(L);
    lua_pushcfunction(L,exchange);
    lua_setglobal(L,"exchange");
    int rc=luaL_dofile(L,"spaces/check.lua");
    if (rc) fprintf(stderr,"%s\n",lua_tostring(L,-1));
    lua_close(L);
    int stop=dial();
    close(stop);
    int status;
    checked(waitpid(pid,&status,0),"waitpid");
    return rc || !WIFEXITED(status) || WEXITSTATUS(status)!=0;
}
