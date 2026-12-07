python - <<'PYTHON'
from pathlib import Path
import os,re

def change(file, old, new):
    p=Path(file); d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert d.count(a)==1,(file,old[:100],d.count(a))
    p.write_bytes(d.replace(a,b))

mode=os.environ.get('CROW_EE_CPU','optimized')
assert mode in ('bundle','deadline-fast','event-inline','full-fast','dma-fast','slice-fast','event-fast','optimized','stock')
if mode in ('bundle','deadline-fast','event-inline','full-fast','dma-fast','slice-fast','event-fast','optimized'):
    # Preserve the original float conversion/truncation and PS1 clock fallback.
    # PS2's normal clock ratio is exactly 8, so avoid a runtime FP division.
    for f in ('pcsx2/R5900.cpp','pcsx2/R3000A.cpp'):
        change(f,'const float mutiplier = static_cast<float>(PS2CLK) / static_cast<float>(PSXCLK);',
            'const u32 iop_clock = PSXCLK;\n\tconst float mutiplier = (iop_clock == 36864000u) ? 8.0f : (static_cast<float>(PS2CLK) / static_cast<float>(iop_clock));')
    f='pcsx2/R5900.cpp'
    change(f,'const int nextIopEventDeta = ((psxRegs.iopNextEventCycle - psxRegs.cycle) * mutiplier);',
        'const float next_iop_event = (psxRegs.iopNextEventCycle - psxRegs.cycle) * mutiplier;\n\tconst int nextIopEventDeta = static_cast<int>(next_iop_event);')
    change(f,'cpuSetNextEventDelta(((psxRegs.iopNextEventCycle - psxRegs.cycle) * mutiplier) - EEsCycle);',
        'cpuSetNextEventDelta(next_iop_event - EEsCycle);')
    # The original calls memcpy twice even for nonwrapping FIFO operations.
    # A four-word contiguous copy is common for DMA tags. Leave junk semantics alone.
    f='pcsx2/Sif.h'
    change(f, '\t\t\tmemcpy(&data[writePos], from, wP0 << 2);\n\t\t\tmemcpy(&data[0], &from[wP0], wP1 << 2);',
        '\t\t\tif (wP0 == 4)\n\t\t\t\tmemcpy(&data[writePos], from, 16);\n\t\t\telse\n\t\t\t\tmemcpy(&data[writePos], from, wP0 << 2);\n\t\t\tif (wP1 != 0)\n\t\t\t\tmemcpy(&data[0], &from[wP0], wP1 << 2);')
    change(f, '\t\t\tmemcpy(to, &data[readPos], wP0 << 2);\n\t\t\tmemcpy(&to[wP0], &data[0], wP1 << 2);',
        '\t\t\tif (wP0 == 4)\n\t\t\t\tmemcpy(to, &data[readPos], 16);\n\t\t\telse\n\t\t\t\tmemcpy(to, &data[readPos], wP0 << 2);\n\t\t\tif (wP1 != 0)\n\t\t\t\tmemcpy(&to[wP0], &data[0], wP1 << 2);')
    # Isolate the bit reader optimization from the unvalidated SIMD IDCT.
    # With V5 simd selected, these identical replacements already exist.
    if os.environ.get('IPU_CPU','scalar') == 'scalar':
        for f,widths in (('pcsx2/IPU/IPU_MultiISA.cpp',(64,32)),('pcsx2/IPU/IPU.cpp',(32,))):
            for width in widths:
                d=Path(f).read_text()
                pat=rf'\t\tu{width} mask = \(0xff >> shift\);\n\t\tmask = mask [^\n]+;\n\n\t\t\*\(u{width}\*\)address = [^\n]+;'
                match=re.search(pat,d); assert match,(f,width)
                endian='BigEndian64' if width==64 else 'BigEndian'
                new=(f'\t\tu{width} word;\n\t\tstd::memcpy(&word, readpos, sizeof(word));\n'
                     f'\t\tword = {endian}(({endian}(word) << shift) | (static_cast<u{width}>(readpos[{width//8}]) >> (8 - shift)));\n'
                     '\t\tstd::memcpy(address, &word, sizeof(word));')
                change(f,match.group(),new)
# Fine-grained diagnostics, only in existing opt-in sampled build. Inclusive wall time, not exclusive CPU time.
if os.environ.get('EE_PROFILE','off') == 'sample':
    change('pcsx2/CrowEEProfile.h','enum Unit { Event, IOP, IPU, Compile, GIF, VIF0, VIF1, Count };','enum Unit { Event, IOP, IPU, Compile, GIF, VIF0, VIF1, IRQ, VU0, VU1, Count };')
    f='pcsx2/R5900.cpp'
    change(f,'static __fi bool _cpuTestInterrupts()\n{','static __fi bool _cpuTestInterrupts()\n{\n\tstatic thread_local unsigned crow_irq_seq = 9;\n\tCrowEEProfile::Scope crow_irq(CrowEEProfile::IRQ, crow_irq_seq);')
    for i in (0,1):
        change(f,f'\tCpuVU{i}->ExecuteBlock();',f'\t{{\n\t\tstatic thread_local unsigned crow_vu{i}_seq = {23+i*16};\n\t\tCrowEEProfile::Scope crow_vu{i}(CrowEEProfile::VU{i}, crow_vu{i}_seq);\n\t\tCpuVU{i}->ExecuteBlock();\n\t}}')
    change('pcsx2-uwp/src/UWPHost.cpp','"VIF1 transfer"};','"VIF1 transfer", "EE DMA interrupt scan (inclusive)", "VU0 on EE thread", "VU1 sync on EE thread"};')
print('CrowPS2 V6.6 EE mode:',mode)
PYTHON
git diff --check
