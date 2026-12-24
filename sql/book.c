// Private SQLite instance on the machine's block lane. No SQL string,
// account balance or settlement amount ever comes from the query engine.
#include "channel.h"
#include "book.h"
#include <string.h>
#include "../storage/receipts.inc"

static uint64_t live[2];   // Only this boot can settle its two open holds.
static int installed;

static int execute(sqlite3 *db,const char *sql) {
    return sqlite3_exec(db,sql,NULL,NULL,NULL)==SQLITE_OK;
}

static int install(sqlite3 *db) {
    return execute(db,
        "BEGIN IMMEDIATE;"
        RECEIPT_SCHEMA
        "CREATE TABLE IF NOT EXISTS deposits("
        " payer TEXT,ref TEXT,ns INTEGER NOT NULL,PRIMARY KEY(payer,ref));"
        "CREATE TABLE IF NOT EXISTS grants("
        " id INTEGER PRIMARY KEY,payer TEXT,ref TEXT,actor INTEGER,ns INTEGER,"
        " ticks INTEGER,hz INTEGER,charge INTEGER CHECK(charge BETWEEN 0 AND ns),"
        " UNIQUE(payer,ref));"
        "CREATE TABLE IF NOT EXISTS loans("
        " grant_id INTEGER PRIMARY KEY REFERENCES grants(id),"
        " peer TEXT NOT NULL,worker TEXT NOT NULL,ticket TEXT NOT NULL UNIQUE,"
        " spent INTEGER);"
        "CREATE TABLE IF NOT EXISTS deliveries("
        " grant_id INTEGER PRIMARY KEY REFERENCES grants(id),ticket TEXT UNIQUE,"
        " pending INTEGER NOT NULL CHECK(pending IN (0,1)));"
        "CREATE TABLE IF NOT EXISTS epochs("
        " payer TEXT PRIMARY KEY,epoch INTEGER NOT NULL CHECK(epoch>0));COMMIT");
}

