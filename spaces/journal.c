// One writer per Space. A committed record is a complete, synced line.
// The original request is enough to reconstruct cursors and the ID index.
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <lua.h>
#include <lauxlib.h>

enum { MAX_RECORD=512, PREFIX=13 }; // 8 digits, space, 3 digits, space
typedef struct {
    int journal,candidate;
    unsigned records,stop_after,staged;
    char name[1024],header[128],temporary[1040];
} Journal;

static void fail(const char *why) {
    fprintf(stderr,"Space journal: %s\n",why);
    exit(1);
}

static void append(int fd,const char *p,size_t n) {
    while (n) {
        ssize_t k=write(fd,p,n);
        if (k<0 && errno==EINTR) continue;
        if (k<=0) fail("write failed");
        p+=k;
        n-=k;
    }
}

static void frame(lua_State *L,int index,int fd,unsigned number) {
    size_t n;
    const char *s=luaL_checklstring(L,index,&n);
    char line[PREFIX+MAX_RECORD+1];
    if (!n || n>MAX_RECORD || memchr(s,'\n',n) || memchr(s,0,n))
        fail("invalid record");
    if (snprintf(line,sizeof line,"%08u %03zu ",number,n)!=PREFIX)
        fail("record counter exhausted");
    memcpy(line+PREFIX,s,n);
    line[PREFIX+n]='\n';
    append(fd,line,PREFIX+n+1);
}

static int persist(lua_State *L) {
    Journal *j=lua_touserdata(L,lua_upvalueindex(1));
    frame(L,1,j->journal,j->records+1);
    if (fsync(j->journal)) fail("fsync failed");
    // Test-only rendezvous. No response has been constructed or sent.
    if (++j->records==j->stop_after) raise(SIGSTOP);
    return 0;
}

// The old log remains authoritative throughout incremental copying. A crash
// leaves at most one disposable candidate. Both inodes stay locked at rename.
static int stage(lua_State *L) {
    Journal *j=lua_touserdata(L,lua_upvalueindex(1));
    if (j->candidate<0) {
        j->candidate=open(j->temporary,O_RDWR|O_APPEND|O_CREAT|O_TRUNC|O_NOFOLLOW|O_CLOEXEC,0600);
        if (j->candidate<0 || flock(j->candidate,LOCK_EX|LOCK_NB)) fail("open candidate");
        append(j->candidate,j->header,strlen(j->header));
        j->staged=0;
    }
    frame(L,1,j->candidate,++j->staged);
    return 0;
}

static int install(lua_State *L) {
    Journal *j=lua_touserdata(L,lua_upvalueindex(1));
    if (j->candidate<0 || fsync(j->candidate) || rename(j->temporary,j->name))
        fail("snapshot install failed");
    close(j->journal);
    j->journal=j->candidate;
    j->candidate=-1;
    j->records=j->staged;
    return 0;
}

// The same Lua transition function validates traffic and recovered records.
// During replay the second argument suppresses the write back to disk.
static void replay(lua_State *L,Journal *j,const char *line,size_t n) {
    char prefix[PREFIX+1];
    if (n<=PREFIX ||
        snprintf(prefix,sizeof prefix,"%08u %03zu ",j->records+1,n-PREFIX)!=PREFIX ||
        memcmp(line,prefix,PREFIX)) fail("incorrect sequence or length");
    lua_pushvalue(L,1);
    lua_pushlstring(L,line+PREFIX,n-PREFIX);
    lua_pushboolean(L,1);
    if (lua_pcall(L,2,1,0)) fail(lua_tostring(L,-1));
    if (!lua_isboolean(L,-1) || !lua_toboolean(L,-1)) fail("invalid state transition");
    lua_pop(L,1);
    j->records++;
}

static int close_journal(lua_State *L) {
    Journal *j=lua_touserdata(L,1);
    if (j->journal>=0) close(j->journal);
    if (j->candidate>=0) close(j->candidate);
    j->journal=j->candidate=-1;
    return 0;
}

// Give a just-exited writer up to 100 ms to release its file locks.
// Never reopen a collection or a journal without exclusivity.
int journal_lock(int fd,int retries) {
    while (flock(fd,LOCK_EX|LOCK_NB)) {
        if (errno==EINTR) continue;
        if (errno!=EWOULDBLOCK || !retries--) return -1;
        nanosleep(&(struct timespec){.tv_nsec=10000000},NULL);
    }
    return 0;
}

