// The SQLite writer serializes short ledger transitions. No transaction
// spans guest execution. Credit is in nanoseconds across differing guest clocks.
#include "receipts.inc"
static void ledger_schema(void) {
    exec(RECEIPT_SCHEMA
#ifndef DESKTOP_BOOK
         "CREATE TABLE IF NOT EXISTS native_jobs("
         " space TEXT NOT NULL,revision INTEGER NOT NULL,ref TEXT NOT NULL,"
         " operation TEXT NOT NULL UNIQUE,PRIMARY KEY(space,revision),UNIQUE(space,ref),"
         " FOREIGN KEY(space,revision) REFERENCES programs(space,revision)) WITHOUT ROWID;"
         "CREATE TABLE IF NOT EXISTS endpoints("
         " actor TEXT PRIMARY KEY,peer TEXT NOT NULL UNIQUE);"
         "CREATE TABLE IF NOT EXISTS escrow("
         " space TEXT PRIMARY KEY,actor TEXT NOT NULL,peer TEXT NOT NULL,"
         " payer TEXT NOT NULL,ref TEXT NOT NULL,ms INTEGER NOT NULL);"
#endif
         "CREATE TABLE IF NOT EXISTS funding("
         " sponsor TEXT NOT NULL,ref TEXT NOT NULL,ns INTEGER NOT NULL CHECK(ns>0),"
         " PRIMARY KEY(sponsor,ref)) WITHOUT ROWID;"
         "CREATE TABLE IF NOT EXISTS attempts("
         " id INTEGER PRIMARY KEY,space TEXT NOT NULL,revision INTEGER NOT NULL,"
         " sponsor TEXT NOT NULL,grant_ns INTEGER NOT NULL,hz INTEGER NOT NULL,"
         " state TEXT NOT NULL CHECK(state IN ('held','ready','published','stale',"
         " 'fault','exhausted','forfeited')),charge_ns INTEGER,spent INTEGER,"
         " returned INTEGER,total INTEGER,reads INTEGER,"
         " CHECK(charge_ns BETWEEN 0 AND grant_ns),"
         " CHECK((state='held')=(charge_ns IS NULL)),"
         " FOREIGN KEY(space,revision) REFERENCES programs(space,revision));"
         "CREATE UNIQUE INDEX IF NOT EXISTS one_remote_attempt ON attempts(sponsor)"
         " WHERE substr(sponsor,1,1)='~';"
         "CREATE UNIQUE INDEX IF NOT EXISTS in_flight ON attempts(space,revision)"
         " WHERE state IN ('held','ready','published');"
         "CREATE TABLE IF NOT EXISTS network_grants("
         " attempt INTEGER PRIMARY KEY REFERENCES attempts(id),boot INTEGER NOT NULL,"
         " actor TEXT NOT NULL,ref TEXT NOT NULL);"
         "CREATE TABLE IF NOT EXISTS display_caps("
         " attempt INTEGER PRIMARY KEY REFERENCES attempts(id),ticket TEXT NOT NULL UNIQUE);"
         "CREATE TABLE IF NOT EXISTS display_epochs("
         " sponsor TEXT PRIMARY KEY,epoch INTEGER NOT NULL CHECK(epoch>0));"
#ifndef DESKTOP_BOOK
         "CREATE TABLE IF NOT EXISTS native_boots(boot INTEGER PRIMARY KEY,cpus INTEGER NOT NULL);"
         "CREATE TABLE IF NOT EXISTS native_runs("
         " attempt INTEGER PRIMARY KEY REFERENCES attempts(id),boot INTEGER NOT NULL,"
         " cpu INTEGER NOT NULL,asid INTEGER NOT NULL,started INTEGER NOT NULL,finished INTEGER NOT NULL);"
         "CREATE TABLE IF NOT EXISTS native_slices("
         " attempt INTEGER REFERENCES native_runs(attempt),seq INTEGER,cpu INTEGER NOT NULL,"
         " started INTEGER NOT NULL,finished INTEGER NOT NULL,PRIMARY KEY(attempt,seq)) WITHOUT ROWID;"
         "CREATE TABLE IF NOT EXISTS native_claims("
         " attempt INTEGER,seq INTEGER,source INTEGER NOT NULL,generation INTEGER NOT NULL,"
         " queued_at INTEGER NOT NULL,miss_mask INTEGER NOT NULL,UNIQUE(attempt,generation),"
         " PRIMARY KEY(attempt,seq),FOREIGN KEY(attempt,seq) REFERENCES native_slices(attempt,seq)) WITHOUT ROWID;"
         "CREATE TABLE IF NOT EXISTS native_fences("
         " attempt INTEGER PRIMARY KEY,seq INTEGER NOT NULL,generation INTEGER NOT NULL,"
         " cpu INTEGER NOT NULL,started INTEGER NOT NULL,fenced INTEGER NOT NULL,"
         " credit INTEGER NOT NULL,miss_mask INTEGER NOT NULL,retired INTEGER NOT NULL,"
         " FOREIGN KEY(attempt,seq) REFERENCES native_slices(attempt,seq));"
         "CREATE TABLE IF NOT EXISTS policy_runs("
         " attempt INTEGER PRIMARY KEY REFERENCES attempts(id),status TEXT,calls INTEGER,"
         " boot INTEGER,activated INTEGER,live INTEGER,previous INTEGER);"
         "CREATE TABLE IF NOT EXISTS policy_stops("
         " attempt INTEGER PRIMARY KEY REFERENCES attempts(id),failed_at INTEGER NOT NULL,"
         " successor INTEGER UNIQUE REFERENCES attempts(id),last_ticks INTEGER NOT NULL);"
         "CREATE TABLE IF NOT EXISTS slice_policies("
         " attempt INTEGER,seq INTEGER,policy INTEGER NOT NULL REFERENCES attempts(id),"
         " PRIMARY KEY(attempt,seq),FOREIGN KEY(attempt,seq) REFERENCES native_slices(attempt,seq)) WITHOUT ROWID;"
         "CREATE TABLE IF NOT EXISTS policy_decisions("
         " attempt INTEGER,seq INTEGER,started INTEGER NOT NULL,finished INTEGER NOT NULL,"
         " PRIMARY KEY(attempt,seq),FOREIGN KEY(attempt,seq) REFERENCES slice_policies(attempt,seq)) WITHOUT ROWID;"
         "CREATE TABLE IF NOT EXISTS policy_stop_samples("
         " attempt INTEGER PRIMARY KEY REFERENCES policy_stops(attempt),started INTEGER NOT NULL);"
#endif
         "CREATE INDEX IF NOT EXISTS by_sponsor ON attempts(sponsor);"
         "CREATE VIEW IF NOT EXISTS balances AS "
         " SELECT sponsor,funded_ns,coalesce(held,0) held_ns,coalesce(charged,0) spent_ns,"
         " coalesce(lost,0) forfeited_ns,"
         " funded_ns-coalesce(held,0)-coalesce(charged,0)-coalesce(lost,0) available_ns FROM ("
         " SELECT sponsor,sum(ns) AS funded_ns FROM funding GROUP BY sponsor)"
         " LEFT JOIN (SELECT sponsor,sum(CASE WHEN state='held' THEN grant_ns ELSE 0 END) held,"
         " sum(CASE WHEN state='forfeited' THEN grant_ns ELSE 0 END) lost,"
         " sum(CASE WHEN state!='forfeited' THEN coalesce(charge_ns,0) ELSE 0 END) charged"
         " FROM attempts GROUP BY sponsor) USING(sponsor);");
}
// Account totals and their generation come from one database snapshot.
static void read_balance(sqlite3_int64 totals[6]) {
    sqlite3_stmt *q=query("SELECT funded_ns,held_ns,spent_ns,forfeited_ns,available_ns,"
                          " coalesce(epoch,1) FROM (SELECT ?1 sponsor)"
                          " LEFT JOIN balances USING(sponsor) LEFT JOIN display_epochs USING(sponsor)");
    if (!row(q)) die("missing ledger snapshot");
    for (int i=0;i<6;i++) totals[i]=sqlite3_column_int64(q,i);
    sql(sqlite3_finalize(q));
}
static void print_balance(const sqlite3_int64 a[6]) {
    printf("%s funded=%lld held=%lld spent=%lld forfeited=%lld available=%lld ns generation=%lld\n",
           space,a[0],a[1],a[2],a[3],a[4],a[5]);
}
static void balance(void) {
    sqlite3_int64 totals[6];
    read_balance(totals);
    print_balance(totals);
}
enum { GRANT_STALE=8, GRANT_BUSY=9, GRANT_FULL=14 };
extern word deposit_decide(word,word,word,word,word);
static word deposit_ns(word ms,const char *ref,word seen) {
    if (!ms || ms>1000000000 || !*ref || !seen || seen>INT64_MAX) die("invalid deposit request");
    return ms*1000000;
}
// The hosted lookup process has a query-only connection. Inspect the old schema
// without upgrading it, even if this is our first access since the cut.
static void inspect_deposit(word ms,const char *ref,word seen) {
    word ns=deposit_ns(ms,ref,seen);
    exec("BEGIN");
    sqlite3_stmt *q=query("SELECT coalesce((SELECT epoch FROM display_epochs WHERE sponsor=?1),1),"
                          " coalesce((SELECT ns FROM funding WHERE sponsor=?1 AND ref=?2),0),"
                          " EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='deposit_receipts')");
    sql(sqlite3_bind_text(q,2,ref,-1,SQLITE_STATIC));
    if (!row(q)) die("missing deposit snapshot");
    word current=sqlite3_column_int64(q,0),prior=sqlite3_column_int64(q,1);
    sqlite3 *archive=sqlite3_column_int(q,2) ? db : NULL;
    sql(sqlite3_finalize(q));
    const char *outcome=deposit_result(archive,space,ref,current,seen,prior,ns);
    if (!outcome) die("cannot read deposit receipt");
    exec("COMMIT");
    printf("status=ok outcome=%s generation=%" PRIu64 "\n",outcome,current);
}
static void fund(word ms,const char *ref,int receipt,word seen) {
    word ns=deposit_ns(ms,ref,seen);
    exec("BEGIN IMMEDIATE");
    sqlite3_stmt *q=query("SELECT coalesce((SELECT epoch FROM display_epochs WHERE sponsor=?1),1),"
                          " coalesce(max(CASE WHEN ref=?2 THEN ns END),0),coalesce(sum(ns),0)"
                          " FROM funding WHERE sponsor=?1");
    sql(sqlite3_bind_text(q,2,ref,-1,SQLITE_STATIC));
    if (!row(q)) die("missing deposit snapshot");
    word current=sqlite3_column_int64(q,0),prior=sqlite3_column_int64(q,1),total=sqlite3_column_int64(q,2);
    sql(sqlite3_finalize(q));
    word decision=deposit_decide(current,seen,prior,ns,total);
    const char *status=decision==FUNDED ? "ok" : decision==DUPLICATE ? "duplicate" :
        decision==CONFLICT ? "conflict" : decision==GRANT_STALE ? "stale" :
        decision==GRANT_FULL ? "full" : NULL;
    if (!status) die("invalid deposit decision");
    if (decision==FUNDED) {
        q=query("INSERT INTO funding VALUES(?1,?2,?3)");
        sql(sqlite3_bind_text(q,2,ref,-1,SQLITE_STATIC));
        number(q,3,ns);
        row(q);
        sql(sqlite3_finalize(q));
    } else if (!receipt && decision!=DUPLICATE) die(status);
    const char *outcome=deposit_result(db,space,ref,current,seen,decision==FUNDED ? ns : prior,ns);
    if (!outcome) die("cannot read deposit receipt");
    sqlite3_int64 totals[6];
    read_balance(totals);
    exec("COMMIT");
    if (receipt) printf("status=%s outcome=%s ",status,outcome);
    print_balance(totals);
}
