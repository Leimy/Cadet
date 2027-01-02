// A native connection owns one QEMU process. FD 0 is a private duplex
// socket to the REPL. Losing that socket only ends the loop between jobs.
#include "../spaces/process.h"
static pid_t guest_pid;
static int guest_fd=-1,guest_idle;
static void stop_live(void) {
    stop_qemu(guest_pid,guest_fd,guest_idle);
}

// Zero runs in an aligned ELF can dominate a PL011 transfer. Send a
// nonzero count after every zero. The loader still sees the exact bytes.
static int send_image(const char *elf,word size) {
    unsigned char wire[2*FILE_LIMIT];
    word n=0;
    for (word i=0;i<size;) {
        wire[n++]=elf[i++];
        if (!wire[n-1]) {
            unsigned char count=1;
            while (count<255 && i<size && !elf[i]) { i++; count++; }
            wire[n++]=count;
        }
    }
    return transfer(guest_fd,wire,n,1);
}

static word boot_id;
static int progress(word hz,word awaiting);
#include "link.inc"

// Recheck quarantined memory only on an otherwise idle serial stream.
// During a group, a slot can retire early, but never becomes less available
// than the conservative host count. Admission cannot reuse a pinned slot.
static word pinned_slots;
static void refresh_capacity(void) {
    if (!pinned_slots) return;
    word msg[5]={CAPACITY_TICKET},mask;
    if (wire<0) kill(guest_pid,SIGCONT);
    if (!transfer(guest_fd,msg,sizeof msg,1) || !transfer(guest_fd,&mask,sizeof mask,0) ||
        (mask&~pinned_slots)) die("invalid quarantine reply");
    pinned_slots=mask;
}

// The controller and guest share one terminal byte per supervisor attempt.
// Transport can consume withdrawal while another CPU is running the ELF.
static int live_route(word hz) {
    refresh_capacity();
    if (pinned_slots&2) {
        RouteReply busy={.asid=4,.status=ROUTE_BUSY};
        return io(0,&busy,sizeof busy,1);
    }
    word snapshot[3],attempt=begin_attempt(hz,snapshot,1);
    RouteReply reply={.epoch=attempt,.asid=4};
    if (!attempt) {
        if (snapshot[1]!=UNFUNDED) die("expected a fresh supervisor request");
        reply.status=ROUTE_UNFUNDED;
        return io(0,&reply,sizeof reply,1);
    }
    RouteNames names;
    sqlite3_stmt *q=query("SELECT source FROM programs WHERE space=?1 AND revision=?2");
    number(q,2,snapshot[0]);
    if (!row(q) || sqlite3_column_bytes(q,0)!=(int)sizeof names) die("invalid routing manifest");
    memcpy(&names,sqlite3_column_blob(q,0),sizeof names);
    sql(sqlite3_finalize(q));
    char elf[FILE_LIMIT];
    word job[5],r[6],ack;
    load_request(snapshot[0],1,job,elf);
    job[0]=ROUTE_TICKET;
    job[2]=attempt;
    guest_idle=0;
    if (wire<0) kill(guest_pid,SIGCONT);
    if (!transfer(guest_fd,job,sizeof job,1) || !transfer(guest_fd,&names,sizeof names,1) ||
        !send_image(elf,job[4]) || !transfer(guest_fd,&ack,sizeof ack,0) ||
        (ack && ack!=attempt)) die("supervisor dispatch interrupted, grant held");

    reply.status=ROUTE_RUNNING;
    int connected=!ack || io(0,&reply,sizeof reply,1);
    unsigned char withdraw=0;
    int answered=0;
    if (ack && connected) {
        struct pollfd streams[]={{0,POLLIN,0},{guest_fd,POLLIN,0}};
        int ready;
        do { ready=poll(streams,2,5000); } while (ready<0 && errno==EINTR);
        if (ready<=0) die("supervisor timed out, grant held");
        if (streams[0].revents) {
            connected=io(0,&withdraw,1,0);
            answered=1;
        }
    }
    if (!connected) withdraw=1;
    // With a pending collect (zero) the guest can simply run to its timer.
    if (!transfer(guest_fd,&withdraw,1,1) || !transfer(guest_fd,r,sizeof r,0) ||
        r[0]!=attempt || r[1]<ROUTE_ALLOWED || r[1]>ROUTE_INVALID)
        die("missing supervisor receipt, grant held");
    guest_idle=1;
    reply.status=r[1];
    reply.choice=r[2];
    reply.revoked_at=r[3];
    reply.spent=r[4];
    reply.returned=r[5];
    reply.charge_ns=(r[4]*1000000000ULL+hz-1)/hz;
    // Store a decision code as the result of this private request. Only
    // the REPL can publish the destination into the worker's namespace.
    r[0]=snapshot[0];
    r[2]=reply.status;
    r[3]=0;
    r[1]=reply.status==ROUTE_EXHAUSTED ? 1 : reply.status>=ROUTE_FAULT ? 2 : 0;
    word state=settle(attempt,r,hz,job[1],NULL);
    if (state!=(r[1]==1 ? EXHAUSTED : r[1]==2 ? FAULT : STORED))
        die("supervisor receipt did not settle");
    if (ack && !answered && connected) connected=io(0,&withdraw,1,0);
    return connected && io(0,&reply,sizeof reply,1);
}

