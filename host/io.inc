// Unix descriptors for trusted Fennel harnesses. No protocol policy here.
#include <arpa/inet.h>
#include <sys/un.h>
#include <netdb.h>
#include <netinet/tcp.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <CommonCrypto/CommonHMAC.h>
#include <zlib.h>

static int push_fd(lua_State *L,int fd) {
    if (fd<0) return luaL_error(L,"open: %s",strerror(errno));
    int yes=1;
    setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof yes);
    if (fcntl(fd,F_SETFD,FD_CLOEXEC)<0) { close(fd); return luaL_error(L,"fcntl failed"); }
    Child *c=lua_newuserdatauv(L,sizeof *c,0);
    c->fd=fd; c->pid=0;
    luaL_setmetatable(L,"host.child");
    return 1;
}
static int inherited(lua_State *L) {
    int fd=luaL_checkinteger(L,1), type;
    socklen_t len=sizeof type;
    luaL_argcheck(L,fd>=3 && !getsockopt(fd,SOL_SOCKET,SO_TYPE,&type,&len) &&
                  type==SOCK_STREAM && !(fcntl(fd,F_GETFD)&FD_CLOEXEC),1,"expected inherited stream");
    return push_fd(L,fd);
}
static int descriptor(lua_State *L) { lua_pushinteger(L,endpoint(L,1)); return 1; }
static int pair(lua_State *L) {
    int fds[2];
    if (socketpair(AF_UNIX,SOCK_STREAM,0,fds)) return luaL_error(L,"socketpair failed");
    push_fd(L,fds[0]); push_fd(L,fds[1]);
    return 2;
}
static int recv_some(lua_State *L) {
    int fd=endpoint(L,1);
    lua_Integer n=luaL_optinteger(L,2,65535);
    luaL_argcheck(L,n>0 && n<=1048576,2,"bad buffer size");
    luaL_Buffer b;
    char *buf=luaL_buffinitsize(L,&b,n);
    ssize_t got;
    do got=read(fd,buf,n); while (got<0 && errno==EINTR);
    if (got<0) return luaL_error(L,"read: %s",strerror(errno));
    luaL_pushresultsize(&b,got);
    return 1;
}
static int port_number(lua_State *L) {
    struct sockaddr_in addr={0};
    socklen_t n=sizeof addr;
    if (getsockname(endpoint(L,1),(struct sockaddr *)&addr,&n)) return luaL_error(L,"getsockname failed");
    lua_pushinteger(L,ntohs(addr.sin_port));
    return 1;
}
static struct sockaddr_in ipv4(lua_State *L,int index) {
    struct sockaddr_in a={.sin_len=sizeof a,.sin_family=AF_INET};
    int port=luaL_optinteger(L,index+1,0);
    luaL_argcheck(L,port>=0 && port<=65535,index+1,"invalid port");
    a.sin_port=htons(port);
    luaL_argcheck(L,inet_pton(AF_INET,luaL_checkstring(L,index),&a.sin_addr)==1,index,"invalid IPv4 address");
    return a;
}
static int connect_link(lua_State *L) {
    struct sockaddr_in addr=ipv4(L,2);
    if (connect(endpoint(L,1),(struct sockaddr *)&addr,sizeof addr)) return luaL_error(L,"connect: %s",strerror(errno));
    return 0;
}
static int udp(lua_State *L) {
    struct sockaddr_in addr=ipv4(L,1);
    push_fd(L,socket(AF_INET,SOCK_DGRAM,0));
    if (bind(endpoint(L,-1),(struct sockaddr *)&addr,sizeof addr)) return luaL_error(L,"bind: %s",strerror(errno));
    return 1;
}
// Control and framed transport for paired worker Stations.
static int tcp(lua_State *L) {
    const char *name=luaL_checkstring(L,1);
    int port=luaL_checkinteger(L,2),server=lua_toboolean(L,3);
    luaL_argcheck(L,port>0 && port<=65535,2,"invalid port");
    struct addrinfo hints={.ai_flags=server?AI_NUMERICHOST:0,.ai_family=AF_INET,.ai_socktype=SOCK_STREAM}, *list;
    int error=getaddrinfo(name,NULL,&hints,&list);
    if (error) return luaL_error(L,"worker address: %s",gai_strerror(error));
    struct sockaddr_in addr=*(struct sockaddr_in *)list->ai_addr;
    freeaddrinfo(list);
    addr.sin_port=htons(port);
    push_fd(L,socket(AF_INET,SOCK_STREAM,0));
    int fd=endpoint(L,-1), yes=1;
    setsockopt(fd,IPPROTO_TCP,TCP_NODELAY,&yes,sizeof yes);
    if (server) {
        setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&yes,sizeof yes);
        if (bind(fd,(struct sockaddr *)&addr,sizeof addr) || listen(fd,4))
            return luaL_error(L,"listen: %s",strerror(errno));
    } else {
        struct timeval timeout={4,0};
        if (setsockopt(fd,IPPROTO_TCP,TCP_CONNECTIONTIMEOUT,&(int){5},sizeof(int)) ||
            setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof timeout) ||
            connect(fd,(struct sockaddr *)&addr,sizeof addr))
            return luaL_error(L,"worker Station: %s",strerror(errno));
    }
    return 1;
}
static int addresses(lua_State *L) {
    int fd=endpoint(L,1);
    for (int i=0;i<2;i++) {
        char buf[INET_ADDRSTRLEN];
        struct sockaddr_in addr={0};
        socklen_t n=sizeof addr;
        if ((i?getpeername(fd,(struct sockaddr *)&addr,&n):getsockname(fd,(struct sockaddr *)&addr,&n)) ||
            addr.sin_family!=AF_INET || !inet_ntop(AF_INET,&addr.sin_addr,buf,sizeof buf))
            return luaL_error(L,"missing TCP endpoint");
        lua_pushstring(L,buf);
    }
    return 2;
}
static int local_socket(lua_State *L) {
    struct sockaddr_un a={.sun_len=sizeof a,.sun_family=AF_UNIX};
    size_t n;
    const char *path=luaL_checklstring(L,1,&n);
    luaL_argcheck(L,n<sizeof a.sun_path && n==strlen(path),1,"invalid socket path");
    memcpy(a.sun_path,path,n);
    int server=lua_toboolean(L,2);
    push_fd(L,socket(AF_UNIX,SOCK_STREAM,0));
    int fd=endpoint(L,-1);
    if (server ? (bind(fd,(struct sockaddr *)&a,sizeof a) || listen(fd,16))
               : connect(fd,(struct sockaddr *)&a,sizeof a))
        return luaL_error(L,"local socket: %s",strerror(errno));
    return 1;
}
static int accept_link(lua_State *L) { return push_fd(L,accept(endpoint(L,1),NULL,NULL)); }
static int select_inputs(lua_State *L) {
    luaL_checktype(L,1,LUA_TTABLE);
    int timeout=luaL_optinteger(L,2,-1);
    size_t n=lua_rawlen(L,1);
    struct pollfd fds[128];
    luaL_argcheck(L,n<=128,1,"too many streams");
    for (size_t i=0;i<n;i++) {
        lua_rawgeti(L,1,i+1);
        int fd=lua_isinteger(L,-1)?(int)lua_tointeger(L,-1):endpoint(L,-1);
        fds[i]=(struct pollfd){fd,POLLIN,0};
        lua_pop(L,1);
    }
    int count;
    do count=poll(fds,n,timeout); while (count<0 && errno==EINTR);
    if (count<0) return luaL_error(L,"poll: %s",strerror(errno));
    lua_newtable(L);
    int k=0;
    for (size_t i=0;i<n;i++) if (fds[i].revents) {
        lua_rawgeti(L,1,i+1); lua_rawseti(L,-2,++k);
    }
    return 1;
}
static int lock_file(lua_State *L) {
    int wait=lua_toboolean(L,2);
    int fd=open(luaL_checkstring(L,1),O_WRONLY|O_CREAT|O_NOFOLLOW,0600);
    push_fd(L,fd);
    if (flock(fd,LOCK_EX|(wait?0:LOCK_NB))) return luaL_error(L,"lock: %s",strerror(errno));
    return 1;
}
static int sign_packet(lua_State *L) {
    size_t k,n;
    const char *key=luaL_checklstring(L,1,&k), *bytes=luaL_checklstring(L,2,&n);
    unsigned char tag[32];
    CCHmac(kCCHmacAlgSHA256,key,k,bytes,n,tag);
    if (!lua_isnoneornil(L,3)) {
        const char *got=luaL_checklstring(L,3,&n);
        lua_pushboolean(L,n==sizeof tag && timingsafe_bcmp(tag,got,sizeof tag)==0);
    } else lua_pushlstring(L,(char *)tag,sizeof tag);
    return 1;
}
static int checksum32(lua_State *L) {
    size_t n;
    const char *bytes=luaL_checklstring(L,1,&n);
    lua_pushinteger(L,crc32(luaL_optinteger(L,2,0),(const Bytef *)bytes,n));
    return 1;
}
static int random_key(lua_State *L) {
    char key[16]; arc4random_buf(key,sizeof key);
    lua_pushlstring(L,key,sizeof key);
    return 1;
}
static int info(lua_State *L) {
    struct stat st;
    if (lstat(luaL_checkstring(L,1),&st)) {
        if (errno==ENOENT) return 0;
        return luaL_error(L,"lstat: %s",strerror(errno));
    }
    lua_pushstring(L,S_ISREG(st.st_mode)?"file":S_ISDIR(st.st_mode)?"dir":
                   S_ISSOCK(st.st_mode)?"socket":S_ISLNK(st.st_mode)?"link":"other");
    lua_pushinteger(L,st.st_size);
    lua_pushboolean(L,st.st_uid==getuid() && !(st.st_mode&077));
    return 3;
}
static int sync_path(lua_State *L) {
    int fd=open(luaL_checkstring(L,1),O_RDONLY|O_NOFOLLOW);
    if (fd<0) return luaL_error(L,"open: %s",strerror(errno));
    int result=fsync(fd);
    close(fd);
    if (result) return luaL_error(L,"fsync failed");
    return 0;
}
static int private_files(lua_State *L) { (void)L; umask(077); return 0; }
static const luaL_Reg io_methods[]={
    {"info",info},{"sync",sync_path},{"private",private_files},
    {"tcp",tcp},{"addresses",addresses},{"inherited",inherited},{"pair",pair},{"poll",select_inputs},{"udp",udp},{"socket",local_socket},
    {"lock",lock_file},{"hmac",sign_packet},{"crc",checksum32},{"key",random_key},{NULL,NULL}
};
