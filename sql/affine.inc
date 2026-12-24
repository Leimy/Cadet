// Private SQLite adapter for the shared SPARK grant and handoff policy.
// Actor 0 is the driver, 1 SQLite, 2 a remote loan, 3 unassigned and 4
// a closed accounting total. Old local rows have no delivery record and
// are never eligible for a second issue.
extern uint64_t deposit_decide(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t);
extern uint64_t grant_phase(uint64_t,uint64_t,uint64_t,uint64_t);
extern uint64_t grant_decide(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,uint64_t);
extern uint64_t grant_handoff(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,uint64_t);
extern uint64_t grant_advance(uint64_t);

// Map the SPARK results to the SQL console status ABI.
static unsigned grant_status(uint64_t result) {
    static const unsigned char status[]={B_FAILED,B_FUNDED,B_UNFUNDED,B_ACTIVE,B_DUPLICATE,
        B_CONFLICT,B_FAILED,B_FAILED,B_STALE,B_BUSY,B_RESERVED,B_RETURNED,B_CONSUMED,
        B_COMPACTED,B_FULL,B_PREPARED};
    return result<sizeof status ? status[result] : B_FAILED;
}

static int current_epoch(sqlite3 *db,const BookRequest *q,BookReply *r) {
    return run(db,"SELECT coalesce(max(epoch),1) FROM epochs WHERE payer=?3",
               q,0,0,&r->grant.epoch,1);
}

static int compact_grants(sqlite3 *db,const BookRequest *q,BookReply *r) {
    uint64_t totals[3];
    if (!run(db,"SELECT count(*)-count(charge),max(id),sum(charge) FROM grants"
                " WHERE payer=?3 AND actor<>2",q,0,0,totals,3)) return 0;
    uint64_t decision=grant_decide(BOOK_COMPACT-BOOK_DIRECT,r->grant.epoch,q->grant.epoch,
                                   0,0,totals[0],0,0);
    r->status=grant_status(decision);
    if (r->status!=B_COMPACTED) return r->status!=B_FAILED;
    // Keep the maximum id in the summary so no subsequent row reuses a
    // receipt id. NULL has no spelling in the owner's reference namespace.
    uint64_t high=totals[1];
    if (high && (!run(db,"DELETE FROM deliveries WHERE grant_id IN"
                         " (SELECT id FROM grants WHERE payer=?3 AND actor<>2)",q,0,0,NULL,0) ||
                 !run(db,"DELETE FROM grants WHERE payer=?3 AND actor<>2 AND id<>?1",
                      q,high,0,NULL,0) ||
                 !run(db,"UPDATE grants SET ref=NULL,actor=4,ns=?1,charge=?1,ticks=0,hz=0 WHERE id=?2",
                      NULL,totals[2],high,NULL,0) || sqlite3_changes(db)!=1)) return 0;
    // Empty names are reserved for the opening balance. Fold deposits
    // and close the generation in this same transaction.
    if (!change_receipts(db,SEAL_RECEIPTS("deposits","payer"),q->command.sponsor,r->grant.epoch)) return 0;
    uint64_t funded;
    if (!run(db,"SELECT coalesce(sum(ns),0) FROM deposits WHERE payer=?3",q,0,0,&funded,1)) return 0;
    if (funded && (!run(db,"DELETE FROM deposits WHERE payer=?3",q,0,0,NULL,0) ||
                   !run(db,"INSERT INTO deposits VALUES(?3,'',?1)",q,funded,0,NULL,0))) return 0;
    r->grant.epoch=grant_advance(r->grant.epoch);
    return run(db,"INSERT INTO epochs VALUES(?3,?1) ON CONFLICT(payer)"
                  " DO UPDATE SET epoch=excluded.epoch",q,r->grant.epoch,0,NULL,0);
}

static int original_ticket(sqlite3 *db,BookReply *r) {
    sqlite3_stmt *s=NULL;
    if (sqlite3_prepare_v2(db,"SELECT ticket FROM deliveries WHERE grant_id=?1",-1,&s,NULL)) return 0;
    int ok=!sqlite3_bind_int64(s,1,r->id) && sqlite3_step(s)==SQLITE_ROW;
    if (ok) {
        int n=sqlite3_column_bytes(s,0);
        if (n<=0 || n>40) ok=0;
        else memcpy(r->grant.ticket,sqlite3_column_text(s,0),n);
    }
    return !sqlite3_finalize(s) && ok;
}