// The worker owns these admissions through completion, even after EOF.
// Never rely on reply order or on the revision (often 1 in both Spaces).
typedef struct {
    char key[42];
    word id,revision,ms,limit,scope,grace;
} Admission;
static Admission running[LIVE_SLOTS];
static unsigned active;

static Admission *find_job(const char *ref) {
    for (unsigned i=0;i<LIVE_SLOTS;i++)
        if (running[i].id && !strcmp(running[i].key+1,ref)) return &running[i];
    return NULL;
}

// CPU scopes share a pool. Always leave one slot for a replacement.
static Admission services[SERVICE_SLOTS];
static struct { word installed,standby; } pairs[POLICY_SCOPES];
static Switch transition;
static int policy_message(word hz) {
    word marker;
    if (!transfer(guest_fd,&marker,sizeof marker,0)) die("missing policy frame");
    if (marker==selector() && (network_session() || peripheral())) return 3;
    if (marker==SYSTEM_TICKET && (wire>=0 || peripheral())) return 4;
    if (marker==SYSTEM_BLOCKED && (wire>=0 || peripheral())) return 5;
    if (marker==POLICY_ACK) {
        if (!transfer(guest_fd,&transition,sizeof transition,0))
            die("missing scheduler acknowledgement");
        return 2;
    }
    Bill bill;
    if (marker!=POLICY_BILL || !transfer(guest_fd,&bill,sizeof bill,0) || !bill.id)
        die("missing scheduler bill");
    Admission *p=services;
    while (p<services+SERVICE_SLOTS && p->id!=bill.id) p++;
    if (p==services+SERVICE_SLOTS) die("unknown scheduler grant");
    word ticks=hz*p->ms/1000;
    // Even a late interrupt cannot justify more than one allowance per call.
    word minimum_calls=bill.spent ? 1+(bill.spent-1)/p->limit : 0;
    if (bill.spent>ticks || bill.left!=ticks-bill.spent || bill.calls<minimum_calls ||
        (bill.status!=BAD_IMAGE && (bill.status<RETIRED || bill.status>DEADLINE)) ||
        (bill.status>=DEPLETED)!=!!bill.failed_at ||
        (bill.failed_at && (!bill.last_start || bill.last_start>bill.failed_at ||
                            bill.last_ticks>bill.failed_at-bill.last_start)) ||
        (bill.successor && (!bill.failed_at || bill.successor==bill.id)) ||
        (bill.status==DEADLINE && (bill.last_ticks<p->limit || bill.spent<p->limit)) ||
        (bill.status==DEPLETED)!=(!bill.left) ||
        (bill.status==BAD_IMAGE && (bill.spent || bill.calls)))
        die("invalid scheduler bill, grant held");
    space=p->key;
    const char *state=bill.status==RETIRED ? "published" :
                      bill.status==DEPLETED ? "exhausted" : "fault";
    const char *status=bill.status==RETIRED ? "retired" :
                       bill.status==BAD_IMAGE ? "invalid-elf" :
                       bill.status==DEADLINE ? "deadline" : state;
    exec("BEGIN IMMEDIATE");
    sqlite3_stmt *q=query("UPDATE attempts SET state=?3,charge_ns=?4,spent=?5,returned=?6"
                          " WHERE space=?1 AND id=?2 AND state='held' AND revision=?7");
    number(q,2,bill.id);
    sql(sqlite3_bind_text(q,3,state,-1,SQLITE_STATIC));
    number(q,4,(bill.spent*1000000000ULL+hz-1)/hz);
    number(q,5,bill.spent);
    number(q,6,bill.left);
    number(q,7,p->revision);
    row(q);
    sql(sqlite3_finalize(q));
    if (sqlite3_changes(db)!=1) die("scheduler receipt did not settle");
    q=query("INSERT INTO policy_runs(attempt,status,calls)"
            " SELECT id,?3,?4 FROM attempts WHERE space=?1 AND id=?2"
            " ON CONFLICT(attempt) DO UPDATE SET status=excluded.status,calls=excluded.calls");
    number(q,2,bill.id);
    sql(sqlite3_bind_text(q,3,status,-1,SQLITE_STATIC));
    number(q,4,bill.calls);
    row(q);
    sql(sqlite3_finalize(q));
    if (bill.failed_at) {
        q=query("INSERT INTO policy_stops SELECT id,?3,nullif(?4,0),?5"
                " FROM attempts WHERE space=?1 AND id=?2");
        number(q,2,bill.id);
        number(q,3,bill.failed_at);
        number(q,4,bill.successor);
        number(q,5,bill.last_ticks);
        row(q);
        sql(sqlite3_finalize(q));
        q=query("INSERT INTO policy_stop_samples SELECT id,?3 FROM attempts WHERE space=?1 AND id=?2");
        number(q,2,bill.id);
        number(q,3,bill.last_start);
        row(q);
        sql(sqlite3_finalize(q));
    }
    exec("COMMIT");
    // Both can fail on the same decision. The guest drains bills in slot
    // order, so never install a successor whose own bill already arrived.
    word scope=p->scope;
    if (pairs[scope].standby==p->id) pairs[scope].standby=0;
    if (pairs[scope].installed==p->id) {
        pairs[scope].installed=bill.successor==pairs[scope].standby ? bill.successor : 0;
        if (pairs[scope].installed) pairs[scope].standby=0;
    }
    p->id=0;
    return 0;
}

