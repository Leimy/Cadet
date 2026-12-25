// Shared resident ledger. The SPARK policy owns admission. An IMMEDIATE
// transaction serializes the snapshot, decision and durable change across
// workers. Only the committed FUNDED result can reach the guest issuer.
enum { DIRECT, RESERVE, GIVE, SURRENDER, COMPACT, INSPECT };
enum { VACANT };
enum { RESERVED=10, RETURNED=11, COMPACTED=13 };
extern word grant_phase(word,word,word,word);
extern word grant_decide(word,word,word,word,word,word,word,word);
extern word grant_advance(word);

typedef struct { word epoch; char ticket[40]; } GrantReply;

static void finish_grant(sqlite3_stmt *q) {
    if (row(q)) die("unexpected grant row");
    sql(sqlite3_finalize(q));
}

static word grant_value(const char *statement) {
    sqlite3_stmt *q=query(statement);
    word result=row(q) ? sqlite3_column_int64(q,0) : 0;
    sql(sqlite3_finalize(q));
    return result;
}

// Reclaim refs, bearer tickets and pinned ELF images, including pre-epoch
// display grants. Preserve at most two accounting entries per sponsor.
// Keeping the maximum id in each set also preserves SQLite's rowid high
// water mark. Never fold a clerk or another device into a rollup.
static void fold_display(word epoch) {
    finish_grant(query(
        "CREATE TEMP TABLE closed AS SELECT id,space,sponsor,charge_ns,"
        " state='forfeited' lost,':display:'||sponsor||"
        " CASE state WHEN 'forfeited' THEN ':$lost' ELSE ':$spent' END summary"
        " FROM attempts WHERE sponsor=?1 AND space GLOB ':display:*'"
        " AND (id IN (SELECT attempt FROM network_grants)"
        " OR id IN (SELECT attempt FROM display_caps)"
        " OR space IN (':display:'||?1||':$spent',':display:'||?1||':$lost'))"));
    exec("DELETE FROM display_caps WHERE attempt IN (SELECT id FROM closed);"
         "DELETE FROM network_grants WHERE attempt IN (SELECT id FROM closed);"
         "DELETE FROM attempts WHERE id IN (SELECT id FROM closed);"
         "DELETE FROM programs WHERE revision=1 AND space IN (SELECT space FROM closed);"
         "INSERT INTO programs SELECT summary,1,x'',x'',0,0,sponsor,0"
         " FROM closed GROUP BY summary;"
         "INSERT INTO attempts(id,space,revision,sponsor,grant_ns,hz,state,charge_ns)"
         " SELECT max(id),summary,1,sponsor,sum(charge_ns),0,"
         " CASE lost WHEN 1 THEN 'forfeited' ELSE 'exhausted' END,sum(charge_ns)"
         " FROM closed GROUP BY summary;"
         "DROP TABLE closed;");
    // The empty reference cannot be submitted as a transaction name.
    // Keep a single opening balance, even over repeated compactions.
    word total=grant_value("SELECT coalesce(sum(ns),0) FROM funding WHERE sponsor=?1");
    if (total) {
        finish_grant(query("DELETE FROM funding WHERE sponsor=?1"));
        sqlite3_stmt *base=query("INSERT INTO funding VALUES(?1,'',?2)");
        number(base,2,total);
        finish_grant(base);
    }
    sqlite3_stmt *q=query("INSERT INTO display_epochs VALUES(?1,?2)"
                          " ON CONFLICT(sponsor) DO UPDATE SET epoch=excluded.epoch");
    number(q,2,epoch);
    finish_grant(q);
}

