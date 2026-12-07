python - <<'PYTHON'
from pathlib import Path

def edit(name, changes):
    path = Path(name)
    raw = path.read_bytes()
    eol = b"\r\n" if b"\r\n" in raw else b"\n"
    source = raw.decode().replace("\r\n", "\n")
    for before, after in changes:
        assert source.count(before) == 1, (name, before)
        source = source.replace(before, after)
    path.write_bytes(source.encode().replace(b"\n", eol))

edit("pcsx2/x86/iR5900.h", [
    ("extern bool g_recompilingDelaySlot;", """extern bool g_recompilingDelaySlot;

// Compile-time state for the immediately following equality branch.
struct CrowEEUnsignedCompare
{
	u8* code_end = nullptr;
	u32 branch_pc = 0;
	u32 result_gpr = 0;
};
extern CrowEEUnsignedCompare g_crow_ee_unsigned_compare;"""),
])
edit("pcsx2/x86/ix86-32/iR5900.cpp", [
    ("static void recRecompile(const u32 startpc)\n{", """CrowEEUnsignedCompare g_crow_ee_unsigned_compare;

static void recRecompile(const u32 startpc)
{
	g_crow_ee_unsigned_compare = {};"""),
])
edit("pcsx2/x86/ix86-32/iR5900Arit.cpp", [
    ("""static void recSLTU_(int info)
{
	recSLTs_(info, 0);
}""", """static void recSLTU_(int info)
{
	recSLTs_(info, 0);
	// The distinct-destination path ends at SETB, which preserves flags.
	if (!g_recompilingDelaySlot && _Rd_ != _Rs_ && _Rd_ != _Rt_)
		g_crow_ee_unsigned_compare = {xGetPtr(), pc, static_cast<u32>(_Rd_)};
}"""),
])
edit("pcsx2/x86/ix86-32/iR5900Branch.cpp", [
    ("static void recSetBranchEQ(int bne, int process)", """static bool CrowTryBranchFromUnsignedCompare(bool bne, bool swapped, u32 branch_pc)
{
	const auto& compare = g_crow_ee_unsigned_compare;
	const u32 result = _Rs_ == 0 ? _Rt_ : _Rt_ == 0 ? _Rs_ : 0;
	// A swapped delay slot must have emitted no host code. Any breakpoint,
	// ALU operation or other emitted instruction keeps the ordinary compare.
	if (!swapped || !result || compare.result_gpr != result ||
		compare.branch_pc != branch_pc || compare.code_end != xGetPtr() ||
		(g_cpuHasConstReg & ~g_cpuFlushedConstReg))
		return false;

	// GPR writeback is MOV-only. Avoid any other flush until after the Jcc.
	for (u32 i = 0; i < iREGCNT_XMM; ++i)
	{
		if (xmmregs[i].inuse && (xmmregs[i].mode & MODE_WRITE))
			return false;
	}
	for (u32 i = 0; i < iREGCNT_GPR; ++i)
	{
		if (x86regs[i].inuse && (x86regs[i].mode & MODE_WRITE) && x86regs[i].type != X86TYPE_GPR)
			return false;
	}
	_flushX86regs();
	// SLTU produces one when CF is set. This Jcc selects the fallthrough path.
	j32Ptr[0] = bne ? JAE32(0) : JB32(0);
	return true;
}

static void recSetBranchEQ(int bne, int process)"""),
    ("""		const bool swap = TrySwapDelaySlot(_Rs_, _Rt_, 0, true);

		recSetBranchEQ(0, process);""", """		const u32 branch_pc = pc - 4;
		const bool swap = TrySwapDelaySlot(_Rs_, _Rt_, 0, true);

		if (!CrowTryBranchFromUnsignedCompare(false, swap, branch_pc))
			recSetBranchEQ(0, process);"""),
    ("""	const bool swap = TrySwapDelaySlot(_Rs_, _Rt_, 0, true);

	recSetBranchEQ(1, process);""", """	const u32 branch_pc = pc - 4;
	const bool swap = TrySwapDelaySlot(_Rs_, _Rt_, 0, true);

	if (!CrowTryBranchFromUnsignedCompare(true, swap, branch_pc))
		recSetBranchEQ(1, process);"""),
])
PYTHON