// Read one complete frame. A new load can be acknowledged before or
// after the other clerk completes. Never stop QEMU with a live grant.
static int progress(word hz,word awaiting) {
    word tag,r[CLERK_WORDS];
    if (!transfer(guest_fd,&tag,sizeof tag,0)) die("lost native guest, grants held");
    if (!tag) return policy_message(hz);
    if (awaiting && tag==awaiting) return 1;
    Admission *a=NULL;
    for (unsigned i=0;i<LIVE_SLOTS;i++)
        if (running[i].id && running[i].id==~tag) a=&running[i];
    if (!a || a->id==awaiting || !transfer(guest_fd,r,sizeof r,0) || r[0]!=a->id)
        die("unexpected guest receipt, grants held");
    space=a->key;
    word ticks=hz*a->ms/1000;
    int rejected=r[1]==3;
    Run run={.boot=boot_id,.cpu=r[6],.asid=r[7],.started=r[8],.finished=r[9]};
    if (!transfer(guest_fd,&run.count,sizeof run.count,0) || run.count>MAX_SLICES ||
        !transfer(guest_fd,run.slices,run.count*sizeof(Slice),0))
        die("missing slice log, grant held");
    int recovered=run.asid>=BANK_ASID(0);
    Loss *loss=&run.loss;
    if (recovered && (!a->grace || run.asid>=BANK_ASID(BANKS) ||
        !transfer(guest_fd,loss,sizeof *loss,0) || !loss->generation ||
        loss->seq>=run.count || loss->cpu>=cpus || loss->retired>1 ||
        (loss->miss_mask>>cpus) || (loss->miss_mask&(1UL<<loss->cpu))))
        die("invalid recovery record, grant held");
    // Reconcile the EL0 scheduler's samples against the kernel receipt.
    // Only time in a dispatched interval counts. Saturate at the one grant.
    word left=ticks,last=0;
    for (word i=0;i<run.count;i++) {
        Slice slice=run.slices[i];
        if (recovered && i==loss->seq) {
            if (loss->start<last || loss->fenced<loss->start ||
                loss->fenced-loss->start<a->grace || loss->left!=left ||
                (i && loss->generation!=run.slices[i-1].generation+1) ||
                slice.generation!=loss->generation+1 || slice.cpu==loss->cpu)
                die("invalid recovered turn, grant held");
            last=loss->fenced;
        }
        if (!left || slice.cpu>=cpus || slice.source>=cpus || slice.queued_at<last ||
            slice.start<slice.queued_at || slice.end<slice.start || !slice.generation ||
            (i && slice.generation<=run.slices[i-1].generation) ||
            (slice.miss_mask>>cpus) || (slice.miss_mask&(1UL<<slice.cpu)))
            die("invalid slice ordering, grant held");
        if (slice.policy ? (!slice.call_start || slice.call_start<slice.queued_at ||
                            slice.call_end<slice.call_start || slice.call_end>slice.start)
                         : (slice.call_start || slice.call_end))
            die("invalid decision interval, grant held");
        word dt=slice.end-slice.start;
        left=dt<left ? left-dt : 0;
        last=slice.end;
    }
    if (r[1]>3 || r[3]>3 || r[4]!=ticks-left || r[5]!=left ||
        (r[1]==0 && !left) || (r[1]==1 && left) ||
        (rejected && (run.count || r[8] || r[9])) ||
        (!rejected && (!run.count || run.slices[0].start!=r[8] || last!=r[9] ||
                       run.slices[run.count-1].cpu!=r[6] ||
                       (!recovered && (r[7]<4 || r[7]>2+2*LIVE_SLOTS || (r[7]&1))))))
        die("invalid execution receipt, grant held");
    r[0]=a->revision;
    if (rejected) r[1]=2;
    settle(a->id,r,hz,a->ms,rejected ? NULL : &run);
    if (recovered && !loss->retired) pinned_slots|=1UL<<(run.asid-BANK_ASID(0));
    a->id=0;
    active--;
    guest_idle=!active;
    return 0;
}

