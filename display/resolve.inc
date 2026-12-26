// Inside the collection actor. Replay the launch fields from the same
// framed journals as spaces/space.lua. Unrelated rows still move the cursor.
// A private request holds one SQLite snapshot through the final object read.
enum { PROGRAM, ENV, INPUT, SURFACE, ARCH, UNIT, SOURCE, INTERFACE, ELF, KIND, LEDGER, DISPLAY, CLOCK, SIMULATION, EXTRA, NIC_ROLE, IPV4_ROLE, UDP_ROLE, APP_ROLE, FIELDS };
static const char *const keys[FIELDS]={"program","env","input","surface","arch","unit",
                                      "source","interface","elf-aarch64","kind","ledger","display","clock","simulation",
                                      "extra","nic","ipv4","udp","application"};
typedef struct { word g,n; char value[48]; int managed; } Field;
typedef struct { Field row[FIELDS]; char reads[513]; } Projection;
typedef struct { word input; char program[48],surface[48],image[16]; } Choice;
_Static_assert(sizeof(Choice)==120,"guest launch metadata");
enum { NO_ACTOR=5, BAD_SURFACE, OCCUPIED, BAD_INPUT, BAD_ARCH, CHANGED, NO_IMAGE, BAD_SPACE };
static unsigned char executable[LIMIT];
static word extent;

static int label(const char *s) {
    if (*s<'a' || *s>'z' || strlen(s)>40) return 0;
    for (;*s;s++)
        if (!(*s>='a' && *s<='z') && !(*s>='0' && *s<='9') && *s!='-') return 0;
    return 1;
}

static int field(const char *name) {
    for (int i=0;i<FIELDS;i++) if (!strcmp(name,keys[i])) return i;
    return -1;
}

static char *token(char **p, char sep) {
    char *s=*p, *end=strchr(s,sep);
    if (end) { *end=0; *p=end+1; }
    else *p=s+strlen(s);
    return s;
}

static int decimal(const char *s,word *value) {
    word v=0;
    if (!*s) return 0;
    for (;*s;s++) {
        if (*s<'0' || *s>'9' || v>(INT64_MAX-(word)(*s-'0'))/10) return 0;
        v=10*v+(*s-'0');
    }
    *value=v;
    return 1;
}

static int parse_row(Projection *p,char *line,word g,word n,int frozen) {
    char *body=token(&line,'|'), *reads=line;
    if (strcmp(token(&body,' '),"v2")) return 0;
    if (!*token(&body,' ')) return 0;
    char *op=token(&body,' '), *key=token(&body,' '), *base=token(&body,' ');
    int del=!strcmp(op,"Delete"), create=!strcmp(op,"Create");
    if ((!del && !create && strcmp(op,"Change")) || !*base || del==!!*body) return 0;
    if (frozen && del) return 0;
    int i=field(key);
    if (i<0) {
        if (!strncmp(key,"_fn-",4) && (i=field(key+4))>=0) p->row[i].managed=!del;
        return 1;
    }
    Field *f=&p->row[i];
    if (!frozen && !create) {
        word bg,bn;
        if (!decimal(token(&base,'-'),&bg) || !decimal(base,&bn) || !f->g ||
            bg!=f->g || bn!=f->n) return 0;
    } else if (f->g) return 0;
    if (create) {
        word birth;
        if (!decimal(base,&birth) || birth!=g) return 0;
    }
    // Values outside the launch vocabulary still have a version.
    if (strlen(body)>=sizeof f->value) body="?";
    memset(f->value,0,sizeof f->value);
    memcpy(f->value,body,strlen(body));
    f->g=del?0:g;
    f->n=n;
    if (i==ELF) memcpy(p->reads,reads,strlen(reads)+1);
    return 1;
}

static int project(Projection *p,const unsigned char *data,int size,const char *name) {
    char head[80],line[513];
    sqlite3_snprintf(sizeof head,head,"CadetSpace1 %s\n",name);
    int at=(int)strlen(head);
    if (at>size || memcmp(data,head,at)) return 0;
    word g=1,n=0,count=0,prev=0;
    int loading=0;
    *p=(Projection){0};
    for (unsigned seq=1;at<size;seq++) {
        if (size-at<15) return 0;
        sqlite3_snprintf(sizeof head,head,"%08u ",seq);
        if (memcmp(data+at,head,9) || data[at+12]!=' ') return 0;
        char length[4]={0};
        memcpy(length,data+at+9,3);
        word len;
        at+=13;
        if (!decimal(length,&len) || !len || len>512 || len>=(word)(size-at) ||
            data[at+len]!='\n') return 0;
        memcpy(line,data+at,len);
        line[len]=0;
        if (strlen(line)!=len || strchr(line,'\n')) return 0;
        at+=(int)len+1;
        char *tail=line,*op=token(&tail,' ');
        word generation,index;
        if (seq==1 && !strcmp(op,"base")) {
            if (!decimal(token(&tail,' '),&g) || g<2 || !decimal(token(&tail,' '),&n) ||
                !decimal(tail,&count) || count>n) return 0;
            loading=1;
        } else if (count) {
            if (!decimal(op,&generation) || !generation || generation>=g ||
                !decimal(token(&tail,' '),&index) || index<=prev || index>n ||
                !parse_row(p,tail,generation,index,1)) return 0;
            prev=index;
            count--;
        } else if (loading && !strcmp(op,"removed")) {
            int i=field(token(&tail,' '));
            if (!decimal(token(&tail,'|'),&index) || !index || index>n) return 0;
            if (i>=0) {
                if (p->row[i].n) return 0;
                p->row[i].n=index;
            }
        } else if (loading) {
            if (strcmp(op,"seal") || !decimal(tail,&index) || index!=n) return 0;
            loading=0;
        } else {
            if (!decimal(token(&tail,' '),&generation) || generation!=g) return 0;
            if (!strcmp(op,"compact") && !strcmp(tail,"begin")) g++;
            else if (strcmp(op,"publish") || !parse_row(p,tail,g,++n,0)) return 0;
        }
    }
    return !loading;
}