static word payer_epoch(void) {
    return grant_value("SELECT coalesce((SELECT epoch FROM display_epochs WHERE sponsor=?1),1)");
}
static word compact_payer(word seen,word *epoch) {
    word open=grant_value("SELECT EXISTS(SELECT 1 FROM attempts WHERE sponsor=?1"
                          " AND state='held' AND space GLOB ':display:*')");
    word result=grant_decide(COMPACT,*epoch,seen,VACANT,0,open,0,0);
    if (result==COMPACTED) {
        if (!change_receipts(db,SEAL_RECEIPTS("funding","sponsor"),space,*epoch))
            die("cannot preserve deposit receipts");
        *epoch=grant_advance(*epoch);
        fold_display(*epoch);
    }
    return result;
}

// The empty image on a reservation is replaced only on transfer. Direct
// grants use the same path inside a single transaction with no bearer.
static void hold_grant(word hz,Refuel *r,int bearer) {
    sqlite3_stmt *q=query("INSERT INTO programs VALUES(?1,1,x'',x'',0,0,?2,?3)");
    sql(sqlite3_bind_text(q,2,r->sponsor,-1,SQLITE_STATIC));
    number(q,3,r->ms);
    finish_grant(q);
    q=query("INSERT INTO attempts(space,revision,sponsor,grant_ns,hz,state)"
            " SELECT space,revision,sponsor,ms*1000000,?2,'held' FROM programs WHERE space=?1");
    number(q,2,hz);
    finish_grant(q);
    group->report.attempt=sqlite3_last_insert_rowid(db);
    if (bearer) {
#ifdef DESKTOP_BOOK
        // Seed from the private owner channel. The freestanding VFS has no RNG.
        q=query("INSERT INTO display_caps SELECT id,'t'||lower(hex(?3))"
                " FROM attempts WHERE space=?1 AND id=?2");
        sql(sqlite3_bind_blob(q,3,command.entropy,16,SQLITE_STATIC));
#else
        q=query("INSERT INTO display_caps SELECT id,'t'||lower(hex(randomblob(16)))"
                " FROM attempts WHERE space=?1 AND id=?2");
#endif
        number(q,2,group->report.attempt);
        finish_grant(q);
    }
}

static void assign_grant(word hz,Refuel *r) {
    unsigned i=r->slot;
    // Pin the exact image accepted by the guest for this execution.
    sqlite3_stmt *q=query("UPDATE programs SET source=?2,chunk=?3 WHERE space=?1 AND revision=1");
    sql(sqlite3_bind_blob(q,2,group->names[i],(int)strlen(group->names[i]),SQLITE_STATIC));
    sql(sqlite3_bind_blob(q,3,group->images[i].elf,(int)group->images[i].size,SQLITE_STATIC));
    finish_grant(q);
    q=query("UPDATE attempts SET hz=?3 WHERE space=?1 AND id=?2 AND state='held'");
    number(q,2,group->report.attempt);
    number(q,3,hz);
    finish_grant(q);
    if (sqlite3_changes(db)!=1) die("missing grant hold");
    q=query("INSERT INTO network_grants SELECT id,?2,?3,?4 FROM attempts WHERE space=?1 AND id=?5");
    number(q,2,boot_id);
    sql(sqlite3_bind_text(q,3,group->names[i],-1,SQLITE_STATIC));
    sql(sqlite3_bind_text(q,4,r->ref,-1,SQLITE_STATIC));
    number(q,5,group->report.attempt);
    finish_grant(q);
}