static Switch activate(const char *key,word hz,int backup,word scope) {
    word msg[5]={backup ? BACKUP_TICKET : POLICY_TICKET,0,0,scope<<8,0};
    char elf[FILE_LIMIT];
    if (key[1]) {
        word used=0,old=backup ? pairs[scope].standby : pairs[scope].installed;
        for (unsigned i=0;i<SERVICE_SLOTS;i++) used+=!!services[i].id;
        if (!old && used>=SERVICE_SLOTS-1) return (Switch){.status=FULL};
        space=key;
        word snapshot[3],id=begin_attempt(hz,snapshot,1);
        if (!id) {
            if (snapshot[1]!=UNFUNDED) die("expected a fresh scheduler request");
            return (Switch){.status=NO_CREDIT,.previous=backup ? pairs[scope].standby : pairs[scope].installed};
        }
        Admission *p=services;
        while (p<services+SERVICE_SLOTS && p->id) p++;
        if (p==services+SERVICE_SLOTS) die("scheduler transition already pending");
        strcpy(p->key,key);
        p->id=id;
        p->revision=snapshot[0];
        load_request(p->revision,1,msg,elf);
        p->ms=msg[1];
        p->scope=scope;
        // Native service manifests pin deadline and standby role in the
        // two argument fields. Decisions get their own inputs at K_CALL.
        if (!msg[2] || msg[2]>250 || msg[3]!=2*scope+backup) die("invalid service manifest");
        p->limit=hz*msg[2]/1000;
        msg[0]=backup ? BACKUP_TICKET : POLICY_TICKET;
        msg[3]=(scope<<8)|msg[2];
        msg[2]=id;
    }
    if (!active && wire<0) kill(guest_pid,SIGCONT);
    guest_idle=0;
    if (!transfer(guest_fd,msg,sizeof msg,1) || !send_image(elf,msg[4]))
        die("scheduler transfer interrupted, grants held");
    // Clerk completions and old-policy retirement may precede the switch.
    while (progress(hz,0)!=2) {}
    word expected=backup ? (msg[2] ? STANDBY : DISARMED) : (msg[2] ? INSTALLED : BUILTIN);
    if (transition.id!=msg[2] || (transition.status!=expected &&
        (!msg[2] || transition.status!=BAD_IMAGE))) die("unexpected scheduler transition");
    if (transition.status==INSTALLED || transition.status==STANDBY) {
        space=key;
        sqlite3_stmt *q=query("INSERT INTO policy_runs(attempt,boot,activated,live,previous)"
                              " SELECT id,?3,?4,?5,?6 FROM attempts WHERE space=?1 AND id=?2 AND state='held'");
        number(q,2,transition.id);
        number(q,3,boot_id);
        number(q,4,transition.at);
        number(q,5,transition.live);
        number(q,6,transition.previous);
        row(q);
        sql(sqlite3_finalize(q));
        if (sqlite3_changes(db)!=1) die("unknown scheduler activation");
    }
    if (transition.status!=BAD_IMAGE) {
        if (backup) pairs[scope].standby=msg[2];
        else pairs[scope].installed=msg[2];
    }
    guest_idle=!active;
    return transition;
}

