// Local Fennel host. Each named Space has an independent dispatch closure,
// journal descriptor, compaction state and replay, all in one trusted VM.
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include "../kernel/layout.h"

extern int journal_attach(lua_State *);
extern int journal_lock(int,int);
extern int journal_branch(lua_State *);
extern void guest_api(lua_State *);
static const char *root;

// A collection owns immutable text and binaries. Journal rows contain short object
// names, so a fork, compact or selective merge needs no second copy.
static int save_image(lua_State *L) {
    size_t n;
    const char *bytes=luaL_checklstring(L,1,&n);
    char path[1200];
    const char *kind=lua_toboolean(L,2) ? "txt" : "elf";
    if (!n || n>FILE_LIMIT || snprintf(path,sizeof path,"%s/.%s-XXXXXX",root,kind)>=(int)sizeof path)
        return luaL_error(L,"expected a 1..65536 byte object and a valid collection");
    int fd=mkstemp(path);
    if (fd<0) return luaL_error(L,"create program object: %s",strerror(errno));
    while (n) {
        ssize_t k=write(fd,bytes,n);
        if (k<0 && errno==EINTR) continue;
        if (k<=0) break;
        bytes+=k;
        n-=k;
    }
    int failed=n || fchmod(fd,0400) || fsync(fd);
    if (close(fd) || failed) return luaL_error(L,"saving program object failed");
    lua_pushstring(L,strrchr(path,'/')+2);
    return 1;
}

static int names(lua_State *L) {
    DIR *dir=opendir(root);
    if (!dir) return luaL_error(L,"cannot list Spaces");
    lua_newtable(L);
    int n=0;
    struct dirent *entry;
    while ((entry=readdir(dir))) {
        if (entry->d_name[0]=='.') continue;
        char path[1200];
        snprintf(path,sizeof path,"%s/%s/space.log",root,entry->d_name);
        if (access(path,F_OK)) continue;
        lua_pushstring(L,entry->d_name);
        lua_rawseti(L,-2,++n);
    }
    closedir(dir);
    return 1;
}

int main(int argc,char **argv) {
    if (argc<2 || argc>3) return 2;
    root=argv[1];
    if (mkdir(root,0700) && errno!=EEXIST) { perror(root); return 1; }
    char lock[1024];
    if (snprintf(lock,sizeof lock,"%s/.session",root)>=(int)sizeof lock) return 2;
    int fd=open(lock,O_CREAT|O_RDWR|O_CLOEXEC,0600);
    if (fd<0 || journal_lock(fd,10)) {
        fprintf(stderr,"Cannot open %s (%s). Another Cadet session may be using it.\n",root,strerror(errno));
        return 1;
    }
    // Move the complete collection, including fork origins, under the
    // same exclusive lock used for normal sessions. Never replace a backup.
    if (argc==3 && !strcmp(argv[2],"--archive") && !strcmp(root,".cadet")) {
        char dir[]=".cadet-archive/session.XXXXXX", dest[128];
        if (mkdir(".cadet-archive",0700) && errno!=EEXIST) { perror("archive"); return 1; }
        if (!mkdtemp(dir)) { perror("archive directory"); return 1; }
        snprintf(dest,sizeof dest,"%s/.cadet",dir);
        if (rename(root,dest)) { perror("archive Spaces"); return 1; }
        printf("Saved Spaces in %s. The next session will create an empty main.\n",dest);
        close(fd);
        return 0;
    }
    lua_State *L=luaL_newstate();
    luaL_openlibs(L);
    if (getenv("CADET_VZ") || getenv("CADET_STUDIO")) setvbuf(stdout,NULL,_IONBF,0);
#ifndef CADET_STUDIO
    guest_api(L);
#endif
    lua_register(L,"save_image",save_image);
    lua_register(L,"attach_log",journal_attach);
    lua_register(L,"create_log",journal_branch);
    lua_register(L,"list_spaces",names);
    char *absolute=realpath(root,NULL);
    if (!absolute) { perror(root); return 1; }
    lua_pushstring(L,absolute);
    free(absolute);
    lua_setglobal(L,"space_root");
    lua_newtable(L);
    lua_pushstring(L,"build/policy/fennel"); lua_rawseti(L,-2,0);
    lua_pushstring(L,"--no-fennelrc"); lua_rawseti(L,-2,1);
    if (argc==3 && !strcmp(argv[2],"--demo")) {
        lua_pushstring(L,"--load"); lua_rawseti(L,-2,2);
        lua_pushstring(L,"spaces/demo.fnl"); lua_rawseti(L,-2,3);
        lua_pushstring(L,"--repl"); lua_rawseti(L,-2,4);
    } else {
        lua_pushstring(L,argc==3?argv[2]:"--repl"); lua_rawseti(L,-2,2);
    }
    lua_setglobal(L,"arg");
    int rc=luaL_dofile(L,"spaces/desk.lua") || luaL_dofile(L,"build/policy/fennel");
    if (rc) fprintf(stderr,"%s\n",lua_tostring(L,-1));
    lua_close(L);
    close(fd);
    return rc;
}
