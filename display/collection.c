// Private EL0 desktop collection. Only this actor opens the second
// block device. The wire has no paths, SQL, sector addresses or grants.
#include <string.h>
#include "../sql/channel.h"
#include "../net/stack.h"

typedef uint64_t word;
uint64_t epoch;
extern word collection_advance(word,word,word,word);
enum { LIST=1, READ_ITEM, ORIGIN, CREATE, APPEND, CHECKPOINT, OBJECT };
enum { OK, MISSING, STALE, INVALID, STORAGE };
enum { CHUNK=3968, LIMIT=65536 };
typedef struct {
    word op,seen,offset,total;
    char name[48];
    unsigned char bytes[CHUNK];
} Request;
typedef struct {
    word status,revision,count;
    unsigned char bytes[CHUNK];
} Reply;
_Static_assert(sizeof(Request)==4048 && sizeof(Reply)==3992,"collection protocol");
static _Alignas(16) unsigned char heap[1536*1024];
static sqlite3 *db;
static Request q,upload;
static Reply r;
static unsigned char staged[LIMIT];
static word used;

static int exec(const char *s) { return sqlite3_exec(db,s,NULL,NULL,NULL)==SQLITE_OK; }
#include "resolve.inc"
static int initialize(void) {
    return sqlite3_config(SQLITE_CONFIG_HEAP,heap,(int)sizeof heap,64)==SQLITE_OK &&
        sqlite3_initialize()==SQLITE_OK &&
        sqlite3_open_v2("main.db",&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,"cadet")==SQLITE_OK &&
        exec("PRAGMA synchronous=FULL; PRAGMA journal_mode=DELETE;"
             "CREATE TABLE IF NOT EXISTS items(name TEXT PRIMARY KEY,rev INTEGER NOT NULL,"
             "data BLOB NOT NULL,origin BLOB) WITHOUT ROWID;"
             "CREATE TABLE IF NOT EXISTS boot_trial(slot INTEGER PRIMARY KEY CHECK(slot=1),"
             "name TEXT NOT NULL,rev INTEGER NOT NULL,base INTEGER NOT NULL);");
}

// A private record in the desktop database, outside the hosted items
// protocol. The collection is its sole writer. SPARK owns the transitions.
extern void environment_apply(word *,const word *,word *);
static void environment(void) {
    sqlite3_stmt *s=NULL;
    word state[320]={0}, input[142], output[142];
    r.status=STORAGE;
    memcpy(input,&q.seen,sizeof input);
    if (input[141]!=1 || !exec("BEGIN IMMEDIATE")) return;
    if (!exec("CREATE TABLE IF NOT EXISTS repl(slot INTEGER PRIMARY KEY CHECK(slot=1),state BLOB NOT NULL)") ||
        sqlite3_prepare_v2(db,"SELECT state FROM repl WHERE slot=1",-1,&s,NULL)!=SQLITE_OK) goto done;
    int rc=sqlite3_step(s);
    if (rc==SQLITE_ROW) {
        const void *blob=sqlite3_column_blob(s,0);
        if (!blob || sqlite3_column_bytes(s,0)!=(int)sizeof state) goto done;
        memcpy(state,blob,sizeof state);
    } else if (rc!=SQLITE_DONE) goto done;
    sqlite3_finalize(s);
    s=NULL;
    word previous=state[0];
    environment_apply(state,input,output);
    if (state[0]!=previous) {
        if (sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO repl VALUES(1,?1)",-1,&s,NULL)!=SQLITE_OK ||
            sqlite3_bind_blob(s,1,state,sizeof state,SQLITE_STATIC)!=SQLITE_OK ||
            sqlite3_step(s)!=SQLITE_DONE) goto done;
        sqlite3_finalize(s);
        s=NULL;
    }
    if (exec("COMMIT")) {
        r.status=OK;
        r.count=sizeof output;
        memcpy(r.bytes,output,sizeof output);
        return;
    }
done:
    sqlite3_finalize(s);
    exec("ROLLBACK");
}

static int prepare(sqlite3_stmt **s,const char *sql) {
    return sqlite3_prepare_v2(db,sql,-1,s,NULL)==SQLITE_OK &&
           sqlite3_bind_text(*s,1,q.name,-1,SQLITE_STATIC)==SQLITE_OK;
}

static void read_item(void) {
    sqlite3_stmt *s=NULL;
    const char *sql=q.op==LIST ?
        "SELECT 0,substr(CAST(group_concat(name,char(10)) AS BLOB),?2,3968)"
        " FROM (SELECT name FROM items WHERE substr(name,1,1)!='.' ORDER BY name)" :
        q.op==ORIGIN ? "SELECT rev,substr(origin,?2,3968) FROM items WHERE name=?1" :
                       "SELECT rev,substr(data,?2,3968) FROM items WHERE name=?1";
    if (!prepare(&s,sql) || sqlite3_bind_int64(s,2,q.offset+1)!=SQLITE_OK) goto done;
    int rc=sqlite3_step(s);
    if (rc==SQLITE_DONE) r.status=MISSING;
    if (rc!=SQLITE_ROW) goto done;
    r.revision=sqlite3_column_int64(s,0);
    if (q.seen && q.seen!=r.revision) { r.status=STALE; goto done; }
    const void *p=sqlite3_column_blob(s,1);
    int n=sqlite3_column_bytes(s,1);
    if (n<0 || n>CHUNK || (!p && (n || sqlite3_errcode(db)==SQLITE_NOMEM))) goto done;
    if (n) memcpy(r.bytes,p,n);
    r.count=n;
    r.status=OK;
done:
    sqlite3_finalize(s);
}

