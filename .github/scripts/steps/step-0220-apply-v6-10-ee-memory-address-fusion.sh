python - <<'PYTHON'
from pathlib import Path
import os
mode=os.environ['CROW_EE_JIT']
assert mode in ('memory','memory-logic','compact-logic','repaired','compact-imm','stock','cache','cache-logic','link','link-logic','delay-link','ee-fast')
if mode not in ('memory','memory-logic','cache-logic','link-logic','delay-link','ee-fast'):
    print('V6.10: original address calculation retained')
    raise SystemExit(0)
p=Path('pcsx2/x86/ix86-32/iR5900LoadStore.cpp')
d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'
def change(old,new,count=1):
    global d
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert d.count(a)==count,(old,d.count(a))
    d=d.replace(a,b)
# Shared with the executable regression test; no allocator or VTLB dependencies here.
h=Path('pcsx2/x86/ix86-32/CrowEEAddress.h')
assert not h.exists()
h.write_text('''// CrowPS2: 32-bit wrapped guest address, independent of host pointer width.
#pragma once
#include "common/emitter/x86emitter.h"
inline void CrowEmitEEAddress(const x86Emitter::xRegister32& dst, int src, int offset)
{
    using namespace x86Emitter;
    xLEA(dst, ptr[xAddressReg(src) + static_cast<sptr>(offset)], true);
}
''')
change('#include "x86/iR5900LoadStore.h"', '#include "x86/iR5900LoadStore.h"\n#include "CrowEEAddress.h"')
change('using namespace Interpreter::OpcodeImpl;\n', '''using namespace Interpreter::OpcodeImpl;

// Fuse only when the base is already cached in a host GPR. Preserve existing
// preload, XMM, constant, and memory paths. The destination remains the original
// scratch address register; VTLB/backpatch register metadata is unchanged.
static void CrowLoadStoreAddress(bool quad_read = false)
{
    if (_Rs_ != 0 && _Imm_ != 0 && !GPR_IS_CONST1(_Rs_))
    {
        const int base = _checkX86reg(X86TYPE_GPR, _Rs_, MODE_READ);
        if (base >= 0)
        {
            // Preserve the original move helper's XMM-cache bookkeeping, too.
            (void)_checkXMMreg(XMMTYPE_GPRREG, _Rs_, MODE_READ);
            CrowEmitEEAddress(arg1regd, base, _Imm_);
            return;
        }
    }
    if (quad_read)
        _eeMoveGPRtoR(arg1reg, _Rs_);
    else
        _eeMoveGPRtoR(arg1regd, _Rs_);
    if (_Imm_ != 0)
        xADD(arg1regd, _Imm_);
}
''')
# Only normal aligned instruction paths. Leave unaligned merges, hardware checks,
# alignment masks, zero-base/constant cases and actual VTLB accesses unchanged.
old='\t\t_eeMoveGPRtoR(arg1regd, _Rs_);\n\t\tif (_Imm_ != 0)\n\t\t\txADD(arg1regd, _Imm_);'
for start,end in [('static void recLoad(u32','static void recStore(u32'),('void recLWC1()','void recSWC1()'),('void recSWC1()','} // namespace R5900::Dynarec::OpcodeImpl')]:
    a=d.index(start.encode()); b=d.index(end.encode(),a+len(start)); part=d[a:b]; o=old.encode().replace(b'\n',nl); n=b'\t\tCrowLoadStoreAddress();'; assert part.count(o)==1,start; d=d[:a]+part.replace(o,n)+d[b:]
change('\t\t_eeMoveGPRtoR(arg1reg, _Rs_);\n\t\tif (_Imm_ != 0)\n\t\t\txADD(arg1regd, _Imm_);\n\n\t\t// force 16 byte alignment', '\t\tCrowLoadStoreAddress(true);\n\n\t\t// force 16 byte alignment')
change('\t\t\t// TODO(Stenzek): Preload Rs when it\'s live. Turn into LEA.\n\t\t\t_eeMoveGPRtoR(arg1regd, _Rs_);\n\t\t\tif (_Imm_ != 0)\n\t\t\t\txADD(arg1regd, _Imm_);', '\t\t\tCrowLoadStoreAddress();')
p.write_bytes(d)
print('V6.10: cached-base address fusion applied to 5 load/store paths')
PYTHON
git diff --check
