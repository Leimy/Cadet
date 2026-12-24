// The SQLite writer serializes short ledger transitions. No transaction
// spans guest execution. Credit is in nanoseconds across differing guest clocks.
#include "receipts.inc"
static void ledger_schema(void) {
    exec(RECEIPT_SCHEMA
         "CREATE TABLE IF NOT EXISTS native_jobs("
         " space TEXT NOT NULL,revision INTEGER NOT NULL,ref TEXT NOT NULL,"
         " operation TEXT NOT NULL UNIQUE,PRIMARY KEY(space,revision),UNIQUE(space,ref),"
         " FOREIGN KEY(space,revision) REFERENCES programs(space,revision)) WITHOUT ROWID;"
         "CREATE TABLE IF NOT EXISTS endpoints("
         " actor TEXT PRIMARY KEY,peer TEXT NOT NULL UNIQUE);"
         "CREATE TABLE IF NOT EXISTS escrow("
         " space TEXT PRIMARY KEY,actor TEXT NOT NULL,peer TEXT NOT NULL,"
         " payer TEXT NOT NULL,ref TEXT NOT NULL,ms INTEGER NOT NULL);"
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
// The lookup process has a query-only connection. Inspect the old schema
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
static void forfeit(word id) {
    exec("BEGIN IMMEDIATE");
    sqlite3_stmt *q=query("UPDATE attempts SET state='forfeited',charge_ns=grant_ns"
                          " WHERE sponsor=?1 AND id=?2 AND state='held'");
    number(q,2,id);
    row(q);
    if (sqlite3_changes(db)!=1) die("no such held attempt for this sponsor");
    sql(sqlite3_finalize(q));
    exec("COMMIT");
    balance();
}

// The durable receipt already contains the answer and the settled charge.
// Finish publication after a crash without dispatching or charging again.
// Caller holds BEGIN IMMEDIATE, including during recovery.
static void publish_ready(void) {
    sqlite3_stmt *q=query(
        "INSERT INTO results SELECT space,revision,total,reads,spent,returned,hz"
        " FROM attempts WHERE space=?1 AND state='ready' AND revision="
        "(SELECT max(revision) FROM programs WHERE space=?1)");
    row(q);
    int published=sqlite3_changes(db);
    sql(sqlite3_finalize(q));
    q=query("UPDATE attempts SET state=CASE WHEN revision="
            "(SELECT max(revision) FROM programs WHERE space=?1)"
            " THEN 'published' ELSE 'stale' END WHERE space=?1 AND state='ready'");
    row(q);
    sql(sqlite3_finalize(q));
    if (published && !strcmp(failure,"before")) {
        puts("KILL before commit"); raise(SIGKILL);
    }
}

// Order competing servers, cached reads, stale receipts and reservations
// under the same write lock. A second server cannot issue the same job.
static word begin_attempt(word hz,word snapshot[3],int native) {
    if (!strncmp(space,":network:",9)) die("network grants belong to the live worker");
    exec("BEGIN IMMEDIATE");
    // Select the runtime under the same lock as admission. An incompatible
    // guest cannot reserve funds, finish publication or receive the image.
    sqlite3_stmt *kind=query(
        "SELECT p.revision,n.ref IS NOT NULL,"
        " (SELECT state FROM attempts WHERE space=?1 AND revision=p.revision ORDER BY id DESC LIMIT 1)"
        " FROM programs p LEFT JOIN native_jobs n USING(space,revision)"
        " WHERE p.space=?1 ORDER BY p.revision DESC LIMIT 1");
    if (!row(kind)) die("install a program in this Space first");
    snapshot[0]=sqlite3_column_int64(kind,0);
    snapshot[1]=snapshot[2]=0;
    const char *state=(const char *)sqlite3_column_text(kind,2);
    if (native!=sqlite3_column_int(kind,1)) snapshot[1]=WRONG_RUNTIME;
    // A native request ID covers one execution. Issue a new ID to retry
    // a failed job, even when another grant would be affordable.
    else if (native && state) {
        if (space[0]==POLICY_PREFIX && !strcmp(state,"published")) snapshot[1]=RECOVERED;
        if (!strcmp(state,"fault")) snapshot[1]=FAULT;
        if (!strcmp(state,"exhausted")) snapshot[1]=EXHAUSTED;
        if (!strcmp(state,"forfeited")) snapshot[1]=FORFEITED;
    }
    sql(sqlite3_finalize(kind));
    if (snapshot[1]) { exec("COMMIT"); return 0; }
    publish_ready();
    sqlite3_stmt *q=query(
        // A peer may admit only this exact ticket for its original amount.
        // There is no credit in funding or balances to spend a second time.
        "SELECT p.revision,t.total,p.ms,CASE WHEN substr(p.sponsor,1,1)='~' THEN "
        "CASE WHEN p.sponsor='~'||substr(p.space,2) AND EXISTS("
        "SELECT 1 FROM escrow e JOIN endpoints d USING(actor,peer)"
        " WHERE e.space=p.space AND e.ms=p.ms) THEN p.ms*1000000 ELSE 0 END "
        "ELSE coalesce(b.available_ns,0) END,"
        " (SELECT id FROM attempts WHERE space=?1 AND revision=p.revision AND state='held')"
        " FROM programs p LEFT JOIN results t USING(space,revision)"
        " LEFT JOIN balances b ON p.sponsor=b.sponsor"
        " WHERE p.space=?1 ORDER BY p.revision DESC LIMIT 1");
    if (!row(q)) die("install a program in this Space first");
    snapshot[0]=sqlite3_column_int64(q,0);
    snapshot[1]=sqlite3_column_type(q,1)!=SQLITE_NULL ? RECOVERED : 0;
    snapshot[2]=sqlite3_column_int64(q,1);
    sqlite3_int64 required=sqlite3_column_int64(q,2)*1000000;
    sqlite3_int64 available=sqlite3_column_int64(q,3),held=sqlite3_column_int64(q,4);
    sql(sqlite3_finalize(q));
    word id=0;
    if (!snapshot[1]) {
        if (held) {
            snapshot[1]=HELD;
            printf("HELD attempt=%lld\n",held);
        } else if (available<required) snapshot[1]=UNFUNDED;
        else {
            q=query("INSERT INTO attempts(space,revision,sponsor,grant_ns,hz,state)"
                    " SELECT space,revision,sponsor,ms*1000000,?3,'held'"
                    " FROM programs WHERE space=?1 AND revision=?2");
            number(q,2,snapshot[0]);
            number(q,3,hz);
            row(q);
            sql(sqlite3_finalize(q));
            id=sqlite3_last_insert_rowid(db);
        }
    }
    exec("COMMIT");
    return id;
}

typedef struct {
    word boot,cpu,asid,started,finished,count;
    Slice slices[MAX_SLICES];
    Loss loss;
} Run;
static word settle(word id,word *r,word hz,word ms,const Run *run) {
    word ticks=hz*ms/1000;
    if (!id || r[1]>2 || r[3]>3 || r[4]>ticks || r[5]!=ticks-r[4]
        || (!r[1] && !r[5]) || (r[1]==1 && r[5])) return FAULT;
    // At most 250 ms and 10 GHz. Round up once per execution.
    word charge=(r[4]*1000000000ULL+hz-1)/hz;
    const char *state=r[1]==1 ? "exhausted" : r[1]==2 ? "fault" : "ready";
    exec("BEGIN IMMEDIATE");
    sqlite3_stmt *q=query(
        "UPDATE attempts SET state=?3,charge_ns=?4,spent=?5,returned=?6,"
        " total=?7,reads=?8 WHERE space=?1 AND id=?2 AND state='held' AND revision=?9");
    number(q,2,id);
    sql(sqlite3_bind_text(q,3,state,-1,SQLITE_STATIC));
    number(q,4,charge);
    number(q,5,r[4]);
    number(q,6,r[5]);
    if (!r[1]) {
        number(q,7,r[2]);
        number(q,8,r[3]);
    }
    number(q,9,r[0]);
    row(q);
    sql(sqlite3_finalize(q));
    if (!sqlite3_changes(db)) { exec("ROLLBACK"); return STALE; }
    if (run) {
        q=query("INSERT INTO native_runs SELECT id,?3,?4,?5,?6,?7 FROM attempts WHERE space=?1 AND id=?2");
        number(q,2,id);
        number(q,3,run->boot);
        number(q,4,run->cpu);
        number(q,5,run->asid);
        number(q,6,run->started);
        number(q,7,run->finished);
        row(q);
        sql(sqlite3_finalize(q));
        q=query("INSERT INTO native_slices SELECT id,?3,?4,?5,?6 FROM attempts"
                " WHERE space=?1 AND id=?2");
        number(q,2,id);
        for (word i=0;i<run->count;i++) {
            number(q,3,i);
            number(q,4,run->slices[i].cpu);
            number(q,5,run->slices[i].start);
            number(q,6,run->slices[i].end);
            row(q);
            sql(sqlite3_reset(q));
        }
        sql(sqlite3_finalize(q));
        q=query("INSERT INTO native_claims SELECT id,?3,?4,?5,?6,?7 FROM attempts"
                " WHERE space=?1 AND id=?2");
        number(q,2,id);
        for (word i=0;i<run->count;i++) {
            number(q,3,i);
            number(q,4,run->slices[i].source);
            number(q,5,run->slices[i].generation);
            number(q,6,run->slices[i].queued_at);
            number(q,7,run->slices[i].miss_mask);
            row(q);
            sql(sqlite3_reset(q));
        }
        sql(sqlite3_finalize(q));
        if (run->loss.generation) {
            const Loss *f=&run->loss;
            q=query("INSERT INTO native_fences SELECT id,?3,?4,?5,?6,?7,?8,?9,?10 FROM attempts"
                    " WHERE space=?1 AND id=?2");
            number(q,2,id);
            number(q,3,f->seq);
            number(q,4,f->generation);
            number(q,5,f->cpu);
            number(q,6,f->start);
            number(q,7,f->fenced);
            number(q,8,f->left);
            number(q,9,f->miss_mask);
            number(q,10,f->retired);
            row(q);
            sql(sqlite3_finalize(q));
        }
        // Missing rows denote the resident EL0 policy, including older ledgers.
        q=query("INSERT INTO slice_policies SELECT id,?3,?4 FROM attempts WHERE space=?1 AND id=?2");
        number(q,2,id);
        for (word i=0;i<run->count;i++) {
            if (!run->slices[i].policy) continue;
            number(q,3,i);
            number(q,4,run->slices[i].policy);
            row(q);
            sql(sqlite3_reset(q));
        }
        sql(sqlite3_finalize(q));
        // Match a service decision to its clerk turn and boot. A CPU-local
        // policy cannot issue a receipt for another CPU, even after retirement.
        q=query("INSERT INTO policy_decisions SELECT s.attempt,s.seq,?4,?5 FROM slice_policies s"
                " JOIN native_slices n USING(attempt,seq) JOIN native_runs g USING(attempt)"
                " JOIN policy_runs r ON r.attempt=s.policy AND r.boot=g.boot"
                " JOIN attempts a ON a.id=s.policy JOIN programs p USING(space,revision)"
                " WHERE s.attempt=?2 AND s.seq=?3 AND (p.rate/2 IN (0,n.cpu+1))"
                " AND (SELECT space FROM attempts WHERE id=?2)=?1");
        number(q,2,id);
        for (word i=0;i<run->count;i++) {
            const Slice *s=&run->slices[i];
            if (!s->policy) continue;
            number(q,3,i);
            number(q,4,s->call_start);
            number(q,5,s->call_end);
            row(q);
            if (sqlite3_changes(db)!=1) die("wrong policy for CPU or boot, grant held");
            sql(sqlite3_reset(q));
        }
        sql(sqlite3_finalize(q));
    }
    if (!strcmp(failure,"lost")) { puts("KILL before receipt"); raise(SIGKILL); }
    exec("COMMIT");
    printf("SETTLED attempt=%" PRIu64 " charge=%" PRIu64 " ns\n",id,charge);
    if (r[1]) return r[1]==1 ? EXHAUSTED : FAULT;

    exec("BEGIN IMMEDIATE");
    publish_ready();
    q=query("SELECT state='published' FROM attempts WHERE space=?1 AND id=?2");
    number(q,2,id);
    if (!row(q)) die("missing receipt");
    int accepted=sqlite3_column_int(q,0);
    sql(sqlite3_finalize(q));
    exec("COMMIT");
    if (accepted && !strcmp(failure,"after")) {
        puts("KILL after commit before ACK"); raise(SIGKILL);
    }
    return accepted ? STORED : STALE;
}
