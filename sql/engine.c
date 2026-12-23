// Resident EL0 SQLite actor. The console sends SQL, never page operations.
#include <string.h>
#include "channel.h"
#include "book.h"
void book(sqlite3 *,const BookRequest *,BookReply *);

typedef union {
    uint64_t w[142];
    BookRequest account;
    BookReply receipt;
    struct {
        uint64_t code,size,autocommit,changes;
        Stats stats;
        uint64_t reserved[3];
        char text[1025];
    };
} Message;
_Static_assert(sizeof(Message)==1136,"console wire layout");
static _Alignas(16) unsigned char heap[1536*1024];
static sqlite3 *db;
uint64_t epoch;

static int append(Message *r,const char *s) {
    size_t n=strlen(s);
    if (n>1024-r->size) return 1;
    memcpy(r->text+r->size,s,n);
    r->size+=n;
    return 0;
}
static int row(void *ctx,int n,char **values,char **names) {
    (void)names;
    Message *r=ctx;
    for (int i=0;i<n;i++)
        if ((i && append(r,"\t")) || append(r,values[i] ? values[i] : "NULL")) return 1;
    return append(r,"\n");
}
static int authorize(void *ctx,int op,const char *a,const char *b,const char *schema,const char *src) {
    (void)ctx; (void)schema; (void)src;
    if (op==SQLITE_ATTACH || op==SQLITE_DETACH) return SQLITE_DENY;
    if (op!=SQLITE_PRAGMA) return SQLITE_OK;
    static const char *const inspect[]={"journal_mode","synchronous","page_count","page_size",
        "integrity_check","quick_check","compile_options","database_list","freelist_count"};
    for (unsigned i=0;i<sizeof inspect/sizeof *inspect;i++)
        if (!b && !sqlite3_stricmp(a,inspect[i])) return SQLITE_OK;
    return !sqlite3_stricmp(a,"table_info") ? SQLITE_OK : SQLITE_DENY;
}
static int connect(void) {
    int rc=sqlite3_config(SQLITE_CONFIG_HEAP,heap,(int)sizeof heap,64);
    if (!rc) rc=sqlite3_initialize();
    if (!rc) rc=sqlite3_open_v2("main.db",&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,"cadet");
    if (!rc) rc=sqlite3_exec(db,"PRAGMA synchronous=FULL; PRAGMA journal_mode=DELETE;",
                             NULL,NULL,NULL);
    if (!rc) rc=sqlite3_set_authorizer(db,authorize,NULL);
    return rc;
}

static void execute_query(Message *input,Message *output,int rc) {
    Message q=*input,r={0};
    if (!rc) {
        if (q.code==2) rc=sqlite3_db_cacheflush(db);
        else if (q.code==1 && q.size<=1024) {
            q.text[q.size]=0;
            rc=sqlite3_exec(db,q.text,row,&r,NULL);
        } else rc=SQLITE_MISUSE;
        r.autocommit=sqlite3_get_autocommit(db);
        r.changes=sqlite3_total_changes(db);
    }
    if (rc) {
        r.size=0;
        const char *why=rc==SQLITE_ABORT ? "reply exceeds 1024 bytes" :
            db ? sqlite3_errmsg(db) : sqlite3_errstr(rc);
        if (append(&r,why)) append(&r,sqlite3_errstr(rc));
    }
    r.code=rc;
    r.stats=io;
    *output=r;
}

__attribute__((section(".text.main_entry"),noreturn))
void sql_main(const Startup *start) {
    const int accounting=start->ticket==3;
    uint64_t ticket=0;
    int initialized=0,ready=0;
    for (;;) {
        uint64_t next=acquire_word(IN);
        if (next==ticket) { cadet_wait(); continue; }
        ticket=next;
        Message q,r={0};
        for (unsigned i=0;i<142;i++) q.w[i]=acquire_word(IN+8+i*8);
        epoch=accounting ? 0 : q.w[2];
        if (!initialized) { ready=connect(); initialized=1; }
        if (accounting) {
            if (ready) r.receipt.status=B_FAILED;
            else book(db,&q.account,&r.receipt);
        } else {
            execute_query(&q,&r,ready);
        }
        for (unsigned i=0;i<142;i++) release_word(OUT+8+i*8,r.w[i]);
        release_word(OUT,ticket);
        cadet_signal(0);
    }
}
