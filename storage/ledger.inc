#include "account.inc"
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
