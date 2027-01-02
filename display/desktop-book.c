// EL0 only. Share the SQLite schema and SPARK grant/receipt decisions
// with the hosted ledger, but never expose a SQL or sector command.
#include <string.h>
#include <stdarg.h>
#include "desktop-book.h"
#include "../sql/channel.h"
#include "../net/stack.h"

typedef uint64_t word;
static _Alignas(16) unsigned char heap[1536*1024];
static sqlite3 *db;
static DeskRequest command;
static DeskReply reply;
static const char *space;
static word boot_id,seq,ticks[8];
uint64_t epoch;
static const unsigned residents=4;
static const int display_mode=1;
static const char *const disk_path=NULL;
static struct {
    NetworkReport report;
    const char *names[MEMBERS];
    struct { const uint8_t *elf; unsigned size; } images[MEMBERS];
} records,*const group=&records;
typedef struct { word code,epoch,pending,ms; char ref[41]; } Answer;
extern void desk_receipts(sqlite3 *,word,word,word,word,char *,char *,char *,Answer *);

static void publish(void) {
    memcpy((void *)(ABOVE_OUT+8),&reply,sizeof reply);
    release_word(ABOVE_OUT,seq);
}
static _Noreturn void die(const char *why) {
    (void)why;
    reply=(DeskReply){.status=UINT64_MAX};
    publish();
    for (;;) cadet_wait();
}
static void sql(int rc) { if (rc!=SQLITE_OK) die("SQLite"); }
static void exec(const char *s) { sql(sqlite3_exec(db,s,NULL,NULL,NULL)); }
static sqlite3_stmt *query(const char *s) {
    sqlite3_stmt *q=NULL;
    sql(sqlite3_prepare_v2(db,s,-1,&q,NULL));
    sql(sqlite3_bind_text(q,1,space,-1,SQLITE_STATIC));
    return q;
}
static int row(sqlite3_stmt *q) {
    int rc=sqlite3_step(q);
    if (rc!=SQLITE_ROW && rc!=SQLITE_DONE) die("step");
    return rc==SQLITE_ROW;
}
static void number(sqlite3_stmt *q,int i,word v) { sql(sqlite3_bind_int64(q,i,v)); }
static void append(const char *format,...) {
    size_t n=strlen(reply.text);
    va_list ap;
    va_start(ap,format);
    sqlite3_vsnprintf(sizeof reply.text-n,reply.text+n,format,ap);
    va_end(ap);
}
#define DESKTOP_BOOK
#define PRIu64 "llu"
#define printf append
#define snprintf(buf,n,...) sqlite3_snprintf(n,buf,__VA_ARGS__)
#define strcpy(dst,src) memcpy(dst,src,strlen(src)+1)
#include "../storage/account.inc"
#include "../storage/affine.inc"

static Answer reconcile(void) {
    Answer a={0};
    desk_receipts(db,command.op,command.epoch,command.ms,command.target,
                  command.sponsor,command.actor,command.ref,&a);
    if (a.code==12) die("receipt");
    return a;
}

static void initialize(void) {
    sql(sqlite3_config(SQLITE_CONFIG_HEAP,heap,(int)sizeof heap,64));
    sql(sqlite3_initialize());
    sql(sqlite3_open_v2("main.db",&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,"cadet"));
    exec("PRAGMA synchronous=FULL; PRAGMA journal_mode=DELETE; PRAGMA foreign_keys=ON;"
         "CREATE TABLE IF NOT EXISTS programs(space TEXT,revision INTEGER,source BLOB NOT NULL,"
         "chunk BLOB NOT NULL,units INTEGER,rate INTEGER,sponsor TEXT,ms INTEGER,"
         "PRIMARY KEY(space,revision)) WITHOUT ROWID;");
    ledger_schema();
    reconcile();
    // No execution survives a reset. A reservation without a recipient
    // still belongs to its bearer and must remain transferable.
    exec("BEGIN IMMEDIATE; UPDATE attempts SET state='forfeited',charge_ns=grant_ns"
         " WHERE state='held' AND id IN (SELECT attempt FROM network_grants); COMMIT");
}

static void settle(void) {
    exec("BEGIN IMMEDIATE");
    sqlite3_stmt *q=query("UPDATE attempts SET state=CASE WHEN ?2=0 THEN 'exhausted' ELSE 'published' END,"
        "spent=?3-?2,returned=?2,charge_ns=((?3-?2)*1000000000+hz-1)/hz"
        " WHERE id=?1 AND state='held' AND hz=?4 AND ?2<=?3"
        " AND id IN (SELECT attempt FROM network_grants WHERE boot=?5)");
    sql(sqlite3_bind_int64(q,1,command.active));
    number(q,2,command.ms);
    number(q,3,ticks[command.slot]);
    number(q,4,command.hz);
    number(q,5,boot_id);
    finish_grant(q);
    if (sqlite3_changes(db)!=1) die("receipt mismatch");
    exec("COMMIT");
}

