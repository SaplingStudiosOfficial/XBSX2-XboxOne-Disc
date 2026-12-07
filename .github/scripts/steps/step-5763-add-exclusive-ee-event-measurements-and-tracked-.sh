python - <<'PYTHON'
from pathlib import Path
import os

def edit(file, pairs):
    p = Path(file)
    raw = p.read_bytes()
    eol = b"\r\n" if b"\r\n" in raw else b"\n"
    source = raw.decode().replace("\r\n", "\n")
    for before, after in pairs:
        assert source.count(before) == 1, (file, before)
        source = source.replace(before, after)
    p.write_bytes(source.encode().replace(b"\n", eol))

if os.environ["CROW_EE_PROFILE"] == "sample":
    edit("pcsx2/CrowEEProfile.h", [
        ("inline Counter counters[Count];", """inline Counter counters[Count];
inline Counter event_exclusive[Count];"""),
        ("    Clock::time_point start;", """    Clock::time_point start;
    Scope* parent = nullptr;
    Clock::time_point event_start{};
    std::uint64_t child_ns = 0;
    bool in_sampled_event = false;
    static inline thread_local Scope* current_event_scope = nullptr;"""),
        ("        if (active) start = Clock::now();", """        parent = current_event_scope;
        in_sampled_event = parent || (unit == Event && active);
        if (active || in_sampled_event)
        {
            const auto now = Clock::now();
            if (active) start = now;
            if (in_sampled_event)
            {
                event_start = now;
                current_event_scope = this;
            }
        }"""),
        ("""        if (!active) return;
        const auto elapsed = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();""",
         """        if (!active && !in_sampled_event) return;
        const auto now = Clock::now();
        if (in_sampled_event)
        {
            current_event_scope = parent;
            const auto elapsed = static_cast<std::uint64_t>(
                std::chrono::duration_cast<std::chrono::nanoseconds>(now - event_start).count());
            if (parent) parent->child_ns += elapsed;
            event_exclusive[unit].ns.fetch_add(elapsed >= child_ns ? elapsed - child_ns : 0, std::memory_order_relaxed);
            if (!parent) event_exclusive[Event].samples.fetch_add(1, std::memory_order_relaxed);
        }
        if (!active) return;
        const auto elapsed = std::chrono::duration_cast<std::chrono::nanoseconds>(now-start).count();"""),
    ])
    edit("pcsx2-uwp/src/UWPHost.cpp", [
        ("\tfor (unsigned i=0; i<CrowEEProfile::Count; ++i)", """\tconst auto event_samples = CrowEEProfile::event_exclusive[CrowEEProfile::Event].samples.exchange(0, std::memory_order_relaxed);
	std::string event_breakdown;
	for (unsigned i = 0; i < CrowEEProfile::Count; ++i)
	{
		const auto ns = CrowEEProfile::event_exclusive[i].ns.exchange(0, std::memory_order_relaxed);
		if (ns)
			event_breakdown += fmt::format("{}{}: {:.2f}ms", event_breakdown.empty() ? "" : " | ",
				i == CrowEEProfile::Event ? "EE scheduler remainder" :
				i == CrowEEProfile::IRQ ? "DMA scan and callbacks remainder" : names[i], ns * 64.0 / 1e6);
	}
	if (event_samples)
		Console.WriteLn(fmt::format("CrowPS2 EE event breakdown over {:.1f}s ({} root samples, estimated non-overlapping time): {}",
			seconds, event_samples, event_breakdown));
	for (unsigned i=0; i<CrowEEProfile::Count; ++i)"""),
    ])

if os.environ["CROW_EE_HOTSPOTS"] == "on":
    edit("pcsx2/x86/ix86-32/iR5900.cpp", [
        ("// Keep per-session dumps small,", """// Count selected guest blocks on the EE thread, including hard-linked entries.
struct CrowEEBlockCount { u32 pc; u64 entries; };
static CrowEEBlockCount s_crow_ee_block_counts[] = {
	{0x00081FC0u, 0}, {0x001068E8u, 0}, {0x0016D938u, 0}, {0x0016E638u, 0},
	{0x00214AF0u, 0}, {0x00214B00u, 0}, {0x00214C28u, 0}, {0x00214500u, 0}, {0x00214510u, 0},
};

// Keep per-session dumps small,"""),
        ("\tstd::partial_sort(entries.begin(),", """\tconst auto dump_begin = Clock::now();
	u64 instrumented_entries = 0;
	for (auto& block : s_crow_ee_block_counts)
	{
		if (block.entries)
			Console.WriteLn(fmt::format("CrowPS2 EE block entries {:08X}: {}", block.pc, block.entries));
		instrumented_entries += block.entries;
		block.entries = 0;
	}
	if (instrumented_entries)
		Console.WriteLn(fmt::format("CrowPS2 EE counted entries: {} over {:.2f}s (one added counter update per tracked entry)",
			instrumented_entries, std::chrono::duration<double>(now - started).count()));
	std::partial_sort(entries.begin(),"""),
        ("\tstarted = now;\n}\n\nstatic void recEventTest()", """\tstarted = now;
	Console.WriteLn(fmt::format("CrowPS2 EE diagnostic report time: {:.2f} ms",
		std::chrono::duration<double, std::milli>(Clock::now() - dump_begin).count()));
}

static void recEventTest()"""),
        ("\tmemory_protect_recompiled_code(startpc, (s_nEndBlock - startpc) >> 2);", """\tmemory_protect_recompiled_code(startpc, (s_nEndBlock - startpc) >> 2);
	// Blocks may be compiled during BIOS startup, before the game CRC is set.
	for (auto& block : s_crow_ee_block_counts)
	{
		if (block.pc == HWADDR(startpc))
		{
			xADD(ptr64[&block.entries], 1);
			break;
		}
	}"""),
    ])
PYTHON
