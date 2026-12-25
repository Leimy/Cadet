// SQLite owns immutable program revisions and one committed total per revision.
// A socket is bound to one Space by the host, never selected by the guest.
#include <errno.h>
#include <limits.h>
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
#include "../net/stack.h"
#include "../native/route.h"
#include "../kernel/layout.h"

typedef uint64_t word;
static sqlite3 *db;
static const char *space, *failure="";
static volatile sig_atomic_t stopping;
static void stop(int sig) { (void)sig; stopping=1; }
static _Noreturn void die(const char *why) { fprintf(stderr,"%s\n",why); exit(1); }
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
static void bind_program(sqlite3_stmt *q,char **a,const char *source,int ns,
                         const char *chunk,int nc,word ms) {
    sql(sqlite3_bind_blob(q,2,source,ns,SQLITE_STATIC));
    sql(sqlite3_bind_blob(q,3,chunk,nc,SQLITE_STATIC));
    number(q,4,integer(a[0]));
    number(q,5,integer(a[1]));
    sql(sqlite3_bind_text(q,6,a[2],-1,SQLITE_STATIC));
    number(q,7,ms);
}
// A new database or actor gets a different destination. Never recreate
// an old endpoint from a loan supplied by the sender.
static void endpoint(void) {
    sqlite3_stmt *q=query("INSERT INTO endpoints VALUES(?1,'peer-'||lower(hex(randomblob(16))))"
                          " ON CONFLICT(actor) DO NOTHING");
    row(q);
    sql(sqlite3_finalize(q));
    q=query("SELECT peer FROM endpoints WHERE actor=?1");
    if (!row(q)) die("missing remote endpoint");
    puts((const char *)sqlite3_column_text(q,0));
    sql(sqlite3_finalize(q));
}
static void bind_escrow(char **a,word ms) {
    if (space[0]!='@' || strcmp(space+1,a[4]) || a[2][0]!='~' || strcmp(a[2]+1,a[4]))
        die("wrong escrow ticket");
    sqlite3_stmt *q=query(
        "INSERT INTO escrow SELECT ?1,actor,peer,?4,?5,?6 FROM endpoints"
        " WHERE actor=?2 AND peer=?3 ON CONFLICT(space) DO NOTHING");
    for (int i=2;i<=5;i++) sql(sqlite3_bind_text(q,i,a[i+3],-1,SQLITE_STATIC));
    number(q,6,ms);
    row(q);
    sql(sqlite3_finalize(q));
    q=query("SELECT 1 FROM escrow JOIN endpoints USING(actor,peer)"
            " WHERE space=?1 AND actor=?2 AND peer=?3 AND payer=?4 AND ref=?5 AND ms=?6");
    for (int i=2;i<=5;i++) sql(sqlite3_bind_text(q,i,a[i+3],-1,SQLITE_STATIC));
    number(q,6,ms);
    if (!row(q)) die("wrong remote destination or conflicting grant");
    sql(sqlite3_finalize(q));
}
// Fennel revisions store source + bytecode. Native revisions store the
// fork's version manifest + the actual ELF, independent of the build output.
static void install(char **a,const char *ref,int remote) {
    word ms=integer(a[3]);
    if (!*a[2] || !ms || ms>250) die("expected sponsor and 1..250 ms");
    char source[8192],chunk[FILE_LIMIT];
    int ns=read_blob(source,ref ? sizeof source : 120);
    int nc=read_blob(chunk,ref ? sizeof chunk : 448);
    exec("BEGIN IMMEDIATE");
    if (remote) bind_escrow(a,ms);
    else if (a[2][0]=='~') die("reserved sponsor");
    sqlite3_stmt *q;
    if (ref) {
        if (!*ref) die("missing request ID");
        q=query("SELECT revision,source=?2 AND chunk=?3 AND units=?4 AND rate=?5"
                " AND sponsor=?6 AND ms=?7 FROM programs JOIN native_jobs USING(space,revision)"
                " WHERE space=?1 AND ref=?8");
        bind_program(q,a,source,ns,chunk,nc,ms);
        sql(sqlite3_bind_text(q,8,ref,-1,SQLITE_STATIC));
        if (row(q)) {
            if (!sqlite3_column_int(q,1)) die("native request ID reused for different work");
            long long rev=sqlite3_column_int64(q,0);
            sql(sqlite3_finalize(q));
            exec("COMMIT");
            printf("existing %s revision %lld request %s\n",space,rev,ref);
            return;
        }
        sql(sqlite3_finalize(q));
    }
    q=query("INSERT INTO programs SELECT ?1,coalesce(max(revision),0)+1,?2,?3,?4,?5,?6,?7 "
            "FROM programs WHERE space=?1 RETURNING revision");
    bind_program(q,a,source,ns,chunk,nc,ms);
    if (!row(q)) die("installation failed");
    long long rev=sqlite3_column_int64(q,0);
    sql(sqlite3_finalize(q));
    if (ref) {
        q=query("INSERT INTO native_jobs VALUES(?1,?2,?3,'native-'||lower(hex(randomblob(16))))");
        number(q,2,rev);
        sql(sqlite3_bind_text(q,3,ref,-1,SQLITE_STATIC));
        row(q);
        sql(sqlite3_finalize(q));
    }
    exec("COMMIT");
    printf("installed %s revision %lld sponsor %s grant %" PRIu64 " ms\n",space,rev,a[2],ms);
}

