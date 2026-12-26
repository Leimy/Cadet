// The REPL owns a Lua guest directly. For native work the storage worker
// owns QEMU and keeps the serial link open through settlement after EOF.
#include <pthread.h>
#include <time.h>
#include <stdio.h>
#include <sys/un.h>
#include <sys/time.h>
#include <stdlib.h>
#include <lua.h>
#include <lauxlib.h>
#include "process.h"
#include "../storage/protocol.h"
#include "../native/route.h"
#include "../net/stack.h"
#include "../kernel/layout.h"

#ifndef CADET_VZ
static int serial=-1;
static pid_t child;
static pthread_t reader;
static char reply[48];
static int pending,received,idle,native,funded,network_only;
static unsigned long routing;
static unsigned long cpus;

static void *reap_worker(void *arg) {
    pid_t pid=(pid_t)(intptr_t)arg;
    while (waitpid(pid,NULL,0)<0 && errno==EINTR) {}
    return NULL;
}
static void join_reader(void) {
    if (pending) {
        pthread_join(reader,NULL);
        idle=received;
    }
    pending=0;
}
static void shutdown_guest(void) {
    if (serial<0) return;
    if (native) {
        // Do not wait for the clerk or kill its owner. The worker has
        // already taken responsibility for every admitted request.
        close(serial);
    } else {
        join_reader();
        stop_qemu(child,serial,idle);
    }
    serial=-1;
    child=0;
    idle=pending=funded=0;
    routing=0;
}
static int disconnect_guest(lua_State *L) {
    if (serial>=0 && native && funded && !routing) {
        char cmd[41]={CLOSE_PREFIX};
        uint64_t reply;
        if (!transfer(serial,cmd,sizeof cmd,1) || !transfer(serial,&reply,sizeof reply,0) ||
            (reply!=HELD && reply!=DONE)) {
            shutdown_guest();
            return luaL_error(L,"network settlement unconfirmed, check sponsor balances");
        }
    }
    shutdown_guest();
    return 0;
}
static int lost(lua_State *L) {
    shutdown_guest();
    return luaL_error(L,"guest disconnected or timed out");
}
static void *read_reply(void *unused) {
    (void)unused;
    received=transfer(serial,reply,sizeof reply,0);
    kill(child,SIGSTOP);
    return NULL;
}
static int connect_guest(lua_State *L) {
    const char *mode=luaL_checkstring(L,1);
    int hvf=!strcmp(mode,"hvf");
    if (!hvf && strcmp(mode,"tcg")) return luaL_error(L,"choose :hvf or :tcg");
    if (serial>=0) return luaL_error(L,"already connected");
    native=lua_toboolean(L,2);
    network_only=native && lua_toboolean(L,5);
    char *image=network_only ? "build/display/live.img" : native ? "build/native/guest.img" : "build/formula/live.img";
    if (access(image,R_OK))
        return luaL_error(L,"run %s first",network_only?"./net/initial/build.sh":native?"./native/build.sh":"./formula/build.sh");
    uint64_t hello[4];
    int err;
    if (native) {
        lua_Integer requested=luaL_checkinteger(L,4);
        if (requested<MIN_CPUS || requested>MAX_CPUS)
            return luaL_error(L,"choose %d..%d CPUs",MIN_CPUS,MAX_CPUS);
        char count[16];
        snprintf(count,sizeof count,"%u",(unsigned)requested);
        char *args[]={"build/storage/store",network_only?"network":"live",(char *)luaL_checkstring(L,3),(char *)mode,count,NULL};
        err=start_child(args,1,&child,&serial);
        if (err) return luaL_error(L,"storage worker startup failed: %s",strerror(err));
        pthread_t thread;
        if (pthread_create(&thread,NULL,reap_worker,(void *)(intptr_t)child)) {
            close(serial);
            serial=-1;
            reap_worker((void *)(intptr_t)child);
            return luaL_error(L,"cannot monitor storage worker");
        }
        pthread_detach(thread);
        if (!transfer(serial,hello,sizeof hello,0) || hello[0]!=NATIVE_HELLO ||
            !hello[1] || hello[3]!=(uint64_t)requested)
            return lost(L);
        cpus=hello[3];
        if (network_only && getenv("CADET_RESIDENT")) {
            // The worker validated and passed this endpoint to QEMU.
            // Leave no copies that could mask EOF when the guest dies.
            close(atoi(getenv("CADET_PAIR_FD")));
            funded=1;
        }
    } else {
        err=start_qemu(hvf,image,4,&child,&serial);
        if (err) return luaL_error(L,"QEMU startup failed: %s",strerror(err));
        if (!transfer(serial,hello,16,0) || hello[0]!=0x434144455401 || !hello[1]) return lost(L);
        idle=1;
        kill(child,SIGSTOP);
        hello[2]=child;
        cpus=4;
    }
    lua_pushinteger(L,hello[1]);
    lua_pushinteger(L,hello[2]);
    if (native) lua_pushliteral(L,"aarch64"); else lua_pushnil(L);
    lua_pushinteger(L,cpus);
    return 4;
}
#endif
// Send bearer tickets directly over the terminal's private socket. They
// must not appear in an external command line or in the REPL transcript.
static int desktop_request(lua_State *L) {
    const char *path=getenv("CADET_LIVE");
    size_t n;
    const char *request=luaL_checklstring(L,1,&n);
    size_t len=0;
    const char *elf=luaL_optlstring(L,2,"",&len);
    if (len>FILE_LIMIT) return luaL_error(L,"oversized display ELF");
    struct sockaddr_un addr={.sun_family=AF_UNIX};
    if (!path || strlen(path)>=sizeof addr.sun_path || !n || n>255)
        return luaL_error(L,"start ./display/terminal.sh --live");
    strcpy(addr.sun_path,path);
    int fd=socket(AF_UNIX,SOCK_STREAM,0),yes=1;
    if (fd<0) return luaL_error(L,"cannot open display socket");
    struct timeval timeout={12,0};
    char buf[4096];  // bounded Station snapshot and suffix, 40-byte actor names
    size_t size=0;
    int ok=!setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof yes) &&
           !setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof timeout) &&
           !connect(fd,(struct sockaddr *)&addr,sizeof addr) &&
           transfer(fd,(void *)request,n,1) &&
           (!len || transfer(fd,(void *)elf,len,1));
    while (ok) {
        ssize_t got=read(fd,buf+size,sizeof buf-size);
        if (got<0 && errno==EINTR) continue;
        if (got<=0) { ok=got==0; break; }
        size+=got;
        if (size==sizeof buf) ok=0;
    }
    close(fd);
    if (!ok || !size) return luaL_error(L,"display controller stopped");
    lua_pushlstring(L,buf,size);
    return 1;
}
static int request_id(lua_State *L) {
    unsigned char bytes[16];
    arc4random_buf(bytes,sizeof bytes);
    char id[37]="job-";
    for (unsigned i=0;i<sizeof bytes;i++) snprintf(id+4+i*2,3,"%02x",bytes[i]);
    lua_pushstring(L,id);
    return 1;
}
#ifndef CADET_VZ
static int send_job(lua_State *L) {
    size_t size;
    const char *packet=luaL_checklstring(L,1,&size);
    if (serial<0 || pending || routing) return luaL_error(L,"guest unavailable");
    if (native) {
        char ref[41]={0};
        uint64_t disposition;
        int batch=lua_toboolean(L,2);
        if (size>=sizeof ref || (!size && !batch) ||
            (size && strchr("!?+=%&:~#",packet[0]))) return luaL_error(L,"invalid request ID");
        if (batch) ref[0]=size ? BATCH_PREFIX : RELEASE_PREFIX;
        if (!size) {
            ref[1]=(unsigned char)luaL_checkinteger(L,3);
            ref[2]=(unsigned char)luaL_checkinteger(L,4);
        }
        memcpy(ref+batch,packet,size);
        if (!transfer(serial,ref,sizeof ref,1) ||
            !transfer(serial,&disposition,sizeof disposition,0)) return lost(L);
        if (!size) {
            if (disposition!=DONE) return lost(L);
            return 0;
        }
        lua_pushstring(L,!disposition ? "admitted" : disposition==UNFUNDED ? "unfunded" :
                         disposition==HELD ? "held" : disposition==NO_SLOT ? "busy" : "finished");
        return 1;
    }
    if (size<=40 || size>488) return luaL_error(L,"bad guest request");
    idle=0;
    kill(child,SIGCONT);
    if (!transfer(serial,(void *)packet,size,1)) return lost(L);
    if (pthread_create(&reader,NULL,read_reply,NULL)) return lost(L);
    pending=1;
    return 0;
}
static int policy_guest(lua_State *L) {
    if (serial<0 || !native || pending || routing) return luaL_error(L,"native guest unavailable");
    char ref[41]={lua_toboolean(L,2) ? BACKUP_PREFIX : POLICY_PREFIX};
    size_t n;
    const char *id=luaL_checklstring(L,1,&n);
    lua_Integer scope=luaL_checkinteger(L,3);
    if (scope<0 || (unsigned long)scope>cpus || n>=sizeof ref-2)
        return luaL_error(L,"invalid scheduler request");
    ref[40]=(char)scope;
    memcpy(ref+1,id,n);
    Switch reply;
    if (!transfer(serial,ref,sizeof ref,1) || !transfer(serial,&reply,sizeof reply,0) ||
        reply.status<INSTALLED || reply.status>FULL) return lost(L);
    const char *status[]={"","installed","builtin","unfunded","invalid-elf","standby","disarmed","full"};
    lua_pushinteger(L,reply.id);
    lua_pushstring(L,status[reply.status]);
    lua_pushinteger(L,reply.previous);
    lua_pushinteger(L,reply.at);
    lua_pushinteger(L,reply.live);
    return 5;
}
static int route_guest(lua_State *L) {
    if (serial<0 || !native || pending) return luaL_error(L,"native guest unavailable");
    RouteReply reply;
    if (!routing) {
        char ref[41]={ROUTE_PREFIX};
        size_t n;
        const char *id=luaL_checklstring(L,1,&n);
        if (!n || n>=sizeof ref-1) return luaL_error(L,"invalid supervisor request");
        memcpy(ref+1,id,n);
        if (!transfer(serial,ref,sizeof ref,1) || !transfer(serial,&reply,sizeof reply,0))
            return lost(L);
    } else {
        luaL_checktype(L,1,LUA_TBOOLEAN);
        unsigned char revoke=lua_toboolean(L,1);
        if (!transfer(serial,&revoke,1,1) || !transfer(serial,&reply,sizeof reply,0) ||
            reply.epoch!=routing || reply.status==ROUTE_RUNNING) return lost(L);
    }
    if (reply.asid!=4 || reply.status<ROUTE_RUNNING || reply.status>ROUTE_BUSY ||
        (!reply.epoch && reply.status<ROUTE_UNFUNDED)) return lost(L);
    routing=reply.status==ROUTE_RUNNING ? reply.epoch : 0;
    const char *status[]={"","running","allowed","denied","revoked","exhausted",
                          "fault","invalid-elf","unfunded","busy"};
    lua_pushinteger(L,reply.epoch);
    lua_pushstring(L,status[reply.status]);
    lua_pushinteger(L,reply.asid);
    lua_pushinteger(L,reply.choice);
    lua_pushinteger(L,reply.spent);
    lua_pushinteger(L,reply.returned);
    lua_pushinteger(L,reply.revoked_at);
    lua_pushinteger(L,reply.charge_ns);
    return 8;
}
static int collect(lua_State *L) {
    if (native) {
        size_t size;
        const char *ref=luaL_checklstring(L,1,&size);
        char cmd[41]={WAIT_PREFIX};
        if (serial<0 || routing || !size || size>40) return luaL_error(L,"invalid wait");
        memcpy(cmd+1,ref,size);
        uint64_t done;
        if (!transfer(serial,cmd,sizeof cmd,1) ||
            !transfer(serial,&done,sizeof done,0) || done!=DONE) return lost(L);
        return 0;
    }
    if (!pending) return luaL_error(L,"no guest reply expected");
    join_reader();
    if (!received) return lost(L);
    lua_pushlstring(L,reply,sizeof reply);
    return 1;
}
static const char *names[]={"nic","ipv4","udp","application"};
static void field(lua_State *L,const char *name,unsigned long value) {
    lua_pushinteger(L,value);
    lua_setfield(L,-2,name);
}
static void string_field(lua_State *L,const char *name,const char *value) {
    lua_pushstring(L,value);
    lua_setfield(L,-2,name);
}
// Read-only guest diagnostics. No SQL, blocks or mutations on this link.
static int volume_status(lua_State *L) {
    if (serial<0 || !network_only) return luaL_error(L,"no Station volume");
    lua_Integer action=luaL_optinteger(L,1,0);
    if (action<0 || action>4) return luaL_error(L,"unknown Station operation");
    unsigned char cmd[41]={STORE_PREFIX,(unsigned char)action};
    uint64_t n;
    char body[256];
    if (!transfer(serial,cmd,sizeof cmd,1) || !transfer(serial,&n,8,0) ||
        n>sizeof body || (n && !transfer(serial,body,n,0))) return lost(L);
    lua_pushlstring(L,body,n);
    return 1;
}

