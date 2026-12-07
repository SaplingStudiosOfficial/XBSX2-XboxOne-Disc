python - <<'PYTHON'
from pathlib import Path
import os
mode=os.environ['CROW_EE_JIT']
if mode not in ('cache-logic','cache','link-logic','delay-link','ee-fast'):
    print('V6.11: original register eviction retained')
    raise SystemExit(0)
def change(file,old,new):
    p=Path(file); d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'; a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert d.count(a)==1,(file,old[:100],d.count(a)); p.write_bytes(d.replace(a,b))
h='pcsx2/x86/iCore.h'
g='pcsx2/x86/ix86-32/iCore.cpp'
x='pcsx2/x86/iCore.cpp'
# The scalar allocator also serves IOP/COP2. Only opt in from EE GPR allocations.
change(h,'int _getFreeX86reg(int mode);','int _getFreeX86reg(int mode, int allocation_type = X86TYPE_TEMP);')
change(g,'int _getFreeX86reg(int mode)','int _getFreeX86reg(int mode, int allocation_type)')
change(g,'const int regnum = _getFreeX86reg(mode);','const int regnum = _getFreeX86reg(mode, type);')
change(g,'\tif (tempi != -1)\n\t{\n\t\t_freeX86reg(tempi);\n\t\treturn tempi;\n\t}', '''\tif (tempi != -1)
\t{
\t\t// CrowPS2: change only EE scalar GPR victims, never the IOP or COP2.
\t\t// Dead here means no later use in this block, NOT permission to drop writes.
\t\tif (allocation_type == X86TYPE_GPR && g_pCurInstInfo &&
\t\t\tx86regs[tempi].type == X86TYPE_GPR && !(mode & MODE_COP2))
\t\t{
\t\t\tconst int original = tempi;
\t\t\tconst bool original_used = EEINST_USEDTEST(x86regs[original].reg);
\t\t\tconst bool original_dirty = (x86regs[original].mode & MODE_WRITE) != 0;
\t\t\tunsigned best_rank = (original_used ? 2u : 0u) + (original_dirty ? 1u : 0u);
\t\t\tfor (uint i = 0; i < iREGCNT_GPR; ++i)
\t\t\t{
\t\t\t\tconst auto& r = x86regs[i];
\t\t\t\tif (!r.inuse || r.needed || r.type != X86TYPE_GPR || !_isAllocatableX86reg(i))
\t\t\t\t\tcontinue;
\t\t\t\tif ((mode & MODE_CALLEESAVED) && xRegister32::IsCallerSaved(i))
\t\t\t\t\tcontinue;
\t\t\t\tconst bool used = EEINST_USEDTEST(r.reg);
\t\t\t\tconst bool dirty = (r.mode & MODE_WRITE) != 0;
\t\t\t\t// Never evict a much newer live value merely to avoid a store.
\t\t\t\tif (used && static_cast<unsigned>(r.counter) > static_cast<unsigned>(x86regs[original].counter) + 8u)
\t\t\t\t\tcontinue;
\t\t\t\tconst unsigned rank = (used ? 2u : 0u) + (dirty ? 1u : 0u);
\t\t\t\tif (rank < best_rank || (rank == best_rank && r.counter < x86regs[tempi].counter))
\t\t\t\t{
\t\t\t\t\ttempi = static_cast<int>(i);
\t\t\t\t\tbest_rank = rank;
\t\t\t\t}
\t\t\t}
\t\t}
\t\t_freeX86reg(tempi);
\t\treturn tempi;
\t}''')
# Existing XMM dead/live pass determines the tier. Only replace a dirty EE victim
# with a clean same-type candidate in that tier, within a bounded recency window
# for live candidates. Never change VU/ACC/temp victim selection.
change(h,'int _getFreeXMMreg(u32 maxreg = iREGCNT_XMM);','int _getFreeXMMreg(u32 maxreg = iREGCNT_XMM, int allocation_type = XMMTYPE_TEMP);')
for start, end, typ in [('int _allocFPtoXMMreg(', 'int _allocGPRtoXMMreg(', 'XMMTYPE_FPREG'), ('int _allocGPRtoXMMreg(', 'int _allocFPACCtoXMMreg(', 'XMMTYPE_GPRREG')]:
    p=Path(x); d=p.read_bytes(); a=d.index(start.encode()); b=d.index(end.encode(),a+len(start)); part=d[a:b]; old=b'const int xmmreg = _getFreeXMMreg();'; assert part.count(old)==1; p.write_bytes(d[:a]+part.replace(old,('const int xmmreg = _getFreeXMMreg(iREGCNT_XMM, '+typ+');').encode())+d[b:])
anchor='int _getFreeXMMreg(u32 maxreg)'
change(x,anchor,'''static int CrowPreferCleanXMMVictim(int victim, u32 maxreg, bool dead_pass)
{
\tconst auto& old = xmmregs[victim];
\tif (!g_pCurInstInfo || !(old.mode & MODE_WRITE) ||
\t\t(old.type != XMMTYPE_GPRREG && old.type != XMMTYPE_FPREG))
\t\treturn victim;
\tint best = victim;
\tfor (u32 i = 0; i < maxreg; ++i)
\t{
\t\tconst auto& r = xmmregs[i];
\t\tif (!r.inuse || r.needed || r.type != old.type || (r.mode & MODE_WRITE))
\t\t\tcontinue;
\t\tconst bool used = r.type == XMMTYPE_GPRREG ? EEINST_USEDTEST(r.reg) : FPUINST_USEDTEST(r.reg);
\t\tif (dead_pass && used)
\t\t\tcontinue;
\t\tif (!dead_pass && static_cast<unsigned>(r.counter) > static_cast<unsigned>(old.counter) + 8u)
\t\t\tcontinue;
\t\tif (best == victim || r.counter < xmmregs[best].counter)
\t\t\tbest = static_cast<int>(i);
\t}
\treturn best;
}

'''+ 'int _getFreeXMMreg(u32 maxreg, int allocation_type)')
change(x,'\t\t_freeXMMreg(tempi);\n\t\treturn tempi;\n\t}\n\n\t// lastly, try without the used check','\t\tif (allocation_type == XMMTYPE_GPRREG || allocation_type == XMMTYPE_FPREG)\n\t\t\ttempi = CrowPreferCleanXMMVictim(tempi, maxreg, true);\n\t\t_freeXMMreg(tempi);\n\t\treturn tempi;\n\t}\n\n\t// lastly, try without the used check')
change(x,'\t\t_freeXMMreg(tempi);\n\t\treturn tempi;\n\t}\n\n\tpxFailRel("*PCSX2*: XMM Reg Allocation Error','\t\tif (allocation_type == XMMTYPE_GPRREG || allocation_type == XMMTYPE_FPREG)\n\t\t\ttempi = CrowPreferCleanXMMVictim(tempi, maxreg, false);\n\t\t_freeXMMreg(tempi);\n\t\treturn tempi;\n\t}\n\n\tpxFailRel("*PCSX2*: XMM Reg Allocation Error')
print('V6.11: bounded EE scalar and XMM spill selection applied; writeback unchanged')
PYTHON
git diff --check
