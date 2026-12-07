python - <<'PYTHON'
from pathlib import Path
import os

def change(file, old, new):
    path = Path(file)
    data = path.read_bytes()
    nl = b'\r\n' if b'\r\n' in data else b'\n'
    a = old.encode().replace(b'\n', nl)
    b = new.encode().replace(b'\n', nl)
    assert data.count(a) == 1, (file, old[:90], data.count(a))
    path.write_bytes(data.replace(a, b))

ee = 'pcsx2/R5900.cpp'
iop = 'pcsx2/R3000A.cpp'
for file in (ee, iop):
    change(file, '#include "Common.h"', '#include "Common.h"\n\n#include <bit>')
change(ee, '\teeRunInterruptScan = INT_RUNNING;\n\n\twhile', '''\t// With a single future event there is no handler to run or rescan.
\t// Use the original signed cycle checks and keep the same next deadline.
\tconstexpr u32 scanned =
\t\t(1u << VU_MTVU_BUSY) | (1u << DMAC_VIF1) | (1u << DMAC_GIF) |
\t\t(1u << DMAC_SIF0) | (1u << DMAC_SIF1) | (1u << DMAC_VIF0) |
\t\t(1u << DMAC_FROM_IPU) | (1u << DMAC_TO_IPU) | (1u << IPU_PROCESS) |
\t\t(1u << DMAC_FROM_SPR) | (1u << DMAC_TO_SPR) | (1u << DMAC_MFIFO_VIF) |
\t\t(1u << DMAC_MFIFO_GIF) | (1u << VIF_VU0_FINISH) | (1u << VIF_VU1_FINISH);
\tconst u32 pending = cpuRegs.interrupt;
\tif (std::has_single_bit(pending) && (pending & scanned) && !CHECK_INSTANTDMAHACK &&
		eeRunInterruptScan == INT_NOT_RUNNING)
\t{
\t\tconst unsigned n = std::countr_zero(pending);
\t\tif (!cpuTestCycle(cpuRegs.sCycle[n], cpuRegs.eCycle[n]))
\t\t{
\t\t\tcpuSetNextEvent(cpuRegs.sCycle[n], cpuRegs.eCycle[n]);
\t\t\treturn ((pending & 0x1FFFF) & ~cpuRegs.dmastall) != 0;
\t\t}
\t}

\teeRunInterruptScan = INT_RUNNING;

\twhile''')
change(iop, 'static __fi void _psxTestInterrupts()\n{', '''static __fi void _psxTestInterrupts()
{
\tconstexpr u32 scanned =
\t\t(1u << IopEvt_SIF0) | (1u << IopEvt_SIF1) | (1u << IopEvt_SIF2) |
\t\t(1u << IopEvt_SIO) | (1u << IopEvt_CdvdSectorReady) | (1u << IopEvt_CdvdRead) |
\t\t(1u << IopEvt_Cdvd) | (1u << IopEvt_Dma11) | (1u << IopEvt_Dma12) |
\t\t(1u << IopEvt_Cdrom) | (1u << IopEvt_CdromRead) | (1u << IopEvt_DEV9) |
\t\t(1u << IopEvt_USB);
\tconst u32 pending = psxRegs.interrupt;
\tif (std::has_single_bit(pending) && (pending & scanned))
\t{
\t\tconst unsigned n = std::countr_zero(pending);
\t\tif (!psxTestCycle(psxRegs.sCycle[n], psxRegs.eCycle[n]))
\t\t{
\t\t\tpsxSetNextBranch(psxRegs.sCycle[n], psxRegs.eCycle[n]);
\t\t\treturn;
\t\t}
\t}
''')
# CP0 first avoids touching IOP hardware registers when CPU exceptions are masked.
# Keep the existing predicate, profiler/trace calls, and exception effects.
change(iop, '''\tif ((psxHu32(HW_ICTRL) != 0) && ((psxHu32(HW_ISTAT) & psxHu32(HW_IMASK)) != 0))
\t{
\t\tif ((psxRegs.CP0.n.Status & 0xFE01) >= 0x401)
\t\t{
\t\t\tPSXCPU_LOG("Interrupt: %x  %x", psxHu32(HW_ISTAT), psxHu32(HW_IMASK));
\t\t\tpsxException(0, 0);
\t\t\tiopEventAction = true;
\t\t}
\t}''', '''\tif ((psxRegs.CP0.n.Status & 0xFE01) >= 0x401 &&
\t\tpsxHu32(HW_ICTRL) != 0 && (psxHu32(HW_ISTAT) & psxHu32(HW_IMASK)) != 0)
\t{
\t\tPSXCPU_LOG("Interrupt: %x  %x", psxHu32(HW_ISTAT), psxHu32(HW_IMASK));
\t\tpsxException(0, 0);
\t\tiopEventAction = true;
\t}''')
if os.environ.get('EE_PROFILE') == 'sample':
    header = 'pcsx2/CrowEEProfile.h'
    change(header, 'inline Counter counters[Count];', '''inline Counter counters[Count];
inline std::atomic<std::uint64_t> eeDeferredSamples{}, iopDeferredSamples{};
inline void RecordDeferral(std::atomic<std::uint64_t>& samples, unsigned& sequence)
{
    if ((++sequence & 63u) == 0)
        samples.fetch_add(1, std::memory_order_relaxed);
}''')
    change(ee, '\t\t\tcpuSetNextEvent(cpuRegs.sCycle[n], cpuRegs.eCycle[n]);',
        '\t\t\tstatic thread_local unsigned crow_deferral_seq = 0;\n'
        '\t\t\tCrowEEProfile::RecordDeferral(CrowEEProfile::eeDeferredSamples, crow_deferral_seq);\n'
        '\t\t\tcpuSetNextEvent(cpuRegs.sCycle[n], cpuRegs.eCycle[n]);')
    change(iop, '#include "Common.h"', '#include "Common.h"\n#include "CrowEEProfile.h"')
    change(iop, '\t\t\tpsxSetNextBranch(psxRegs.sCycle[n], psxRegs.eCycle[n]);',
        '\t\t\tstatic thread_local unsigned crow_deferral_seq = 0;\n'
        '\t\t\tCrowEEProfile::RecordDeferral(CrowEEProfile::iopDeferredSamples, crow_deferral_seq);\n'
        '\t\t\tpsxSetNextBranch(psxRegs.sCycle[n], psxRegs.eCycle[n]);')
    host = 'pcsx2-uwp/src/UWPHost.cpp'
    change(host, '\tfor (unsigned i=0; i<CrowEEProfile::Count; ++i)', '''\tconst auto eeDeferrals = CrowEEProfile::eeDeferredSamples.exchange(0, std::memory_order_relaxed);
\tconst auto iopDeferrals = CrowEEProfile::iopDeferredSamples.exchange(0, std::memory_order_relaxed);
\tConsole.WriteLn(fmt::format("Crow CPU sample: fast deferrals over {:.1f}s (estimated): EE {}, IOP {}",
\t\tseconds, eeDeferrals * 64, iopDeferrals * 64));
\tfor (unsigned i=0; i<CrowEEProfile::Count; ++i)''')
if os.environ.get('EE_CPU') in ('dma-fast', 'full-fast', 'event-inline', 'deadline-fast', 'bundle'):
    change(ee, '\t\tTESTINT(VU_MTVU_BUSY, MTVUInterrupt);', '''\t\t// A single pending channel can enter its original position in the pass.
\t\tswitch (cpuRegs.interrupt)
\t\t{
\t\t\tcase 1u << DMAC_VIF1: goto scan_vif1;
\t\t\tcase 1u << DMAC_GIF: goto scan_gif;
\t\t\tcase 1u << IPU_PROCESS: goto scan_ipu;
\t\t}
\t\tTESTINT(VU_MTVU_BUSY, MTVUInterrupt);''')
    for channel, handler, label in (
        ('DMAC_VIF1', 'vif1Interrupt', 'vif1'),
        ('DMAC_GIF', 'gifInterrupt', 'gif'),
        ('IPU_PROCESS', 'ipuCMDProcess', 'ipu'),
    ):
        call = f'TESTINT({channel}, {handler});'
        indent = '\t\t\t' if label == 'ipu' else '\t\t'
        change(ee, indent + call, f'\tscan_{label}:\n{indent}{call}\n'
            f'{indent}if ((cpuRegs.interrupt & ~(1u << {channel})) == 0)\n'
            f'{indent}\tgoto finish_pass;')
    # Always evaluate INT_REQ_LOOP, including when the same channel
    # reschedules itself at the current cycle.
    change(ee, '\t\tif (eeRunInterruptScan == INT_REQ_LOOP)', '\tfinish_pass:\n\t\tif (eeRunInterruptScan == INT_REQ_LOOP)')
print('V6.15: EE and IOP future interrupt deferrals and masked IOP poll fast path')
PYTHON
git diff --check
