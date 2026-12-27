/* CrowRipper experimental libdvdcss crypto adapter.
 * Links libdvdcss (VideoLAN, GPL-2.0-or-later). See the pinned upstream
 * source and COPYING included with the build.
 */
#ifdef _WIN32
#include <windows.h>
#define EXPORT __declspec(dllexport)
#else
#define EXPORT
#endif
#include <string.h>
#include "css.c"

/* The adapter uses the upstream cryptographic routines only. Device I/O is
 * performed by the managed Xbox transport. Unused library entry points are
 * supplied here so the adapter has no desktop device dependencies. */
void print_error(dvdcss_t d,const char *s,...) { (void)d; (void)s; }
void print_debug(const dvdcss_t d,const char *s,...) { (void)d; (void)s; }
int dvdcss_open_device(dvdcss_t d) { (void)d; return -1; }
int dvdcss_close_device(dvdcss_t d) { (void)d; return -1; }
int dvdcss_read(dvdcss_t d,void *b,int n,int f) { (void)d;(void)b;(void)n;(void)f;return -1; }
int ioctl_ReadCopyright(int a,int b,int *c) { return -1; }
int ioctl_ReadDiscKey(int a,const int *b,uint8_t *c) { return -1; }
int ioctl_ReadTitleKey(int a,const int *b,int c,uint8_t *d) { return -1; }
int ioctl_ReportAgid(int a,int *b) { return -1; }
int ioctl_ReportChallenge(int a,const int *b,uint8_t *c) { return -1; }
int ioctl_ReportKey1(int a,const int *b,uint8_t *c) { return -1; }
int ioctl_ReportASF(int a,int *b) { return -1; }
int ioctl_InvalidateAgid(int a,int *b) { return -1; }
int ioctl_SendChallenge(int a,const int *b,const uint8_t *c) { return -1; }
int ioctl_SendKey2(int a,const int *b,const uint8_t *c) { return -1; }
int ioctl_ReportRPC(int a,int *b,int *c,int *d) { return -1; }

EXPORT int CrowCryptKey(int type,int variant,const uint8_t *challenge,uint8_t *key) {
 if(type<0 || type>2 || variant<0 || variant>31 || !challenge || !key) return -1;
 CryptKey(type,variant,challenge,key); return 0;
}
EXPORT int CrowDiscKey(const uint8_t *encrypted,uint8_t *key) {
 struct dvdcss_s context; memset(&context,0,sizeof(context));
 if(!encrypted || !key) return -1;
 return DecryptDiscKey(&context,encrypted,key);
}
EXPORT int CrowTitleKey(const uint8_t *disc,const uint8_t *encrypted,uint8_t *key) {
 if(!disc || !encrypted || !key) return -1;
 memcpy(key,encrypted,5);
 DecryptTitleKey((uint8_t*)disc,key); return 0;
}
EXPORT void CrowUnscramble(uint8_t *key,uint8_t *sector) {
 if(key && sector) dvdcss_unscramble(key,sector);
}

EXPORT int CrowUnscrambleBlocks(uint8_t *key,uint8_t *data,int first,int count) {
 int i, total=0;
 if(!key || !data || first<0 || count<0) return -1;
 for(i=0;i<count;i++) {
  uint8_t *s=data+(first+i)*2048;
  if(s[0]==0 && s[1]==0 && s[2]==1 && s[3]==0xba && (s[0x14]&0x30)) {
   dvdcss_unscramble(key,s); s[0x14]&=0x8f; total++;
  }
 }
 return total;
}