static word submit(const char *key,word hz,int deferred) {
    // Apply backpressure only when all execution contexts are occupied.
    while (active && active+__builtin_popcountl(pinned_slots)>=LIVE_SLOTS) {
        if (deferred) return NO_SLOT;
        progress(hz,0);
    }
    if (!active) refresh_capacity();
    space=key;
    word snapshot[3],id=begin_attempt(hz,snapshot,1);
    if (!id) return snapshot[1];
    Admission *a=running;
    while (a->id) a++;
    strcpy(a->key,key);
    a->id=id;
    a->grace=0;
    a->revision=snapshot[0];
    word job[5];
    char elf[FILE_LIMIT];
    load_request(a->revision,1,job,elf);
    a->ms=job[1];
    if (deferred) job[1]|=DEFER;
    job[0]=id;
    if (!active && wire<0) kill(guest_pid,SIGCONT);
    guest_idle=0;
    active++;
    if (!transfer(guest_fd,job,sizeof job,1) || !send_image(elf,job[4]))
        die("dispatch interrupted, grant held");
    while (!progress(hz,id)) {}
    return 0;
}

static void release_group(word delay_ms,word grace_ms,word hz) {
    if (delay_ms>250 || grace_ms>250) die("invalid scheduling delay");
    for (unsigned i=0;i<LIVE_SLOTS;i++)
        if (running[i].id) running[i].grace=hz*grace_ms/1000;
    word msg[5]={RELEASE_TICKET,delay_ms,grace_ms};
    if (active && !transfer(guest_fd,msg,sizeof msg,1))
        die("group release interrupted, grants held");
}