static void resident_ledger(Refuel *r,word hz,word op,word seen,GrantReply *out) {
    int dispatch=op==DIRECT || op==GIVE;
    if (op>INSPECT || (dispatch && r->slot>=residents) ||
        (!display_mode && op!=DIRECT) || !r->sponsor[0] || r->sponsor[40] || strchr(r->sponsor,':') ||
        (op<COMPACT && (!r->ms || r->ms>250 || r->ms*hz/1000>0x7fffffff ||
                        !r->ref[0] || r->ref[40] || strchr(r->ref,':') || strchr(r->ref,'$'))))
        die("invalid resident grant");
    const char *saved=space;
    space=r->sponsor;
    group->report.status=group->report.attempt=0;
    exec("BEGIN IMMEDIATE");
    word epoch=display_mode ? payer_epoch() : 1;
    if (op==INSPECT) goto done;
    if (op==COMPACT) {
        group->report.status=compact_payer(seen,&epoch);
        goto done;
    }
    word cost=r->ms*1000000,phase=VACANT,matches=0;
    word available=0;
    word blocked=dispatch && group->report.sample.left[r->slot];
    char key[92];
    snprintf(key,sizeof key,":%s:%s:%s",disk_path ? "disk" : display_mode ? "display" : "network",
             r->sponsor,r->ref);
    int by_ticket=op==GIVE || op==SURRENDER;
    space=by_ticket ? r->ref : key;
    sqlite3_stmt *q=query(by_ticket ?
        "SELECT a.id,a.space,a.grant_ns,a.state,n.actor,1 FROM display_caps c"
        " JOIN attempts a ON a.id=c.attempt LEFT JOIN network_grants n ON n.attempt=a.id"
        " WHERE c.ticket=?1 AND a.sponsor=?2" :
        "SELECT a.id,a.space,a.grant_ns,a.state,n.actor,c.attempt IS NOT NULL FROM attempts a"
        " LEFT JOIN network_grants n ON n.attempt=a.id LEFT JOIN display_caps c ON c.attempt=a.id"
        " WHERE a.space=?1 AND a.sponsor=?2");
    sql(sqlite3_bind_text(q,2,r->sponsor,-1,SQLITE_STATIC));
    if (row(q)) {
        group->report.attempt=sqlite3_column_int64(q,0);
        const char *state=(const char *)sqlite3_column_text(q,3);
        const char *actor=(const char *)sqlite3_column_text(q,4);
        phase=grant_phase(sqlite3_column_int(q,5),actor!=NULL,!strcmp(state,"held"),!strcmp(state,"published"));
        matches=cost==(word)sqlite3_column_int64(q,2) &&
                (!dispatch || !actor || !strcmp(actor,group->names[r->slot]));
        if (by_ticket && sqlite3_column_bytes(q,1)>=(int)sizeof key) die("invalid grant name");
        if (by_ticket) strcpy(key,(const char *)sqlite3_column_text(q,1));
    }
    sql(sqlite3_finalize(q));
    if (by_ticket && phase!=VACANT) {
        const char *ref=strrchr(key,':');
        if (!ref || strlen(ref+1)>=sizeof r->ref) die("invalid grant reference");
        strcpy(r->ref,ref+1);
    } else if (!by_ticket && phase==VACANT) {
        space=r->sponsor;
        available=grant_value("SELECT max(0,available_ns) FROM balances WHERE sponsor=?1");
    }
    space=key;
    group->report.status=grant_decide(op,epoch,seen,phase,matches,blocked,available,cost);
    if (group->report.status==GRANT_STALE) group->report.attempt=0;
    if (group->report.status==RESERVED || (group->report.status==FUNDED && op==DIRECT))
        hold_grant(hz,r,op==RESERVE);
    if (group->report.status==FUNDED) {
        assign_grant(hz,r);
    } else if (group->report.status==RETURNED) {
        q=query("UPDATE attempts SET state='published',charge_ns=0"
                " WHERE space=?1 AND id=?2 AND state='held'");
        number(q,2,group->report.attempt);
        finish_grant(q);
        if (sqlite3_changes(db)!=1) die("missing surrendered grant");
    } else if (op==RESERVE && (group->report.status==RESERVED || group->report.status==DUPLICATE)) {
        q=query("SELECT ticket FROM display_caps JOIN attempts ON id=attempt WHERE space=?1");
        if (!row(q)) die("missing grant ticket");
        snprintf(out->ticket,sizeof out->ticket,"%s",sqlite3_column_text(q,0));
        sql(sqlite3_finalize(q));
    }
done:
    exec("COMMIT");
    space=saved;
    if (out) out->epoch=epoch;
}
