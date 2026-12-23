// Private SQLite instance on the machine's block lane. No SQL string,
// account balance or settlement amount ever comes from the query engine.
#include "channel.h"
#include "book.h"
#include <string.h>

static uint64_t live[2];   // Only this boot can settle its two open holds.
static int installed;

static int execute(sqlite3 *db,const char *sql) {
    return sqlite3_exec(db,sql,NULL,NULL,NULL)==SQLITE_OK;
}

static int install(sqlite3 *db) {
    return execute(db,
        "BEGIN IMMEDIATE;"
        "CREATE TABLE IF NOT EXISTS deposits("
        " payer TEXT,ref TEXT,ns INTEGER NOT NULL,PRIMARY KEY(payer,ref));"
        "CREATE TABLE IF NOT EXISTS grants("
        " id INTEGER PRIMARY KEY,payer TEXT,ref TEXT,actor INTEGER,ns INTEGER,"
        " ticks INTEGER,hz INTEGER,charge INTEGER CHECK(charge BETWEEN 0 AND ns),"
        " UNIQUE(payer,ref));COMMIT");
}

// Bind numbers separately from names. All SQL is fixed at build time.
static int run(sqlite3 *db,const char *sql,const BookRequest *q,uint64_t a,uint64_t b,
               uint64_t *row,int columns) {
    sqlite3_stmt *s=NULL;
    if (sqlite3_prepare_v2(db,sql,-1,&s,NULL)) return 0;
    int ok=!sqlite3_bind_int64(s,1,a) && !sqlite3_bind_int64(s,2,b);
    if (ok && q) {
        ok=!sqlite3_bind_text(s,3,q->command.sponsor,-1,SQLITE_STATIC) &&
           !sqlite3_bind_text(s,4,q->command.ref,-1,SQLITE_STATIC);
        if (ok && sqlite3_bind_parameter_count(s)==6)
            ok=!sqlite3_bind_int64(s,5,q->hz) && !sqlite3_bind_int64(s,6,q->command.slot);
    }
    if (ok && columns) {
        ok=sqlite3_step(s)==SQLITE_ROW;
        if (ok) for (int i=0;i<columns;i++) row[i]=sqlite3_column_int64(s,i);
    }
    if (ok) ok=sqlite3_step(s)==SQLITE_DONE;
    return sqlite3_finalize(s)==SQLITE_OK && ok;
}

static int balance(sqlite3 *db,const BookRequest *q,BookReply *r) {
    uint64_t amounts[3];
    if (!run(db,"SELECT (SELECT coalesce(sum(ns),0) FROM deposits WHERE payer=?3),"
                "coalesce(sum(CASE WHEN charge IS NULL THEN ns END),0),"
                "coalesce(sum(charge),0) FROM grants WHERE payer=?3 AND ?4 IS NOT NULL",
             q,0,0,amounts,3)) return 0;
    r->funded=amounts[0];
    r->held=amounts[1];
    r->spent=amounts[2];
    if (r->held>r->funded || r->spent>r->funded-r->held) return 0;
    r->available=r->funded-r->held-r->spent;
    return 1;
}

static int transaction(sqlite3 *db,const BookRequest *q,BookReply *r,uint64_t active[2]) {
    const BookCommand *c=&q->command;
    for (unsigned i=0;i<2;i++) {
        int retired=c->slot==BOOK_CLOSE || (i==1 && q->retired);
        if (!active[i] || (!retired && q->left[i]!=UINT64_MAX)) continue;
        // Exhaustion is final. Early return requires a retirement receipt.
        uint64_t left=retired ? q->left[i] : 0;
        if (!run(db,"UPDATE grants SET charge=((ticks-?1)*1000000000+hz-1)/hz"
                    " WHERE id=?2 AND charge IS NULL AND ticks>=?1",
                 NULL,left,active[i],NULL,0) || sqlite3_changes(db)!=1) return 0;
        active[i]=0;
    }
    if (c->slot==BOOK_CLOSE) return 1;
    if (c->slot==BOOK_KILL || (q->retired && c->slot<2)) {
        r->status=B_RETIRED;
        return 1;
    }
    if (!c->sponsor[0] || c->sponsor[40] || c->ref[40]) return 0;
    if (c->slot==BOOK_BALANCE) return balance(db,q,r);
    if (!c->ref[0] || !c->ms || c->ms>1000000000UL) return 0;
    uint64_t ns=c->ms*1000000;
    if (c->slot==BOOK_DEPOSIT) {
        if (!run(db,"INSERT OR IGNORE INTO deposits VALUES(?3,?4,?1)",q,ns,0,NULL,0)) return 0;
        if (!sqlite3_changes(db)) {
            uint64_t prior;
            if (!run(db,"SELECT ns FROM deposits WHERE payer=?3 AND ref=?4",q,0,0,&prior,1))
                return 0;
            r->status=prior==ns ? B_DUPLICATE : B_CONFLICT;
        }
        return balance(db,q,r);
    }
    unsigned long i=c->slot;
    if (i>1 || c->ms>250 || !q->hz || q->hz>10000000000UL) return 0;
    uint64_t prior[3],ticks=q->hz*c->ms/1000;
    if (!ticks || ticks>0x7fffffff ||
        !run(db,"SELECT coalesce(max(id),0),actor,ns FROM grants WHERE payer=?3 AND ref=?4",
             q,0,0,prior,3)) return 0;
    if (prior[0]) {
        r->id=prior[0];
        r->status=prior[1]==i && prior[2]==ns ? B_DUPLICATE : B_CONFLICT;
    } else if (active[i] || q->left[i]!=UINT64_MAX) r->status=B_ACTIVE;
    else {
        if (!balance(db,q,r)) return 0;
        if (r->available<ns) r->status=B_UNFUNDED;
        else {
            if (!run(db,"INSERT INTO grants(payer,ref,actor,ns,ticks,hz)"
                        " VALUES(?3,?4,?6,?1,?2,?5)",q,ns,ticks,NULL,0)) return 0;
            active[i]=r->id=sqlite3_last_insert_rowid(db);
            r->status=B_FUNDED;
        }
    }
    return 1;
}

void book(sqlite3 *db,const BookRequest *q,BookReply *r) {
    uint64_t next[]={live[0],live[1]};
    if (!installed) installed=install(db);
    if (!installed || !execute(db,"BEGIN IMMEDIATE") || !transaction(db,q,r,next) ||
        !execute(db,"COMMIT")) {
        execute(db,"ROLLBACK");
        *r=(BookReply){.status=B_FAILED};
        return;
    }
    memcpy(live,next,sizeof live);
}
