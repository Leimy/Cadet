// The Station application's private database. Only bounded proposals and
// paginated reads cross UDP. All statements and transactions originate here.
#include <string.h>
#include "../sql/channel.h"
#include "stack.h"

typedef unsigned long Word;
extern Word space_decide(Word,Word,Word,Word,Word,Word);
static _Alignas(16) unsigned char heap[1536*1024];
static sqlite3 *db;
static char identity[33];
static sqlite3_int64 head;
static char children[2][33];
static int child_disk;
uint64_t epoch;

static int execute(const char *sql) {
    return sqlite3_exec(db,sql,NULL,NULL,NULL);
}

static sqlite3_stmt *prepare(const char *sql) {
    sqlite3_stmt *s=NULL;
    if (sqlite3_prepare_v2(db,sql,-1,&s,NULL)!=SQLITE_OK) return NULL;
    return s;
}

// Only a bounded progress report crosses the serial link. Publish the
// length last, after recovery or the transaction's durable commit point.
static void report(int rc) {
    char buf[176]={0};
    if (rc) sqlite3_snprintf(sizeof buf,buf,"error %d",rc);
    else sqlite3_snprintf(sizeof buf,buf,"%s %lld %llu %llu %llu %s",
        identity,head,(unsigned long long)io.reads,(unsigned long long)io.writes,
        (unsigned long long)io.flushes,sqlite3_libversion());
    memcpy((void *)(ABOVE_OUT+8),buf,sizeof buf);
    release_word(ABOVE_OUT,strlen(buf));
}

static int open_space(void) {
    int rc=sqlite3_config(SQLITE_CONFIG_HEAP,heap,(int)sizeof heap,64);
    if (!rc) rc=sqlite3_initialize();
    if (!rc) rc=sqlite3_open_v2("main.db",&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,"cadet");
    if (rc) return rc;
    rc=execute("PRAGMA synchronous=FULL; PRAGMA journal_mode=DELETE;"
               "BEGIN IMMEDIATE;"
               "CREATE TABLE IF NOT EXISTS identity(id TEXT PRIMARY KEY);"
               "CREATE TABLE IF NOT EXISTS projections(pool INTEGER PRIMARY KEY,child TEXT UNIQUE NOT NULL);"
               "CREATE TABLE IF NOT EXISTS tip(key TEXT PRIMARY KEY,rev INTEGER UNIQUE NOT NULL,"
               "operation TEXT NOT NULL,value TEXT)");
    if (rc) return rc;
    sqlite3_stmt *s=prepare("INSERT INTO identity SELECT lower(hex(?1)) WHERE NOT EXISTS(SELECT 1 FROM identity)");
    if (!s) return SQLITE_ERROR;
    rc=sqlite3_bind_blob(s,1,(const void *)ABOVE_IN,16,SQLITE_STATIC);
    if (!rc && sqlite3_step(s)!=SQLITE_DONE) rc=sqlite3_errcode(db);
    sqlite3_finalize(s);
    if (rc || (rc=execute("COMMIT"))) return rc;
    s=prepare("SELECT id,(SELECT coalesce(max(rev),0) FROM tip) FROM identity");
    if (!s || sqlite3_step(s)!=SQLITE_ROW || sqlite3_column_bytes(s,0)!=32) return SQLITE_CORRUPT;
    memcpy(identity,sqlite3_column_text(s,0),32);
    head=sqlite3_column_int64(s,1);
    rc=sqlite3_step(s);
    sqlite3_finalize(s);
    if (rc!=SQLITE_DONE || head<0) return SQLITE_CORRUPT;
    s=prepare("SELECT pool,child FROM projections");
    if (!s) return SQLITE_ERROR;
    while ((rc=sqlite3_step(s))==SQLITE_ROW) {
        int i=sqlite3_column_int(s,0);
        if (i<0 || i>1 || sqlite3_column_bytes(s,1)!=32) return SQLITE_CORRUPT;
        memcpy(children[i],sqlite3_column_text(s,1),32);
    }
    sqlite3_finalize(s);
    if (rc!=SQLITE_DONE) return rc;
    s=prepare("PRAGMA application_id");
    if (!s || sqlite3_step(s)!=SQLITE_ROW) return SQLITE_ERROR;
    child_disk=sqlite3_column_int(s,0)==0x43445031;
    sqlite3_finalize(s);
    s=prepare("PRAGMA quick_check");
    if (!s || sqlite3_step(s)!=SQLITE_ROW || strcmp((const char *)sqlite3_column_text(s,0),"ok"))
        return SQLITE_CORRUPT;
    return sqlite3_finalize(s);
}

