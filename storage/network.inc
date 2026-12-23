// One outstanding allowance per actor. A grant ID is scoped to its payer,
// survives a lost acknowledgement, and cannot start work on a later boot.
// Reuse the clerk ledger so both paths contend for the same available ns.
static void reserve_network(Refuel *r,word hz) {
    if (r->slot>=residents || !r->ms || r->ms>250 || r->ms*hz/1000>0x7fffffff ||
        !r->sponsor[0] || !r->ref[0] || r->sponsor[40] || r->ref[40] ||
        strchr(r->sponsor,':') || strchr(r->ref,':')) die("invalid network grant");
    unsigned i=r->slot;
    const char *saved=space;
    char key[92];
    snprintf(key,sizeof key,":%s:%s:%s",disk_path ? "disk" : display_mode ? "display" : "network",r->sponsor,r->ref);
    space=key;
    exec("BEGIN IMMEDIATE");
    sqlite3_stmt *q=query("SELECT a.id,n.actor,a.grant_ns FROM attempts a JOIN network_grants n"
                          " ON n.attempt=a.id WHERE a.space=?1");
    word ns=r->ms*1000000;
    if (row(q)) {
        net.attempt=sqlite3_column_int64(q,0);
        net.status=!strcmp((const char *)sqlite3_column_text(q,1),actor_names[i]) &&
            (word)sqlite3_column_int64(q,2)==ns ? DUPLICATE : CONFLICT;
    } else if (net.sample.left[i]) net.status=STILL_FUNDED;
    sql(sqlite3_finalize(q));
    if (!net.status) {
        space=r->sponsor;
        q=query("SELECT available_ns FROM balances WHERE sponsor=?1");
        if (!row(q) || sqlite3_column_int64(q,0)<(sqlite3_int64)ns) net.status=NO_FUNDS;
        sql(sqlite3_finalize(q));
    }
    if (!net.status) {
        // Pin the image actually loaded at boot, even if a build replaced it.
        space=key;
        q=query("INSERT INTO programs VALUES(?1,1,?2,?3,0,0,?4,?5)");
        sql(sqlite3_bind_blob(q,2,actor_names[i],(int)strlen(actor_names[i]),SQLITE_STATIC));
        sql(sqlite3_bind_blob(q,3,images[i].elf,(int)images[i].size,SQLITE_STATIC));
        sql(sqlite3_bind_text(q,4,r->sponsor,-1,SQLITE_STATIC));
        number(q,5,r->ms);
        row(q);
        sql(sqlite3_finalize(q));
        q=query("INSERT INTO attempts(space,revision,sponsor,grant_ns,hz,state)"
                " SELECT space,revision,sponsor,ms*1000000,?2,'held' FROM programs WHERE space=?1");
        number(q,2,hz);
        row(q);
        sql(sqlite3_finalize(q));
        net.attempt=sqlite3_last_insert_rowid(db);
        q=query("INSERT INTO network_grants SELECT id,?2,?3,?4 FROM attempts WHERE space=?1");
        number(q,2,boot_id);
        sql(sqlite3_bind_text(q,3,actor_names[i],-1,SQLITE_STATIC));
        sql(sqlite3_bind_text(q,4,r->ref,-1,SQLITE_STATIC));
        row(q);
        sql(sqlite3_finalize(q));
        net.status=FUNDED;
    }
    exec("COMMIT");
    space=saved;
}

// The kernel closes a spent grant before exposing zero. An unspent
// balance can be released only by the final retirement receipt.
static void settle_network(unsigned i,word left,word hz) {
    const char *saved=space;
    Funding *g=&net.grants[i];
    space=g->sponsor;
    word spent=g->ticks-left;
    sqlite3_stmt *q=query("UPDATE attempts SET state=?3,charge_ns=?4,spent=?5,returned=?6"
                          " WHERE sponsor=?1 AND id=?2 AND state='held' AND hz=?7"
                          " AND id IN (SELECT attempt FROM network_grants WHERE boot=?8 AND actor=?9)");
    number(q,2,g->id);
    sql(sqlite3_bind_text(q,3,left ? "published" : "exhausted",-1,SQLITE_STATIC));
    number(q,4,(spent*1000000000ULL+hz-1)/hz);
    number(q,5,spent);
    number(q,6,left);
    number(q,7,hz);
    number(q,8,boot_id);
    sql(sqlite3_bind_text(q,9,actor_names[i],-1,SQLITE_STATIC));
    row(q);
    sql(sqlite3_finalize(q));
    if (sqlite3_changes(db)!=1) die("network receipt did not settle");
    space=saved;
}

