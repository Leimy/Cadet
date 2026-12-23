#include "../sql/book.h"
// The disk guest has its own connection, independent of a calculation
// guest. Only this trusted console can choose the owner endpoint.
static int disk_fd=-1,sql_guest;
static pid_t disk_child;

static int finish_disk(void) {
    if (disk_fd<0) return 1;
    close(disk_fd);
    disk_fd=-1;
    int status;
    pid_t result;
    do { result=waitpid(disk_child,&status,0); } while (result<0 && errno==EINTR);
    return result==disk_child && WIFEXITED(status) && WEXITSTATUS(status)==0;
}
static void disk_exit(void) { (void)finish_disk(); }
static int disk_close(lua_State *L) {
    if (!finish_disk()) return luaL_error(L,"disk shutdown unconfirmed, check sponsor holds");
    return 0;
}
static int disk_open(lua_State *L) {
    if (disk_fd>=0) return luaL_error(L,"disk guest already open");
    sql_guest=lua_toboolean(L,4);
    lua_Integer requested=luaL_checkinteger(L,5);
    if (requested<MIN_CPUS || requested>MAX_CPUS) return luaL_error(L,"unsupported CPU count");
    char count[16];
    snprintf(count,sizeof count,"%u",(unsigned)requested);
    char *args[]={"build/storage/store",sql_guest ? "sql" : "disk",(char *)luaL_checkstring(L,1),
                  (char *)luaL_checkstring(L,2),(char *)luaL_checkstring(L,3),count,NULL};
    if (sql_guest) { args[4]=count; args[5]=NULL; }
    if (sql_guest && access("build/sql/engine.elf",R_OK)) return luaL_error(L,"run ./sql/build.sh first");
    if (!sql_guest && access("build/disk/volume.elf",R_OK)) return luaL_error(L,"run ./disk/build.sh first");
    int err=start_child(args,1,&disk_child,&disk_fd);
    if (err) return luaL_error(L,"disk worker startup failed: %s",strerror(err));
    uint64_t hello[4];
    if (!transfer(disk_fd,hello,sizeof hello,0) || hello[0]!=NATIVE_HELLO ||
        !hello[1] || hello[3]!=(uint64_t)requested) {
        disk_exit();
        return luaL_error(L,"disk guest did not start");
    }
    lua_pushinteger(L,hello[1]);
    lua_pushinteger(L,hello[2]);
    lua_pushinteger(L,hello[3]);
    return 3;
}
static int disk_exchange(lua_State *L) {
    if (disk_fd<0) return luaL_error(L,"open the disk guest first");
    size_t n;
    const char *data=luaL_checklstring(L,1,&n);
    if (n<sizeof(Refuel)) return luaL_error(L,"short disk command");
    uint64_t slot;
    memcpy(&slot,data,sizeof slot);
    size_t suffix=sql_guest ? book_suffix(slot) : 0;
    if (n!=sizeof(Refuel)+(slot==4 ? 1144 : suffix))
        return luaL_error(L,"bad disk command");
    uint64_t report[16+sizeof(Loan)/8];
    size_t bytes=(sql_guest ? 16 : 10)*sizeof(uint64_t);
    _Static_assert(sizeof(GrantMessage)<=sizeof(Loan),"disk reply capacity");
    bytes+=sql_guest && slot==BOOK_ACCOUNTS ? sizeof(AccountPage) : suffix;
    char reply[1136];
    Refuel collect={.slot=5};
    for (unsigned i=0;;i++) {
        if (!transfer(disk_fd,(void *)data,n,1) ||
            !transfer(disk_fd,report,bytes,0) ||
            (report[7] && (report[7]!=sizeof reply ||
                           !transfer(disk_fd,reply,sizeof reply,0)))) {
            disk_exit();
            return luaL_error(L,"disk disconnected, check committed revision before retry");
        }
        if (report[7] || !report[8] || report[0] || i==100 ||
            (data[0]!=4 && data[0]!=5) || !report[3] || !report[sql_guest ? 4 : 5]) break;
        // The guest can sleep while the block device finishes. A late
        // completion is collected, never resubmitted.
        poll(NULL,0,1);
        data=(const char *)&collect;
        n=sizeof collect;
    }
    lua_pushlstring(L,(char *)report,bytes);
    lua_pushlstring(L,reply,report[7]);
    return 2;
}