// Only export a committed result for the requested, still current revision.
// The REPL owns the fork journal and rechecks the saved version manifest.
static void publish_ready(void);
static void fetch(const char *ref) {
    // A detached worker may have committed a receipt just before dying.
    // Finish that publication without launching another guest.
    if (space[0]=='@') {
        exec("BEGIN IMMEDIATE");
        publish_ready();
        exec("COMMIT");
    }
    sqlite3_stmt *q=query(
        "SELECT CASE WHEN p.revision!=(SELECT max(revision) FROM programs WHERE space=?1)"
        " THEN 'stale' ELSE coalesce(a.state,'pending') END,p.revision,n.operation,"
        " r.total,r.reads,a.charge_ns,p.source,coalesce(e.payer,p.sponsor),a.spent,a.returned,a.hz,"
        " g.boot,g.cpu,g.asid,g.started,g.finished,a.id,coalesce(b.cpus,4),"
        " e.peer,e.actor,e.ref,e.ms FROM programs p"
        " LEFT JOIN escrow e USING(space) JOIN native_jobs n USING(space,revision) LEFT JOIN results r USING(space,revision)"
        " LEFT JOIN attempts a USING(space,revision)"
        " LEFT JOIN native_runs g ON g.attempt=a.id LEFT JOIN native_boots b ON b.boot=g.boot"
        " WHERE p.space=?1 AND n.ref=?2"
        " ORDER BY a.id DESC LIMIT 1");
    sql(sqlite3_bind_text(q,2,ref,-1,SQLITE_STATIC));
    if (!row(q)) die("unknown native request");
    const char *state=(const char *)sqlite3_column_text(q,0);
    printf("%s %lld\n",state,sqlite3_column_int64(q,1));
    if (space[0]=='@') {
        printf("%s %lld %lld %lld %lld\n",sqlite3_column_text(q,7),
               sqlite3_column_int64(q,8),sqlite3_column_int64(q,9),
               sqlite3_column_int64(q,10),sqlite3_column_int64(q,5));
        if (sqlite3_column_type(q,18)!=SQLITE_NULL)
            printf("loan %s %s %s %lld\n",sqlite3_column_text(q,18),sqlite3_column_text(q,19),
                   sqlite3_column_text(q,20),sqlite3_column_int64(q,21));
        if (sqlite3_column_type(q,11)!=SQLITE_NULL) {
            printf("run %lld %lld %lld %lld %lld %lld\n",sqlite3_column_int64(q,11),
                   sqlite3_column_int64(q,12),sqlite3_column_int64(q,13),
                   sqlite3_column_int64(q,14),sqlite3_column_int64(q,15),sqlite3_column_int64(q,17));
            sqlite3_stmt *pieces=query("SELECT cpu,s.started,s.finished,coalesce(p.policy,0),"
                " coalesce(d.started,0),coalesce(d.finished,0),coalesce(c.source,s.cpu),"
                " coalesce(c.generation,0),coalesce(c.queued_at,0),coalesce(c.miss_mask,0)"
                " FROM native_slices s LEFT JOIN slice_policies p USING(attempt,seq)"
                " LEFT JOIN policy_decisions d USING(attempt,seq)"
                " LEFT JOIN native_claims c USING(attempt,seq)"
                " JOIN attempts a ON a.id=s.attempt WHERE a.space=?1 AND s.attempt=?2 ORDER BY s.seq");
            number(pieces,2,sqlite3_column_int64(q,16));
            while (row(pieces))
                printf("slice %lld %lld %lld %lld %lld %lld %lld %lld %lld %lld\n",sqlite3_column_int64(pieces,0),
                       sqlite3_column_int64(pieces,1),sqlite3_column_int64(pieces,2),
                       sqlite3_column_int64(pieces,3),sqlite3_column_int64(pieces,4),
                       sqlite3_column_int64(pieces,5),sqlite3_column_int64(pieces,6),
                       sqlite3_column_int64(pieces,7),sqlite3_column_int64(pieces,8),
                       sqlite3_column_int64(pieces,9));
            sql(sqlite3_finalize(pieces));
            sqlite3_stmt *f=query("SELECT seq+1,generation,cpu,started,fenced,credit,miss_mask,retired"
                " FROM native_fences JOIN attempts ON attempts.id=attempt"
                " WHERE space=?1 AND attempt=?2");
            number(f,2,sqlite3_column_int64(q,16));
            if (row(f)) {
                printf("fence");
                for (int k=0;k<8;k++) printf(" %lld",sqlite3_column_int64(f,k));
                printf("\n");
            }
            sql(sqlite3_finalize(f));
        }
    }
    if (!strcmp(state,"published")) {
        if (sqlite3_column_type(q,3)==SQLITE_NULL) die("missing native result");
        printf("%s %lld %d %lld\n",sqlite3_column_text(q,2),sqlite3_column_int64(q,3),
               sqlite3_column_int(q,4),sqlite3_column_int64(q,5));
        fwrite(sqlite3_column_blob(q,6),1,sqlite3_column_bytes(q,6),stdout);
    }
    sql(sqlite3_finalize(q));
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

#include "ledger.inc"

static void load_request(word revision,int native,word job[5],char *chunk) {
    sqlite3_stmt *q=query("SELECT ms,units,rate,chunk,sponsor FROM programs WHERE space=?1 AND revision=?2");
    number(q,2,revision);
    if (!row(q)) die("missing revision");
    word fields[]={revision,sqlite3_column_int64(q,0),sqlite3_column_int64(q,1),
                sqlite3_column_int64(q,2),sqlite3_column_bytes(q,3)};
    memcpy(job,fields,sizeof fields);
    if (!job[4] || job[4]>(native ? FILE_LIMIT : 448)) die("invalid chunk");
    memcpy(chunk,sqlite3_column_blob(q,3),job[4]);
    printf("LOAD %s rev=%" PRIu64 " bytes=%" PRIu64 " sponsor=%s ms=%" PRIu64 "\n",
           space,job[0],job[4],sqlite3_column_text(q,4),job[1]);
    sql(sqlite3_finalize(q));
}

#include "live.inc"

static void session(int fd) {
    word readmsg[2],snapshot[3],op,ack,status,loads=0,spent=0;
    recvbuf(readmsg);
    int native=readmsg[0]==READ_AARCH64;
    if ((!native && readmsg[0]!=READ_TOTAL) || readmsg[1]<1000 || readmsg[1]>10000000000ULL) return;
    word hz=readmsg[1];
    word attempt=begin_attempt(hz,snapshot,native),ms=0;
    status=snapshot[1];
    sendbuf(snapshot);
    if (!snapshot[1]) {
        recvbuf(op);
        if (op!=LOAD_PROGRAM) return;
        word job[5];
        char chunk[FILE_LIMIT];
        load_request(snapshot[0],native,job,chunk);
        ms=job[1];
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
        status=settle(attempt,r,hz,ms,NULL);
        snapshot[2]=r[2];
        spent=r[4];
        sendbuf(status);
        recvbuf(op);
    } else if (loads) status=0;
    if (op!=DONE) return;
    word done[5];
    recvbuf(done);
    if (!status || done[0]!=snapshot[0] || done[1]!=status || done[2]!=snapshot[2]
        || done[3]!=loads || done[4]!=spent) return;
    static const char *names[]={"","stored","recovered","stale","exhausted","fault",
                                "held","unfunded","wrong-runtime","forfeited"};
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
// macOS SQLite may need to recreate -shm and -wal on first access to a
// restored database. Allow that bookkeeping without creating a database,
// installing a schema or permitting SQL writes from an inspection.
static void open_inspection(const char *path) {
    sql(sqlite3_open_v2(path,&db,SQLITE_OPEN_READWRITE,NULL));
    sql(sqlite3_busy_timeout(db,3000));
    exec("PRAGMA query_only=ON");
}
int main(int argc,char **argv) {
    umask(0077);
    setvbuf(stdout,NULL,_IOLBF,0);
    if (argc==3 && !strcmp(argv[1],"accounts")) {
        // Owner inventory. Do not install a schema, create a ledger, or
        // expose synthetic escrow accounts to a Cadet session.
        open_inspection(argv[2]);
        sqlite3_stmt *q;
        sql(sqlite3_prepare_v2(db,"SELECT DISTINCT sponsor FROM funding"
            " WHERE sponsor GLOB '[a-z]*' AND sponsor NOT GLOB '*[^a-z0-9-]*'"
            " AND length(sponsor)<=40 ORDER BY sponsor",-1,&q,NULL));
        while (row(q)) puts((const char *)sqlite3_column_text(q,0));
        sql(sqlite3_finalize(q));
        sql(sqlite3_close(db));
        return 0;
    }
    display_mode=argc>=4 && argc<=6 && !strcmp(argv[1],"display");
    if (display_mode && argc==6) display_program=argv[5];
    sql_mode=(argc==4 || argc==5) && !strcmp(argv[1],"sql");
    int disk_mode=(argc==5 || argc==6) && !strcmp(argv[1],"disk");
    network_only=(argc==4 || argc==5) && !strcmp(argv[1],"network");
    int worker=network_only || display_mode || disk_mode || sql_mode || ((argc==4 || argc==5) && !strcmp(argv[1],"live"));
    if (worker) {
        int arg=disk_mode ? 5 : 4;
        const char *count=argc>arg ? argv[arg] : getenv("CADET_CPUS");
        if (count) cpus=integer(count);
        if (cpus<MIN_CPUS || cpus>MAX_CPUS ||
            (!disk_mode && !sql_mode && !display_mode && !network_only && getenv("CADET_NO_NIC_FIXTURE") && cpus!=4))
            die("unsupported guest CPU count");
    }
    guest_book=network_only && getenv("CADET_RESIDENT");
    if (guest_book || display_mode) {
        if (display_mode) desktop_volume=argv[2];
        live(argv[3]);
        return 0;
    }
    if (sql_mode) {
        // Guest-funded board. Never open or initialize a hosted ledger.
        disk_path=argv[2];
        live(argv[3]);
        return 0;
    }
    if (disk_mode) disk_path=argv[4];
    int policies=argc==4 && !strcmp(argv[1],"schedulers");
    int listing=argc==4 && !strcmp(argv[1],"jobs");
    int installing=argc==8 && !strcmp(argv[1],"install");
    int remote=argc==13 && !strcmp(argv[1],"escrow");
    int address=argc==4 && !strcmp(argv[1],"endpoint");
    int staging=remote || (argc==9 && !strcmp(argv[1],"stage"));
    int fetching=argc==5 && !strcmp(argv[1],"fetch");
    int receipt=(argc==7 || argc==8) && !strcmp(argv[6],"--receipt");
    int compacting=argc==5 && !strcmp(argv[1],"compact");
    int forgetting=argc==5 && !strcmp(argv[1],"forget-receipts");
    int lookup=argc==7 && !strcmp(argv[1],"receipt");
    int inspecting=argc==4 && !strcmp(argv[1],"epoch");
    int funding=(argc==6 || receipt) && !strcmp(argv[1],"fund");
    int showing=argc==4 && !strcmp(argv[1],"balance");
    int closing=argc==5 && !strcmp(argv[1],"forfeit");
    if (!(worker || address || policies || listing || installing || staging || fetching || funding || showing ||
          inspecting || compacting || forgetting || lookup || closing ||
          ((argc==5 || argc==6) && !strcmp(argv[1],"serve"))))
        die("store live DB MODE [CPUS] | display IMAGE MODE [CPUS] | disk DB MODE IMAGE [CPUS] | sql IMAGE MODE [CPUS] | jobs DB COLLECTION | schedulers DB COLLECTION\n"
            "store stage DB SPACE UNITS RATE SPONSOR MS ID < packet | fetch DB SPACE ID\n"
            "store accounts DB | fund DB SPONSOR MS ID [--receipt [EPOCH]] | epoch DB SPONSOR | compact DB SPONSOR EPOCH | balance DB SPONSOR | forfeit DB SPONSOR ATTEMPT\n"
            "store receipt DB SPONSOR MS ID EPOCH | forget-receipts DB SPONSOR EPOCH\n"
            "store endpoint DB ACTOR | escrow DB SPACE UNITS RATE ~ID MS ID ACTOR PEER PAYER REF < packet\n"
            "store install DB SPACE UNITS RATE SPONSOR MS < packet | serve DB SPACE SOCKET [before|after|lost|pause]");
    space=argv[3];
    if (!*space) die("empty Space name");
    if (lookup) {
        open_inspection(argv[2]);
        inspect_deposit(integer(argv[4]),argv[5],integer(argv[6]));
        sql(sqlite3_close(db));
        return 0;
    }
    if ((installing || staging || !strcmp(argv[1],"serve")) && !strncmp(space,":display:",9))
        die("display receipts belong to the live worker");
    sql(sqlite3_open_v2(argv[2],&db,SQLITE_OPEN_READWRITE|((worker||address||installing||staging||funding||inspecting||compacting) ? SQLITE_OPEN_CREATE : 0),NULL));
    sql(sqlite3_busy_timeout(db,3000));
    exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA foreign_keys=ON;"
         "CREATE TABLE IF NOT EXISTS programs(space TEXT,revision INTEGER,source BLOB NOT NULL,"
         "chunk BLOB NOT NULL,units INTEGER,rate INTEGER,sponsor TEXT,ms INTEGER,"
         "PRIMARY KEY(space,revision)) WITHOUT ROWID;"
         "CREATE TABLE IF NOT EXISTS results(space TEXT,revision INTEGER,total INTEGER,reads INTEGER,"
         "spent INTEGER,returned INTEGER,hz INTEGER,PRIMARY KEY(space,revision),"
         "FOREIGN KEY(space,revision) REFERENCES programs(space,revision)) WITHOUT ROWID;");
    ledger_schema();
    if (worker) live(argv[3]);
    else if (listing) jobs();
    else if (policies) schedulers();
    else if (address) endpoint();
    else if (installing || staging) install(argv+4,staging ? argv[8] : NULL,remote);
    else if (fetching) fetch(argv[4]);
    else if (funding) fund(integer(argv[4]),argv[5],receipt,argc==8 ? integer(argv[7]) : 1);
    else if (inspecting) printf("%" PRIu64 "\n",payer_epoch());
    else if (forgetting) {
        exec("BEGIN IMMEDIATE");
        word epoch=payer_epoch(),seen=integer(argv[4]);
        int allowed=deposit_may_forget(epoch,seen)==1;
        if (allowed && !change_receipts(db,FORGET_RECEIPTS,space,seen))
            die("cannot retire deposit receipts");
        exec("COMMIT");
        printf("%s %" PRIu64 "\n",allowed ? "ok" : "busy",epoch);
    }
    else if (compacting) {
        exec("BEGIN IMMEDIATE");
        word epoch=payer_epoch();
        word result=compact_payer(integer(argv[4]),&epoch);
        exec("COMMIT");
        printf("%s %" PRIu64 "\n",result==COMPACTED ? "compacted" : result==GRANT_BUSY ? "busy" :
               result==GRANT_STALE ? "stale" : "full",epoch);
    }
    else if (showing) balance();
    else if (closing) forfeit(integer(argv[4]));
    else {
        if (argc==6) {
            failure=argv[5];
            if (strcmp(failure,"before") && strcmp(failure,"after") &&
                strcmp(failure,"lost") && strcmp(failure,"pause"))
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
