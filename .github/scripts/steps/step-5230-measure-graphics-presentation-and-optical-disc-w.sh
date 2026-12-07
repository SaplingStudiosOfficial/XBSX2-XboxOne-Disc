python - <<'PYTHON'
from pathlib import Path

def edit(name, before, after):
    p = Path(name)
    raw = p.read_bytes()
    eol = b"\r\n" if b"\r\n" in raw else b"\n"
    before = before.encode().replace(b"\n", eol)
    after = after.encode().replace(b"\n", eol)
    assert raw.count(before) == 1, (name, before)
    p.write_bytes(raw.replace(before, after))

Path("pcsx2/CrowWaitMetrics.h").write_text('''// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#if defined(WINRT_XBOX)
#include <atomic>
#include <chrono>
#include <cstdint>

namespace CrowWaitMetrics
{
enum Kind { GSDrain, GSQueue, VUWait, Present, DiscRead, Count };
struct Summary { std::uint64_t count, total_us, peak_us; };
struct Counter
{
    std::atomic<std::uint64_t> count{}, total_us{}, peak_us{};

    void Record(std::uint64_t us)
    {
        count.fetch_add(1, std::memory_order_relaxed);
        total_us.fetch_add(us, std::memory_order_relaxed);
        auto peak = peak_us.load(std::memory_order_relaxed);
        while (peak < us && !peak_us.compare_exchange_weak(peak, us, std::memory_order_relaxed))
        {
        }
    }

    Summary Drain()
    {
        return {count.exchange(0, std::memory_order_relaxed), total_us.exchange(0, std::memory_order_relaxed),
            peak_us.exchange(0, std::memory_order_relaxed)};
    }
};
inline Counter counters[Count];

class Scope
{
    using Clock = std::chrono::steady_clock;

public:
    explicit Scope(Kind kind, bool enabled = true)
        : m_kind(kind), m_start(enabled ? Clock::now() : Clock::time_point{}) {}

    ~Scope()
    {
        if (m_start == Clock::time_point{})
            return;
        const auto us = std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - m_start).count();
        if (us >= 1000)
            counters[m_kind].Record(static_cast<std::uint64_t>(us));
    }

private:
    Kind m_kind;
    Clock::time_point m_start;
};
}
#define CROW_WAIT_SCOPE(...) const CrowWaitMetrics::Scope crow_wait_scope(__VA_ARGS__)
#else
#define CROW_WAIT_SCOPE(...) ((void)0)
#endif
''')

def timed(name, statement, kind):
    line = next(line for line in Path(name).read_text().splitlines() if line.strip() == statement)
    indent = line[:-len(statement)]
    edit(name, line, indent + "{\n" + indent + "\tCROW_WAIT_SCOPE(CrowWaitMetrics::" + kind + ");\n" +
        indent + "\t" + statement + "\n" + indent + "}")

mtgs = "pcsx2/MTGS.cpp"
edit(mtgs, '#include "GS.h"', '#include "GS.h"\n#include "CrowWaitMetrics.h"')
timed(mtgs, "s_sem_Vsync.Wait();", "GSQueue")
timed(mtgs, "vu1Thread.semaXGkick.Wait();", "VUWait")
edit(mtgs, "if (!s_sem_event.WaitForEmpty())", "CROW_WAIT_SCOPE(CrowWaitMetrics::GSDrain);\n\t\tif (!s_sem_event.WaitForEmpty())")
edit(mtgs, "\t\tif (startP1Packs)\n\t\t{", "\t\tif (startP1Packs)\n\t\t{\n\t\t\tCROW_WAIT_SCOPE(CrowWaitMetrics::GSDrain);")
for backend in (11, 12):
    name = f"pcsx2/GS/Renderers/DX{backend}/GSDevice{backend}.cpp"
    include = '#include "GSDevice11.h"' if backend == 11 else '#include "GS/Renderers/DX12/GSDevice12.h"'
    edit(name, include, include + '\n#include "CrowWaitMetrics.h"')
    timed(name, "m_swap_chain->Present(sync_interval, flags);", "Present")

disc = "pcsx2/CDVD/CDVDdiscThread.cpp"
edit(disc, '#include "CDVDdiscReader.h"', '#include "CDVDdiscReader.h"\n#include "CrowWaitMetrics.h"')
edit(disc, "\tif (cached())\n\t\treturn true;\n\tstd::lock_guard<std::mutex> fill",
    "\tif (cached())\n\t\treturn true;\n\tCROW_WAIT_SCOPE(CrowWaitMetrics::DiscRead, bytes != 0);\n\tstd::lock_guard<std::mutex> fill")

host = "pcsx2-uwp/src/UWPHost.cpp"
edit(host, '#include "CrowAdaptiveTuner.h"', '#include "CrowAdaptiveTuner.h"\n#include "CrowWaitMetrics.h"')
edit(host, "\t\ts_tracker_generation = generation;",
    "\t\tfor (auto& counter : CrowWaitMetrics::counters) counter.Drain();\n\t\ts_tracker_generation = generation;")
edit(host, "\ts_line_ms = now;\n\ts_fps =", '''\tstatic constexpr const char* wait_names[] = {"GS drain", "GS frame queue", "VU1 handoff", "DXGI present", "physical disc demand"};
	static_assert(std::size(wait_names) == CrowWaitMetrics::Count);
	std::string waits;
	for (int kind = 0; kind < CrowWaitMetrics::Count; ++kind)
	{
		const auto sample = CrowWaitMetrics::counters[kind].Drain();
		waits += fmt::format("{}{}: {} calls, {:.1f} ms total, {:.1f} ms peak",
			waits.empty() ? "" : " | ", wait_names[kind], sample.count, sample.total_us / 1000.0, sample.peak_us / 1000.0);
	}
	Console.WriteLn(fmt::format("CrowPS2 waits >=1 ms over {:.1f}s (threads can overlap): {}", (now - s_line_ms) / 1000.0, waits));
	s_line_ms = now;
	s_fps =''')
PYTHON
