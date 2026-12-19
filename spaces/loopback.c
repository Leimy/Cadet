// A host-only transport for the Space experiment. One bounded request per
// connection, framed by half-close. Only the worker opens the journal.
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
extern int run_guest(lua_State *L);
extern void journal_open(lua_State *L,const char *dir,int create,unsigned stop);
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
static size_t read_all(int fd, char *p,int awaiting_reply) {
    size_t n=0;
    for (;;) {
        ssize_t r=recv(fd,p+n,MAX_MSG+1-n,0);
        if (r<0 && errno==EINTR) continue;
        if (r<0 && errno==ECONNRESET && !n && awaiting_reply) return 0;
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
    size_t got=read_all(fd,buf,1);
    close(fd);
    if (got) lua_pushlstring(L,buf,got); else lua_pushnil(L);
    return 1;
}
static void serve(int listener,const char *dir,int create,unsigned stop) {
    lua_State *L=luaL_newstate();
    luaL_openlibs(L);
    if (luaL_dofile(L,"spaces/space.lua")) {
        fprintf(stderr,"%s\n",lua_tostring(L,-1));
        exit(1);
    }
    journal_open(L,dir,create,stop);
    for (;;) {
        int fd=checked(accept(listener,NULL,NULL),"accept");
        char buf[MAX_MSG+1];
        size_t n=read_all(fd,buf,0);
        if (!n) { close(fd); break; }
        // Test a lost response after the Space has handled a request.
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
// Keep the listening socket across worker deaths. The supervisor has no
// Lua state, journal descriptor, publisher memory or observer checkpoints.
static int supervise(int listener,const char *dir,unsigned stop) {
    for (int create=stop!=0;;create=0) {
        pid_t pid=checked(fork(),"fork Space worker");
        if (!pid) {
            alarm(25);
            serve(listener,dir,create,create?stop:0);
            _exit(0);
        }
        int status;
        checked(waitpid(pid,&status,WUNTRACED),"wait Space worker");
        if (!WIFSTOPPED(status))
            return create || !WIFEXITED(status) || WEXITSTATUS(status)!=0;
        checked(kill(pid,SIGKILL),"kill stopped worker");
        checked(waitpid(pid,&status,0),"reap stopped worker");
        if (!create || !WIFSIGNALED(status) || WTERMSIG(status)!=SIGKILL) return 1;
        fprintf(stderr,"SIGKILL confirmed for worker %ld after sync of record %u, before reply\n",
                (long)pid,stop);
    }
}
static int client(const char *script,const char *dir,const char *accel) {
    lua_State *L=luaL_newstate();
    luaL_openlibs(L);
    lua_pushcfunction(L,exchange);
    lua_setglobal(L,"exchange");
    lua_pushinteger(L,ntohs(addr.sin_port));
    lua_setglobal(L,"port");
    lua_pushstring(L,dir);
    lua_setglobal(L,"path");
    if (accel) {
        lua_pushstring(L,accel);
        lua_setglobal(L,"accel");
        lua_pushcfunction(L,run_guest);
        lua_setglobal(L,"guest");
    }
    int rc=luaL_dofile(L,script);
    if (rc) fprintf(stderr,"%s\n",lua_tostring(L,-1));
    lua_close(L);
    return rc;
}
int main(int argc,char **argv) {
    signal(SIGPIPE,SIG_IGN);
    addr.sin_family=AF_INET;
    addr.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
    if (argc==4 && !strcmp(argv[1],"observe")) {
        char *end;
        long port=strtol(argv[2],&end,10);
        if (*end || port<1 || port>65535) return 2;
        addr.sin_port=htons(port);
        alarm(5);
        return client("spaces/observe.lua",argv[3],NULL);
    }
    int live=argc==4 && !strcmp(argv[1],"live");
    int compact=argc==4 && !strcmp(argv[1],"compact");
    int verify=argc==3 && !strcmp(argv[1],"verify");
    int replay=argc==3 && !strcmp(argv[1],"replay");
    int reopen=argc==3 && !strcmp(argv[1],"reopen");
    if (!live && !replay && !reopen && !compact && !verify) return 2;
    const char *dir=(live || compact)?argv[3]:argv[2];
    int listener=checked(socket(AF_INET,SOCK_STREAM,0),"socket");
    checked(bind(listener,(struct sockaddr *)&addr,sizeof addr),"bind loopback");
    socklen_t len=sizeof addr;
    checked(getsockname(listener,(struct sockaddr *)&addr,&len),"getsockname");
    checked(listen(listener,4),"listen");
    pid_t pid=checked(fork(),"fork");
    alarm((live || compact)?30:8);
    if (!pid) _exit(supervise(listener,dir,compact?10:live?3:replay?4:0));
    close(listener);
    int rc=client(compact?"spaces/compact.lua":verify?"spaces/verify.lua":
                  live?"spaces/live.lua":reopen?"spaces/reopen.lua":"spaces/check.lua",
                  dir,(live || compact)?argv[2]:NULL);
    int stop=dial();
    close(stop);
    int status;
    checked(waitpid(pid,&status,0),"waitpid");
    return rc || !WIFEXITED(status) || WEXITSTATUS(status)!=0;
}
