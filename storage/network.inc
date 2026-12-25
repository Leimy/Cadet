#include "affine.inc"
#include "../display/desktop-book.h"
#include <CommonCrypto/CommonDigest.h>

// The guest supplies the digest for programs loaded from a Space.
static void desktop_book(DeskRequest *q,DeskReply *r) {
    word msg[5]={DESK_SELECTOR};
    q->boot=boot_id;
    if (!transfer(guest_fd,msg,sizeof msg,1) || !transfer(guest_fd,q,sizeof *q,1) ||
        !transfer(guest_fd,r,q->op==D_STATS ? 24 : sizeof *r,0))
        die("desktop bookkeeper unavailable");
}
static void desktop_grant(Refuel *r,word op,word epoch,GrantReply *out) {
    DeskRequest q={.op=op,.ms=r->ms,.epoch=epoch};
    DeskReply answer;
    if (op>INSPECT || r->sponsor[40] || r->ref[40]) die("invalid grant");
    memcpy(q.sponsor,r->sponsor,41);
    memcpy(q.ref,r->ref,41);
    if (op==DIRECT || op==GIVE) {
        if (r->slot>=MEMBERS || !group->names[r->slot]) die("invalid target");
        q.slot=r->slot+(group==&uplink ? MEMBERS : 0);
        strcpy(q.actor,group->names[r->slot]);
        ResidentImage *image=&group->images[r->slot];
        if (group!=&primary || !from_space[r->slot])
            CC_SHA256(image->elf,(CC_LONG)image->size,q.digest);
    } else if (op==RESERVE) arc4random_buf(q.entropy,sizeof q.entropy);
    desktop_book(&q,&answer);
    group->report.status=answer.status;
    group->report.attempt=answer.id;
    out->epoch=answer.epoch;
    memcpy(out->ticket,answer.ticket,40);
}

// The kernel closes a spent grant before exposing zero. An unspent
// balance can be released only by the final retirement receipt.
static void settle_network(unsigned i,word left,word hz) {
    const char *saved=space;
    Funding *g=&group->report.grants[i];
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
    sql(sqlite3_bind_text(q,9,group->names[i],-1,SQLITE_STATIC));
    row(q);
    sql(sqlite3_finalize(q));
    if (sqlite3_changes(db)!=1) die("network receipt did not settle");
    space=saved;
}

static unsigned blocked_actor(void) {
    for (unsigned i=0;i<MEMBERS;i++) if (!group->report.sample.left[i]) return i;
    return MEMBERS;
}

// Both explicit retirement and a provider's own exit carry the final
// kernel receipt. Settle the unused allowance exactly once.
static void finish_view(unsigned i,word left,word hz) {
    word *r=retired_view[i];
    if (r[0] || !transfer(guest_fd,r,sizeof retired_view[i],0) || r[0]!=view_id(i) ||
        r[5]>left || (left && r[7]!=ACTOR_ID(STACK_SLOT(i))) ||
        r[4]!=group->report.grants[i].ticks-r[5]) die("invalid display retirement");
    (void)hz; // The issuer already settled the retirement before replying.
    group->report.sample.left[i]=0;
}