void station_open(void) {
    int rc=open_space();
    report(rc);
    if (rc) for (;;) cadet_wait();
}

static int number(const char *p,sqlite3_int64 *out) {
    if (!*p) return 0;
    *out=0;
    for (;*p;p++) {
        int d=*p-'0';
        if (d<0 || d>9 || *out>(INT64_MAX-d)/10) return 0;
        *out=*out*10+d;
    }
    return 1;
}

// Ordinary reads require a stable cut. Followers of an immutable result
// stream can advance over intervening claims, since finish gets a new rev.
static const char *page(sqlite3_int64 cut,sqlite3_int64 after,char *out,int follow) {
    if (after && ((!follow && cut!=head) || after>head)) return "retry";
    sqlite3_stmt *s=prepare("SELECT rev,key,operation,coalesce(value,'!') FROM tip "
                            "WHERE rev>?1 ORDER BY rev LIMIT 3");
    if (!s) return "offline";
    sqlite3_snprintf(1400,out,"%s %lld",identity,head);
    int rc=sqlite3_bind_int64(s,1,after);
    if (!rc) while ((rc=sqlite3_step(s))==SQLITE_ROW) {
        size_t n=strlen(out);
        int key=sqlite3_column_bytes(s,1),op=sqlite3_column_bytes(s,2),value=sqlite3_column_bytes(s,3);
        if (key>64 || op>96 || value>1296) { rc=SQLITE_CORRUPT; break; }
        // Include four separators, the decimal revision and trailing NUL.
        size_t digits=1;
        for (sqlite3_int64 v=sqlite3_column_int64(s,0);v>=10;v/=10) digits++;
        if (n+digits+key+op+value+5>1400) {
            rc=n>52 ? SQLITE_DONE : SQLITE_TOOBIG;
            break;
        }
        sqlite3_snprintf(1400-n,out+n,";%lld %s %s %s",sqlite3_column_int64(s,0),
            sqlite3_column_text(s,1),sqlite3_column_text(s,2),sqlite3_column_text(s,3));
    }
    sqlite3_finalize(s);
    return rc==SQLITE_DONE ? out : "offline";
}

// A carrier order is the Linda tuple [:packed depot units cartons].
// Only positive, canonical counts in the guest's signed integer range.
static int positive(const char *start,const char *end) {
    if (end<=start || *start=='0' || end-start>19) return 0;
    for (const char *p=start;p<end;p++) if (*p<'0' || *p>'9') return 0;
    return end-start<19 || memcmp(start,"9223372036854775807",19)<=0;
}

static int packed(const char *value) {
    if (strncmp(value,"spacked_s",9)) return 0;
    const char *units=strchr(value+9,'_');
    if (!units || units==value+9 || units[1]!='i') return 0;
    const char *boxes=strchr(units+2,'_');
    return boxes && boxes[1]=='i' && positive(units+2,boxes) &&
        positive(boxes+2,value+strlen(value));
}

extern Word ship_decide(Word,Word,Word,Word,Word,Word,Word,Word,Word);