static unsigned blocked_actor(void) {
    for (unsigned i=0;i<MEMBERS;i++) if (!net.sample.left[i]) return i;
    return MEMBERS;
}

// The serial barrier returns even if the packet is stuck mid-stack.
// progress() can settle concurrent clerk and policy receipts first.
static void network_command(word hz,word target,word ticks,word command,byte *data,unsigned len) {
    // A remote peer can be offline or unfunded indefinitely. A paired
    // sample must never hold the serial endpoint waiting for a response.
    word msg[5]={NETWORK_TICKET,(paired || peripheral()) ? packets : packets+net.pending,target,ticks,command};
    if (!transfer(guest_fd,msg,sizeof msg,1) || !transfer(guest_fd,data,len,1))
        die("missing network session");
    if (display_mode && command==DISPLAY_RESTART) {
        word next;
        unsigned i=(unsigned)ticks-1;
        if (!i || i>=residents || !transfer(guest_fd,&next,8,0) ||
            next!=view_id(i)+(1UL<<32)) die("display restart failed");
        view_generation[i]++;
        memset(retired_view[i],0,sizeof retired_view[i]);
        memset(&net.grants[i],0,sizeof net.grants[i]);
    }
    if (display_mode && command==DISPLAY_RETIRE) {
        unsigned i=(unsigned)ticks-1;
        if (i<1 || i>=residents) die("invalid display client");
        word *r=retired_view[i],left=net.sample.left[i];
        if (!transfer(guest_fd,r,sizeof retired_view[i],0) || r[0]!=view_id(i) || r[1] ||
            r[5]>left || (left && r[7]!=ACTOR_ID(STACK_SLOT(i))) ||
            r[4]!=net.grants[i].ticks-r[5]) die("invalid display retirement");
        if (left) settle_network(i,r[5],hz);
        net.sample.left[i]=0;
    }
    if (sql_mode && command==BOOK_CONTROL) {
        if (!transfer(guest_fd,&account_reply,sizeof account_reply,0)) die("guest ledger offline");
        net.status=account_reply.status;
        net.attempt=account_reply.id;
    }
    int reply;
    do { reply=progress(hz,0); } while (reply!=3 && reply!=5);
    net.blocked=reply==5;
    if (net.blocked) {
        // A renewal was accepted but we have no parked sample yet. Keep
        // the upper bound for settlement. Never display it as a reading.
        if (target) net.sample.left[target-1]=ticks;
        return;
    }
    Sample s={0};
    if (!transfer(guest_fd,&s,SAMPLE_BYTES(cpus),0) || s.frames<net.sample.frames ||
        s.received<net.sample.received || s.frames>s.received ||
        ((!paired || initiator) && s.frames>packets+net.pending+sql_retired))
        die("invalid network sample");
    if (sql_mode) {
        // The guest issuer and ledger own all grants and receipts.
        net.sample=s;
        return;
    }
    for (unsigned i=0;i<MEMBERS;i++) {
        word limit=i+1==target ? ticks : net.sample.left[i];
        if (s.left[i]>limit) die("network grant mismatch");
        if (limit && !s.left[i]) settle_network(i,0,hz);
    }
    net.sample=s;
    if (paired && !initiator) net.pending=s.received>s.frames;
    if (s.frames<msg[1] && blocked_actor()==MEMBERS) die("incomplete network sample");
}

static void sample_network(word hz,word target,word ticks) {
    network_command(hz,target,ticks,0,NULL,0);
}

static void resident_grant(word hz,Refuel *r) {
    net.boot=boot_id;
    net.pid=guest_pid;
    net.frequency=hz;
    net.status=net.attempt=0;
    word target=0,ticks=0;
    if (r) {
        reserve_network(r,hz);
        if (net.status==FUNDED) {
            Funding *g=&net.grants[r->slot];
            g->id=net.attempt;
            g->ticks=ticks=r->ms*hz/1000;
            strcpy(g->sponsor,r->sponsor);
            strcpy(g->ref,r->ref);
            target=r->slot+1;
        }
    }
    sample_network(hz,target,ticks);
}

static int network_report(word hz,int renew) {
    Refuel r;
    if (renew && !io(0,&r,sizeof r,0)) return 0;
    resident_grant(hz,renew ? &r : NULL);
    return io(0,&net,sizeof net,1);
}

static int blocked_reply(void) {
    unsigned i=blocked_actor();
    word result[]={BLOCKED,net.pending,net.blocked ? MEMBERS+1 : i,
                   !net.blocked && i<MEMBERS ? net.grants[i].id : 0};
    return io(0,result,sizeof result,1);
}
