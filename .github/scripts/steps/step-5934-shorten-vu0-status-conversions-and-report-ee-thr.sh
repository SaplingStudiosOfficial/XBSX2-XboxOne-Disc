python - <<'PYTHON'
from pathlib import Path
import os


def edit(filename, replacements):
    path = Path(filename)
    raw = path.read_bytes()
    endline = b"\r\n" if b"\r\n" in raw else b"\n"
    source = raw.decode().replace("\r\n", "\n")
    for before, after in replacements:
        assert source.count(before) == 1, (filename, before[:100], source.count(before))
        source = source.replace(before, after)
    path.write_bytes(source.encode().replace(b"\n", endline))


if os.environ["CROW_VU_STATUS"] == "lookup":
    edit("pcsx2/x86/microVU_Alloc.inl", [
        ("// Denormalizes Status Flag; destroys tmp1/tmp2", """// The macro path has ECX available as a scratch register.
alignas(64) static constexpr auto macroCurrentStatus = [] {
	std::array<u8, 256> values{};
	for (u32 bits = 0; bits < values.size(); ++bits)
		values[bits] = ((bits & 0x0f) != 0) | (((bits & 0xf0) != 0) << 1);
	return values;
}();

alignas(64) static constexpr auto macroStickyStatus = [] {
	auto values = macroCurrentStatus;
	for (u8& value : values)
		value <<= 6;
	return values;
}();

static void mVUNormalizeMacroStatus()
{
	const sptr stickyOffset = reinterpret_cast<sptr>(macroStickyStatus.data()) - reinterpret_cast<sptr>(xGetTextPtr());
	const sptr currentOffset = reinterpret_cast<sptr>(macroCurrentStatus.data()) - reinterpret_cast<sptr>(xGetTextPtr());
	if (!xGetTextPtr() || stickyOffset != static_cast<s32>(stickyOffset) || currentOffset != static_cast<s32>(currentOffset))
	{
		mVUallocSFLAGc(eax, gprF0, 0);
		return;
	}

	_freeX86reg(ecx.GetId());
	xMOVZX(ecx, xRegister8(gprF0));
	xMOVZX(eax, xRegister16(gprF0));
	xSHR(eax, 8);
	xSHR(gprF0, 16);
	xMOVZX(ecx, ptr8[RTEXTPTR + rcx + stickyOffset]);
	xMOVZX(eax, ptr8[RTEXTPTR + rax + currentOffset]);
	xSHL(gprF0, 2);
	xOR(eax, ecx);
	xOR(eax, gprF0);
}

alignas(64) static constexpr auto macroExpandedStatus = [] {
	std::array<u32, 4096> values{};
	for (u32 bits = 0; bits < values.size(); ++bits)
		values[bits] = ((bits >> 3) & 0x18) | ((bits << 11) & 0x1800) | ((bits << 14) & 0x3cf0000);
	return values;
}();

// Denormalizes Status Flag; destroys tmp1."""),
        ("""const x32& tmp1 = ecx, const x32& tmp2 = edx)
{
	xMOV(tmp2, ptr32[memAddr]);
	xMOV(reg, tmp2);
	xSHR(reg, 3);
	xAND(reg, 0x18);

	xMOV(tmp1, tmp2);
	xSHL(tmp1, 11);
	xAND(tmp1, 0x1800);
	xOR(reg, tmp1);

	xSHL(tmp2, 14);
	xAND(tmp2, 0x3cf0000);
	xOR(reg, tmp2);""", """const x32& tmp1 = ecx)
{
	xMOV(reg, ptr32[memAddr]);
	xAND(reg, 0xfff);
	xMOV(reg, ptr32[xComplexAddress(xAddressReg(tmp1), const_cast<u32*>(macroExpandedStatus.data()), xAddressReg(reg.GetId()) * 4)]);"""),
    ])
    edit("pcsx2/x86/microVU_Macro.inl", [
        ("mVUallocSFLAGd(&vu0Regs.VI[REG_STATUS_FLAG].UL, gprF0, eax, ecx);",
         "mVUallocSFLAGd(&vu0Regs.VI[REG_STATUS_FLAG].UL, gprF0, eax);"),
        ("mVUallocSFLAGc(eax, gprF0, 0);", "mVUNormalizeMacroStatus();"),
    ])

edit("pcsx2/PerformanceMetrics.h", [
    ("\tdouble GetCPUThreadAverageTime();", "\tdouble GetCPUThreadAverageTime();\n\tu64 GetCPUThreadTotalTicks();"),
])
edit("pcsx2/PerformanceMetrics.cpp", [
    ("double PerformanceMetrics::GetCPUThreadAverageTime()", """u64 PerformanceMetrics::GetCPUThreadTotalTicks()
{
	return s_last_cpu_time;
}

double PerformanceMetrics::GetCPUThreadAverageTime()"""),
])
edit("pcsx2-uwp/src/UWPHost.cpp", [
    ("	static u64 s_tracker_generation = 0;", "	static u64 s_tracker_generation = 0;\n\tstatic u64 s_ee_ticks = 0, s_vsyncs = 0;"),
    ("""	if (!s_line_ms || s_tracker_generation != generation)
	{""", """	const u64 ee_ticks = PerformanceMetrics::GetCPUThreadTotalTicks();
	const u64 vsyncs = PerformanceMetrics::GetFrameNumber();
	if (!s_line_ms || s_tracker_generation != generation)
	{
		s_ee_ticks = ee_ticks;
		s_vsyncs = vsyncs;"""),
    ("""	s_line_ms = now;
	s_fps = s_game_fps = s_ee""", """	if (s_ee_ticks && ee_ticks >= s_ee_ticks && vsyncs > s_vsyncs)
	{
		const u64 elapsed_cycles = ee_ticks - s_ee_ticks;
		const u64 elapsed_vsyncs = vsyncs - s_vsyncs;
		Console.WriteLn(fmt::format("CrowPS2 EE thread: {} host cycles / {} vertical syncs ({:.0f} cycles per vertical sync)",
			elapsed_cycles, elapsed_vsyncs, double(elapsed_cycles) / double(elapsed_vsyncs)));
	}
	s_ee_ticks = ee_ticks;
	s_vsyncs = vsyncs;
	s_line_ms = now;
	s_fps = s_game_fps = s_ee"""),
])
PYTHON
git diff --check