// Called under the same BEGIN IMMEDIATE as the ticket lookup and INSERT.
// The manifest row *is* the simulated dispatch and its durable receipt.
static const char *dispatch(const char *key,const char *op,const char *value,
                            Word state,Word rev,Word seen,int same_worker,const char *old,
                            char *out) {
    sqlite3_stmt *s=prepare("SELECT rev,operation,value FROM tip WHERE key=?1");
    const char *result="offline";
    if (!s || sqlite3_bind_text(s,1,key,-1,SQLITE_STATIC)) goto done;
    int rc=sqlite3_step(s);
    if (rc!=SQLITE_ROW && rc!=SQLITE_DONE) goto done;
    sqlite3_int64 tracking=0;
    int same=0;
    if (rc==SQLITE_ROW) {
        tracking=sqlite3_column_int64(s,0);
        const char *id=(const char *)sqlite3_column_text(s,1);
        const char *order=(const char *)sqlite3_column_text(s,2);
        same=id && order && !strcmp(id,op) && !strcmp(order,value);
    }
    switch (ship_decide(state,rev,seen,head,same_worker,packed(old),
                        !strcmp(old,value),tracking,same)) {
    case 0: result=NULL; break; // authorize one insert
    case 1: sqlite3_snprintf(1400,out,"duplicate %lld",tracking); result=out; break;
    case 2: result="stale"; break;
    case 4: result="conflict"; break;
    case 5: result="unpacked"; break;
    }
done:
    sqlite3_finalize(s);
    return result;
}

// A managed tuple uses the same tip row and revision sequence as every
// other Space value. Its operation field is also the last request receipt.
// ticket SPACE take|move|finish|ship EXPECTED KEY PREVIOUS WORKER VALUE
extern Word ticket_decide(Word,Word,Word,Word,Word,Word,Word,Word,Word);
static int worker(const char *name) {
    size_t n=strlen(name);
    return n && n<=24 && strspn(name,"abcdefghijklmnopqrstuvwxyz0123456789")==n;
}

// Only the warehouse image mints order keys, during settlement.
static int order_key(const char *key) {
#ifdef CADET_WAREHOUSE
    if (!strncmp(key,"order-",6)) {
        const char *p=key+6;
        size_t n=strspn(p,"0123456789");
        return n && p[n]=='-' && p[n+1] && !p[n+1+strspn(p+n+1,"0123456789")];
    }
#else
    (void)key;
#endif
    return 0;
}