static Journal *attach(lua_State *L,const char *dir,int create,unsigned stop,int storage) {
    Journal *j=lua_newuserdatauv(L,sizeof *j,0);
    memset(j,0,sizeof *j);
    j->journal=j->candidate=-1;
    if (luaL_newmetatable(L,"Cadet.journal")) {
        lua_pushcfunction(L,close_journal);
        lua_setfield(L,-2,"__gc");
    }
    lua_setmetatable(L,-2);
    char line[PREFIX+MAX_RECORD];
    const char *base=strrchr(dir,'/');
    int len=snprintf(j->header,sizeof j->header,"CadetSpace1 %s\n",base?base+1:dir);
    if (len<=0 || len>=(int)sizeof j->header ||
        snprintf(j->name,sizeof j->name,"%s/space.log",dir)>=(int)sizeof j->name)
        fail("invalid Space path");
    snprintf(j->temporary,sizeof j->temporary,"%s.new",j->name);
    j->journal=open(j->name,O_RDWR|O_APPEND|O_CLOEXEC|(create?O_CREAT|O_EXCL:0),0600);
    if (j->journal<0) fail(strerror(errno));
    if (journal_lock(j->journal,storage==3 ? 10 : 0)) {
        fprintf(stderr,"Cannot lock %s: %s\n",j->name,strerror(errno));
        exit(1);
    }
    j->stop_after=stop;
    if (create) {
        append(j->journal,j->header,len);
        if (fsync(j->journal)) fail("header sync failed");
    }
    FILE *in=fdopen(dup(j->journal),"r");
    if (!in || fseek(in,0,SEEK_SET) || fread(line,1,len,in)!=(size_t)len ||
        memcmp(line,j->header,len)) fail("missing or mismatched Space header");
    off_t complete=len;
    size_t used=0;
    int c;
    while ((c=fgetc(in))!=EOF) {
        if (c=='\n') {
            replay(L,j,line,used);
            complete+=used+1;
            used=0;
        } else {
            if (!c || used==sizeof line) fail("bad record framing");
            line[used++]=(char)c;
        }
    }
    if (ferror(in) || fclose(in)) fail("read failed");
    // A complete checkpoint requires its seal, even at a line boundary.
    lua_pushvalue(L,1);
    lua_pushnil(L);
    lua_pushboolean(L,1);
    if (lua_pcall(L,2,1,0) || !lua_toboolean(L,-1)) fail("incomplete snapshot");
    lua_pop(L,1);
    if (used) {
        // Only an unterminated final append can be discarded. A malformed
        // complete record aborts startup before any following record is used.
        if (ftruncate(j->journal,complete)) fail("tail repair failed");
        fprintf(stderr,"Discarded %zu bytes of unfinished append\n",used);
    }
    // A complete line can survive a crash during fsync. Make it durable
    // before acknowledging a retry, even when no new append is necessary.
    if (!create && fsync(j->journal)) fail("recovery sync failed");
    lua_pushvalue(L,-1);
    lua_pushcclosure(L,persist,1);
    lua_setfield(L,storage,"persist");
    lua_pushvalue(L,-1);
    lua_pushcclosure(L,stage,1);
    lua_setfield(L,storage,"stage");
    lua_pushvalue(L,-1);
    lua_pushcclosure(L,install,1);
    lua_setfield(L,storage,"install");
    lua_pop(L,1);
    return j;
}

void journal_open(lua_State *L,const char *dir,int create,unsigned stop) {
    lua_pushglobaltable(L);
    Journal *j=attach(L,dir,create,stop,2);
    lua_pop(L,1);
    fprintf(stderr,"Space worker %ld opened %s (%u records)\n",(long)getpid(),j->name,j->records);
}

// In the interactive host each Space has its own Lua closure and journal.
// The handler at stack index 1 is also used for deterministic replay.
int journal_attach(lua_State *L) {
    luaL_checktype(L,1,LUA_TFUNCTION);
    luaL_checktype(L,3,LUA_TTABLE);
    attach(L,luaL_checkstring(L,2),0,0,3);
    return 0;
}

// Publish the new journal and its immutable merge base together. No link to
// the parent's journal survives, so both Spaces may compact independently.
int journal_branch(lua_State *L) {
    const char *root=luaL_checkstring(L,1), *label=luaL_checkstring(L,2);
    const char *parent=luaL_optstring(L,3,NULL);
    char tmp[1024],target[1024],file[1040],head[128];
    if (snprintf(tmp,sizeof tmp,"%s/.fork.XXXXXX",root)>=(int)sizeof tmp ||
        snprintf(target,sizeof target,"%s/%s",root,label)>=(int)sizeof target)
        return luaL_error(L,"path too long");
    if (!access(target,F_OK)) return luaL_error(L,"Space exists: %s",label);
    if (!mkdtemp(tmp)) return luaL_error(L,"creating Space: %s",strerror(errno));
    snprintf(file,sizeof file,"%s/space.log",tmp);
    int fd=open(file,O_CREAT|O_EXCL|O_WRONLY,0600);
    if (fd<0) fail("creating journal");
    int len=snprintf(head,sizeof head,"CadetSpace1 %s\n",label);
    if (len<1 || len>=(int)sizeof head) fail("invalid Space name");
    append(fd,head,len);
    if (parent) {
        luaL_checktype(L,4,LUA_TTABLE);
        snprintf(file,sizeof file,"%s/origin",tmp);
        int base=open(file,O_CREAT|O_EXCL|O_WRONLY,0600);
        if (base<0) fail("creating origin");
        append(base,parent,strlen(parent));
        append(base,"\n",1);
        for (unsigned i=1;i<=lua_rawlen(L,4);i++) {
            lua_rawgeti(L,4,i);
            frame(L,-1,fd,i);
            size_t n;
            const char *line=lua_tolstring(L,-1,&n);
            append(base,line,n);
            append(base,"\n",1);
            lua_pop(L,1);
        }
        if (fsync(base) || close(base)) fail("saving origin");
    }
    if (fsync(fd) || close(fd) || rename(tmp,target)) fail("installing new Space");
    return 0;
}
