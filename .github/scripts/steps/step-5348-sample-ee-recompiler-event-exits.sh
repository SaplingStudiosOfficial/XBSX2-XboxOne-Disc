python - <<'PYTHON'
from pathlib import Path

path = Path("pcsx2/x86/ix86-32/iR5900.cpp")
raw = path.read_bytes()
eol = b"\r\n" if b"\r\n" in raw else b"\n"
source = raw.decode().replace("\r\n", "\n")

def replace(before, after):
    global source
    assert source.count(before) == 1, before
    source = source.replace(before, after)

replace('#include "common/Perf.h"', '''#include "common/Perf.h"

#include <algorithm>
#include <array>
#include <chrono>''')

replace('static void recEventTest()\n{\n\t_cpuEventTest_Shared();', '''// Event exits supply a guest resume PC, without adding instrumentation to
// compiled blocks. This histogram is biased toward scheduler boundaries.
static void CrowSampleEEEvent(u32 guest_pc)
{
	if (!VMManager::Internal::HasBootedELF() || VMManager::GetState() != VMState::Running)
		return;

	using Clock = std::chrono::steady_clock;
	struct Entry { u32 pc, hits; };
	static std::array<Entry, 1024> entries{};
	static u32 samples = 0, dropped = 0, crc = 0;
	static Clock::time_point started{};
	const auto now = Clock::now();
	const u32 game_crc = VMManager::GetCurrentCRC();
	if (crc != game_crc || started == Clock::time_point{} || now - started > std::chrono::seconds(30))
	{
		crc = game_crc;
		started = now;
		entries = {};
		samples = dropped = 0;
	}

	const u32 hash = (guest_pc >> 2) * 0x9E3779B1u;
	const size_t first = hash >> 22;
	bool recorded = false;
	for (size_t probe = 0; probe < 8; ++probe)
	{
		Entry& entry = entries[(first + probe) & (entries.size() - 1)];
		if (entry.hits && entry.pc != guest_pc)
			continue;
		entry.pc = guest_pc;
		++entry.hits;
		recorded = true;
		break;
	}
	++samples;
	if (!recorded)
		++dropped;
	if (now - started < std::chrono::seconds(10))
		return;

	std::partial_sort(entries.begin(), entries.begin() + 10, entries.end(),
		[](const Entry& lhs, const Entry& rhs) { return lhs.hits > rhs.hits; });
	Console.WriteLn(fmt::format("CrowPS2 EE resume-PC samples: {} samples, {} dropped; ELF {:08X}, rate {}, skip {}",
		samples, dropped, game_crc, int(EmuConfig.Speedhacks.EECycleRate), int(EmuConfig.Speedhacks.EECycleSkip)));
	for (size_t i = 0; i < 10 && entries[i].hits; ++i)
	{
		const Entry& entry = entries[i];
		const u32 physical = HWADDR(entry.pc);
		const BASEBLOCKEX* block = recBlocks.Get(physical);
		if (block && block->size && block->x86size)
		{
			Console.WriteLn(fmt::format("  PC {:08X}: {} hits, cached block {:08X} +0x{:X}, {} guest instructions, {} x64 bytes",
				entry.pc, entry.hits, block->startpc, physical - block->startpc, block->size, block->x86size));
		}
		else
			Console.WriteLn(fmt::format("  PC {:08X}: {} hits, no matching cached block", entry.pc, entry.hits));
	}
	entries = {};
	samples = dropped = 0;
	started = now;
}

static void recEventTest()
{
	static u32 until_sample = 1024;
	static u32 jitter = 0x9E3779B9u;
	if (--until_sample == 0)
	{
		jitter = jitter * 1664525u + 1013904223u;
		until_sample = 768 + (jitter >> 23);
		CrowSampleEEEvent(cpuRegs.pc);
	}

	_cpuEventTest_Shared();''')
path.write_bytes(source.encode().replace(b"\n", eol))
PYTHON
