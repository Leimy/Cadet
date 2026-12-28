// Private to the two experimental EL0 SQLite actors. A single row is both
// the stock snapshot and the replay fence. The normal Space API cannot edit it.
typedef uint64_t WidgetWord;
typedef struct { WidgetWord field[7]; unsigned char items[100]; } WidgetState;
_Static_assert(sizeof(WidgetState)==160,"escrow ABI");
typedef void WidgetStep(WidgetState *,WidgetWord,WidgetWord,WidgetWord,
                        WidgetWord,WidgetWord,WidgetWord *);
static int widget_sql(const char *sql) {
    return sqlite3_exec(db,sql,NULL,NULL,NULL)==SQLITE_OK;
}

typedef int WidgetPublish(const WidgetState *,const WidgetWord *);
static int widgets(const char *space,WidgetStep *step,WidgetState *state,
                   const WidgetWord arg[5],WidgetWord *result,WidgetPublish *publish) {
    sqlite3_stmt *s=NULL;
    int ok=0;
    if (!widget_sql("BEGIN IMMEDIATE")) return 0;
    if (!widget_sql("CREATE TABLE IF NOT EXISTS widgets("
                    "slot INTEGER PRIMARY KEY CHECK(slot=1),space TEXT NOT NULL,state BLOB NOT NULL)"))
        goto done;
    if (sqlite3_prepare_v2(db,"SELECT space,state FROM widgets WHERE slot=1",-1,&s,NULL)!=SQLITE_OK)
        goto done;
    int rc=sqlite3_step(s);
    if (rc==SQLITE_ROW) {
        const void *blob=sqlite3_column_blob(s,1);
        const unsigned char *id=sqlite3_column_text(s,0);
        if (!blob || !id || sqlite3_column_bytes(s,0)!=32 || memcmp(space,id,32) ||
            sqlite3_column_bytes(s,1)!=sizeof *state) goto done;
        memcpy(state,blob,sizeof *state);
    } else if (rc!=SQLITE_DONE) goto done;
    sqlite3_finalize(s);
    s=NULL;
    step(state,arg[0],arg[1],arg[2],arg[3],arg[4],result);
    if (*result==0) {
        if (sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO widgets VALUES(1,?1,?2)",-1,&s,NULL)!=SQLITE_OK ||
            sqlite3_bind_text(s,1,space,32,SQLITE_STATIC)!=SQLITE_OK ||
            sqlite3_bind_blob(s,2,state,sizeof *state,SQLITE_STATIC)!=SQLITE_OK ||
            sqlite3_step(s)!=SQLITE_DONE || sqlite3_changes(db)!=1) goto done;
        sqlite3_finalize(s);
        s=NULL;
        if (publish && !publish(state,arg)) goto done;
        if (!widget_sql("COMMIT")) goto done;
    }
    ok=1;
done:
    sqlite3_finalize(s);
    if (!sqlite3_get_autocommit(db) && !widget_sql("ROLLBACK")) return 0;
    return ok;
}
