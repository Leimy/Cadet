// One connection, one private block endpoint. No paths outside these two
// extents, no temp files, no mapped I/O, no second owner of the raw volume.
#include <string.h>
#include "channel.h"

enum { SECTOR=512, HALF=1024, LIMIT=(HALF-1)*SECTOR, MAIN=0, JOURNAL=1 };
enum { READ=0, WRITE=1, FLUSH=4 };
typedef union { uint64_t w[320]; unsigned char bytes[5*SECTOR]; } Buffer;
typedef struct {
    sqlite3_file file;
    int id,lock,dirty;
} File;
static int opened[2],exists[2];
static uint64_t serial;
static const uint64_t magic=0x3153465654444343ULL;
Stats io;

#ifdef STATION_SPACE
extern uint64_t local_sectors(uint64_t op,uint64_t lba,uint64_t count);
#endif
static int transfer(int op,unsigned lba,unsigned count,Buffer *b) {
#ifdef STATION_SPACE
    // Same Cadet VFS and block format. The resident owns its queue,
    // so its staging buffer is in its own private data window.
    volatile uint64_t *stage=(volatile uint64_t *)(0x40100000+1280+32);
    if (op==WRITE) for (unsigned i=0;i<count*64;i++) stage[i]=b->w[i];
    serial++;
    if (!local_sectors(op,lba,count)) return SQLITE_IOERR;
#else
    release_word(TX+8,op);
    release_word(TX+16,lba);
    release_word(TX+24,count);
    if (op==WRITE)
        for (unsigned i=0;i<count*64;i++) release_word(TX+32+i*8,b->w[i]);
    release_word(TX,++serial);
    cadet_signal(0);
    while (acquire_word(RX)!=serial) cadet_wait();
    if (acquire_word(RX+8)) return SQLITE_IOERR;
#endif
    if (op==READ) {
#ifdef STATION_SPACE
        for (unsigned i=0;i<count*64;i++) b->w[i]=stage[i];
#else
        for (unsigned i=0;i<count*64;i++) b->w[i]=acquire_word(RX+32+i*8);
#endif
        io.reads++;
    } else if (op==WRITE) io.writes++;
    else io.flushes++;
    return SQLITE_OK;
}

static int barrier(void) {
    return transfer(FLUSH,0,0,NULL) ? SQLITE_IOERR_FSYNC : SQLITE_OK;
}

static int mount(int id) {
    Buffer b;
    if (transfer(READ,id*HALF,1,&b)) return SQLITE_IOERR_READ;
    unsigned i=0;
    while (i<64 && !b.w[i]) i++;
    if (i==64) return SQLITE_OK;
    if (b.w[0]!=magic+id || b.w[1]>LIMIT || b.w[2]!=~b.w[1]) return SQLITE_CORRUPT;
    for (i=3;i<64;i++) if (b.w[i]) return SQLITE_CORRUPT;
    exists[id]=1;
    io.length[id]=b.w[1];
    return SQLITE_OK;
}

static int header(int id,int present) {
    Buffer b={0};
    if (present) {
        b.w[0]=magic+id;
        b.w[1]=io.length[id];
        b.w[2]=~b.w[1];
    }
    if (transfer(WRITE,id*HALF,1,&b)) return SQLITE_IOERR_WRITE;
    return barrier();
}

// The driver accepts up to five sectors. Read/modify/write only partial
// sectors. A NULL source on a write explicitly zero-fills holes.
static int bytes(int id,int op,unsigned pos,unsigned n,unsigned char *p) {
    Buffer b;
    while (n) {
        unsigned lba=id*HALF+1+pos/SECTOR, skip=pos%SECTOR;
        unsigned take=n;
        if (take>sizeof b-skip) take=sizeof b-skip;
        unsigned count=(skip+take+SECTOR-1)/SECTOR;
        if ((op==READ || skip || take%SECTOR) && transfer(READ,lba,count,&b))
            return SQLITE_IOERR_READ;
        if (op==READ) memcpy(p,b.bytes+skip,take);
        else {
            if (p) memcpy(b.bytes+skip,p,take);
            else memset(b.bytes+skip,0,take);
            if (transfer(WRITE,lba,count,&b)) return SQLITE_IOERR_WRITE;
        }
        if (p) p+=take;
        pos+=take;
        n-=take;
    }
    return SQLITE_OK;
}