static void grant(void) {
    unsigned i=command.slot%4;
    Refuel r={.slot=i,.ms=command.ms};
    memcpy(r.sponsor,command.sponsor,41);
    memcpy(r.ref,command.ref,41);
    group->names[i]=command.actor;
    group->images[i].elf=command.digest;
    group->images[i].size=32;
    group->report.sample.left[i]=command.active;
    GrantReply answer={0};
    resident_ledger(&r,command.hz,command.op,command.epoch,&answer);
    reply.status=group->report.status;
    reply.id=group->report.attempt;
    reply.epoch=answer.epoch;
    memcpy(reply.ticket,answer.ticket,sizeof reply.ticket);
    if (reply.status==FUNDED) ticks[command.slot]=r.ms*command.hz/1000;
}

// Private boot request. Only the issuer supplies the limits, slot and
// installed image. The editable plan has no sponsor or deposit authority.
static void start_client(void) {
    static const char *const payer[]={"desktop","time","physics","time"};
    if (command.slot>=4 || !command.boot || !command.ms || command.ms>250)
        die("invalid startup");
    word limit=command.ms;
    memcpy(command.actor,(const void *)(ABOVE_IN+8+256),41);
    if (!command.actor[0] || command.actor[40]) die("invalid startup actor");
    strcpy(command.sponsor,payer[command.slot]);
    space=command.sponsor;
    if (command.slot!=3 && payer_epoch()==1 &&
        !grant_value("SELECT count(*) FROM funding WHERE sponsor=?1")) {
        command.op=D_FUND;
        command.ms=500;
        command.epoch=1;
        strcpy(command.ref,"initial");
        Answer a=reconcile();
        if (a.code==0 || a.code==1 || a.code==4) fund(500,"initial",1,1);
    }
    word available=grant_value("SELECT max(0,available_ns) FROM balances WHERE sponsor=?1")/1000000;
    reply=(DeskReply){0};
    if (!available) return;
    command.op=DIRECT;
    command.epoch=payer_epoch();
    command.ms=available<limit ? available : limit;
    snprintf(command.ref,sizeof command.ref,"boot-%llu-%llu",boot_id,command.slot);
    grant();
    if (reply.status==FUNDED) reply.epoch=command.ms; // actual ms for issuer only
}

static void process(void) {
    space=command.sponsor;
    if (command.op==D_OPEN && seq==1) { initialize(); return; }
    if (command.slot>=8 || !db) die("bad slot");
    if (command.op==D_CLOSE) { settle(); return; }
    if (!boot_id) boot_id=command.boot;
    if (command.boot!=boot_id || command.sponsor[40] || command.actor[40] || command.ref[40])
        die("wrong boot");
    if (command.op==D_START) { start_client(); return; }
    if (command.op<=INSPECT) { grant(); return; }
    if (command.op==D_ACCOUNTS) {
        space=command.ref;
        sqlite3_stmt *q=query("SELECT DISTINCT sponsor FROM funding WHERE sponsor>?1 ORDER BY sponsor LIMIT 4");
        while (row(q)) append("%s ",sqlite3_column_text(q,0));
        sql(sqlite3_finalize(q));
        return;
    }
    if (command.op==D_BALANCE) { balance(); return; }
    if (command.op==D_RECEIPT) { inspect_deposit(command.ms,command.ref,command.epoch); return; }
    Answer a=reconcile();
    if (command.op==D_FUND && (a.code==0 || a.code==1 || a.code==4))
        fund(command.ms,command.ref,1,command.epoch);
    else if (command.op==D_FORGET && !a.code) {
        exec("BEGIN IMMEDIATE");
        word current=payer_epoch();
        int allowed=deposit_may_forget(current,command.epoch)==1;
        if (allowed && !change_receipts(db,FORGET_RECEIPTS,space,command.epoch)) die("forget");
        exec("COMMIT");
        append("%s %llu",allowed ? "ok" : "busy",current);
    } else append("%llu %llu %llu %llu %s",a.code,a.epoch,a.pending,a.ms,a.ref);
}

__attribute__((section(".text.main_entry"),noreturn))
void sql_main(void) {
    for (seq=1;;seq++) {
        while (acquire_word(ABOVE_IN)!=seq) cadet_wait();
        memcpy(&command,(const void *)(ABOVE_IN+8),sizeof command);
        reply=(DeskReply){0};
        if (acquire_word(ABOVE_IN+8)==UINT64_MAX) {
            extern word block_reset(void);
            reply.status=block_reset() ? 0 : UINT64_MAX;
        } else process();
        publish();
    }
}
