// SQLite owns immutable program revisions and one committed total per revision.
// A socket is bound to one Space by the host, never selected by the guest.
#include <errno.h>
#include <inttypes.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>
#include <sqlite3.h>
#include "protocol.h"

typedef uint64_t word;
static sqlite3 *db;
static const char *space, *failure="";
static volatile sig_atomic_t stopping;
static void stop(int sig) { (void)sig; stopping=1; }
static void die(const char *why) { fprintf(stderr,"%s\n",why); exit(1); }
static void sql(int rc) { if (rc!=SQLITE_OK) die(sqlite3_errmsg(db)); }
static void exec(const char *s) { sql(sqlite3_exec(db,s,NULL,NULL,NULL)); }
static sqlite3_stmt *query(const char *s) {
    sqlite3_stmt *q;
    sql(sqlite3_prepare_v2(db,s,-1,&q,NULL));
    sql(sqlite3_bind_text(q,1,space,-1,SQLITE_STATIC));
    return q;
}
static int row(sqlite3_stmt *q) {
    int rc=sqlite3_step(q);
    if (rc!=SQLITE_ROW && rc!=SQLITE_DONE) die(sqlite3_errmsg(db));
    return rc==SQLITE_ROW;
}
static void number(sqlite3_stmt *q,int i,word v) {
    sql(sqlite3_bind_int64(q,i,(sqlite3_int64)v));
}
static word integer(const char *s) {
    char *end;
    errno=0;
    int64_t v=strtoll(s,&end,10);
    if (errno || end==s || *end) die("invalid integer");
    return (word)v;
}
static int read_blob(char *buf,uint32_t limit) {
    uint32_t n;
    if (fread(&n,sizeof n,1,stdin)!=1 || !n || n>limit || fread(buf,1,n,stdin)!=n)
        die("missing or oversized source or chunk");
    return (int)n;
}
static void install(char **a) {
    word ms=integer(a[3]);
    if (!*a[2] || !ms || ms>250) die("expected sponsor and 1..250 ms");
    char source[120],chunk[448];
    int ns=read_blob(source,sizeof source);
    int nc=read_blob(chunk,sizeof chunk);
    exec("BEGIN IMMEDIATE");
    sqlite3_stmt *q=query(
        "INSERT INTO programs SELECT ?1,coalesce(max(revision),0)+1,?2,?3,?4,?5,?6,?7 "
        "FROM programs WHERE space=?1 RETURNING revision");
    sql(sqlite3_bind_blob(q,2,source,ns,SQLITE_STATIC));
    sql(sqlite3_bind_blob(q,3,chunk,nc,SQLITE_STATIC));
    number(q,4,integer(a[0]));
    number(q,5,integer(a[1]));
    sql(sqlite3_bind_text(q,6,a[2],-1,SQLITE_STATIC));
    number(q,7,ms);
    if (!row(q)) die("installation failed");
    long long rev=sqlite3_column_int64(q,0);
    sql(sqlite3_finalize(q));
    exec("COMMIT");
    printf("installed %s revision %lld sponsor %s grant %" PRIu64 " ms\n",space,rev,a[2],ms);
}
static int io(int fd,void *buf,size_t size,int sending) {
    char *p=buf;
    while (size && !stopping) {
        ssize_t n=sending ? write(fd,p,size) : read(fd,p,size);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) return 0;
        p+=n;
        size-=n;
    }
    return !size;
}
#define sendbuf(b) do { if (!io(fd,&(b),sizeof(b),1)) return; } while (0)
#define recvbuf(b) do { if (!io(fd,&(b),sizeof(b),0)) return; } while (0)

