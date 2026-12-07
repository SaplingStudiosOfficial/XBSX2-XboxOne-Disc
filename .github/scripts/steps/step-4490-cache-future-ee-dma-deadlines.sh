python - <<'PYTHON'
from pathlib import Path

def change(file, old, new, count=1):
    p = Path(file)
    d = p.read_bytes()
    nl = b'\r\n' if b'\r\n' in d else b'\n'
    a = old.encode().replace(b'\n', nl)
    b = new.encode().replace(b'\n', nl)
    assert d.count(a) == count, (file, old, d.count(a))
    p.write_bytes(d.replace(a,b))

ee = 'pcsx2/R5900.cpp'
change('pcsx2/R5900.h', 'extern void CPU_INT(', 'void CrowInvalidateDmaDeadline();\nextern void CPU_INT(')
change(ee, 'void cpuReset()\n{', '''// Derived state. Never serialized; reloads and DMA deadline writes invalidate it.
static struct
{
\tu64 cycle = 0;
\ts32 delay = 0;
\tu32 pending = 0; // zero means invalid
} crowDmaDeadline;

void CrowInvalidateDmaDeadline()
{
\tcrowDmaDeadline.pending = 0;
}

void cpuReset()
{
\tCrowInvalidateDmaDeadline();''')
change(ee, '__fi void CPU_INT( EE_EventType n, s32 ecycle)\n{',
    '__fi void CPU_INT( EE_EventType n, s32 ecycle)\n{\n\tCrowInvalidateDmaDeadline();')
change(ee, '__fi void cpuClearInt( uint i )\n{',
    '__fi void cpuClearInt( uint i )\n{\n\tCrowInvalidateDmaDeadline();')
change('pcsx2/SaveState.cpp', '#include "R3000A.h"', '#include "R3000A.h"\n#include "R5900.h"')
change('pcsx2/SaveState.cpp', 'Freeze(cpuRegs);', 'Freeze(cpuRegs);\n\tCrowInvalidateDmaDeadline();')
# IPU also modifies a deadline directly when waiting for FIFO work.
ipu = 'pcsx2/IPU/IPUdma.cpp'
for indent in ('\t\t', '\t\t\t'):
    change(ipu, '\n'+indent+'cpuRegs.eCycle[4] = 0x9999;',
        '\n'+indent+'CrowInvalidateDmaDeadline();\n'+indent+'cpuRegs.eCycle[4] = 0x9999;')

change(ee, '\tconst u32 pending = cpuRegs.interrupt;\n\tif (std::has_single_bit(pending)', '''\tconst u32 pending = cpuRegs.interrupt;
\tconstexpr s32 safeHorizon = 1 << 20;
\tconst s64 nextDistance = static_cast<s64>(cpuRegs.nextEventCycle - cpuRegs.cycle);
\tconst bool canCache = !CHECK_INSTANTDMAHACK && eeRunInterruptScan == INT_NOT_RUNNING &&
\t\t(pending & (pending - 1)) && (pending & ~scanned) == 0 &&
\t\tnextDistance >= -safeHorizon && nextDistance <= safeHorizon;
\tif (canCache && pending == crowDmaDeadline.pending &&
\t\tcpuRegs.cycle - crowDmaDeadline.cycle < static_cast<u64>(crowDmaDeadline.delay))
\t{
\t\tcpuSetNextEvent(crowDmaDeadline.cycle, crowDmaDeadline.delay);
\t\treturn ((pending & 0x1FFFF) & ~cpuRegs.dmastall) != 0;
\t}
\tif (std::has_single_bit(pending)''')
# Track whether the original pass called any handler. A pure deadline
# pass is reusable until its earliest due cycle or a mutation.
change(ee, 'static __fi void TESTINT( u8 n, void (*callback)() )', 'static __fi void TESTINT(u8 n, void (*callback)(), bool& handled)')
change(ee, '\t\tcpuClearInt( n );\n\t\tcallback();', '\t\thandled = true;\n\t\tcpuClearInt( n );\n\t\tcallback();')
change(ee, '\teeRunInterruptScan = INT_RUNNING;\n\n\twhile', '\tbool handled = false;\n\teeRunInterruptScan = INT_RUNNING;\n\n\twhile')
p = Path(ee)
data = p.read_bytes()
import re
data, n = re.subn(rb'(\bTESTINT\([A-Z0-9_]+, [A-Za-z0-9_]+)\);', rb'\1, handled);', data)
assert n == 15, n
p.write_bytes(data)
change(ee, '\teeRunInterruptScan = INT_NOT_RUNNING;\n\n\tif ((cpuRegs.interrupt', '''\teeRunInterruptScan = INT_NOT_RUNNING;

\tif (canCache && !handled && cpuRegs.interrupt == pending)
\t{
\t\ts64 earliest = safeHorizon + 1;
\t\tfor (u32 bits = pending; bits; bits &= bits - 1)
\t\t{
\t\t\tconst unsigned n = std::countr_zero(bits);
\t\t\tconst s64 origin = static_cast<s64>(cpuRegs.sCycle[n] - cpuRegs.cycle);
\t\t\tconst s64 remaining = static_cast<s64>(cpuRegs.sCycle[n] + cpuRegs.eCycle[n] - cpuRegs.cycle);
\t\t\tif (origin < -safeHorizon || origin > safeHorizon || remaining <= 0 || remaining > safeHorizon)
\t\t\t{
\t\t\t\tearliest = safeHorizon + 1;
\t\t\t\tbreak;
\t\t\t}
\t\t\tearliest = std::min(earliest, remaining);
\t\t}
\t\tif (earliest <= safeHorizon)
\t\t\tcrowDmaDeadline = {cpuRegs.cycle, static_cast<s32>(earliest), pending};
\t}

\tif ((cpuRegs.interrupt''')
PYTHON
git diff --check