static int fetch(const char *name,Projection *p) {
    sqlite3_stmt *s=NULL;
    int ok=0;
    if (sqlite3_prepare_v2(db,"SELECT data FROM items WHERE name=?1",-1,&s,NULL)==SQLITE_OK &&
        sqlite3_bind_text(s,1,name,-1,SQLITE_STATIC)==SQLITE_OK && sqlite3_step(s)==SQLITE_ROW) {
        int size=sqlite3_column_bytes(s,0);
        const unsigned char *data=sqlite3_column_blob(s,0);
        if (data && size>0 && size<=LIMIT) {
            if (p) ok=project(p,data,size,name);
            else { memcpy(executable,data,size); extent=size; ok=1; }
        }
    }
    sqlite3_finalize(s);
    return ok;
}

// A prebuilt image can be explicitly selected without compiler provenance.
// A compiled one pins all four inputs, including a missing specification.
static int current(Projection *program) {
    char *reads=program->reads;
    unsigned observed=0;
    while (*reads) {
        char *pair=token(&reads,',');
        int i=field(token(&pair,'='));
        if (i<ARCH || i>INTERFACE) continue;
        word g,n;
        Field *f=&program->row[i];
        if (!decimal(token(&pair,'-'),&g) || !decimal(pair,&n) ||
            f->managed || f->g!=g || f->n!=n) return 0;
        observed|=1U<<(i-ARCH);
    }
    return !(observed & (1U<<(SOURCE-ARCH))) || observed==15;
}

static int load_object(const char *id) {
    char key[16];
    if (strncmp(id,"elf-",4) || strlen(id)!=10) return 0;
    for (int i=4;i<10;i++)
        if (!(id[i]>='0' && id[i]<='9') && !(id[i]>='a' && id[i]<='z') &&
            !(id[i]>='A' && id[i]<='Z')) return 0;
    sqlite3_snprintf(sizeof key,key,".%s",id);
    return fetch(key,NULL);
}

static int resolve(Choice *out) {
    Projection ns,program,other;
    char name[48];
    if (q.name[47] || !label(q.name)) return NO_ACTOR;
    sqlite3_snprintf(sizeof name,name,"ns_%s",q.name);
    if (!fetch(name,&ns)) return NO_ACTOR;
    Field *b=ns.row;
    if (b[SURFACE].managed) return BAD_SURFACE;
    if (!label(b[SURFACE].value) || !fetch(b[SURFACE].value,&other) ||
        other.row[KIND].managed || strcmp(other.row[KIND].value,"draw-v1")) return BAD_SURFACE;
    memcpy(out->surface,b[SURFACE].value,48);
    for (int i=0;i<3;i++) {
        char *occupied=(char *)q.bytes+i*48;
        if (occupied[47] || !strcmp(out->surface,occupied)) return OCCUPIED;
    }
    if (q.op==10) {
        // Only the surface follows a rebind on restart. The issuer appends
        // the pinned object ID after the three renderer labels.
        char *id=(char *)q.bytes+144;
        return !id[15] && load_object(id) ? OK : NO_IMAGE;
    }
    for (int i=PROGRAM;i<=INPUT;i++) if (b[i].managed) return BAD_SPACE;
    if (*b[INPUT].value) {
        const char *input=b[INPUT].value;
        out->input=!strcmp(input,"local-time")?1:!strcmp(input,"gravity")?2:
                   !strcmp(input,"unix-time")?3:0;
        if (!out->input) return BAD_INPUT;
    }
    if (!label(b[PROGRAM].value) || !fetch(b[PROGRAM].value,&program)) return BAD_SPACE;
    memcpy(out->program,b[PROGRAM].value,48);
    if (!current(&program)) return CHANGED;
    Field *arch=&program.row[ARCH];
    if (*b[ENV].value) {
        if (!label(b[ENV].value) || !fetch(b[ENV].value,&other)) return BAD_SPACE;
        if (other.row[ARCH].g) arch=&other.row[ARCH];
    }
    if (arch->managed || (*arch->value && strcmp(arch->value,"aarch64"))) return BAD_ARCH;
    Field *image=&program.row[ELF];
    if (image->managed || !load_object(image->value)) return NO_IMAGE;
    memcpy(out->image,image->value,11);
    return OK;
}

