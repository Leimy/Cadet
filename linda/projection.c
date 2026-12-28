// Private EL0 child Space. Same Cadet VFS, identity and tip schema as a
// Station. One append-only branch per disk. The policy has no SQL interface.
#include <string.h>
#include "../sql/channel.h"
typedef uint64_t Word;
uint64_t epoch;
static _Alignas(16) unsigned char heap[1536*1024];
static sqlite3 *db;
static sqlite3_stmt *put,*get;
static const Word *const request=(const Word *)0x400b3000;
static Word *const reply=(Word *)0x400b2000;
static Word head,sealed,width;
static int run(const char *sql) { return sqlite3_exec(db,sql,0,0,0)==SQLITE_OK; }
static int prepare(const char *sql,sqlite3_stmt **s) {
    return sqlite3_prepare_v2(db,sql,-1,s,0)==SQLITE_OK;
}
static int insert(const char *key,const char *op,const char *value) {
    return !sqlite3_reset(put) && !sqlite3_bind_text(put,1,key,-1,SQLITE_TRANSIENT)
        && !sqlite3_bind_int64(put,2,++head) && !sqlite3_bind_text(put,3,op,-1,SQLITE_TRANSIENT)
        && !sqlite3_bind_text(put,4,value,-1,SQLITE_TRANSIENT) && sqlite3_step(put)==SQLITE_DONE;
}
static int open_child(void) {
    char child[33]={0},parent[34]="s",op[64];
    memcpy(child,request+6,32);
    memcpy(parent+1,request+10,32);
    Word cut=request[3],resume=request[5];
    width=request[4];
    const char *hex="0123456789abcdef";
    if ((width!=8 && width!=32) || strspn(child,hex)!=32 || strspn(parent+1,hex)!=32 ||
        !strcmp(child,parent+1) || (!resume && (cut<241 || cut>281))) return 0;
    if (sqlite3_config(SQLITE_CONFIG_HEAP,heap,(int)sizeof heap,64) || sqlite3_initialize() ||
        sqlite3_open_v2("main.db",&db,SQLITE_OPEN_READWRITE|(resume?0:SQLITE_OPEN_CREATE),"cadet") ||
        !run("PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL; PRAGMA cache_size=-420;")) return 0;
    if (!resume && !run("BEGIN IMMEDIATE; PRAGMA application_id=0x43445031; CREATE TABLE identity(id TEXT PRIMARY KEY);"
        "CREATE TABLE tip(key TEXT PRIMARY KEY,rev INTEGER UNIQUE NOT NULL,operation TEXT NOT NULL,value TEXT)")) return 0;
    if (!prepare("INSERT INTO tip VALUES(?1,?2,?3,?4)",&put) ||
        !prepare("SELECT key,operation,value FROM tip WHERE rev=?1",&get)) return 0;
    sqlite3_stmt *s=NULL;
    if (!resume) {
        sqlite3_snprintf(sizeof op,op,"project-%s-%llu",width==8?"local":"peer",(unsigned long long)cut);
        if (!prepare("INSERT INTO identity VALUES(?1)",&s) || sqlite3_bind_text(s,1,child,-1,SQLITE_STATIC)
            || sqlite3_step(s)!=SQLITE_DONE || sqlite3_finalize(s) || !insert("parent",op,parent)
            || !run("COMMIT")) return 0;
    }
    if (!prepare("SELECT id,operation,value,(SELECT count(*) FROM tip),(SELECT max(rev) FROM tip)"
                 " FROM identity,tip WHERE key='parent' AND rev=1",&s) || sqlite3_step(s)!=SQLITE_ROW ||
        sqlite3_column_bytes(s,0)!=32 || memcmp(sqlite3_column_text(s,0),child,32) ||
        sqlite3_column_bytes(s,2)!=33 || memcmp(sqlite3_column_text(s,2),parent,33)) return 0;
    const char *label=(const char *)sqlite3_column_text(s,1);
    const char *pool=width==8?"project-local-":"project-peer-";
    if (!label || strncmp(label,pool,strlen(pool))) return 0;
    head=sealed=sqlite3_column_int64(s,3);
    if (head<1 || head>241 || sealed!=(Word)sqlite3_column_int64(s,4) || sqlite3_finalize(s)) return 0;
    reply[2]=sealed-1;
    return 1;
}
static int append(void) {
    Word tile=request[3],lane=request[4],base=request[5],n=request[6];
    if (head>=241 || tile>=240 || !lane || lane>width || !base || base>1000 || !n || n>1280) return 0;
    if (head==sealed && !run("BEGIN IMMEDIATE")) return 0;
    char key[24],op[48],value[1282]="s";
    sqlite3_snprintf(sizeof key,key,"tuple-%d",(int)tile+1);
    sqlite3_snprintf(sizeof op,op,"tile-%d-%d",(int)base,(int)lane);
    memcpy(value+1,request+7,n);
    return insert(key,op,value);
}
static unsigned field(const char **p) {
    unsigned v=0;
    while (**p>='0' && **p<='9' && v<=1000) v=10*v+*(*p)++-'0';
    return v;
}
static int fetch(void) {
    Word position=request[3];
    if (!position || position>=sealed || sqlite3_reset(get) || sqlite3_bind_int64(get,1,position+1) ||
        sqlite3_step(get)!=SQLITE_ROW) return 0;
    const char *key=(const char *)sqlite3_column_text(get,0),*op=(const char *)sqlite3_column_text(get,1);
    int n=sqlite3_column_bytes(get,2)-1;
    const char *data=(const char *)sqlite3_column_text(get,2);
    if (!key || !op || !data || strncmp(key,"tuple-",6) || strncmp(op,"tile-",5) ||
        n<1 || n>1280 || data[0]!='s') return 0;
    key+=6; op+=5;
    unsigned k=field(&key),base=field(&op);
    if (*key || *op++!='-' || !k || k>240 || !base || base>1000) return 0;
    unsigned lane=field(&op);
    if (*op || !lane || lane>width) return 0;
    reply[2]=k-1; reply[3]=lane; reply[4]=base; reply[5]=n;
    memcpy(reply+6,data+1,n);
    return sqlite3_reset(get)==SQLITE_OK;
}
__attribute__((section(".text.main_entry"),noreturn))
void sql_main(void) {
    Word previous=0;
    for (;;) {
        Word seq=acquire_word((Word)request);
        if (seq==previous) { cadet_wait(); continue; }
        Word op=request[2];
        int ok=0;
        if (request[1]==12 && op==1 && !db) ok=open_child();
        else if (db && op==2) ok=append();
        else if (db && op==3 && head>sealed && run("COMMIT")) {
            sealed=head; reply[2]=sealed-1; ok=1;
        } else if (db && op==4) ok=fetch();
        if (!ok) cadet_reply(90+op);
        previous=seq;
        release_word((Word)(reply+1),seq);
        cadet_wait();
    }
}