// The host transports a boot-scoped request. Only the guest advances
// periods, bills the reserve and decides whether to release the queues.
static int system_command(const char *key,word hz) {
    word msg[5]={SYSTEM_TICKET},boot;
    SystemReport r={0};
    memcpy(msg+1,key+1,sizeof(SystemRequest));
    memcpy(&boot,key+1+sizeof(SystemRequest),sizeof boot);
    if (wire<0 || (msg[1]==SYS_REFUEL && boot!=boot_id)) {
        r.status=SYS_STALE;
    } else {
        if (msg[1]>SYS_REFUEL && (msg[1]<hz/100 || msg[1]>hz*2 || msg[1]>0x7fffffff ||
            !msg[2] || !msg[3] || msg[2]>msg[1] || msg[3]>msg[1]-msg[2] || msg[4]>msg[2]))
            die("invalid system allowance");
        if (!transfer(guest_fd,msg,sizeof msg,1)) die("cannot request system budget");
        while (progress(hz,0)!=4) {}
        if (!transfer(guest_fd,&r,sizeof r,0) || r.status>SYS_CONFIGURED || r.until<=r.at ||
            r.left>r.service || r.reserve_left>r.reserve || (r.waiters>>cpus))
            die("invalid system receipt");
    }
    return io(0,&boot_id,sizeof boot_id,1) && io(0,&r,sizeof r,1);
}

#include "resident.inc"