static const char *stage(char **f,sqlite3_int64 cursor,sqlite3_int64 cut,sqlite3_int64 base,char *out,int ticket,const char *lane) {
    sqlite3_int64 version=0,rev=0;
    int present=0,remove=!strcmp(f[7],"!");
    const char *op=f[6],*value=f[7];
    char receipt[97],held[241],shipment[65];
    const char *key=f[4];
    int shipping=ticket && !strcmp(f[2],"ship");
    unsigned action=0;
    if (strcmp(f[1],identity)) return "wrong-space";
    if (strlen(f[4])>64 || (strlen(f[7])>240 && !ticket)) return "invalid";
    if (ticket) {
        action=!strcmp(f[2],"take") ? 1 : !strcmp(f[2],"move") ? 2 :
               !strcmp(f[2],"finish") ? 3 : shipping ? 4 : 0;
        if (!action || !base || (!order_key(key) && (strncmp(key,"tuple-",6) || !number(key+6,&version))) ||
            !worker(f[5]) || !worker(f[6]) || !strcmp(f[6],"none") ||
            (action==1)!=(!strcmp(f[5],"none")) || remove ||
            (action<3 && strcmp(value,"-")) ||
            (shipping && (strlen(key)>55 || strcmp(f[5],f[6])))) return "invalid";
        if (strlen(value)>240) {
            // Single-packet, indexed image. The ticket number fixes the
            // position and the maximum holder length keeps reads bounded.
            if (action!=3 || strncmp(key,"tuple-",6) || version<1 || version>240 ||
                strlen(f[5])>8 || strlen(f[6])>8) return "invalid";
            char prefix[32];
            sqlite3_snprintf(sizeof prefix,prefix,"spixels_i%lld_s",version-1);
            if (strncmp(value,prefix,strlen(prefix)) ||
                strlen(value+strlen(prefix))!=1280 ||
                strspn(value+strlen(prefix),"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")!=1280)
                return "invalid";
        }
        if (shipping) {
            sqlite3_snprintf(sizeof shipment,shipment,"dispatch-%s",key);
            sqlite3_snprintf(sizeof receipt,receipt,"dispatch-%lld",base);
        } else if (lane) {
            sqlite3_snprintf(sizeof receipt,receipt,"ticket-finish-%lld-%s-%s-%s",base,f[5],f[6],lane);
        } else sqlite3_snprintf(sizeof receipt,receipt,"ticket-%s-%lld-%s-%s",f[2],base,f[5],f[6]);
        op=receipt;
    } else if (order_key(key) || (!strncmp(key,"dispatch-",9) && order_key(key+9))) return "managed";
    else if (!strncmp(key,"dispatch-tuple-",15) && number(key+15,&version)) return "managed";
    else if (strlen(op)>96 || !strncmp(op,"ticket-",7) || !strncmp(op,"dispatch-",9) ||
               (f[5][0]!='0' && f[5][0]!='1') || f[5][1]!='-' || !number(f[5]+2,&version))
        return "invalid";
    const char *result="offline";
    sqlite3_stmt *s=prepare("SELECT rev,operation,value FROM tip WHERE key=?1");
    if (!s || sqlite3_bind_text(s,1,f[4],-1,SQLITE_STATIC)) goto done;
    int rc=sqlite3_step(s);
    if (rc!=SQLITE_ROW && rc!=SQLITE_DONE) goto done;
    const char *prior="",*old=NULL;
    if (rc==SQLITE_ROW) {
        rev=sqlite3_column_int64(s,0);
        present=sqlite3_column_type(s,2)!=SQLITE_NULL;
        prior=(const char *)sqlite3_column_text(s,1);
        old=(const char *)sqlite3_column_text(s,2);
        if (!prior || (present && !old)) goto done;
    }
    int managed=!strncmp(prior,"ticket-",7);
    if (ticket) {
        if (!present) { result="stale"; goto done; }
        unsigned state=!managed ? 0 : !strncmp(prior,"ticket-finish-",14) ? 2 : 1;
        const char *owner=managed ? strrchr(prior,'-')+1 : "";
        if (shipping) {
            key=shipment;
            result=dispatch(key,op,value,state,rev,base,!strcmp(owner,f[5]),old,out);
            if (result) goto done;
            result="offline";
        } else {
            Word decision=ticket_decide(state,action,rev,base,cursor,!strcmp(owner,f[5]),
                                        !strcmp(f[5],f[6]),!strcmp(prior,op),action!=3 || !strcmp(old,value));
            if (decision==1) {
                sqlite3_snprintf(1400,out,"duplicate %lld",rev);
                result=out;
                goto done;
            }
            if (decision) {
                result=decision==2 ? "stale" : decision==3 ? "closed" : "conflict";
                goto done;
            }
            if (action==3) {
                char expected[40];
                sqlite3_snprintf(sizeof expected,expected,"sworking_srect_i%lld",version-1);
                if ((strlen(value)>240) != (!strcmp(old,expected))) { result="conflict"; goto done; }
            }
            if (action==3 && order_key(key)) {
                const char prefix[]="sworking_spick_seast_i";
                sqlite3_int64 qty;
                if (strncmp(old,prefix,sizeof prefix-1) || !number(old+sizeof prefix-1,&qty)
                    || qty<1 || qty>100) goto done;
                sqlite3_snprintf(sizeof held,held,"spacked_seast_i%lld_i%lld",qty,(qty+9)/10);
                if (strcmp(value,held)) { result="conflict"; goto done; }
            }
            // Preserve the input until finish replaces it with the result.
            // Copy before finalizing the SQLite statement that owns old.
            if (action!=3) {
                const char *prefix=action==1 ? "sworking_" : "";
                if (strlen(prefix)+strlen(old)>240) { result="invalid"; goto done; }
                sqlite3_snprintf(sizeof held,held,"%s%s",prefix,old);
                value=held;
            }
        }
    } else {
        if (managed || !strncmp(prior,"dispatch-",9)) { result="managed"; goto done; }
        if (!strcmp(prior,op)) {
            result=(present ? !strcmp(old,value) : remove) ? "already" : "conflict";
            goto done;
        }
        if (cut!=cursor) { result="retry"; goto done; }
        if (base>cursor || cursor==INT64_MAX) { result="invalid"; goto done; }
        switch (space_decide(f[5][0]=='1',present,remove,version,base,rev)) {
        case 0: break;
        case 1: result="deleted"; goto done;
        case 2: result="changed"; goto done;
        case 3: result="occupied"; goto done;
        default: result="invalid"; goto done;
        }
    }
    sqlite3_finalize(s);
    s=prepare(shipping ? "INSERT INTO tip(key,rev,operation,value) VALUES(?1,?2,?3,?4)" :
                         "INSERT OR REPLACE INTO tip(key,rev,operation,value) VALUES(?1,?2,?3,?4)");
    if (!s || sqlite3_bind_text(s,1,key,-1,SQLITE_STATIC) ||
        sqlite3_bind_int64(s,2,cursor+1) || sqlite3_bind_text(s,3,op,-1,SQLITE_STATIC) ||
        (!remove && sqlite3_bind_text(s,4,value,-1,SQLITE_STATIC)) || sqlite3_step(s)!=SQLITE_DONE)
        goto done;
    sqlite3_finalize(s);
    s=NULL;
    return NULL; // Staged. Only the transaction owner may report success.
done:
    sqlite3_finalize(s);
    return result;
}

