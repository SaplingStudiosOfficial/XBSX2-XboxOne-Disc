python - <<'PYTHON'
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

def section(path, start, end):
    s=Path(path).read_text(); a=s.index(start); return s[a:s.index(end,a)]
g=section('pcsx2/x86/ix86-32/iCore.cpp','int _getFreeX86reg(int mode, int allocation_type)','void _flushConstReg(')
x=section('pcsx2/x86/iCore.cpp','static int CrowPreferCleanXMMVictim','// Reserve a XMM register')
pre=r'''
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cassert>
using uint=unsigned; using u32=uint32_t;
#define pxAssert assert
#define pxFailRel(msg) std::abort()
constexpr int iREGCNT_GPR=16,iREGCNT_XMM=16,MODE_READ=1,MODE_WRITE=2,MODE_CALLEESAVED=0x20,MODE_COP2=0x40;
constexpr int X86TYPE_TEMP=0,X86TYPE_GPR=1,X86TYPE_PSX=5,XMMTYPE_TEMP=0,XMMTYPE_GPRREG=1,XMMTYPE_FPREG=6,XMMTYPE_FPACC=7,XMMTYPE_VFREG=8;
struct Reg {int inuse,reg,mode,needed,type; uint16_t counter;};
Reg x86regs[16],xmmregs[16];
struct Info {bool g[34],f[33],v[34];} info;
Info* g_pCurInstInfo=&info;
bool EEINST_USEDTEST(int r){assert(r>=0&&r<34);return info.g[r];}
bool FPUINST_USEDTEST(int r){assert(r>=0&&r<33);return info.f[r];}
bool EEINST_VFUSEDTEST(int r){assert(r>=0&&r<34);return info.v[r];}
bool _isAllocatableX86reg(int i){return i>2&&i!=4&&i!=5;}
struct xRegister32 {static bool IsCallerSaved(int i){return i==8||i==9||i==10||i==11;}};
bool mVUIsReservedCOP2(int i){return i==14||i==15;}
uint g_x86checknext=0; int writes=0,freed=-1;
void evict(Reg* r,int i){assert(r[i].inuse&&!r[i].needed); writes+=(r[i].mode&MODE_WRITE)!=0; r[i].inuse=0; freed=i;}
void _freeX86reg(int i){evict(x86regs,i);} void _freeXMMreg(int i){evict(xmmregs,i);}
'''
post=r'''
void reset(){g_pCurInstInfo=&info; std::memset(&info,0,sizeof(info)); writes=0;freed=-1;g_x86checknext=0;
 for(int i=0;i<16;++i){x86regs[i]={1,i,3,0,1,uint16_t(i+10)};xmmregs[i]=x86regs[i];}}
void require(bool v){if(!v)std::abort();}
int main(){
 reset(); x86regs[6].mode=1; require(_getFreeX86reg(0,1)==6&&writes==0);
 reset(); x86regs[6].mode=1; require(_getFreeX86reg(0,5)==3&&writes==1);
 reset(); info.g[3]=true; require(_getFreeX86reg(0,1)==6&&writes==1);
 reset(); x86regs[6].mode=1;x86regs[6].needed=1; require(_getFreeX86reg(0,1)==3&&writes==1);
 reset(); x86regs[8].mode=1; require(_getFreeX86reg(MODE_CALLEESAVED,1)==3&&writes==1);
 reset(); x86regs[6].mode=1;g_pCurInstInfo=nullptr; require(_getFreeX86reg(0,1)==3&&writes==1);
 reset(); x86regs[6].inuse=0; require(_getFreeX86reg(0,1)==6&&freed==-1);
 reset(); x86regs[6].type=X86TYPE_TEMP;require(_getFreeX86reg(0,1)==6);
 reset(); for(int i=0;i<16;++i)info.g[i]=true;x86regs[12].mode=1;require(_getFreeX86reg(0,1)==3);
 reset(); xmmregs[1].mode=1;require(_getFreeXMMreg(16,1)==1&&writes==0);
 reset(); xmmregs[1].mode=1;info.g[1]=true;require(_getFreeXMMreg(16,1)==0&&writes==1);
 reset(); xmmregs[1].mode=1;require(_getFreeXMMreg(16,0)==0&&writes==1);
 reset(); xmmregs[1].mode=1;xmmregs[1].needed=1;require(_getFreeXMMreg(16,1)==0&&writes==1);
 reset(); xmmregs[1].mode=1;require(_getFreeXMMreg(1,1)==0&&writes==1);
 reset(); for(int i=0;i<16;++i){xmmregs[i].type=6;info.f[i]=true;}xmmregs[2].mode=1;require(_getFreeXMMreg(16,6)==2&&writes==0);
 reset(); xmmregs[1].mode=1;xmmregs[1].type=6;require(_getFreeXMMreg(16,1)==0&&writes==1);
 reset(); for(int i=0;i<16;++i)info.g[i]=true;xmmregs[12].mode=1;require(_getFreeXMMreg(16,1)==0&&writes==1);
 uint32_t seed=0x12345678;auto rand=[&](){seed^=seed<<13;seed^=seed>>17;seed^=seed<<5;return seed;};
 unsigned trials=0;
 for(int t=0;t<20000;++t){
  reset(); int mode=(rand()%2)?MODE_CALLEESAVED:0;
  for(int i=0;i<16;++i){auto& r=x86regs[i];r.mode=1+2*(rand()%2);r.needed=rand()%3==0;r.counter=rand()%1000;info.g[i]=rand()%2;}
  x86regs[3].needed=0; Reg before[16];std::memcpy(before,x86regs,sizeof before);
  int v=_getFreeX86reg(mode,1);require(_isAllocatableX86reg(v)&&!before[v].needed&&(!(mode&MODE_CALLEESAVED)||!xRegister32::IsCallerSaved(v)));
  require(freed==v&&writes==((before[v].mode&MODE_WRITE)!=0));for(int i=0;i<16;++i)if(i!=v)require(std::memcmp(&before[i],&x86regs[i],sizeof(Reg))==0);++trials;
  reset(); unsigned maxreg=1+rand()%16;
  for(int i=0;i<16;++i){auto& r=xmmregs[i];r.mode=1+2*(rand()%2);r.needed=rand()%3==0;r.counter=rand()%1000;r.type=(rand()%2)?1:6;info.g[i]=rand()%2;info.f[i]=rand()%2;}
  xmmregs[0].needed=0;std::memcpy(before,xmmregs,sizeof before);
  v=_getFreeXMMreg(maxreg,1);require(v>=0&&unsigned(v)<maxreg&&!before[v].needed);require(freed==v&&writes==((before[v].mode&MODE_WRITE)!=0));for(int i=0;i<16;++i)if(i!=v)require(std::memcmp(&before[i],&xmmregs[i],sizeof(Reg))==0);++trials;
 }
 std::printf("PASS: 17 targeted and %u randomized allocator cases (mock register state/writebacks)\n",trials);
}
'''
with TemporaryDirectory() as d:
    p=Path(d)/'test.cpp'; p.write_text(pre+g+x+post)
    exe=Path(d)/'test'; subprocess.run(['g++','-std=c++20','-O2','-msse4.1','-mno-avx',str(p),'-o',str(exe)],check=True); subprocess.run([str(exe)],check=True)
PYTHON