static int local_grant(sqlite3 *db,const BookRequest *q,BookReply *r,uint64_t active[2]) {
    const BookCommand *c=&q->command;
    const GrantMessage *g=&q->grant;
    unsigned slot=c->slot<2 ? BOOK_DIRECT : c->slot;
    if (!current_epoch(db,q,r)) return 0;
    if (slot==BOOK_EPOCH) return 1;
    if (slot==BOOK_COMPACT) return compact_grants(db,q,r);
    if (!c->ref[0] || !c->ms || c->ms>250 || !q->hz || q->hz>10000000000UL ||
        g->target>1 || g->ticket[40] || (slot!=BOOK_DIRECT && !g->ticket[0])) return 0;

    uint64_t i=g->target,cost=c->ms*1000000,ticks=q->hz*c->ms/1000;
    int dispatch=slot==BOOK_DIRECT || slot==BOOK_GIVE;
    if (!ticks || ticks>0x7fffffff) return 0;
    if (dispatch && q->retired) { r->status=B_RETIRED; return 1; }
    // The unique payer/ref row and its optional ticket are read under the
    // same write transaction as both debits and receipt settlement.
    enum { ID, ACTOR, NS, OPEN, TICKET, MATCH, PENDING, COLUMNS };
    uint64_t a[COLUMNS];
    if (!run(db,"SELECT coalesce(max(g.id),0),g.actor,g.ns,g.charge IS NULL,"
                " d.ticket IS NOT NULL,d.ticket=?7,d.pending"
                " FROM grants g LEFT JOIN deliveries d ON d.grant_id=g.id"
                " WHERE g.payer=?3 AND g.ref=?4",q,0,0,a,COLUMNS)) return 0;
    int bearer=slot==BOOK_GIVE || slot==BOOK_SURRENDER;
    if (bearer && !a[MATCH]) { r->status=B_STALE; return 1; }
    r->id=a[ID];
    uint64_t phase=r->id ? grant_phase(a[TICKET],a[ACTOR]!=3,a[OPEN],!a[OPEN]) : 0;
    int same=cost==a[NS] && (!dispatch || a[ACTOR]==3 || a[ACTOR]==i);
    int blocked=dispatch && (active[i] || q->left[i]!=UINT64_MAX);
    if (!r->id && !balance(db,q,r)) return 0;
    unsigned op=slot-BOOK_DIRECT;
    uint64_t decision=grant_decide(op,r->grant.epoch,g->epoch,phase,same,blocked,r->available,cost);
    uint64_t result=grant_handoff(op,decision,a[PENDING],same,blocked,q->claim,r->id);
    r->status=grant_status(result);
    if (r->status==B_FAILED) return 0;
    // A duplicate describes the request identity, not proof of delivery.
    if (same && a[ACTOR]<2 && a[OPEN] &&
        (r->status==B_DUPLICATE || r->status==B_CONSUMED)) {
        if (a[PENDING]) r->grant.delivery=1;
        else if (active[a[ACTOR]]!=r->id) r->grant.delivery=2;
    }
    if (r->status==B_STALE) r->id=0;
    if (r->status==B_RESERVED || (r->status==B_PREPARED && !r->id)) {
        int reserve=slot==BOOK_RESERVE;
        if (!run(db,reserve ?
                 "INSERT INTO grants(payer,ref,actor,ns,ticks,hz) VALUES(?3,?4,3,?1,0,0)" :
                 "INSERT INTO grants(payer,ref,actor,ns,ticks,hz) VALUES(?3,?4,?6,?1,0,0)",
                 q,cost,0,NULL,0)) return 0;
        r->id=sqlite3_last_insert_rowid(db);
        if (!run(db,reserve ? "INSERT INTO deliveries VALUES(?1,?7,0)" :
                              "INSERT INTO deliveries VALUES(?1,NULL,?2)",
                 reserve ? q : NULL,r->id,1,NULL,0)) return 0;
    } else if (r->status==B_PREPARED && !a[PENDING]) {
        // Bind a reserved grant once. Even during recovery it cannot be
        // surrendered, spent elsewhere, or recreated under the same name.
        if (!run(db,"UPDATE grants SET actor=?6 WHERE id=?1 AND actor=3 AND charge IS NULL",
                 q,r->id,0,NULL,0) || sqlite3_changes(db)!=1 ||
            !run(db,"UPDATE deliveries SET pending=1 WHERE grant_id=?1 AND pending=?2",
                 NULL,r->id,0,NULL,0) || sqlite3_changes(db)!=1) return 0;
    } else if (r->status==B_RETURNED) {
        if (!run(db,"UPDATE grants SET charge=?2 WHERE id=?1 AND actor=3 AND charge IS NULL",
                 NULL,r->id,0,NULL,0) || sqlite3_changes(db)!=1) return 0;
    } else if (r->status==B_FUNDED) {
        // Claim is internal to the issuer. Price ticks on the receiving
        // boot. A later boot can never infer non-delivery from silence.
        if (!run(db,"UPDATE deliveries SET pending=0 WHERE grant_id=?1 AND pending=?2",
                 NULL,r->id,1,NULL,0) || sqlite3_changes(db)!=1 ||
            !run(db,"UPDATE grants SET ticks=?1,hz=?5 WHERE id=?2 AND actor=?6 AND charge IS NULL",
                 q,ticks,r->id,NULL,0) || sqlite3_changes(db)!=1) return 0;
        active[i]=r->id;
    }
    if (slot==BOOK_RESERVE && (r->status==B_RESERVED || r->status==B_DUPLICATE))
        return original_ticket(db,r);
    return 1;
}
