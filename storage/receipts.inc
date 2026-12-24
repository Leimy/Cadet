// Both SQLite adapters call these inside the same transaction as the
// sponsor generation. The empty name is a completeness marker, never
// credit. Even an empty cut needs one to distinguish absence from loss.
#define RECEIPT_SCHEMA \
    "CREATE TABLE IF NOT EXISTS deposit_receipts(" \
    " sponsor TEXT,epoch INTEGER CHECK(epoch>0),ref TEXT,ns INTEGER NOT NULL," \
    " CHECK((ref='' AND ns=0) OR (ref<>'' AND ns>0))," \
    " PRIMARY KEY(sponsor,epoch,ref)) WITHOUT ROWID;"
#define SEAL_RECEIPTS(source,owner) \
    "INSERT INTO deposit_receipts SELECT ?1,?2,ref,ns FROM " source \
    " WHERE " owner "=?1 AND ref<>'' UNION ALL SELECT ?1,?2,'',0"
#define FORGET_RECEIPTS "DELETE FROM deposit_receipts WHERE sponsor=?1 AND epoch=?2"

extern uint64_t deposit_outcome(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t);
extern uint64_t deposit_may_forget(uint64_t,uint64_t);

static int change_receipts(sqlite3 *db,const char *statement,const char *payer,uint64_t seen) {
    sqlite3_stmt *s=NULL;
    if (sqlite3_prepare_v2(db,statement,-1,&s,NULL)) return 0;
    int ok=!sqlite3_bind_text(s,1,payer,-1,SQLITE_STATIC) &&
           !sqlite3_bind_int64(s,2,seen) && sqlite3_step(s)==SQLITE_DONE;
    return !sqlite3_finalize(s) && ok;
}

// Current names live in the funding table. Never use a new occupant to
// answer a question about the previous generation. A storage error must
// abort the transaction, never masquerade as a missing receipt.
static const char *deposit_result(sqlite3 *db,const char *payer,const char *ref,
                                  uint64_t current,uint64_t seen,uint64_t active,uint64_t ns) {
    uint64_t sealed=0,previous=active;
    // A read-only legacy database may have no receipt table yet. Lack
    // of a marker leaves Sealed false even when the name is reused.
    if (seen<current && db) {
        sqlite3_stmt *s=NULL;
        if (sqlite3_prepare_v2(db,
            "SELECT EXISTS(SELECT 1 FROM deposit_receipts WHERE sponsor=?1 AND epoch=?2 AND ref=''),"
            " coalesce((SELECT ns FROM deposit_receipts WHERE sponsor=?1 AND epoch=?2 AND ref=?3),0)",
            -1,&s,NULL)) return NULL;
        int ok=!sqlite3_bind_text(s,1,payer,-1,SQLITE_STATIC) &&
               !sqlite3_bind_int64(s,2,seen) &&
               !sqlite3_bind_text(s,3,ref,-1,SQLITE_STATIC) && sqlite3_step(s)==SQLITE_ROW;
        if (ok) {
            sealed=sqlite3_column_int64(s,0);
            previous=sqlite3_column_int64(s,1);
            ok=sqlite3_step(s)==SQLITE_DONE;
        }
        if (sqlite3_finalize(s) || !ok) return NULL;
    }
    static const char *const names[]={NULL,"unknown","committed","not-committed","conflict","open","future"};
    uint64_t result=deposit_outcome(current,seen,sealed,previous,ns);
    return result<sizeof names/sizeof *names ? names[result] : NULL;
}
