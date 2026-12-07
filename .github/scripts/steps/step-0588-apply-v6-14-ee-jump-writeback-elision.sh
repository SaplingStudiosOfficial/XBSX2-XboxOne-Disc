python - <<'PYTHON'
from pathlib import Path
import os

if os.environ['CROW_EE_JIT'] != 'ee-fast':
    raise SystemExit(0)

def change(path, old, new, count=1):
    p = Path(path)
    data = p.read_bytes()
    nl = b'\r\n' if b'\r\n' in data else b'\n'
    a = old.encode().replace(b'\n', nl)
    b = new.encode().replace(b'\n', nl)
    assert data.count(a) == count, (path, old, data.count(a))
    p.write_bytes(data.replace(a, b))

h = 'pcsx2/x86/iR5900.h'
core = 'pcsx2/x86/ix86-32/iR5900.cpp'
jump = 'pcsx2/x86/ix86-32/iR5900Jump.cpp'
decl = 'bool CrowSetKnownBranchReg(u32 imm);'
change(h, decl, decl + '\nbool CrowCanLinkKnownBranchReg(u32 imm);\nvoid CrowEmitKnownBranchReg(u32 imm);')
change(core, 'bool CrowSetKnownBranchReg(u32 imm)\n{', 'bool CrowCanLinkKnownBranchReg(u32 imm)\n{')
change(core, '''\tif (PC_GETBLOCK(imm) == &recLutUnmapped.data()[(imm & 0xffff) / 4])
\t\treturn false;
\tg_branch = 1;''', '''\treturn PC_GETBLOCK(imm) != &recLutUnmapped.data()[(imm & 0xffff) / 4];
}

void CrowEmitKnownBranchReg(u32 imm)
{
\tg_branch = 1;''')
change(core, '''\tiBranchTest(imm, false);
\treturn true;''', '''\tiBranchTest(imm, false);
}

bool CrowSetKnownBranchReg(u32 imm)
{
\tif (!CrowCanLinkKnownBranchReg(imm))
\t\treturn false;
\tCrowEmitKnownBranchReg(imm);
\treturn true;''')

# Link eligibility depends on the target, gamefix and recompiler LUT, all
# established before emitting the delay slot. Keep the captured immediate
# independent of changes to the guest source register during slot emission.
change(jump, '''\t\t? g_cpuConstRegs[_Rs_].UL[0] : 0;''', '''\t\t? g_cpuConstRegs[_Rs_].UL[0] : 0;
\tconst bool linkKnownTarget = CrowCanLinkKnownBranchReg(knownTarget);''', 2)
change(jump, '''\t\tconst int wbreg = _allocX86reg(X86TYPE_PCWRITEBACK''', '''\t\tif (linkKnownTarget)
\t\t{
\t\t\trecompileNextInstruction(true, false);
\t\t\tCrowEmitKnownBranchReg(knownTarget);
\t\t\treturn;
\t\t}

\t\tconst int wbreg = _allocX86reg(X86TYPE_PCWRITEBACK''')
change(jump, '''\tint wbreg = -1;
\tif (!swap)''', '''\tint wbreg = -1;
\tif (!swap && !linkKnownTarget)''')
change(jump, '''\tif (_Rd_)
\t{
\t\t_deleteEEreg''', '''\t// JALR must publish its link register before emitting the delay slot.
\tif (_Rd_)
\t{
\t\t_deleteEEreg''')
anchor = '''\tif (!swap)
\t{
\t\trecompileNextInstruction(true, false);
'''
change(jump, anchor, anchor + '''\t\tif (linkKnownTarget)
\t\t{
\t\t\tCrowEmitKnownBranchReg(knownTarget);
\t\t\treturn;
\t\t}

''')
change(jump, '''\t\tif (knownTarget && CrowSetKnownBranchReg(knownTarget))
\t\t\treturn;

''', '', 2)
print('V6.14: eligible unswapped JR/JALR skip temporary PC writeback allocation')
PYTHON
git diff --check
