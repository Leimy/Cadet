// The Station application's private database. Only scalar proposals and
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

static const char *page(sqlite3_int64 cut,sqlite3_int64 after,char *out) {
    if (after && (cut!=head || after>head)) return "retry";
    sqlite3_stmt *s=prepare("SELECT rev,key,operation,coalesce(value,'!') FROM tip "
                            "WHERE rev>?1 ORDER BY rev LIMIT 3");
    if (!s) return "offline";
    sqlite3_snprintf(1400,out,"%s %lld",identity,head);
    int rc=sqlite3_bind_int64(s,1,after);
    if (!rc) while ((rc=sqlite3_step(s))==SQLITE_ROW) {
        size_t n=strlen(out);
        if (n+423>=1400 || sqlite3_column_bytes(s,1)>64 || sqlite3_column_bytes(s,2)>96 ||
            sqlite3_column_bytes(s,3)>240) { rc=SQLITE_CORRUPT; break; }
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

static const char *change(char **f,sqlite3_int64 cut,sqlite3_int64 base,char *out,int ticket) {
    sqlite3_int64 version=0,rev=0;
    int present=0,remove=!strcmp(f[7],"!");
    const char *op=f[6],*value=f[7];
    char receipt[97],held[241],shipment[65];
    const char *key=f[4];
    int shipping=ticket && !strcmp(f[2],"ship");
    unsigned action=0;
    if (strcmp(f[1],identity)) return "wrong-space";
    if (strlen(f[4])>64 || strlen(f[7])>240) return "invalid";
    if (ticket) {
        action=!strcmp(f[2],"take") ? 1 : !strcmp(f[2],"move") ? 2 :
               !strcmp(f[2],"finish") ? 3 : shipping ? 4 : 0;
        if (!action || !base || strncmp(f[4],"tuple-",6) || !number(f[4]+6,&version) ||
            !worker(f[5]) || !worker(f[6]) || !strcmp(f[6],"none") ||
            (action==1)!=(!strcmp(f[5],"none")) || remove ||
            (action<3 && strcmp(value,"-")) ||
            (shipping && (strlen(key)>55 || strcmp(f[5],f[6])))) return "invalid";
        if (shipping) {
            sqlite3_snprintf(sizeof shipment,shipment,"dispatch-%s",key);
            sqlite3_snprintf(sizeof receipt,receipt,"dispatch-%lld",base);
        } else sqlite3_snprintf(sizeof receipt,receipt,"ticket-%s-%lld-%s-%s",f[2],base,f[5],f[6]);
        op=receipt;
    } else if (!strncmp(key,"dispatch-tuple-",15) && number(key+15,&version)) return "managed";
    else if (strlen(op)>96 || !strncmp(op,"ticket-",7) || !strncmp(op,"dispatch-",9) ||
               (f[5][0]!='0' && f[5][0]!='1') || f[5][1]!='-' || !number(f[5]+2,&version))
        return "invalid";
    if (execute("BEGIN IMMEDIATE")) return "offline";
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
            Word decision=ticket_decide(state,action,rev,base,head,!strcmp(owner,f[5]),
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
        if (cut!=head) { result="retry"; goto done; }
        if (base>head || head==INT64_MAX) { result="invalid"; goto done; }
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
        sqlite3_bind_int64(s,2,head+1) || sqlite3_bind_text(s,3,op,-1,SQLITE_STATIC) ||
        (!remove && sqlite3_bind_text(s,4,value,-1,SQLITE_STATIC)) || sqlite3_step(s)!=SQLITE_DONE)
        goto done;
    sqlite3_finalize(s);
    s=NULL;
    if (!execute("COMMIT")) {
        head++;
#ifdef CADET_DISPATCH_CUT
        // Test image only. Signal durable commit before constructing any reply.
        if (shipping) { report(0); for (;;) cadet_wait(); }
#endif
        sqlite3_snprintf(1400,out,"stored %lld",head);
        return out;
    }
done:
    sqlite3_finalize(s);
    if (!sqlite3_get_autocommit(db)) execute("ROLLBACK");
    return result;
}

#ifdef CADET_WAREHOUSE
#include "../warehouse/row.inc"
extern WidgetStep widget_station;
static const char *inventory(char **f,char *out) {
    if (strcmp(f[1],identity)) return "wrong-space";
    WidgetWord args[5],result;
    for (unsigned i=0;i<5;i++) {
        sqlite3_int64 value;
        if (!number(f[i+2],&value)) return "invalid";
        args[i]=value;
    }
    WidgetState state={{1}};
    if (!widgets(identity,widget_station,&state,args,&result)) return "offline";
    // Do not expose a different holder's identity.
    sqlite3_snprintf(1400,out,"%llu %llu %llu %llu %llu",
        (unsigned long long)result,(unsigned long long)state.field[0],
        (unsigned long long)state.field[2],(unsigned long long)state.field[3],
        (unsigned long long)state.field[5]);
    return out;
}
#endif

unsigned reconcile(unsigned char *body,unsigned n) {
    char input[601],out[1400],*f[8]={input};
    unsigned count=1;
    const char *result="invalid";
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
    if (count==7 && !strcmp(f[0],"widgets")) result=inventory(f,out);
#endif
    if (count==3 && !strcmp(f[0],"read") && number(f[1],&cut) && number(f[2],&base))
        result=page(cut,base,out);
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