#include "trial.inc"

// The owner can opt a drawing client into the last channel, never a
// device slot. Each device slot requires its own install-time object ID.
typedef struct { Choice choice; char actor[48]; word owner; } Boot;
_Static_assert(sizeof(Boot)==176,"boot selection");
#ifdef APPLE_VZ
#include "factory.h"
// Older desktop disks have no system network objects or role bindings.
// Supply defaults only for those disks. Never restore a removed binding
// on a provisioned disk, or silently replace a failed program selection.
static int legacy_network(Projection *plan) {
    for (int i=NIC_ROLE;i<=APP_ROLE;i++) {
        Field *f=&plan->row[i];
        if (f->managed || f->g || f->n || *f->value) return 0;
    }
    sqlite3_stmt *s=NULL;
    int ok=sqlite3_prepare_v2(db,"SELECT 1 FROM items WHERE name GLOB '.elf-Sys00[4-7]' LIMIT 1",
                              -1,&s,NULL)==SQLITE_OK && sqlite3_step(s)==SQLITE_DONE;
    sqlite3_finalize(s);
    return ok;
}
#endif
static int boot_choice(Boot *out) {
    Projection plan,program;
    if (q.seen>=8 || !fetch(active,&plan)) return BAD_SPACE;
    int role=DISPLAY+(int)q.seen;
    Field *entry=&plan.row[role];
    if (entry->managed) return BAD_SPACE;
    const char *name=entry->value;
#ifdef APPLE_VZ
    if (role>=NIC_ROLE && !*name && legacy_network(&plan)) {
        static const struct { const unsigned char *data; size_t size; } images[]={
            {factory_nic,sizeof factory_nic}, {factory_ipv4,sizeof factory_ipv4},
            {factory_udp,sizeof factory_udp}, {factory_service,sizeof factory_service}
        };
        int i=role-NIC_ROLE;
        if (images[i].size>LIMIT) return NO_IMAGE;
        extent=images[i].size;
        memcpy(executable,images[i].data,extent);
        sqlite3_snprintf(sizeof out->choice.program,out->choice.program,"boot-%s",keys[role]);
        sqlite3_snprintf(sizeof out->choice.image,out->choice.image,"elf-Sys00%d",4+i);
        memcpy(out->actor,keys[role],strlen(keys[role])+1);
        return OK;
    }
#endif
    if (!*name) return MISSING;
    if (!label(name)) return BAD_SPACE;
    if (role>=CLOCK && role<=EXTRA) {
        if (role==EXTRA) {
            for (int k=DISPLAY;k<=APP_ROLE;k++)
                if (!strcmp(name,keys[k])) return BAD_SPACE;
            if (!strcmp(name,"user") || !strcmp(name,"sqlite")) return BAD_SPACE;
        } else if (strcmp(name,keys[role])) return BAD_SPACE;
        memcpy(out->actor,name,48);
        memcpy(q.name,name,48);
        return resolve(&out->choice);
    }
    if (!fetch(name,&program) || !current(&program)) return BAD_SPACE;
    char expected[]="elf-Sys000";
    expected[9]+=(char)q.seen;
    if (program.row[ELF].managed || strcmp(program.row[ELF].value,expected) ||
        program.row[ARCH].managed || strcmp(program.row[ARCH].value,"aarch64") ||
        !load_object(expected)) return NO_IMAGE;
#ifdef APPLE_VZ
    if (role==NIC_ROLE && (extent!=sizeof factory_nic || memcmp(executable,factory_nic,extent)))
        return NO_IMAGE;
#endif
    memcpy(out->choice.image,expected,sizeof expected);
    memcpy(out->choice.program,name,48);
    memcpy(out->actor,keys[role],strlen(keys[role])+1);
    if (role==DISPLAY && fetch("ns_user",&program)) {
        Field *f=&program.row[LEDGER];
        out->owner=!f->managed && (!strcmp(f->value,"ledger_desktop_owner") ||
                                   !strcmp(f->value,"ledger_host_owner"));
    }
    return OK;
}

static void private_load(void) {
    if (q.op==12) { take_trial(); return; }
    if (q.op==13) { fallback(q.seen); return; }
    if (q.op==9) {
        if (q.offset>=extent) { r.status=INVALID; return; }
        r.count=extent-q.offset;
        if (r.count>CHUNK) r.count=CHUNK;
        memcpy(r.bytes,executable+q.offset,r.count);
        return;
    }
    extent=0;
    Boot selection={0};
    if (!exec("BEGIN")) { r.status=STORAGE; return; }
    r.status=q.op==11 ? boot_choice(&selection) :
             q.op==8 || q.op==10 ? resolve(&selection.choice) : INVALID;
    if (!exec("COMMIT")) { exec("ROLLBACK"); r.status=STORAGE; }
    if (r.status==OK) {
        r.revision=extent;
        r.count=q.op==11 ? sizeof selection : sizeof(Choice);
        memcpy(r.bytes,&selection,r.count);
    } else extent=0;
}