static word commit(word *r,word hz) {
    exec("BEGIN IMMEDIATE");
    sqlite3_stmt *q=query(
        "SELECT p.revision,p.ms,t.total FROM programs p LEFT JOIN results t USING(space,revision) "
        "WHERE p.space=?1 ORDER BY p.revision DESC LIMIT 1");
    if (!row(q)) die("missing Space");
    word revision=sqlite3_column_int64(q,0),grant=hz*sqlite3_column_int64(q,1)/1000;
    int exists=sqlite3_column_type(q,2)!=SQLITE_NULL;
    word old=sqlite3_column_int64(q,2);
    sql(sqlite3_finalize(q));
    if (revision!=r[0] || exists) {
        exec("ROLLBACK");
        return revision==r[0] && exists && old==r[2] ? DUPLICATE : STALE;
    }
    if (r[1] || r[3]>3 || r[4]>=grant || r[5]!=grant-r[4]) {
        exec("ROLLBACK");
        return FAULT;
    }
    q=query("INSERT INTO results VALUES(?1,?2,?3,?4,?5,?6,?7)");
    number(q,2,revision);
    for (int i=2;i<=5;i++) number(q,i+1,r[i]);
    number(q,7,hz);
    row(q);
    sql(sqlite3_finalize(q));
    if (!strcmp(failure,"before")) { puts("KILL before commit"); raise(SIGKILL); }
    exec("COMMIT");
    if (!strcmp(failure,"after")) { puts("KILL after commit before ACK"); raise(SIGKILL); }
    return STORED;
}
static void session(int fd) {
    word readmsg[2],snapshot[3],op,ack,status=RECOVERED,loads=0,spent=0;
    recvbuf(readmsg);
    if (readmsg[0]!=READ_TOTAL || !readmsg[1] || readmsg[1]>10000000000ULL) return;
    word hz=readmsg[1];
    sqlite3_stmt *q=query(
        "SELECT p.revision,t.total FROM programs p LEFT JOIN results t USING(space,revision) "
        "WHERE p.space=?1 ORDER BY p.revision DESC LIMIT 1");
    if (!row(q)) die("install a program in this Space first");
    snapshot[0]=sqlite3_column_int64(q,0);
    snapshot[1]=sqlite3_column_type(q,1)!=SQLITE_NULL;
    snapshot[2]=sqlite3_column_int64(q,1);
    sql(sqlite3_finalize(q));
    sendbuf(snapshot);
    if (!snapshot[1]) {
        recvbuf(op);
        if (op!=LOAD_PROGRAM) return;
        q=query("SELECT ms,units,rate,chunk,sponsor FROM programs WHERE space=?1 AND revision=?2");
        number(q,2,snapshot[0]);
        if (!row(q)) die("missing revision");
        word job[]={snapshot[0],sqlite3_column_int64(q,0),sqlite3_column_int64(q,1),
                    sqlite3_column_int64(q,2),sqlite3_column_bytes(q,3)};
        char chunk[448];
        if (!job[4] || job[4]>sizeof chunk) die("invalid chunk");
        memcpy(chunk,sqlite3_column_blob(q,3),job[4]);
        printf("LOAD %s rev=%" PRIu64 " bytes=%" PRIu64 " sponsor=%s ms=%" PRIu64 "\n",
               space,job[0],job[4],sqlite3_column_text(q,4),job[1]);
        sql(sqlite3_finalize(q));
        sendbuf(job);
        if (!io(fd,chunk,job[4],1)) return;
        loads=1;
    }
    recvbuf(op);
    if (op==PUT_TOTAL && loads) {
        word r[6];
        recvbuf(r);
        if (r[0]!=snapshot[0]) return;
        if (!strcmp(failure,"pause")) { puts("PAUSED before validation"); raise(SIGSTOP); }
        status=commit(r,hz);
        snapshot[2]=r[2];
        spent=r[4];
        sendbuf(status);
        recvbuf(op);
    } else if (loads) status=0;
    if (op!=DONE) return;
    word done[5];
    recvbuf(done);
    if (!status && (done[1]==EXHAUSTED || done[1]==FAULT)) {
        status=done[1];
        spent=done[4];
    }
    if (!status || done[0]!=snapshot[0] || done[1]!=status || done[2]!=snapshot[2]
        || done[3]!=loads || done[4]!=spent) return;
    static const char *names[]={"","stored","recovered","stale","exhausted","fault","duplicate"};
    printf("GUEST %s %s rev=%" PRIu64 " value=%" PRId64 " loads=%" PRIu64
           " spent=%" PRIu64 " hz=%" PRIu64 "\n",space,names[status],done[0],
           (int64_t)done[2],done[3],done[4],hz);
    ack=DONE;
    sendbuf(ack);
}
static void serve(const char *path) {
    struct sockaddr_un addr={.sun_family=AF_UNIX};
    if (strlen(path)>=sizeof addr.sun_path) die("socket path too long");
    strcpy(addr.sun_path,path);
    int server=socket(AF_UNIX,SOCK_STREAM,0);
    if (server<0 || bind(server,(struct sockaddr *)&addr,sizeof addr) || listen(server,4)) {
        perror("storage listener"); exit(1);
    }
    struct sigaction action={.sa_handler=stop};
    sigaction(SIGTERM,&action,NULL);
    sigaction(SIGINT,&action,NULL);
    signal(SIGPIPE,SIG_IGN);
    printf("READY %s %s\n",space,path);
    while (!stopping) {
        int fd=accept(server,NULL,NULL);
        if (fd<0 && errno==EINTR) continue;
        if (fd<0) { perror("accept"); break; }
        struct timeval timeout={.tv_sec=10};
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof timeout);
        setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof timeout);
        session(fd);
        close(fd);
    }
    close(server);
    unlink(path);
}
int main(int argc,char **argv) {
    umask(0077);
    setvbuf(stdout,NULL,_IOLBF,0);
    if (!((argc==8 && !strcmp(argv[1],"install")) ||
          ((argc==5 || argc==6) && !strcmp(argv[1],"serve"))))
        die("store install DB SPACE UNITS RATE SPONSOR MS < packet | serve DB SPACE SOCKET [before|after|pause]");
    space=argv[3];
    if (!*space) die("empty Space name");
    sql(sqlite3_open_v2(argv[2],&db,SQLITE_OPEN_READWRITE|(argc==8 ? SQLITE_OPEN_CREATE : 0),NULL));
    sql(sqlite3_busy_timeout(db,3000));
    exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA foreign_keys=ON;"
         "CREATE TABLE IF NOT EXISTS programs(space TEXT,revision INTEGER,source BLOB NOT NULL,"
         "chunk BLOB NOT NULL,units INTEGER,rate INTEGER,sponsor TEXT,ms INTEGER,"
         "PRIMARY KEY(space,revision)) WITHOUT ROWID;"
         "CREATE TABLE IF NOT EXISTS results(space TEXT,revision INTEGER,total INTEGER,reads INTEGER,"
         "spent INTEGER,returned INTEGER,hz INTEGER,PRIMARY KEY(space,revision),"
         "FOREIGN KEY(space,revision) REFERENCES programs(space,revision)) WITHOUT ROWID;");
    if (argc==8) install(argv+4);
    else {
        if (argc==6) {
            failure=argv[5];
            if (strcmp(failure,"before") && strcmp(failure,"after") && strcmp(failure,"pause"))
                die("unknown test mode");
        }
        sqlite3_stmt *q=query("SELECT 1 FROM programs WHERE space=?1 LIMIT 1");
        if (!row(q)) die("install a program in this Space first");
        sql(sqlite3_finalize(q));
        serve(argv[4]);
    }
    sql(sqlite3_close(db));
    return 0;
}
