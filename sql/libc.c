// The freestanding target already supplies memcpy and memset in libcadet.
#include <string.h>
#include <stdint.h>

void *memmove(void *d,const void *s,size_t n) {
    unsigned char *out=d;
    const unsigned char *in=s;
    if ((uintptr_t)d <= (uintptr_t)s) {
        for (size_t i=0;i<n;i++) out[i]=in[i];
    } else {
        while (n) { --n; out[n]=in[n]; }
    }
    return d;
}
int memcmp(const void *a,const void *b,size_t n) {
    const unsigned char *p=a,*q=b;
    for (size_t i=0;i<n;i++) if (p[i]!=q[i]) return p[i]-q[i];
    return 0;
}
size_t strlen(const char *s) {
    const char *p=s;
    while (*p) p++;
    return p-s;
}
int strncmp(const char *s,const char *t,size_t n) {
    while (n && *s && *s==*t) { n--; s++; t++; }
    return n ? (unsigned char)*s-(unsigned char)*t : 0;
}
int strcmp(const char *s,const char *t) { return strncmp(s,t,SIZE_MAX); }
char *strchr(const char *s,int c) {
    do { if (*s==(char)c) return (char *)s; } while (*s++);
    return NULL;
}
char *strrchr(const char *s,int c) {
    char *last=NULL;
    do { if (*s==(char)c) last=(char *)s; } while (*s++);
    return last;
}
size_t strspn(const char *s,const char *set) {
    size_t n=0;
    while (s[n] && strchr(set,s[n])) n++;
    return n;
}
size_t strcspn(const char *s,const char *set) {
    size_t n=0;
    while (s[n] && !strchr(set,s[n])) n++;
    return n;
}
double fabs(double a) {
    union { double x; uint64_t u; } v={.x=a};
    v.u &= UINT64_MAX>>1;
    return v.x;
}