static const char *rollback(const char *why) {
    if (!sqlite3_get_autocommit(db)) execute("ROLLBACK");
    return why;
}

static const char *change(char **f,sqlite3_int64 cut,sqlite3_int64 base,char *out,int ticket) {
    if (execute("BEGIN IMMEDIATE")) return "offline";
    const char *result=stage(f,head,cut,base,out,ticket,NULL);
    if (result) return rollback(result);
    if (execute("COMMIT")) return rollback("offline");
    head++;
#ifdef CADET_ORDER_CUT
    if (ticket && order_key(f[4])) { report(0); for (;;) cadet_wait(); }
#endif
#ifdef CADET_DISPATCH_CUT
    // Test image only. Signal durable commit before constructing any reply.
    if (ticket && !strcmp(f[2],"ship")) { report(0); for (;;) cadet_wait(); }
#endif
    sqlite3_snprintf(1400,out,"stored %lld",head);
    return out;
}

// Wire compression is private to paint batches. Expand into the ordinary
// canonical ticket value before comparing identities or touching SQLite.
extern void paint_unpack(const char *,Word,char *,Word *);
static int expand_pixels(char *out,sqlite3_int64 key,const char *p) {
    const char *alphabet="0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    if (key<1 || key>240) return 0;
    sqlite3_snprintf(32,out,"spixels_i%lld_s",key-1);
    out+=strlen(out);
    if (*p=='-') {
        char block[1280]={0};
        size_t size=strlen(p);
        if (size>sizeof block) return 0;
        memcpy(block,p,size);
        Word valid;
        paint_unpack(block,size,out,&valid);
        out[1280]=0;
        return valid==1;
    }
    unsigned used=0;
    while (*p) {
        unsigned run=1;
        if (*p=='_') {
            if (!p[1] || !p[2] || !p[3]) return 0;
            const char *a=strchr(alphabet,p[1]), *b=strchr(alphabet,p[2]);
            if (!a || !b) return 0;
            run=(unsigned)(a-alphabet)*62+(unsigned)(b-alphabet);
            if (run<=4) return 0;
            p+=3;
        }
        if (!strchr(alphabet,*p) || run>1280-used) return 0;
        memset(out+used,*p++,run);
        used+=run;
    }
    out[used]=0;
    return used==1280;
}

