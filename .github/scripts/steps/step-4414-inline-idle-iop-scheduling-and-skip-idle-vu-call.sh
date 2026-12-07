python - <<'PYTHON'
from pathlib import Path

p = Path('pcsx2/R5900.cpp')
raw = p.read_bytes()
eol = b'\r\n' if b'\r\n' in raw else b'\n'
text = raw.decode().replace('\r\n', '\n')

def change(old, new):
    global text
    assert text.count(old) == 1, (old, text.count(old))
    text = text.replace(old, new)

def move_horizon(file, old, new):
    path = Path(file)
    data = path.read_bytes()
    assert data.count(old) == 1
    path.write_bytes(data.replace(old, new))

decl = b'static constexpr uint iopWaitCycles = 384; // Keep inline with EE wait cycle max.'
move_horizon('pcsx2/R3000A.cpp', decl, b'')
anchor = b'extern s32 psxNextDeltaCounter;'
move_horizon('pcsx2/R3000A.h', anchor, b'inline constexpr u32 iopWaitCycles = 384;' + eol + anchor)
change('#include "R3000A.h"', '#include "R3000A.h"\n#include "IopHw.h"')
change('__fi void _cpuEventTest_Shared()', '''static __fi bool CrowTryIdleIopEvent()
{
\tif (psxRegs.interrupt)
\t\treturn false;

\tconst u64 cycle = psxRegs.cycle;
\tconst u64 counterStart = psxNextStartCounter;
\tconst s32 counterDelta = psxNextDeltaCounter;
\tif (static_cast<s32>(cycle - counterStart) >= counterDelta)
\t\treturn false;
\tif ((psxRegs.CP0.n.Status & 0xFE01) >= 0x401 && psxHu32(HW_ICTRL) != 0 &&
\t\t(psxHu32(HW_ISTAT) & psxHu32(HW_IMASK)) != 0)
\t\treturn false;

\t// Same deadline calculation as iopEventTest, with one final store.
\tconst u64 horizon = cycle + iopWaitCycles;
\tpsxRegs.iopNextEventCycle = counterDelta < static_cast<s32>(horizon - counterStart) ?
\t\tcounterStart + counterDelta : horizon;
\treturn true;
}

__fi void _cpuEventTest_Shared()''')
change('\tiopEventTest();', '\tif (!CrowTryIdleIopEvent())\n\t\tiopEventTest();')
# Re-read VPU status after VU0, which can change VU1's state.
for unit, condition in ((0, 'VU0.VI[REG_VPU_STAT].UL & 1u'),
                        (1, 'THREAD_VU1 || (VU0.VI[REG_VPU_STAT].UL & 0x100u)')):
    call = f'CpuVU{unit}->ExecuteBlock();'
    assert text.count(call) == 1
    line = next(line for line in text.splitlines() if call in line)
    indent = line[:-len(call)]
    change(line, f'{indent}if ({condition})\n{indent}\t{call}')
change('\tconst u32 iop_clock = PSXCLK;\n\tconst float mutiplier', '''\tconst u32 iop_clock = PSXCLK;
\tconst u64 iopDelta = psxRegs.iopNextEventCycle - psxRegs.cycle;
\tif (iop_clock == 36864000u && iopDelta <= 65536 && EEsCycle >= -65536 && EEsCycle <= 65536)
\t{
\t\t// All terms and results in this range are exact in the old float path.
\t\tconst s32 deadline = static_cast<s32>(iopDelta * 8);
\t\tcpuSetNextEventDelta(EEsCycle >= deadline ? 48 : deadline - EEsCycle);
\t}
\telse
\t{
\tconst float mutiplier''')
a = text.index('\tconst float mutiplier', text.index('const u64 iopDelta'))
b = text.index('\n\t// Apply vsync and other counter nextCycles', a)
text = text[:a] + '\n'.join('\t' + line if line else line for line in text[a:b].rstrip().split('\n')) + '\n\t}\n' + text[b:]
p.write_bytes(text.encode().replace(b'\n', eol))
PYTHON
git diff --check