static void live(const char *mode) {
#ifdef CADET_VZ
    if (!display_mode || strcmp(mode,"vz")) die("expected VZ desktop");
#else
    if (strcmp(mode,"hvf") && strcmp(mode,"tcg")) die("choose hvf or tcg");
#endif
    if (setsid()<0) die("cannot detach storage worker");
    int yes=1;
    if (setsockopt(0,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof yes))
        die("missing REPL control socket");
#ifdef CADET_VZ
    int err=start_desktop();
#else
    int hvf=!strcmp(mode,"hvf");
    int err=disk_path ? start_disk(hvf) :
        !display_mode && !network_only && getenv("CADET_NO_NIC_FIXTURE") ?
        start_qemu(hvf,"build/native/guest.img",cpus,&guest_pid,&guest_fd) : start_network(hvf);
#endif
    if (err) die("cannot start native guest");
    atexit(stop_live);
#ifdef CADET_VZ
resume_desktop:
#endif
    do { arc4random_buf(&boot_id,sizeof boot_id); boot_id &= INT64_MAX; } while (!boot_id);
    if (network_session() || peripheral()) start_actors();
    word hello[3];
    if (!transfer(guest_fd,hello,sizeof hello,0) || hello[0]!=NATIVE_HELLO ||
        hello[1]<1000 || hello[1]>10000000000ULL || hello[2]!=183)
        die("expected native AArch64 guest");
    word hz=hello[1];
    hello[2]=guest_pid;
    guest_idle=1;
    if (!network_session() && !peripheral()) kill(guest_pid,SIGSTOP);
    if (sql_mode) {
        if (!io(0,hello,sizeof hello,1) || !io(0,&cpus,sizeof cpus,1)) return;
        resident_session(hz);
        finish_actors(hz);
        return;
    }
    if (!guest_book && !display_mode) {
        sqlite3_stmt *boot=query("INSERT INTO native_boots(boot,cpus) VALUES(?1,?2)");
        number(boot,1,boot_id);
        number(boot,2,cpus);
        row(boot);
        sql(sqlite3_finalize(boot));
    }
    // The console must never mistake the test peer for a real LAN link.
    if (display_mode) hello[0]=paired ? 0x434144455416UL : 0x434144455415UL;
    if (!io(0,hello,sizeof hello,1) || !io(0,&cpus,sizeof cpus,1)) return;
    if (display_mode) {
        if (!io(0,&boot_id,8,1)) return;
        if (!io(0,startup,sizeof startup,1)) return;
    }
    if (peripheral()) {
        resident_session(hz);
        finish_actors(hz);
#ifdef CADET_VZ
        if (replacement[1]) {
            word ticket;
            if (!transfer(guest_fd,&ticket,sizeof ticket,0) || !io(0,&ticket,sizeof ticket,1))
                die("missing kernel handoff receipt");
            memset(replacement,0,sizeof replacement);
            memset(&primary,0,sizeof primary);
            memset(retired_view,0,sizeof retired_view);
            memset(view_generation,0,sizeof view_generation);
            memset(from_space,0,sizeof from_space);
            memset(&selection,0,sizeof selection);
            goto resume_desktop;
        }
#endif
        return;
    }
    unsigned batch=0,closing=0;
    for (;;) {
        if (active) {
            struct pollfd streams[]={{0,POLLIN,0},{guest_fd,POLLIN,0}};
            int ready;
            do { ready=poll(streams,2,5000); } while (ready<0 && errno==EINTR);
            if (ready<=0) die("native guest timed out, grants held");
            if (streams[1].revents) { progress(hz,0); continue; }
        } else if (!network_session()) kill(guest_pid,SIGSTOP);

        char key[43]="@";
        if (!io(0,key+1,41,0)) break;
        if (guest_book && key[1]!=CLOSE_PREFIX && key[1]!=NETWORK_PREFIX && key[1]!=STORE_PREFIX)
            die("Station funding belongs to the guest");
        if (network_only && key[1]!=CLOSE_PREFIX && key[1]!=NETWORK_PREFIX &&
            key[1]!=STORE_PREFIX && key[1]!=REFUEL_PREFIX && key[1]!=UDP_PREFIX && key[1]!=RESUME_PREFIX)
            die("network guest accepts only network operations");
        if (key[1]==BATCH_PREFIX) {
            if (!batch) while (active) progress(hz,0);
            if (!key[2] || ++batch>LIVE_SLOTS) die("invalid group");
            key[1]='@';
            word disposition=submit(key+1,hz,1);
            if (!io(0,&disposition,sizeof disposition,1)) break;
        } else if (key[1]==RELEASE_PREFIX) {
            release_group((unsigned char)key[2],(unsigned char)key[3],hz);
            batch=0;
            word done=DONE;
            if (!io(0,&done,sizeof done,1)) break;
        } else if (batch) die("missing group release");
        else if (network_session() && key[1]==CLOSE_PREFIX) {
            // A running clerk survives the REPL. Otherwise acknowledge
            // disconnect only after the ledger has released the holds.
            if (active) {
                word held=HELD;
                io(0,&held,sizeof held,1);
            } else closing=1;
            break;
        } else if (key[1]==SYSTEM_PREFIX) {
            if (!system_command(key+1,hz)) break;
        } else if (network_session() && (key[1]==NETWORK_PREFIX || key[1]==REFUEL_PREFIX)) {
            if (!network_report(hz,key[1]==REFUEL_PREFIX)) break;
        } else if (network_only && key[1]==STORE_PREFIX) {
            if (!volume_report((unsigned char)key[2])) break;
        } else if (wire>=0 && (key[1]==UDP_PREFIX || key[1]==RESUME_PREFIX)) {
            if (!datagram(hz,key[1]==RESUME_PREFIX,7000+(unsigned char)key[2],
                          (unsigned char)key[3]+256u*(unsigned char)key[4])) break;
        } else if (key[1]==POLICY_PREFIX || key[1]==BACKUP_PREFIX) {
            word scope=(unsigned char)key[41];
            key[41]=0;
            if (scope>cpus || key[40]) die("invalid scheduler request");
            int backup=key[1]==BACKUP_PREFIX;
            key[1]=POLICY_PREFIX;
            Switch ack=activate(key+1,hz,backup,scope);
            if (!io(0,&ack,sizeof ack,1)) break;
        } else if (key[1]==WAIT_PREFIX) {
            while (find_job(key+2)) progress(hz,0);
            word done=DONE;
            if (!io(0,&done,sizeof done,1)) break;
        } else if (key[1]==ROUTE_PREFIX) {
            // The supervisor's withdrawal byte has a dedicated exchange.
            while (active) progress(hz,0);
            space=key+1;
            if (!key[2] || key[41] || !live_route(hz)) break;
        } else {
            if (!key[1] || key[41]) die("invalid native request");
            word disposition=submit(key,hz,0);
            if (!io(0,&disposition,sizeof disposition,1)) break;
        }
    }
    if (batch) release_group(0,0,hz); // admitted requests survive a dropped REPL
    while (active) progress(hz,0);
    for (word scope=0;scope<POLICY_SCOPES;scope++)
        if (pairs[scope].installed || pairs[scope].standby) activate("%",hz,0,scope);
    if (network_session()) finish_actors(hz);
    if (closing) {
        word done=DONE;
        io(0,&done,sizeof done,1);
    }
}

