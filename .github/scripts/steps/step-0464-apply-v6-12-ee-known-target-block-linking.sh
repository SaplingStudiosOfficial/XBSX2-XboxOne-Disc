python - <<'PYTHON'
from pathlib import Path
import os
mode=os.environ.get('CROW_EE_JIT','cache-logic')
if mode not in ('link','link-logic','delay-link','ee-fast'):
    print('V6.12: original register-jump dispatch retained')
    raise SystemExit(0)
def change(file, old, new, count=1):
    p=Path(file); d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert d.count(a)==count,(file,old[:90],d.count(a))
    p.write_bytes(d.replace(a,b))
h='pcsx2/x86/iR5900.h'
f='pcsx2/x86/ix86-32/iR5900.cpp'
j='pcsx2/x86/ix86-32/iR5900Jump.cpp'
change(h,'void SetBranchReg();','void SetBranchReg();\nbool CrowSetKnownBranchReg(u32 imm);')
change(f,'static void iBranchTest(u32 newpc = 0xffffffff);','static void iBranchTest(u32 newpc = 0xffffffff, bool allow_waitloop = true);')
change(f,'static void iBranchTest(u32 newpc)\n','static void iBranchTest(u32 newpc, bool allow_waitloop)\n')
change(f,'if (EmuConfig.Speedhacks.WaitLoop && s_nBlockFF && newpc == s_branchTo)','if (allow_waitloop && EmuConfig.Speedhacks.WaitLoop && s_nBlockFF && newpc == s_branchTo)')
change(f,'// Branch to a runtime variable target', '''// V6.12: constant-propagated register jumps can use the existing static link.
// Only called after the delay slot has been emitted. Do not introduce the
// immediate-branch wait-loop shortcut or skip the normal event scheduler.
bool CrowSetKnownBranchReg(u32 imm)
{
	if (imm == 0 || (imm & 3) != 0 || EmuConfig.Gamefixes.GoemonTlbHack)
		return false;
	// Unmapped pages share a dummy LUT: never hard-link them by HWADDR.
	if (PC_GETBLOCK(imm) == &recLutUnmapped.data()[(imm & 0xffff) / 4])
		return false;
	g_branch = 1;
	iFlushCall(FLUSH_EVERYTHING);
	xMOV(ptr32[&cpuRegs.pc], imm);
	iBranchTest(imm, false);
	return true;
}

// Branch to a runtime variable target''')
# Both JR and JALR reach this existing else only when the delay slot was
# already swapped by upstream. In JALR, rd==rs prevents that swap. Read the
# source constant at exactly the point where upstream reads the target.
change(j,'\telse\n\t{\n\t\tif (GPR_IS_DIRTY_CONST(_Rs_) || _hasX86reg(X86TYPE_GPR, _Rs_, 0))', '''	else
	{
		if (GPR_IS_CONST1(_Rs_) && CrowSetKnownBranchReg(g_cpuConstRegs[_Rs_].UL[0]))
			return;
		if (GPR_IS_DIRTY_CONST(_Rs_) || _hasX86reg(X86TYPE_GPR, _Rs_, 0))''',2)
# Cold compile path uses the same existing dispatcher body, rather than
# duplicating the PC/LUT lookup. Event entry already falls into that body.
a='''	xFastCall((const void*)recRecompile, ptr32[&cpuRegs.pc]);

	// C equivalent:
	// u32 addr = cpuRegs.pc;
	// void(**base)() = (void(**)())recLUT[addr >> 16];
	// base[addr >> 2]();
	xMOV(eax, ptr[&cpuRegs.pc]);
	xMOV(edx, eax);
	xSHR(eax, 16);
	xMOV(rcx, ptrNative[xComplexAddress(rcx, recLUT, rax * wordsize)]);
	xJMP(ptrNative[rdx * (wordsize / 4) + rcx]);'''
change(f,a,'''\txFastCall((const void*)recRecompile, ptr32[&cpuRegs.pc]);
	// Share the existing lookup, which reloads the possibly changed PC.
	xJMP(DispatcherReg);''')
print('V6.12: known JR/JALR targets hard-linked; shared cold dispatcher; event and invalidation paths retained')
PYTHON
git diff --check
