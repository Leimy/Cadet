// A native connection owns one QEMU process. FD 0 is a private duplex
// socket to the REPL. Losing that socket only ends the loop between jobs.
#include "../spaces/process.h"
#include "../native/route.h"
static pid_t guest_pid;
static int guest_fd=-1,guest_idle;
static void stop_live(void) {
    stop_qemu(guest_pid,guest_fd,guest_idle);
}

// A routing call has no sponsor or work snapshot. Keep the same guest
// alive, with a live supervisor frame, between proposal and decision.
static int live_route(void) {
    RouteNames names;
    RouteReply reply;
    RouteFinish finish;
    word job[5]={ROUTE_TICKET,0,0,0,sizeof names};
    if (!io(0,&names,sizeof names,0)) return 0;
    guest_idle=0;
    kill(guest_pid,SIGCONT);
    if (!transfer(guest_fd,job,sizeof job,1) || !transfer(guest_fd,&names,sizeof names,1) ||
        !transfer(guest_fd,&reply,sizeof reply,0) || reply.status!=ROUTE_RUNNING ||
        !reply.epoch || reply.asid!=3) die("missing supervisor proposal");
    // Avoid spinning four vCPUs while the operator is at the prompt.
    kill(guest_pid,SIGSTOP);
    int connected=io(0,&reply,sizeof reply,1) && io(0,&finish,sizeof finish,0);
    if (!connected) finish=(RouteFinish){reply.epoch,1};
    kill(guest_pid,SIGCONT);
    if (finish.epoch!=reply.epoch || !transfer(guest_fd,&finish,sizeof finish,1) ||
        !transfer(guest_fd,&reply,sizeof reply,0) || reply.epoch!=finish.epoch ||
        reply.asid!=3 || reply.status<ROUTE_ALLOWED || reply.status>ROUTE_REVOKED)
        die("missing supervisor decision");
    guest_idle=1;
    kill(guest_pid,SIGSTOP);
    return connected && io(0,&reply,sizeof reply,1);
}

static void live(const char *mode) {
    if (strcmp(mode,"hvf") && strcmp(mode,"tcg")) die("choose hvf or tcg");
    if (setsid()<0) die("cannot detach storage worker");
    int yes=1;
    if (setsockopt(0,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof yes))
        die("missing REPL control socket");
    if (start_qemu(!strcmp(mode,"hvf"),"build/native/guest.img",&guest_pid,&guest_fd))
        die("cannot start native guest");
    atexit(stop_live);
    word hello[3];
    if (!transfer(guest_fd,hello,sizeof hello,0) || hello[0]!=NATIVE_HELLO ||
        hello[1]<1000 || hello[1]>10000000000ULL || hello[2]!=183)
        die("expected native AArch64 guest");
    word hz=hello[1];
    hello[2]=guest_pid;
    guest_idle=1;
    kill(guest_pid,SIGSTOP);
    if (!io(0,hello,sizeof hello,1)) return;

    char key[42]="@";
    while (io(0,key+1,sizeof key-1,0)) {
        if (key[1]==ROUTE_PREFIX) {
            if (!live_route()) break;
            continue;
        }
        if (!key[1] || key[sizeof key-1]) die("invalid native request");
        space=key;
        word snapshot[3];
        word attempt=begin_attempt(hz,snapshot,1);
        if (!attempt) {
            if (!io(0,&snapshot[1],sizeof(word),1)) break;
            continue;
        }

        word job[5],receipt[6];
        char elf[FILE_LIMIT];
        load_request(snapshot[0],1,job,elf);
        // The attempt ID is unique across launches, even for two jobs
        // whose private SQLite revisions both start at one.
        job[0]=attempt;
        guest_idle=0;
        kill(guest_pid,SIGCONT);
        word loaded;
        if (!transfer(guest_fd,job,sizeof job,1) || !transfer(guest_fd,elf,job[4],1) ||
            !transfer(guest_fd,&loaded,sizeof loaded,0) || loaded!=attempt)
            die("dispatch interrupted, grant held");

        // The client may vanish on either side of this acknowledgement.
        // Always finish recording the guest's receipt before checking EOF.
        int connected=io(0,&snapshot[1],sizeof(word),1);
        if (!transfer(guest_fd,receipt,sizeof receipt,0) || receipt[0]!=attempt)
            die("missing guest receipt, grant held");
        guest_idle=1;
        kill(guest_pid,SIGSTOP);
        receipt[0]=snapshot[0];
        if (receipt[1]==3 && !receipt[4]) receipt[1]=2; // rejected ELF
        settle(attempt,receipt,hz,job[1]);
        word done=DONE;
        if (!connected || !io(0,&done,sizeof done,1)) break;
    }
}

// The first two length-prefixed manifest fields are collection and work.
// Only the REPL decodes the version sets. Never copy the ELF to list jobs.
static void jobs(void) {
    sqlite3_stmt *q=query(
        "SELECT n.ref,coalesce(a.state,'pending'),p.sponsor,coalesce(a.charge_ns,0),p.source"
        " FROM native_jobs n JOIN programs p USING(space,revision)"
        " LEFT JOIN attempts a USING(space,revision) WHERE n.space='@'||n.ref"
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