// Publish only a complete upload. A fork's initial state and immutable
// origin are installed in the same INSERT, never in two separate writes.
static void commit(void) {
    sqlite3_stmt *s=NULL;
    word start=0,size=used;
    used=0;
    if (q.op==CREATE) {
        if (size<8) { r.status=INVALID; return; }
        memcpy(&size,staged,8);
        start=8;
        if (!size || size>q.total-start) { r.status=INVALID; return; }
    }
    if (!exec("BEGIN IMMEDIATE")) return;
    if (!prepare(&s,"SELECT rev,length(data) FROM items WHERE name=?1")) goto done;
    int rc=sqlite3_step(s);
    if (rc!=SQLITE_ROW && rc!=SQLITE_DONE) goto done;
    word rev=rc==SQLITE_ROW ? sqlite3_column_int64(s,0) : 0;
    word length=rc==SQLITE_ROW ? sqlite3_column_int64(s,1) : 0;
    sqlite3_finalize(s);
    s=NULL;
    word next=collection_advance(q.op,q.name[0]=='.',rev,q.seen);
    if (!next) { r.status=STALE; goto done; }
    if (q.op==APPEND && length>LIMIT-size) goto done;
    const char *sql=rev==0 ? "INSERT INTO items VALUES(?1,?2,?3,?4)" :
        q.op==APPEND ? "UPDATE items SET rev=?2,data=CAST(data||?3 AS BLOB) WHERE name=?1" :
                        "UPDATE items SET rev=?2,data=?3 WHERE name=?1";
    if (!prepare(&s,sql) || sqlite3_bind_int64(s,2,next)!=SQLITE_OK ||
        sqlite3_bind_blob(s,3,staged+start,size,SQLITE_STATIC)!=SQLITE_OK) goto done;
    if (q.op==CREATE && start+size<q.total &&
        sqlite3_bind_blob(s,4,staged+start+size,q.total-start-size,SQLITE_STATIC)!=SQLITE_OK) goto done;
    if (sqlite3_step(s)!=SQLITE_DONE || sqlite3_changes(db)!=1) goto done;
    sqlite3_finalize(s);
    s=NULL;
    if (exec("COMMIT")) { r.status=OK; r.revision=next; return; }
done:
    sqlite3_finalize(s);
    if (!sqlite3_get_autocommit(db)) exec("ROLLBACK");
}

#ifdef CADET_WAREHOUSE
#include "../warehouse/row.inc"
extern WidgetStep widget_warehouse;
#endif

static void process(word length) {
    r.status=INVALID;
#ifdef CADET_WAREHOUSE
    if (q.op==17 && length==120 && !q.seen && !q.offset && q.total==40 &&
        !q.name[32] && strspn(q.name,"0123456789abcdef")==32) {
        WidgetWord args[5];
        WidgetState state={0};
        memcpy(args,q.bytes,sizeof args);
        r.status=STORAGE;
        if (widgets(q.name,widget_warehouse,&state,args,&r.revision,NULL)) {
            r.count=sizeof state.field + (args[0]==4 ? sizeof state.items : 0);
            memcpy(r.bytes,&state,r.count);
            r.status=OK;
        }
        return;
    }
#endif
    if (length==80 && q.op>=14 && q.op<=16 && !q.name[47]) {
        trial_command();
        return;
    }
    if (q.op<LIST || q.op>OBJECT || !q.name[0] || q.name[47] ||
        q.offset>LIMIT || q.total>LIMIT) return;
    if (q.op<=ORIGIN) {
        if (length!=80 || q.total) return;
        r.status=STORAGE;
        read_item();
        return;
    }
    if (q.offset>=q.total) return;
    word n=q.total-q.offset;
    if (n>CHUNK) n=CHUNK;
    if (length!=80+n) return;
    if (!q.offset) { upload=q; used=0; }
    if (used!=q.offset || q.op!=upload.op || q.seen!=upload.seen ||
        q.total!=upload.total || strcmp(q.name,upload.name)) return;
    memcpy(staged+used,q.bytes,n);
    used+=n;
    if (used==q.total) { r.status=STORAGE; commit(); }
    else r.status=OK;
}

__attribute__((section(".text.main_entry"),noreturn))
void sql_main(void) {
    for (word seq=1;;seq++) {
        while (acquire_word(ABOVE_IN)!=seq) cadet_wait();
        r=(Reply){0};
        if (seq==1) r.status=initialize() ? OK : UINT64_MAX;
        else if (acquire_word(ABOVE_IN+4088)==0 && acquire_word(ABOVE_IN+8)==UINT64_MAX) {
            extern word block_reset(void);
            r.status=block_reset() ? OK : UINT64_MAX;
        } else {
            memcpy(&q,(const void *)(ABOVE_IN+8),sizeof q);
            word length=acquire_word(ABOVE_IN+4088);
            // Only the issuer can set zero. The console must supply 80..4048.
            if (!length && q.op==17) environment();
            else if (!length) private_load();
            else process(length);
        }
        memcpy((void *)(ABOVE_OUT+8),&r,sizeof r);
        release_word(ABOVE_OUT,seq);
    }
}