// The worker keeps the one outstanding datagram across a grant boundary.
static int udp_guest(lua_State *L) {
    if (serial<0 || !native || routing) return luaL_error(L,"native guest unavailable");
    int resume=!lua_gettop(L);
    lua_Integer port=resume ? 7000 : luaL_checkinteger(L,1);
    size_t len=0;
    const char *text=resume ? "" : luaL_checklstring(L,2,&len);
    if ((port!=7000 && port!=7001) || len>1472)
        return luaL_error(L,"choose port 7000 or 7001 and up to 1472 bytes");
    unsigned char cmd[41]={resume ? RESUME_PREFIX : UDP_PREFIX,port-7000,len&255,len>>8};
    char reply[1472];
    uint64_t count;
    if (!transfer(serial,cmd,sizeof cmd,1) || !transfer(serial,(void *)text,len,1) ||
        !transfer(serial,&count,8,0))
        return lost(L);
    if (count==NO_PACKET) {
        lua_pushnil(L);
        return 1;
    }
    if (count==BLOCKED) {
        uint64_t why[3];
        if (!transfer(serial,why,sizeof why,0) || why[1]>MEMBERS+1) return lost(L);
        lua_newtable(L);
        lua_pushboolean(L,why[0]);
        lua_setfield(L,-2,"pending");
        string_field(L,"status",why[1]>MEMBERS ? "system-blocked" :
                     why[1]==MEMBERS ? "pending" : why[2] ? "exhausted" : "unfunded");
        if (why[1]<MEMBERS) string_field(L,"actor",names[why[1]]);
        if (why[2]) field(L,"attempt",why[2]);
        return 1;
    }
    if ((!resume && count!=len) || count>sizeof reply || !transfer(serial,reply,count,0))
        return lost(L);
    lua_pushlstring(L,reply,count);
    return 1;
}
static int network_guest(lua_State *L) {
    if (serial<0 || !native || routing) return luaL_error(L,"native guest unavailable");
    char cmd[41]={NETWORK_PREFIX};
    Refuel request={0};
    if (lua_gettop(L)) {
        cmd[0]=REFUEL_PREFIX;
        const char *name=luaL_checkstring(L,1);
        while (request.slot<MEMBERS && strcmp(name,names[request.slot])) request.slot++;
        const char *sponsor=luaL_checkstring(L,2),*ref=luaL_checkstring(L,4);
        request.ms=luaL_checkinteger(L,3);
        if (request.slot==MEMBERS || strlen(sponsor)>40 || strlen(ref)>40)
            return luaL_error(L,"invalid network grant");
        strcpy(request.sponsor,sponsor);
        strcpy(request.ref,ref);
    }
    NetworkReport r;
    if (!transfer(serial,cmd,sizeof cmd,1) ||
        (cmd[0]==REFUEL_PREFIX && !transfer(serial,&request,sizeof request,1)) ||
        !transfer(serial,&r,sizeof r,0) || !r.frequency || r.status>CONFLICT) return lost(L);
    Sample *s=&r.sample;
    const char *status[]={"","funded","unfunded","active","duplicate","conflict"};
    lua_newtable(L);
    field(L,"pid",r.pid);
    field(L,"cpus",cpus);
    field(L,"boot",r.boot);
    field(L,"frequency",r.frequency);
    if (r.blocked) {
        if (r.status==FUNDED) funded=1;
        string_field(L,"status","system-blocked");
        if (r.attempt) field(L,"attempt",r.attempt);
        if (r.status) string_field(L,"renewal",status[r.status]);
        return 1;
    }
    field(L,"at",s->at);
    field(L,"frames",s->frames);
    field(L,"received",s->received);
    field(L,"nic_irqs",s->interrupts);
    if (network_only) {
        string_field(L,"kernel","initial");
        field(L,"serial_cutoffs",s->serial);
        field(L,"serial_resumes",s->timed);
        field(L,"serial_turns",s->ipi[0]);
    } else {
        field(L,"uart_irqs",s->serial);
        field(L,"timed_waits",s->timed);
        field(L,"quiet_us",s->serial_quiet*1000000/r.frequency);
    }
    lua_pushboolean(L,r.pending);
    lua_setfield(L,-2,"pending");
    if (r.status) {
        if (r.status==FUNDED) funded=1;
        string_field(L,"status",status[r.status]);
        if (r.attempt) field(L,"attempt",r.attempt);
    }
    lua_newtable(L);
    for (unsigned i=0;i<MEMBERS;i++) {
        Funding *g=&r.grants[i];
        lua_newtable(L);
        string_field(L,"status",s->left[i] ? "active" : g->id ? "exhausted" : "unfunded");
        if (g->id) {
            field(L,"attempt",g->id);
            string_field(L,"sponsor",g->sponsor);
            string_field(L,"ref",g->ref);
            field(L,"granted_ticks",g->ticks);
            field(L,"spent_ticks",g->ticks-s->left[i]);
        }
        field(L,"remaining_ticks",s->left[i]);
        lua_setfield(L,-2,names[i]);
    }
    lua_setfield(L,-2,"actors");
    lua_newtable(L);
    for (unsigned i=0;i<MEMBERS;i++) field(L,names[i],s->left[i]);
    lua_setfield(L,-2,"remaining_ticks");
    lua_newtable(L);
    for (unsigned i=0;i<cpus;i++) {
        lua_pushinteger(L,network_only && !i ? 0 : s->ipi[i]);
        lua_rawseti(L,-2,i+1);
    }
    lua_setfield(L,-2,network_only ? "worker_turns":"ipis");
    return 1;
}
static int system_guest(lua_State *L) {
    if (serial<0 || !native || routing) return luaL_error(L,"native guest unavailable");
    unsigned char cmd[41]={SYSTEM_PREFIX};
    _Static_assert(sizeof(SystemRequest)+8==sizeof cmd-1,"system message size");
    for (unsigned i=0;i<5;i++) {
        uint64_t v=luaL_optinteger(L,i+1,0);
        memcpy(cmd+1+i*8,&v,8);
    }
    uint64_t boot;
    SystemReport r;
    if (!transfer(serial,cmd,sizeof cmd,1) || !transfer(serial,&boot,sizeof boot,0) ||
        !transfer(serial,&r,sizeof r,0) || r.status>SYS_CONFIGURED) return lost(L);
    const char *status[]={"ok","configured","refueled","active","duplicate","stale",
                         "reserve-empty","already-configured"};
    lua_newtable(L);
    field(L,"boot",boot);
    string_field(L,"status",status[r.status]);
    if (!r.at) return 1;
    field(L,"at",r.at);
    field(L,"next_refill",r.until);
    if (r.status==SYS_EMPTY) return 1;
    field(L,"epoch",r.epoch);
    field(L,"period_ticks",r.period);
    field(L,"service_ticks",r.service);
    field(L,"reserve_ticks",r.reserve);
    field(L,"remaining_ticks",r.left);
    field(L,"reserve_remaining_ticks",r.reserve_left);
    field(L,"spent_ticks",r.spent);
    field(L,"reserve_spent_ticks",r.reserve_spent);
    field(L,"overrun_ticks",r.overrun);
    field(L,"reserve_overrun_ticks",r.reserve_overrun);
    field(L,"turns",r.turns);
    field(L,"waiting_mask",r.waiters);
    field(L,"waits",r.waits);
    field(L,"refuels",r.renewals);
    field(L,"timed_waits",r.timed);
    field(L,"quiet_ticks",r.quiet);
    return 1;
}
#include "../disk/control.inc"
void guest_api(lua_State *L) {
    atexit(disk_exit);
    lua_register(L,"disk_open",disk_open);
    lua_register(L,"disk_close",disk_close);
    lua_register(L,"disk_exchange",disk_exchange);
    atexit(shutdown_guest);
    lua_register(L,"network_guest",network_guest);
    lua_register(L,"system_guest",system_guest);
    if (getenv("CADET_RESIDENT")) lua_register(L,"volume_status",volume_status);
    lua_register(L,"udp_guest",udp_guest);
    lua_register(L,"connect_guest",connect_guest);
    lua_register(L,"send_job",send_job);
    lua_register(L,"policy_guest",policy_guest);
    lua_register(L,"route_guest",route_guest);
    lua_register(L,"collect_guest",collect);
    lua_register(L,"disconnect_guest",disconnect_guest);
#else
static int monotonic_ns(lua_State *L) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC,&now)) return luaL_error(L,"clock unavailable");
    lua_pushinteger(L,(lua_Integer)now.tv_sec*1000000000+now.tv_nsec);
    return 1;
}
// Wait in the REPL only. The controller keeps serving display ticks.
static int wait_station(lua_State *L) {
    (void)L;
    nanosleep(&(struct timespec){.tv_nsec=10000000},NULL);
    return 0;
}
void guest_api(lua_State *L) {
    lua_register(L,"wait_station",wait_station);
    lua_register(L,"monotonic_ns",monotonic_ns);
#endif
    lua_register(L,"native_request_id",request_id);
    lua_register(L,"desktop_request",desktop_request);
}