// The serial barrier returns even if the packet is stuck mid-stack.
// progress() can settle concurrent clerk and policy receipts first.
static void network_command(word hz,word target,word ticks,word command,byte *data,unsigned len) {
    // A remote peer can be offline or unfunded indefinitely. A paired
    // sample must never hold the serial endpoint waiting for a response.
    word msg[5]={selector(),(paired || peripheral()) ? group->packets : group->packets+group->report.pending,target,ticks,command};
    int resolving=display_mode && command==DISPLAY_SPACE;
    if (resolving) target=0; // fresh vs pinned, never credit
    int installing=display_mode && command==DISPLAY_RESTART;
    if (installing) {
        unsigned i=(unsigned)ticks-1;
        if (!i || i>=residents || target>3 || !len || len>FILE_LIMIT) die("invalid display installation");
        msg[2]=((word)len<<2)|target;
        target=0; // an input selection, never a grant
    }
    if (!transfer(guest_fd,msg,sizeof msg,1) ||
        !(installing ? send_image((const char *)data,len) : transfer(guest_fd,data,len,1)))
        die("missing network session");
    if (resolving && !transfer(guest_fd,&selection,sizeof selection,0))
        die("missing guest program selection");
    if (installing || resolving) {
        word next;
        unsigned i=(unsigned)ticks-1;
        if (!transfer(guest_fd,&next,8,0)) die("missing display load result");
        if (!next) group->report.status=15; // rejected, keep the previous receipt and image
        else {
            if (next!=view_id(i)+(1UL<<32)) die("display restart failed");
            group->report.status=7;
            view_generation[i]++;
            memset(retired_view[i],0,sizeof retired_view[i]);
            memset(&group->report.grants[i],0,sizeof group->report.grants[i]);
        }
    }
    if (display_mode && command==DISPLAY_RETIRE) {
        unsigned i=(unsigned)ticks-1;
        if (i<1 || i>=residents) die("invalid display client");
        finish_view(i,group->report.sample.left[i],hz);
    }
    if (sql_mode && command==BOOK_CONTROL) {
        if (!transfer(guest_fd,&account_reply,sizeof account_reply,0)) die("guest ledger offline");
        group->report.status=account_reply.status;
        group->report.attempt=account_reply.id;
    }
    int reply;
    do { reply=progress(hz,0); } while (reply!=3 && reply!=5);
    group->report.blocked=reply==5;
    if (group->report.blocked) {
        // A renewal was accepted but we have no parked sample yet. Keep
        // the upper bound for settlement. Never display it as a reading.
        if (target) group->report.sample.left[target-1]=ticks;
        return;
    }
    Sample s={0};
    if (!transfer(guest_fd,&s,SAMPLE_BYTES(cpus),0) || s.frames<group->report.sample.frames ||
        s.received<group->report.sample.received || s.frames>s.received ||
        ((!paired || initiator) && s.frames>group->packets+group->report.pending+sql_retired))
        die("invalid network sample");
    if (guest_book) {
        for (unsigned i=0;i<MEMBERS;i++) {
            Funding *g=&group->report.grants[i];
            word receipt[2];
            if (!transfer(guest_fd,receipt,sizeof receipt,0) || !receipt[0] || receipt[1]<s.left[i])
                die("invalid guest grant");
            g->id=receipt[0];
            g->ticks=receipt[1];
            strcpy(g->sponsor,i==APPLICATION_SLOT ? "service" : "interface");
        }
        group->report.pending=s.received>s.frames;
    }
    if (sql_mode || guest_book) {
        // The guest issuer and ledger own all grants and receipts.
        group->report.sample=s;
        return;
    }
    word exited=0;
    if (display_mode && group==&primary) {
        if (!transfer(guest_fd,&exited,8,0) || (exited&~14UL)) die("invalid exit mask");
    }
    for (unsigned i=0;i<MEMBERS;i++) {
        word limit=i+1==target ? ticks : group->report.sample.left[i];
        if (exited&(1UL<<i)) {
            if (s.left[i]) die("exit with live grant");
            finish_view(i,limit,hz);
            continue;
        }
        if (s.left[i]>limit) die("network grant mismatch");
        if (!display_mode && limit && !s.left[i]) settle_network(i,0,hz);
    }
    group->report.sample=s;
    if (paired && !initiator) group->report.pending=s.received>s.frames;
    if (s.frames<msg[1] && blocked_actor()==MEMBERS) die("incomplete network sample");
}

static void sample_network(word hz,word target,word ticks) {
    network_command(hz,target,ticks,0,NULL,0);
}

static void resident_grant(word hz,Refuel *r,word op,word epoch,GrantReply *out) {
    group->report.boot=boot_id;
    group->report.pid=guest_pid;
    group->report.frequency=hz;
    group->report.status=group->report.attempt=0;
    word target=0,ticks=0;
    if (r) {
        if (display_mode) desktop_grant(r,op,epoch,out);
        else resident_ledger(r,hz,op,epoch,out);
        if (display_mode && group==&primary && group->report.status!=FUNDED) return;
        if (group->report.status==FUNDED) {
            Funding *g=&group->report.grants[r->slot];
            g->id=group->report.attempt;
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
    resident_grant(hz,renew ? &r : NULL,DIRECT,1,NULL);
    return io(0,&group->report,sizeof group->report,1);
}

static int blocked_reply(void) {
    unsigned i=blocked_actor();
    word result[]={BLOCKED,group->report.pending,group->report.blocked ? MEMBERS+1 : i,
                   !group->report.blocked && i<MEMBERS ? group->report.grants[i].id : 0};
    return io(0,result,sizeof result,1);
}
