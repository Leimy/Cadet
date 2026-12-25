// One durable ticket, consumed before the issuer even stages a trial ELF.
// No console commands can interleave with boot. Only the issuer selects a
// plan. Neither the fork nor its parent journal is rewritten here.
static char active[48]="desktop-boot", rejected[48];
static word failure;

static int pending(char name[48], int *fresh) {
    sqlite3_stmt *s=NULL;
    int ok=0;
    name[0]=0;
    *fresh=0;
    if (sqlite3_prepare_v2(db,
        "SELECT t.name,t.rev=i.rev AND t.base=b.rev FROM boot_trial t "
        "LEFT JOIN items i ON i.name=t.name LEFT JOIN items b ON b.name='desktop-boot'",
        -1,&s,NULL)!=SQLITE_OK) goto done;
    int rc=sqlite3_step(s);
    if (rc==SQLITE_DONE) ok=1;
    if (rc==SQLITE_ROW) {
        const char *value=(const char *)sqlite3_column_text(s,0);
        if (!value || !label(value)) goto done;
        memcpy(name,value,strlen(value)+1);
        *fresh=sqlite3_column_int(s,1);
        ok=1;
    }
done:
    sqlite3_finalize(s);
    return ok;
}

// Console operations only inspect, arm or cancel. Bind the ticket to
// both revisions. Even compaction after arming invalidates the ticket.
static void trial_command(void) {
    r.status=STORAGE;
    if (q.op==15) {
        sqlite3_stmt *s=NULL;
        if (!label(q.name)) { r.status=INVALID; return; }
        if (sqlite3_prepare_v2(db,
            "INSERT OR REPLACE INTO boot_trial SELECT 1,i.name,i.rev,b.rev "
            "FROM items i,items b WHERE i.name=?1 AND b.name='desktop-boot' "
            "AND substr(i.origin,1,13)=CAST('desktop-boot'||char(10) AS BLOB)",
            -1,&s,NULL)==SQLITE_OK &&
            sqlite3_bind_text(s,1,q.name,-1,SQLITE_STATIC)==SQLITE_OK &&
            sqlite3_step(s)==SQLITE_DONE)
            r.status=sqlite3_changes(db)==1 ? OK : INVALID;
        sqlite3_finalize(s);
        if (r.status!=OK) return;
    } else if (q.op==16 && !exec("DELETE FROM boot_trial")) return;
    char next[48]={0};
    int fresh;
    if (!pending(next,&fresh)) return;
    memcpy(r.bytes,active,48);
    memcpy(r.bytes+48,next,48);
    memcpy(r.bytes+96,rejected,48);
    r.revision=failure;
    r.count=144;
    r.status=OK;
}

static void fallback(word reason) {
    memcpy(rejected,active,48);
    memset(active,0,48);
    memcpy(active,"desktop-boot",12);
    failure=reason;
}

static void take_trial(void) {
    char next[48]={0};
    int fresh;
    r.status=STORAGE;
    if (!pending(next,&fresh)) return;
    if (!next[0]) { r.status=MISSING; return; }
    // An autocommit DELETE must succeed before selecting the candidate.
    if (!exec("DELETE FROM boot_trial") || sqlite3_changes(db)!=1) return;
    memcpy(active,next,48);
    Projection plan,base;
    if (!fresh || !fetch(active,&plan) || !fetch("desktop-boot",&base)) {
        fallback(fresh ? BAD_SPACE : STALE);
    } else {
        for (int i=DISPLAY;i<=APP_ROLE;i++) {
            if (i>=CLOCK && i<=EXTRA) continue;
            if (plan.row[i].managed || strcmp(plan.row[i].value,base.row[i].value)) {
                fallback(BAD_SPACE);
                break;
            }
        }
    }
    r.status=failure ? MISSING : OK;
}
