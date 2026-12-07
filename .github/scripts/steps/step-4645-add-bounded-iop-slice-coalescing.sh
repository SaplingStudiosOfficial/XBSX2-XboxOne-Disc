python - <<'PYTHON'
from pathlib import Path
import os

budget = int(os.environ['CROW_HAIL_BUDGET'])
assert budget in (256, 512, 1024, 1536)
ee = 'pcsx2/R5900.cpp'

def change(file, old, new):
    p = Path(file)
    d = p.read_bytes()
    eol = b'\r\n' if b'\r\n' in d else b'\n'
    a = old.encode().replace(b'\n', eol)
    b = new.encode().replace(b'\n', eol)
    assert d.count(a) == 1, (file, old, d.count(a))
    p.write_bytes(d.replace(a,b))

if '#include "IopHw.h"' not in Path(ee).read_text():
    change(ee, '#include "R3000A.h"', '#include "R3000A.h"\n#include "IopHw.h"')
change(ee, '#include "Hardware.h"', '#include "Hardware.h"\n#include "Sif.h"')
change(ee, '__fi void _cpuEventTest_Shared()', '''static constexpr s32 CrowIopSliceLimit = @BUDGET@;

static __fi bool CrowDeferIopSlice(s32 debt)
{
\tif (debt >= CrowIopSliceLimit || psxRegs.interrupt || iopEventTestIsActive)
\t\treturn false;
\tif (PSXCLK != 36864000u || !VMManager::Internal::HasBootedELF())
\t\treturn false;
\tif (cpuTestCycle(nextStartCounter, nextDeltaCounter))
\t\treturn false;
\tif (psxHu32(HW_ICTRL) && (psxHu32(HW_ISTAT) & psxHu32(HW_IMASK)))
\t\treturn false;

\t// Preserve forced work, pending SIF transfers, and announced IOP deadlines.
\tconstexpr u32 sifEvents = (1u << DMAC_SIF0) | (1u << DMAC_SIF1) | (1u << DMAC_SIF2);
\tif (cpuRegs.interrupt & sifEvents)
\t\treturn false;
\tconst auto sifBusy = [](const _sif& sif) {
\t\treturn sif.ee.busy || sif.iop.busy || sif.fifo.size != 0;
\t};
\tif (sifBusy(sif0) || sifBusy(sif1) || sifBusy(sif2))
\t\treturn false;

\tconst s32 untilIopEvent = static_cast<s32>(psxRegs.iopNextEventCycle - psxRegs.cycle);
\treturn untilIopEvent > (CrowIopSliceLimit + 7) / 8;
}

__fi void _cpuEventTest_Shared()'''.replace('@BUDGET@', str(budget)))
change(ee, '\tif (EEsCycle > 0)\n\t\tiopEventAction = true;', '''\tconst bool crowDeferred = EEsCycle > 0 && !iopEventAction && CrowDeferIopSlice(EEsCycle);
\tif (EEsCycle > 0 && !crowDeferred)
\t\tiopEventAction = true;''')
change(ee, '\t// Apply vsync and other counter nextCycles', '''\t// Carry the full debt forward. Only shorten the next check.
\tif (crowDeferred)
\t\tcpuSetNextEventDelta(iopEventAction ? 0 : CrowIopSliceLimit - EEsCycle);

\t// Apply vsync and other counter nextCycles''')

if os.environ['EE_PROFILE'] == 'sample':
    change('pcsx2/CrowEEProfile.h', 'inline Counter counters[Count];',
        'inline Counter counters[Count];\ninline std::atomic<std::uint64_t> hailDeferred{};')
    change(ee, '\tif (EEsCycle > 0 && !crowDeferred)', '''\tif (crowDeferred)
\t{
\t\tstatic thread_local unsigned sequence = 0;
\t\tif ((++sequence & 63u) == 0)
\t\t\tCrowEEProfile::hailDeferred.fetch_add(1, std::memory_order_relaxed);
\t}
\tif (EEsCycle > 0 && !crowDeferred)''')
    change('pcsx2-uwp/src/UWPHost.cpp', '\tfor (unsigned i=0; i<CrowEEProfile::Count; ++i)', '''\tConsole.WriteLn(fmt::format("Crow Hail Mary: {} deferred IOP entries (estimated), over {:.1f}s",
\t\tCrowEEProfile::hailDeferred.exchange(0, std::memory_order_relaxed) * 64, seconds));
\tfor (unsigned i=0; i<CrowEEProfile::Count; ++i)''')

print(f'Hail Mary: experimental IOP scheduling interval {budget} guest EE cycles')
PYTHON
git diff --check
