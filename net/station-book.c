// Private EL0 SQLite connection. Only the Station issuer maps the other
// sides of these pages. No packets, SQL strings or host paths enter here.
#include <stddef.h>
#include "../sql/channel.h"
#include "stack.h"

static _Alignas(16) unsigned char heap[1536*1024];
static sqlite3 *db;
uint64_t epoch;
typedef uint64_t Word;
typedef struct { Word field[5]; } Account;
extern void station_grant(Account *,Word,Word,Word,Word *);

static int run(const char *sql) {
    return sqlite3_exec(db,sql,NULL,NULL,NULL)==SQLITE_OK;
}

static int open_book(void) {
    return sqlite3_config(SQLITE_CONFIG_HEAP,heap,(int)sizeof heap,64)==SQLITE_OK &&
           sqlite3_initialize()==SQLITE_OK &&
           sqlite3_open_v2("main.db",&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,"cadet")==SQLITE_OK &&
           run("PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;"
               "CREATE TABLE IF NOT EXISTS accounts(slot INTEGER PRIMARY KEY,"
               "funded INTEGER NOT NULL,spent INTEGER NOT NULL,lost INTEGER NOT NULL,"
               "held INTEGER NOT NULL,attempt INTEGER NOT NULL) STRICT;"
               "INSERT INTO accounts SELECT * FROM (VALUES(0,0,0,0,0,0),(1,0,0,0,0,0),"
               "(2,0,0,0,0,0),(3,0,0,0,0,0)) WHERE NOT EXISTS(SELECT 1 FROM accounts); COMMIT");
}

static int transact(Word seq) {
    Word op=acquire_word(ABOVE_IN+8), amount=acquire_word(ABOVE_IN+16);
    Word mask=acquire_word(ABOVE_IN+56);
    if ((seq==1 ? op!=1 : op!=2 && op!=3) || !mask || mask>15 || (op!=2 && mask!=15)) return 0;
    sqlite3_stmt *read=NULL,*write=NULL;
    Account rows[4];
    int ok=0;
    if (!run("BEGIN IMMEDIATE") ||
        sqlite3_prepare_v2(db,"SELECT * FROM accounts ORDER BY slot",-1,&read,NULL) ||
        sqlite3_prepare_v2(db,"UPDATE accounts SET funded=?1,spent=?2,lost=?3,held=?4,"
                            "attempt=?5 WHERE slot=?6",-1,&write,NULL)) goto done;
    for (int i=0;i<4;i++) {
        if (sqlite3_step(read)!=SQLITE_ROW || sqlite3_column_int64(read,0)!=i) goto done;
        for (int j=0;j<5;j++) rows[i].field[j]=sqlite3_column_int64(read,j+1);
    }
    if (sqlite3_step(read)!=SQLITE_DONE) goto done;
    for (int i=0;i<4;i++) if (mask&(1u<<i)) {
        Word accepted;
        station_grant(&rows[i],op,acquire_word(ABOVE_IN+24+8*i),amount,&accepted);
        if (!accepted || sqlite3_reset(write) || sqlite3_bind_int(write,6,i)) goto done;
        for (int j=0;j<5;j++)
            if (sqlite3_bind_int64(write,j+1,rows[i].field[j])) goto done;
        if (sqlite3_step(write)!=SQLITE_DONE || sqlite3_changes(db)!=1) goto done;
    }
    if (!run("COMMIT")) goto done;
    for (int i=0;i<4;i++) for (int j=0;j<5;j++)
        release_word(ABOVE_OUT+16+8*(5*i+j),rows[i].field[j]);
    ok=1;
done:
    sqlite3_finalize(read);
    sqlite3_finalize(write);
    if (!ok) run("ROLLBACK");
    return ok;
}

__attribute__((section(".text.main_entry"),noreturn))
void sql_main(void) {
    int ok=open_book();
    for (Word seq=1;;seq++) {
        while (acquire_word(ABOVE_IN)!=seq) cadet_wait();
        ok=ok && transact(seq);
        release_word(ABOVE_OUT+8,ok);
        release_word(ABOVE_OUT,seq);
        if (!ok) for (;;) cadet_wait();
    }
}