// batch SPACE ACTION number,revision,worker[,target or value];...
// A single commit publishes all winners. Each rejected proposal has its
// own status. A malformed row or storage error cancels the entire packet.
static const char *tickets(char *space,char *out,const char *pool) {
    char *action=strchr(space,' ');
    if (!action) return "invalid";
    *action++=0;
    char *row=strchr(action,' ');
    if (!row) return "invalid";
    *row++=0;
    int take=!strcmp(action,"take"),move=!strcmp(action,"move");
    int gather=!strcmp(action,"gather");
    int paint=gather || !strcmp(action,"paint");
    if (paint) action="finish";
    if (!take && !move && strcmp(action,"finish")) return "invalid";
    if (strcmp(space,identity)) return "wrong-space";
    sqlite3_int64 ids[32],cursor=head;
    unsigned count=0,used=0;
    if (execute("BEGIN IMMEDIATE")) return "offline";
    while (row) {
        char *next=strchr(row,';');
        if (next) *next++=0;
        char *rev=strchr(row,',');
        if (!rev || count==32) return rollback("invalid");
        *rev++=0;
        char *who=strchr(rev,',');
        if (!who) return rollback("invalid");
        *who++=0;
        char *extra=strchr(who,',');
        if (take ? extra!=NULL : extra==NULL) return rollback("invalid");
        if (extra) *extra++=0;
        sqlite3_int64 base;
        if (!number(row,&ids[count]) || row[0]=='0' || !number(rev,&base) ||
            (!take && (!*extra || extra[strspn(extra,
             "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")])))
            return rollback("invalid");
        for (unsigned i=0;i<count;i++) if (ids[i]==ids[count]) return rollback("invalid");
        char key[32];
        sqlite3_snprintf(sizeof key,key,"tuple-%lld",ids[count++]);
        static char expanded[1312];
        if (paint) {
            if (!expand_pixels(expanded,ids[count-1],extra)) return rollback("invalid");
            extra=expanded;
        }
        // A projected ticket stays with the guest pool through finish.
        // The worker suffix is provenance, never substitute authority.
        const char *lane=NULL;
        if (gather) {
            sqlite3_int64 index;
            int local=!strncmp(who,"local",5);
            if ((pool && strcmp(pool,local?"local":"peer")) || (!local && strncmp(who,"peer",4))) return rollback("invalid");
            char *suffix=who+(local ? 5 : 4);
            if (!*suffix || *suffix=='0' || !number(suffix,&index) ||
                index<1 || index>(local ? 8 : 32)) return rollback("invalid");
            lane=who;
            who=local ? "local" : "peer";
        }
        char *f[]={"ticket",space,action,rev,key,take?"none":who,move?extra:who,
                   take||move?"-":extra};
        // Only duplicate receipts write to scratch. No carrier or warehouse
        // operations are legal here. A reply entry is at most 29 characters.
        static char scratch[1400];
        const char *r=stage(f,cursor,0,base,scratch,1,lane);
        if (!r) {
            sqlite3_snprintf(sizeof scratch,scratch,"stored %lld",++cursor);
            r=scratch;
        } else if (r!=scratch && strcmp(r,"stale") && strcmp(r,"closed") && strcmp(r,"conflict"))
            return rollback(r);
        if (used) out[used++]=';';
        sqlite3_snprintf(1400-used,out+used,"%s",r);
        used+=strlen(r);
        row=next;
    }
    if (execute("COMMIT")) return rollback("offline");
    head=cursor;
    return out;
}

#ifdef CADET_WAREHOUSE
#include "../warehouse/row.inc"
extern void widget_station(WidgetState *,WidgetWord,WidgetWord,WidgetWord,
                           WidgetWord,WidgetWord,WidgetWord *,const unsigned char *);