// Bind numbers separately from names. All SQL is fixed at build time.
static int run(sqlite3 *db,const char *sql,const BookRequest *q,uint64_t a,uint64_t b,
               uint64_t *row,int columns) {
    sqlite3_stmt *s=NULL;
    if (sqlite3_prepare_v2(db,sql,-1,&s,NULL)) return 0;
    int ok=!sqlite3_bind_int64(s,1,a) && !sqlite3_bind_int64(s,2,b);
    if (ok && q) {
        int n=sqlite3_bind_parameter_count(s);
        ok=!sqlite3_bind_text(s,3,q->command.sponsor,-1,SQLITE_STATIC);
        if (ok && n>=4) ok=!sqlite3_bind_text(s,4,q->command.ref,-1,SQLITE_STATIC);
        if (ok && n>=5) ok=!sqlite3_bind_int64(s,5,q->hz);
        if (ok && n>=6) ok=!sqlite3_bind_int64(s,6,q->grant.target);
        if (ok && n>=7) ok=!sqlite3_bind_text(s,7,q->grant.ticket,-1,SQLITE_STATIC);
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

// A remote grant participates in the ordinary available/held/spent
// calculation. It never enters either boot-local active[] slot. Only the
// original owner bridge can submit a receipt on the private book lane.
static int loan(sqlite3 *db,const BookRequest *q,BookReply *r) {
    const BookCommand *c=&q->command;
    const Loan *in=&q->loan;
    Loan *out=&r->loan;
    if (!c->ref[0]) return 0;
    if (c->slot!=BOOK_LOOKUP &&
        (!c->ms || c->ms>250 || !in->peer[0] || in->peer[40] ||
         !in->actor[0] || in->actor[40] || !in->ticket[0] || in->ticket[40])) return 0;
    sqlite3_stmt *s=NULL;
    if (sqlite3_prepare_v2(db,
        "SELECT g.id,g.ns,g.charge,g.ticks,g.hz,l.peer,l.worker,l.ticket,l.spent"
        " FROM grants g LEFT JOIN loans l ON l.grant_id=g.id"
        " WHERE g.payer=?1 AND g.ref=?2",-1,&s,NULL)) return 0;
    int ok=!sqlite3_bind_text(s,1,c->sponsor,-1,SQLITE_STATIC) &&
           !sqlite3_bind_text(s,2,c->ref,-1,SQLITE_STATIC);
    int step=ok ? sqlite3_step(s) : SQLITE_ERROR;
    int closed=0;
    if (step==SQLITE_ROW && sqlite3_column_type(s,5)!=SQLITE_NULL) {
        r->id=sqlite3_column_int64(s,0);
        out->ms=sqlite3_column_int64(s,1)/1000000;
        closed=sqlite3_column_type(s,2)!=SQLITE_NULL;
        out->charge=sqlite3_column_int64(s,2);
        out->hz=sqlite3_column_int64(s,4);
        out->spent=sqlite3_column_int64(s,8);
        out->returned=sqlite3_column_int64(s,3)-out->spent;
        char *fields[]={out->peer,out->actor,out->ticket};
        for (int i=0;i<3;i++) {
            int n=sqlite3_column_bytes(s,5+i);
            if (n<=0 || n>40) { ok=0; break; }
            memcpy(fields[i],sqlite3_column_text(s,5+i),n);
            fields[i][n]=0;
        }
    }
    if (sqlite3_finalize(s) || !ok || (step!=SQLITE_DONE && step!=SQLITE_ROW)) return 0;
    r->status=B_CONFLICT;
    if (step==SQLITE_ROW && !r->id) return 1; // local grant with the same reference
    if (!r->id) {
        if (c->slot!=BOOK_LEND) { r->status=B_MISSING; return 1; }
        if (!balance(db,q,r)) return 0;
        uint64_t ns=c->ms*1000000;
        if (ns>r->available) { r->status=B_UNFUNDED; return 1; }
        if (!run(db,"INSERT INTO grants(payer,ref,actor,ns,ticks,hz) VALUES(?3,?4,2,?1,0,0)",
                 q,ns,0,NULL,0)) return 0;
        r->id=sqlite3_last_insert_rowid(db);
        if (sqlite3_prepare_v2(db,"INSERT INTO loans VALUES(?1,?2,?3,?4,NULL)",-1,&s,NULL)) return 0;
        ok=!sqlite3_bind_int64(s,1,r->id) &&
           !sqlite3_bind_text(s,2,in->peer,-1,SQLITE_STATIC) &&
           !sqlite3_bind_text(s,3,in->actor,-1,SQLITE_STATIC) &&
           !sqlite3_bind_text(s,4,in->ticket,-1,SQLITE_STATIC) && sqlite3_step(s)==SQLITE_DONE;
        if (sqlite3_finalize(s) || !ok) return 0;
        *out=*in;
        out->ms=c->ms;
        out->spent=out->returned=out->hz=out->charge=0;
        r->status=B_RESERVED;
        return 1;
    }
    if (c->slot==BOOK_LOOKUP) {
        r->status=closed ? B_SETTLED : B_RESERVED;
        return 1;
    }
    if (out->ms!=c->ms || strcmp(in->peer,out->peer) || strcmp(in->actor,out->actor)) return 1;
    if (c->slot==BOOK_LEND) {
        r->status=closed ? B_SETTLED : B_DUPLICATE; // return the original ticket
        return 1;
    }
    if (strcmp(in->ticket,out->ticket) || !in->hz || in->hz>10000000000UL) return 1;
    uint64_t ticks=c->ms*in->hz/1000;
    if (!ticks || in->spent>ticks || in->returned!=ticks-in->spent) return 1;
    if (closed) {
        if (in->spent==out->spent && in->hz==out->hz) r->status=B_DUPLICATE;
        return 1;
    }
    out->spent=in->spent;
    out->returned=in->returned;
    out->hz=in->hz;
    out->charge=(in->spent*1000000000+in->hz-1)/in->hz;
    if (!run(db,"UPDATE loans SET spent=?2 WHERE grant_id=?1 AND spent IS NULL",
             NULL,r->id,in->spent,NULL,0) || sqlite3_changes(db)!=1) return 0;
    if (sqlite3_prepare_v2(db,"UPDATE grants SET charge=?1,ticks=?2,hz=?3"
                              " WHERE id=?4 AND charge IS NULL",-1,&s,NULL)) return 0;
    ok=!sqlite3_bind_int64(s,1,out->charge) && !sqlite3_bind_int64(s,2,ticks) &&
       !sqlite3_bind_int64(s,3,out->hz) && !sqlite3_bind_int64(s,4,r->id) &&
       sqlite3_step(s)==SQLITE_DONE && sqlite3_changes(db)==1;
    if (sqlite3_finalize(s) || !ok) return 0;
    r->status=B_SETTLED;
    return 1;
}

// Private owner operation. Return no balances, grant references or tickets.
// The console holds the exclusive session during this ordered scan.
static int accounts(sqlite3 *db,const char *cursor,AccountPage *out) {
    sqlite3_stmt *s=NULL;
    if (cursor[40] || sqlite3_prepare_v2(db,
        "SELECT DISTINCT payer FROM deposits WHERE payer>?1 ORDER BY payer LIMIT 4",
        -1,&s,NULL)) return 0;
    int ok=sqlite3_bind_text(s,1,cursor,-1,SQLITE_STATIC)==SQLITE_OK;
    while (ok) {
        int step=sqlite3_step(s);
        if (step==SQLITE_DONE) break;
        if (step!=SQLITE_ROW || out->count>=4) { ok=0; break; }
        int n=sqlite3_column_bytes(s,0);
        if (n<1 || n>40) { ok=0; break; }
        memcpy(out->name[out->count++],sqlite3_column_text(s,0),n);
    }
    return !sqlite3_finalize(s) && ok;
}

#include "affine.inc"

static int credit(sqlite3 *db,const BookRequest *q,BookReply *r) {
    const BookCommand *c=&q->command;
    // Old wire requests have no epoch field. Never stamp one on arrival.
    uint64_t seen=c->slot==BOOK_DEPOSIT ? 1 : q->grant.epoch;
    if (!c->sponsor[0] || c->sponsor[40] || !c->ref[0] || c->ref[40] ||
        !c->ms || c->ms>1000000000UL || !seen || seen>INT64_MAX || !current_epoch(db,q,r)) return 0;
    uint64_t ns=c->ms*1000000,amounts[2];
    if (c->slot==BOOK_RECEIPT) {
        if (!run(db,"SELECT coalesce(max(ns),0) FROM deposits WHERE payer=?3 AND ref=?4",
                 q,0,0,amounts,1)) return 0;
    } else {
        if (!run(db,"SELECT coalesce(max(CASE WHEN ref=?4 THEN ns END),0),"
                    "coalesce(sum(ns),0) FROM deposits WHERE payer=?3",q,0,0,amounts,2)) return 0;
        unsigned decision=grant_status(deposit_decide(r->grant.epoch,seen,amounts[0],ns,amounts[1]));
        if (decision==B_FAILED) return 0;
        if (decision==B_FUNDED) {
            if (!run(db,"INSERT INTO deposits VALUES(?3,?4,?1)",q,ns,0,NULL,0)) return 0;
            amounts[0]=ns;
        } else r->status=decision;
    }
    const char *result=deposit_result(db,c->sponsor,c->ref,r->grant.epoch,seen,amounts[0],ns);
    if (!result) return 0;
    memcpy(r->grant.outcome,result,strlen(result)+1);
    return c->slot==BOOK_RECEIPT || balance(db,q,r);
}

static int transaction(sqlite3 *db,const BookRequest *q,BookReply *r,uint64_t active[2]) {
    const BookCommand *c=&q->command;
    if (c->slot==BOOK_ACCOUNTS) return accounts(db,c->ref,&r->accounts);
    // Receipt inspection and retirement never settle or dispatch a grant.
    if (c->slot==BOOK_RECEIPT) return credit(db,q,r);
    if (c->slot==BOOK_FORGET) {
        if (!c->sponsor[0] || c->sponsor[40] || !current_epoch(db,q,r)) return 0;
        if (deposit_may_forget(r->grant.epoch,q->grant.epoch)!=1) {
            r->status=B_BUSY;
            return 1;
        }
        return change_receipts(db,FORGET_RECEIPTS,c->sponsor,q->grant.epoch);
    }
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
    if (c->slot==BOOK_KILL) {
        r->status=B_RETIRED;
        return 1;
    }
    if (!c->sponsor[0] || c->sponsor[40] || c->ref[40]) return 0;
    if (c->slot==BOOK_BALANCE || c->slot==BOOK_SNAPSHOT)
        return current_epoch(db,q,r) && balance(db,q,r);
    if (loan_command(c->slot)) return loan(db,q,r);
    if (c->slot==BOOK_DEPOSIT || c->slot==BOOK_CREDIT) return credit(db,q,r);
    if (c->slot<2 || grant_command(c->slot)) return local_grant(db,q,r,active);
    return 0;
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