static int read_file(sqlite3_file *f,void *p,int n,sqlite3_int64 pos) {
    if (pos<0 || n<0) return SQLITE_IOERR_READ;
    sqlite3_int64 size=io.length[((File *)f)->id];
    int take=pos>=size ? 0 : size-pos<n ? (int)(size-pos) : n;
    if (take<n) memset((unsigned char *)p+take,0,n-take);
    int rc=bytes(((File *)f)->id,READ,pos,take,p);
    if (rc) return rc;
    return take==n ? SQLITE_OK : SQLITE_IOERR_SHORT_READ;
}

static int resize(sqlite3_file *f,sqlite3_int64 n) {
    File *a=(File *)f;
    if (n<0 || n>LIMIT) return SQLITE_FULL;
    sqlite3_int64 old=io.length[a->id];
    if (n>old) {
        int rc=bytes(a->id,WRITE,old,n-old,NULL);
        if (rc) return rc;
    }
    io.length[a->id]=n;
    a->dirty=1;
    return SQLITE_OK;
}

static int write_file(sqlite3_file *f,const void *p,int n,sqlite3_int64 pos) {
    File *a=(File *)f;
    if (pos<0 || n<0 || pos>LIMIT-n) return SQLITE_FULL;
    sqlite3_int64 size=io.length[a->id];
    if (size<pos) {
        int rc=resize(f,pos);
        if (rc) return rc;
    }
    int rc=bytes(a->id,WRITE,pos,n,(unsigned char *)p);
    if (rc) return rc;
    if (pos+n>size) io.length[a->id]=pos+n;
    a->dirty=1;
    return SQLITE_OK;
}

static int sync_file(sqlite3_file *f,int flags) {
    (void)flags;
    File *a=(File *)f;
    // Never expose a longer file until its bytes have crossed a FLUSH.
    int rc=barrier();
    if (!rc && a->dirty) rc=header(a->id,1);
    if (!rc) a->dirty=0;
    return rc;
}

static int close_file(sqlite3_file *f) {
    File *a=(File *)f;
    int rc=a->dirty ? sync_file(f,0) : SQLITE_OK;
    opened[a->id]=0;
    f->pMethods=NULL;
    return rc;
}
static int size_file(sqlite3_file *f,sqlite3_int64 *n) {
    *n=io.length[((File *)f)->id];
    return SQLITE_OK;
}
static int lock_file(sqlite3_file *f,int level) {
    File *a=(File *)f;
    if (level>a->lock) a->lock=level;
    return SQLITE_OK;
}
static int unlock_file(sqlite3_file *f,int level) {
    ((File *)f)->lock=level;
    return SQLITE_OK;
}
static int reserved(sqlite3_file *f,int *out) {
    *out=((File *)f)->lock>=SQLITE_LOCK_RESERVED;
    return SQLITE_OK;
}
static int control(sqlite3_file *f,int op,void *arg) {
    (void)f; (void)op; (void)arg;
    return SQLITE_NOTFOUND;
}
static int sector(sqlite3_file *f) { (void)f; return SECTOR; }
static int traits(sqlite3_file *f) { (void)f; return 0; }
static const sqlite3_io_methods methods={
    .iVersion=1,.xClose=close_file,.xRead=read_file,.xWrite=write_file,
    .xTruncate=resize,.xSync=sync_file,.xFileSize=size_file,.xLock=lock_file,
    .xUnlock=unlock_file,.xCheckReservedLock=reserved,.xFileControl=control,
    .xSectorSize=sector,.xDeviceCharacteristics=traits
};