// The actor handles one request at a time. Keep the incoming batch separate
// from the previous receipt until Escrow accepts the entire request.
static unsigned char batch[100];
static void book(WidgetState *s,WidgetWord op,WidgetWord who,WidgetWord gen,
                 WidgetWord id,WidgetWord qty,WidgetWord *result) {
    widget_station(s,op,who,gen,id,qty,result,batch);
}
static int publish_orders(const WidgetState *state,const WidgetWord *arg) {
    if (arg[0]!=2) return 1;
#ifdef CADET_ORDER_ROLLBACK
    // Force dirty inventory out under the rollback journal before any ticket.
    if (sqlite3_db_cacheflush(db)!=SQLITE_OK) return 0;
    report(0);
    for (;;) cadet_wait();
#endif
    for (unsigned i=0;i<sizeof state->items && state->items[i];i++) {
        if (head>=INT64_MAX-i) return 0;
        char key[48],value[32];
        sqlite3_snprintf(sizeof key,key,"order-%llu-%u",(unsigned long long)arg[2],i+1);
        sqlite3_snprintf(sizeof value,value,"spick_seast_i%u",(unsigned)state->items[i]);
        sqlite3_stmt *s=prepare("INSERT INTO tip(key,rev,operation,value) VALUES(?1,?2,'sale',?3)");
        int ok=s && !sqlite3_bind_text(s,1,key,-1,SQLITE_STATIC) &&
            !sqlite3_bind_int64(s,2,head+i+1) && !sqlite3_bind_text(s,3,value,-1,SQLITE_STATIC) &&
            sqlite3_step(s)==SQLITE_DONE;
        sqlite3_finalize(s);
        if (!ok) return 0;
    }
    return 1;
}
static const char *inventory(char **f,char *out) {
    if (strcmp(f[1],identity)) return "wrong-space";
    WidgetWord args[5],result;
    for (unsigned i=0;i<5;i++) {
        sqlite3_int64 value;
        if (!number(f[i+2],&value)) return "invalid";
        args[i]=value;
    }
    memset(batch,0,sizeof batch);
    unsigned count=0;
    for (char *line=f[7];line;) {
        if (args[0]!=2 || count>=sizeof batch) return "invalid";
        char *next=strchr(line,'-');
        if (next) *next++=0;
        sqlite3_int64 qty;
        if (!number(line,&qty) || qty<1 || qty>100) return "invalid";
        batch[count++]=qty;
        line=next;
    }
    WidgetState state={.field={1}};
    if (!widgets(identity,book,&state,args,&result,publish_orders)) return "offline";
    if (result==0 && count) {
        head+=count;
#ifdef CADET_ORDER_CUT
        report(0);
        for (;;) cadet_wait();
#endif
    }
    // Do not expose a different holder's identity.
    sqlite3_snprintf(1400,out,"%llu %llu %llu %llu %llu",
        (unsigned long long)result,(unsigned long long)state.field[0],
        (unsigned long long)state.field[2],(unsigned long long)state.field[3],
        (unsigned long long)state.field[5]);
    return out;
}
#endif

// Directory entries are metadata, independent of the image revision
// stream. Only a newly seeded render can register its two child volumes.
static const char *project(char **f,sqlite3_int64 cut) {
    int pool=!strcmp(f[3],"local");
    if (strcmp(identity,f[1]) || (!pool && strcmp(f[3],"peer")) ||
        strlen(f[2])!=32 || strspn(f[2],"0123456789abcdef")!=32 || !strcmp(f[2],identity))
        return "invalid";
    if (*children[pool]) return !strcmp(children[pool],f[2]) ? "linked" : "conflict";
    if (cut!=head || cut<241 || cut>281 || !strcmp(children[!pool],f[2])) return "stale";
    sqlite3_stmt *s=prepare("INSERT INTO projections SELECT ?1,?2 FROM tip WHERE key='image' AND rev=241 AND operation='layout'");
    int ok=s && !sqlite3_bind_int(s,1,pool) && !sqlite3_bind_text(s,2,f[2],32,SQLITE_STATIC)
        && sqlite3_step(s)==SQLITE_DONE && sqlite3_changes(db)==1;
    sqlite3_finalize(s);
    if (!ok) return "offline";
    memcpy(children[pool],f[2],33);
    return "linked";
}