// The first two length-prefixed manifest fields are collection and work.
// Only the REPL decodes the version sets. Never copy the ELF to list jobs.
static void jobs(void) {
    sqlite3_stmt *q=query(
        "SELECT n.ref,coalesce(a.state,'pending'),coalesce(e.payer,p.sponsor),coalesce(a.charge_ns,0),p.source"
        " FROM native_jobs n JOIN programs p USING(space,revision)"
        " LEFT JOIN escrow e USING(space) LEFT JOIN attempts a USING(space,revision) WHERE n.space='@'||n.ref"
        " AND substr(p.source,5,length(cast(?1 AS blob)))=cast(?1 AS blob)"
        " ORDER BY a.id DESC,n.ref");
    while (row(q)) {
        const char *source=sqlite3_column_blob(q,4);
        size_t size=sqlite3_column_bytes(q,4);
        uint32_t root,len;
        if (size<8) continue;
        memcpy(&root,source,4);
        if (root!=strlen(space) || root>size-8) continue;
        memcpy(&len,source+4+root,4);
        if (!len || len>40 || len>size-8-root) continue;
        printf("%s %s %s %lld %.*s\n",sqlite3_column_text(q,0),sqlite3_column_text(q,1),
               sqlite3_column_text(q,2),sqlite3_column_int64(q,3),(int)len,source+8+root);
    }
    sql(sqlite3_finalize(q));
}

static void schedulers(void) {
    sqlite3_stmt *q=query(
        "SELECT a.id,p.sponsor,coalesce(r.status,a.state),coalesce(r.calls,0),"
        " coalesce(a.spent,0),coalesce(a.returned,0),a.hz,coalesce(a.charge_ns,0),p.source,"
        " r.activated,r.live,r.previous,r.boot,p.units,p.rate%2,f.failed_at,f.successor,f.last_ticks,"
        " t.attempt,t.failed_at,p.rate/2,u.started"
        " FROM attempts a JOIN programs p USING(space,revision)"
        " LEFT JOIN policy_runs r ON r.attempt=a.id"
        " LEFT JOIN policy_stops f ON f.attempt=a.id LEFT JOIN policy_stops t ON t.successor=a.id"
        " LEFT JOIN policy_stop_samples u ON u.attempt=a.id"
        " WHERE substr(a.space,1,1)='%' AND substr(p.source,5,length(cast(?1 AS blob)))=cast(?1 AS blob)"
        " ORDER BY a.id DESC");
    while (row(q)) {
        const char *source=sqlite3_column_blob(q,8);
        size_t size=sqlite3_column_bytes(q,8);
        uint32_t root;
        if (size<4) continue;
        memcpy(&root,source,4);
        if (root!=strlen(space) || root>=size-4) continue;
        printf("%lld %s %s",sqlite3_column_int64(q,0),sqlite3_column_text(q,1),sqlite3_column_text(q,2));
        for (int i=3;i<sqlite3_column_count(q);i++)
            if (i!=8) printf(" %lld",sqlite3_column_int64(q,i));
        printf(" %.*s\n",(int)(size-4-root),source+4+root);
    }
    sql(sqlite3_finalize(q));
}