static int identify(const char *name) {
    if (name && !strcmp(name,"main.db")) return MAIN;
    if (name && !strcmp(name,"main.db-journal")) return JOURNAL;
    return -1;
}
static int open_file(sqlite3_vfs *v,const char *path,sqlite3_file *f,int flags,int *out) {
    (void)v;
    int id=identify(path);
    File *a=(File *)f;
    memset(a,0,sizeof *a);
    if (id<0 || opened[id] || !(flags & SQLITE_OPEN_READWRITE) ||
        !(flags & (id==MAIN ? SQLITE_OPEN_MAIN_DB : SQLITE_OPEN_MAIN_JOURNAL)) ||
        (!exists[id] && !(flags & SQLITE_OPEN_CREATE)) ||
        (exists[id] && (flags & SQLITE_OPEN_EXCLUSIVE))) return SQLITE_CANTOPEN;
    // Even a first CREATE can be interrupted with a live journal. Record
    // the empty main file before SQLite can log its first transaction.
    if (id==MAIN && !exists[id]) {
        int rc=header(id,1);
        if (rc) return rc;
        exists[id]=1;
    }
    a->id=id;
    a->file.pMethods=&methods;
    a->dirty=!exists[id];
    opened[id]=exists[id]=1;
    if (out) *out=flags;
    return SQLITE_OK;
}
static int remove_file(sqlite3_vfs *v,const char *name,int sync_dir) {
    (void)v; (void)sync_dir;
    if (identify(name)!=JOURNAL || opened[JOURNAL]) return SQLITE_IOERR_DELETE;
    if (!exists[JOURNAL]) return SQLITE_IOERR_DELETE_NOENT;
    // DELETE-mode commit point. Persist the deletion even for sync_dir=0.
    int rc=header(JOURNAL,0);
    if (rc) return rc;
    exists[JOURNAL]=0;
    io.length[JOURNAL]=0;
    io.deletes++;
    return SQLITE_OK;
}
static int access_file(sqlite3_vfs *v,const char *name,int flags,int *out) {
    (void)v; (void)flags;
    int id=identify(name);
    *out=id>=0 && exists[id];
    return SQLITE_OK;
}
static int full_path(sqlite3_vfs *v,const char *name,int n,char *out) {
    (void)v;
    if (identify(name)<0 || (int)strlen(name)>=n) return SQLITE_CANTOPEN;
    memcpy(out,name,strlen(name)+1);
    return SQLITE_OK;
}
static int randomness(sqlite3_vfs *v,int n,char *out) {
    (void)v;
    // SQLite journal checksum seed. No cryptographic entropy guarantee.
    uint64_t x;
    __asm__ volatile("mrs %0,cntvct_el0" : "=r"(x));
    x^=serial+epoch;
    for (int i=0;i<n;i++) {
        x^=x<<13; x^=x>>7; x^=x<<17;
        out[i]=(char)x;
    }
    return n;
}
static int current_time(sqlite3_vfs *v,double *days) {
    (void)v;
    *days=2440587.5+(double)epoch/86400.0;
    return SQLITE_OK;
}
static int no_wait(sqlite3_vfs *v,int us) { (void)v; (void)us; return 0; }
static sqlite3_vfs cadet={
    .iVersion=1,.szOsFile=sizeof(File),.mxPathname=64,.zName="cadet",
    .xOpen=open_file,.xDelete=remove_file,.xAccess=access_file,.xFullPathname=full_path,
    .xRandomness=randomness,.xSleep=no_wait,.xCurrentTime=current_time
};

int sqlite3_os_init(void) {
    int rc=mount(MAIN);
    if (!rc) rc=mount(JOURNAL);
    if (!rc && !exists[MAIN] && exists[JOURNAL]) return SQLITE_CORRUPT;
    return rc ? rc : sqlite3_vfs_register(&cadet,1);
}
int sqlite3_os_end(void) { return SQLITE_OK; }