// One bounded staging area per guest. A staged fragment grants no
// authority, advances no revision and holds no database lock. A retry
// restarts at fragment one, even after the entire Station has rebooted.
typedef struct {
    char child[33];
    sqlite3_int64 group,part;
    unsigned used;
    char rows[32*1436+48];
} Merge;
static Merge pending[2];
static const char *merge(char *text,char *out) {
    char *fields[6];
    for (int i=0;i<6;i++) {
        fields[i]=text;
        char *end=strchr(text,' ');
        if (!end || end==text) return "invalid";
        *end=0; text=end+1;
    }
    if (strcmp(fields[0],identity)) return "wrong-space";
    int local=!strcmp(fields[2],"local");
    sqlite3_int64 group,part;
    if ((!local && strcmp(fields[2],"peer")) || strlen(fields[1])!=32 ||
        strspn(fields[1],"0123456789abcdef")!=32 || !strcmp(fields[1],identity) ||
        !number(fields[3],&group) || group<1 || group>240 ||
        !number(fields[4],&part) || part<1 || part>32 ||
        (strcmp(fields[5],"more") && strcmp(fields[5],"last")) || !*text) return "invalid";
    if (strcmp(children[local],fields[1])) return "wrong-child";
    Merge *m=&pending[local];
    if (part==1) {
        memcpy(m->child,fields[1],33);
        m->group=group; m->part=0;
        sqlite3_snprintf(sizeof m->rows,m->rows,"%s gather ",identity);
        m->used=strlen(m->rows);
    }
    if (strcmp(m->child,fields[1]) || group!=m->group || part!=m->part+1) return "retry";
    unsigned n=strlen(text);
    if (m->used+1+n>=sizeof m->rows) return "invalid";
    if (m->part++) m->rows[m->used++]=';';
    memcpy(m->rows+m->used,text,n+1); m->used+=n;
    if (!strcmp(fields[5],"more")) return "staged";
    m->group=0;
    return tickets(m->rows,out,fields[2]);
}

unsigned reconcile(unsigned char *body,unsigned n) {
    char input[1436],out[1400],*f[8]={input};
    unsigned count=1;
    const char *result="invalid";
    if (child_disk && !(n>=5 && !memcmp(body,"read ",5)) && !(n>=7 && !memcmp(body,"follow ",7))) {
        result="read-only";
        goto done;
    }
    if (n>=6 && n<sizeof input && (!memcmp(body,"batch ",6) || !memcmp(body,"merge ",6))) {
        for (unsigned i=6;i<n;i++) if (body[i]<32 || body[i]>126) goto done;
        memcpy(input,body,n);
        input[n]=0;
        result=input[0]=='m' ? merge(input+6,out) : tickets(input+6,out,NULL);
        goto done;
    }
    if (!n || n>600) goto done;
    for (unsigned i=0;i<n;i++) {
        char c=body[i];
        if (c==' ') {
            if (!i || !input[i-1] || count==8 || i+1==n) goto done;
            input[i]=0;
            f[count++]=input+i+1;
        } else {
            if (!((c>='a' && c<='z') || (c>='0' && c<='9') || c=='-' ||
                ((count==5 || count==8) && c>='A' && c<='Z') ||
                (count==8 && (c=='_' || (c=='!' && i+1==n && f[7]==input+i))))) goto done;
            input[i]=c;
        }
    }
    input[n]=0;
    sqlite3_int64 cut,base;
#ifdef CADET_WAREHOUSE
    if (count>=7 && !strcmp(f[0],"widgets")) result=inventory(f,out);
#endif
    if (count==5 && !strcmp(f[0],"project") && number(f[4],&cut)) result=project(f,cut);
    if (count==2 && !strcmp(f[0],"children") && !strcmp(f[1],identity)) {
        sqlite3_snprintf(sizeof out,out,"local %s;peer %s",*children[1]?children[1]:"-",*children[0]?children[0]:"-");
        result=out;
    }
    if (count==3 && !strcmp(f[0],"read") && number(f[1],&cut) && number(f[2],&base))
        result=page(cut,base,out,0);
    if (count==3 && !strcmp(f[0],"follow") && !strcmp(f[1],identity) && number(f[2],&base))
        result=page(0,base,out,1);
    if (count==8 && !strcmp(f[0],"commit") && number(f[2],&cut) && number(f[3],&base))
        result=change(f,cut,base,out,0);
    if (count==8 && !strcmp(f[0],"ticket") && number(f[3],&base))
        result=change(f,0,base,out,1);
done:
    report(0);
    n=strlen(result);
    memcpy(body,result,n);
    return n;
}
