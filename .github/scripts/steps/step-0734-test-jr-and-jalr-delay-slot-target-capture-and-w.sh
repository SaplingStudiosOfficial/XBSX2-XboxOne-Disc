python - <<'PYTHON'
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

src = Path('pcsx2/x86/ix86-32/iR5900Jump.cpp').read_text()
start = src.index('void recJR()')
jumps = src[start:src.index('#endif', start)]
pre = r'''
#include <cassert>
#include <cstdint>
using u32 = std::uint32_t;
using u64 = std::uint64_t;
enum eeOpcode { JR, JALR };
namespace EE { struct ProfilerStub { void EmitOp(eeOpcode) {} }; ProfilerStub Profiler; }
static struct { struct { bool GoemonTlbHack; } Gamefixes; } EmuConfig;
static union Reg { u32 UL[2]; u64 UD[1]; } g_cpuConstRegs[32];
static struct { struct { Reg r[32]; } GPR; u32 pcWriteback; } cpuRegs;
static unsigned rs = 3, rd = 3;
static bool isJalr, expectWriteback;
static unsigned allocations;
#define _Rs_ rs
#define _Rd_ rd
static bool isConst, spill, slotRan, linked, dynamic;
static u32 target, pc = 0x2000;
static constexpr bool EE_CONST_PROP = true;
#define GPR_IS_CONST1(r) isConst
#define GPR_IS_DIRTY_CONST(r) false
#define GPR_SET_CONST(r) (isConst = true)
enum { X86TYPE_PCWRITEBACK, X86TYPE_GPR, MODE_WRITE=4, MODE_CALLEESAVED=8, MODE_READ=16 };
static struct { bool inuse; int type; } x86regs[1];
using xRegister32 = int;
static constexpr int eax=1, ecx=2, rax=3;
struct Ptr { u32* operator[](u32* p) const { return p; } } ptr;
static bool TrySwapDelaySlot(unsigned, unsigned, unsigned, bool) { return false; }
static int _allocX86reg(int type, int, int) { ++allocations; x86regs[0]={true,type}; return 0; }
static void _eeMoveGPRtoR(int, unsigned r) { target = g_cpuConstRegs[r].UL[0]; }
static void xMOV(int, int) {}
static void xMOV(int, u32* p) { assert(p == &cpuRegs.pcWriteback); target = *p; }
static bool _hasX86reg(int, unsigned, int) { return false; }
static void _deleteEEreg(unsigned, int) {}
static void xWriteImm64ToMem(u64*, int, u32) {}
static void vtlb_DynV2P() { target += 0x1000; }
static void recompileNextInstruction(bool delay, bool swapped) {
    assert(delay && !swapped && x86regs[0].inuse == expectWriteback);
    if (isJalr) assert(g_cpuConstRegs[rd].UD[0] == pc + 4);
    if (spill && expectWriteback) { cpuRegs.pcWriteback = target; x86regs[0].inuse = false; }
    g_cpuConstRegs[rs].UL[0] = 0x9000;
    slotRan = true;
}
static bool CrowCanLinkKnownBranchReg(u32 address) {
    return address && !(address & 3) && !EmuConfig.Gamefixes.GoemonTlbHack;
}
static void CrowEmitKnownBranchReg(u32 address) {
    assert(slotRan && !x86regs[0].inuse);
    target = address;
    linked = true;
}
static bool CrowSetKnownBranchReg(u32 address) {
    if (!CrowCanLinkKnownBranchReg(address)) return false;
    CrowEmitKnownBranchReg(address);
    return true;
}
static void SetBranchReg() { assert(slotRan && !x86regs[0].inuse); dynamic = true; }
'''
post = r'''
int main() {
    for (auto jump : {recJR, recJALR}) {
        isJalr = jump == recJALR;
        for (unsigned test = 0; test < 8; ++test) {
            expectWriteback = !ELIDE || test >= 2;
            allocations = 0;
            spill = test & 1;
            isConst = test < 6;
            EmuConfig.Gamefixes.GoemonTlbHack = test >= 4 && test < 6;
            slotRan = linked = dynamic = false;
            const u32 original = test >= 2 && test < 4 ? 0x4001 : 0x4000;
            g_cpuConstRegs[rs].UL[0] = original;
            jump();
            assert(allocations == static_cast<unsigned>(expectWriteback));
            assert(slotRan && linked == (test < 2) && dynamic == (test >= 2));
            assert(target == original + (EmuConfig.Gamefixes.GoemonTlbHack ? 0x1000 : 0));
        }
    }
}
'''
with TemporaryDirectory() as d:
    test = Path(d) / 'delay.cpp'
    exe = Path(d) / 'delay'
    elide = int('const bool linkKnownTarget' in jumps)
    test.write_text(f'#define ELIDE {elide}\n#include <initializer_list>\n' + pre + jumps + post)
    subprocess.run(['c++', '-std=c++20', str(test), '-o', str(exe)], check=True)
    subprocess.run([str(exe)], check=True)
print('PASS: 16 JR/JALR target-capture and fallback cases')
PYTHON
