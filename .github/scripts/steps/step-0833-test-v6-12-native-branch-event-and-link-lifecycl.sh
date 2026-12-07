python - <<'PYTHON'
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
src=Path('pcsx2/x86/ix86-32/iR5900.cpp').read_text()
def section(a,b):
    i=src.index(a); return src[i:src.index(b,i)]
start = 'bool CrowCanLinkKnownBranchReg(u32 imm)\n{'
if start not in src:
    start = 'bool CrowSetKnownBranchReg(u32 imm)\n{'
known=section(start,'// Branch to a runtime variable target')
tail=section('static void iBranchTest(u32 newpc, bool allow_waitloop)\n{','// opcode \'code\' modifies:')
pre=r'''
#include "common/emitter/x86emitter.h"
#include "pcsx2/x86/BaseblockEx.h"
#include <cstdio>
#include <cstdlib>
#include <sys/mman.h>
using namespace x86Emitter;
void pxOnAssertFail(const char*,int,const char*,const char* msg){std::fprintf(stderr,"assert: %s\n",msg);std::abort();}
void require(bool b){if(!b)std::abort();}
static auto* mem=static_cast<u8*>(mmap(nullptr,8192,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0));
struct State{u32 pc;u64 cycle,nextEventCycle;};
static State& cpuRegs=*reinterpret_cast<State*>(mem+4096);
static uptr recLUT[65536]; static u32 hwLUT[65536];
static BASEBLOCK recLutUnmapped[16384], mapped[16384];
struct DummyLut {BASEBLOCK* data(){return recLutUnmapped;}};
static DummyLut dummyLut;
#define recLutUnmapped dummyLut
#define PC_GETBLOCK(x) PC_GETBLOCK_(x,recLUT)
static u32 HWADDR(u32 x){return hwLUT[x>>16]+x;}
static BaseBlocks recBlocks;
static void* DispatcherReg; static void* DispatcherEvent;
static struct {struct{bool WaitLoop;}Speedhacks;struct{bool GoemonTlbHack;}Gamefixes;} EmuConfig;
static bool s_nBlockFF; static u32 s_branchTo; static int g_branch,flushes;
static constexpr int FLUSH_EVERYTHING=0x1ff;
static void iFlushCall(int n){require(n==FLUSH_EVERYTHING);++flushes;}
static u32 cycles=5; static u32 scaleblockcycles(){return cycles;}
static void iBranchTest(u32 newpc=0xffffffff,bool allow_waitloop=true);
'''
post=r'''
int main(){
 require(mem!=MAP_FAILED);xSetTextPtr(nullptr);
 // The real lookup table layout, including an aliased RAM page and a dummy page.
 recLUT_SetPage(recLUT,hwLUT,mapped,0,0,0);
 recLUT_SetPage(recLUT,hwLUT,mapped,0x8000,0,0);
 recLUT_SetPage(recLUT,hwLUT,dummyLut.data(),0x1234,0,0);
 recLUT_SetPage(recLUT,hwLUT,dummyLut.data(),0xffff,0,0);
 auto emit_return=[&](int off,int v){xSetPtr(mem+off);xMOV(eax,v);xWrite8(0xc3);return mem+off;};
 DispatcherReg=emit_return(0,11);DispatcherEvent=emit_return(32,22);
 auto* compile=emit_return(64,33);auto* linked=emit_return(96,44);auto* replacement=emit_return(128,55);
 recBlocks.SetJITCompile(compile);
 unsigned gate=0,runs=0;
 xSetPtr(mem+256); auto* start=xGetPtr();
 for(u32 addr:{0u,1u,2u,3u,0x1001u,0x12341000u,0xfffffffcu}){require(!CrowSetKnownBranchReg(addr));require(xGetPtr()==start);++gate;}
 EmuConfig.Gamefixes.GoemonTlbHack=true;require(!CrowSetKnownBranchReg(0x1000));require(xGetPtr()==start);++gate;
 EmuConfig.Gamefixes.GoemonTlbHack=false;require(flushes==0&&g_branch==0);
 // Even if a wait-loop is flagged, a formerly dynamic branch must not fast-forward.
 EmuConfig.Speedhacks.WaitLoop=true;s_nBlockFF=true;s_branchTo=0x80001000;
 require(CrowSetKnownBranchReg(0x80001000));require(g_branch==1&&flushes==1);
 using Fn=int(*)();auto fn=reinterpret_cast<Fn>(start);
 auto rx=[&](){require(mprotect(mem,4096,PROT_READ|PROT_EXEC)==0);};
 auto rw=[&](){require(mprotect(mem,4096,PROT_READ|PROT_WRITE)==0);};
 auto check=[&](u64 c,u64 next,int expected){cpuRegs={0,c,next};require(fn()==expected);require(cpuRegs.pc==0x80001000&&cpuRegs.cycle==c+cycles);++runs;};
 rx();check(10,100,33);check(95,100,22);check(96,100,22);check(~0ULL-2,10,33);
 rw();auto* b=recBlocks.New(0x1000,reinterpret_cast<uptr>(linked));b->size=1;
 rx();check(10,100,44);check(95,100,22);
 rw();recBlocks.Remove(0,0);rx();check(10,100,33);check(95,100,22);
 rw();b=recBlocks.New(0x1000,reinterpret_cast<uptr>(replacement));b->size=1;rx();check(10,100,55);check(95,100,22);
 // Randomized unsigned-wrap cycle accounting with the existing signed event condition.
 u64 rng=0x123456789abcdefULL;auto rnd=[&](){rng^=rng<<13;rng^=rng>>7;rng^=rng<<17;return rng;};
 for(int i=0;i<20000;++i){u64 c=rnd(),n=rnd();bool early=((c+cycles-n)>>63)!=0;check(c,n,early?55:22);}
 // Already compiled target is linked immediately, and an ordinary dynamic branch still dispatches.
 rw();xSetPtr(mem+512);auto* direct=xGetPtr();require(CrowSetKnownBranchReg(0x1000));
 xSetPtr(mem+768);auto* dynamic=xGetPtr();iBranchTest();
 rx();cpuRegs={0,10,100};require(reinterpret_cast<Fn>(direct)()==55&&cpuRegs.pc==0x1000&&cpuRegs.cycle==15);++runs;
 cpuRegs={0x1000,10,100};require(reinterpret_cast<Fn>(dynamic)()==11&&cpuRegs.pc==0x1000&&cpuRegs.cycle==15);++runs;
 cpuRegs={0x1000,95,100};require(reinterpret_cast<Fn>(dynamic)()==22&&cpuRegs.cycle==100);++runs;
 std::printf("PASS: %u fallback gates and %u native linked/event dispatch executions, including compile/invalidate/relink\n",gate,runs);
}
'''
with TemporaryDirectory() as d:
    p=Path(d)/'test.cpp'; p.write_text(pre+known+tail+post)
    cmd=['clang++','-std=c++20','-O2','-msse4.1','-mno-avx','-ffunction-sections','-fdata-sections','-I.',str(p),'pcsx2/x86/BaseblockEx.cpp']
    cmd += ['common/emitter/'+x+'.cpp' for x in ('x86emitter','movs','groups','simd','jmp')]
    cmd += ['-Wl,--gc-sections','-o',str(Path(d)/'test')]
    subprocess.run(cmd,check=True); subprocess.run([str(Path(d)/'test')],check=True)
PYTHON
