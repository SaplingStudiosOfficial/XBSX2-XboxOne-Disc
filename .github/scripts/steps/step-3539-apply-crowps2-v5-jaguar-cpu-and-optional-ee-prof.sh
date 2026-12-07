python - <<'PYTHON'
from pathlib import Path
import os

def change(file, old, new, count=1):
    p=Path(file); d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert d.count(a)==count, (file,old[:100],d.count(a))
    p.write_bytes(d.replace(a,b))

ipu='pcsx2/IPU/IPU_MultiISA.cpp'
mode=os.environ.get('IPU_CPU','simd'); assert mode in ('simd','scalar')
profile=os.environ.get('EE_PROFILE','off'); assert profile in ('off','sample')
# Keep scalar row pass and all guest timing. Four independent columns per vector.
# 32-bit arithmetic, original rounding shifts, original signed 16-bit truncation.
COLUMN = r"""#if defined(ARCH_X86)
	for (int i = 0; i < 8; i += 4)
	{
		const auto load = [&](int row) {
			return _mm_cvtepi16_epi32(_mm_loadl_epi64(reinterpret_cast<const __m128i*>(block + row * 8 + i)));
		};
		const auto mul = [](__m128i a, int b) { return _mm_mullo_epi32(a, _mm_set1_epi32(b)); };
		const auto butterfly = [&](int w0, int w1, __m128i d0, __m128i d1, __m128i& t0, __m128i& t1) {
			const __m128i tmp = mul(_mm_add_epi32(d0, d1), w0);
			t0 = _mm_add_epi32(tmp, mul(d1, w1 - w0));
			t1 = _mm_sub_epi32(tmp, mul(d0, w1 + w0));
		};
		const __m128i d0 = _mm_add_epi32(_mm_slli_epi32(load(0), 11), _mm_set1_epi32(65536));
		const __m128i d2 = _mm_slli_epi32(load(2), 11);
		const __m128i e0 = _mm_add_epi32(d0, d2), e1 = _mm_sub_epi32(d0, d2);
		__m128i e2, e3;
		butterfly(W6, W2, load(3), load(1), e2, e3);
		const __m128i a0 = _mm_add_epi32(e0, e2), a1 = _mm_add_epi32(e1, e3);
		const __m128i a2 = _mm_sub_epi32(e1, e3), a3 = _mm_sub_epi32(e0, e2);
		__m128i t0, t1, t2, t3;
		butterfly(W7, W1, load(7), load(4), t0, t1);
		butterfly(W3, W5, load(5), load(6), t2, t3);
		const __m128i b0 = _mm_add_epi32(t0, t2), b3 = _mm_add_epi32(t1, t3);
		t0 = _mm_srai_epi32(_mm_sub_epi32(t0, t2), 8);
		t1 = _mm_srai_epi32(_mm_sub_epi32(t1, t3), 8);
		const __m128i b1 = mul(_mm_add_epi32(t0, t1), 181), b2 = mul(_mm_sub_epi32(t0, t1), 181);
		const auto store = [&](int row, __m128i v) {
			v = _mm_srai_epi32(v, 17);
			// The signed 32-bit right shift by 17 already fits in int16_t.
			_mm_storel_epi64(reinterpret_cast<__m128i*>(block + row * 8 + i), _mm_packs_epi32(v, v));
		};
		store(0, _mm_add_epi32(a0, b0)); store(1, _mm_add_epi32(a1, b1));
		store(2, _mm_add_epi32(a2, b2)); store(3, _mm_add_epi32(a3, b3));
		store(4, _mm_sub_epi32(a3, b3)); store(5, _mm_sub_epi32(a2, b2));
		store(6, _mm_sub_epi32(a1, b1)); store(7, _mm_sub_epi32(a0, b0));
	}
#else
"""
if mode=='simd':
    # Preserve scalar alternative in source for non-x86 builds.
    change(ipu,'\tfor (int i = 0; i < 8; i++)\n\t{\n\t\ts16* const cblock = block + i;',COLUMN+'\tfor (int i = 0; i < 8; i++)\n\t{\n\t\ts16* const cblock = block + i;')
    change(ipu,'\t\tcblock[8 * 7] = (a0 - b0) >> 17;\n\t}\n}', '\t\tcblock[8 * 7] = (a0 - b0) >> 17;\n\t}\n#endif\n}')
    # Saturating pack replaces 8 dependent scalar LUT reads. Valid clip-table
    # indices produce identical bytes; out-of-range values are safely clamped.
    start='\t\tdest[0] = (g_idct_clip_lut.data() + 384)[block[0]];'
    end='\t\tstd::memset(block, 0, 16);'
    p=Path(ipu); d=p.read_text(); a=d.index(start); b=d.index(end,a)+len(end)
    old=d[a:b]
    change(ipu,old,r'''#if defined(ARCH_X86)
		const __m128i coefficients = _mm_loadu_si128(reinterpret_cast<const __m128i*>(block));
		_mm_storel_epi64(reinterpret_cast<__m128i*>(dest), _mm_packus_epi16(coefficients, coefficients));
		_mm_storeu_si128(reinterpret_cast<__m128i*>(block), _mm_setzero_si128());
#else
'''+old+'\n#endif')
    # Extract the same byte sequence via byte swap and a shift, instead of
    # constructing a repeated per-byte mask and loading overlapping words.
    import re
    for file, widths in ((ipu,(64,32)),('pcsx2/IPU/IPU.cpp',(32,))):
        p=Path(file); d=p.read_text()
        for width in widths:
            pat=rf'\t\tu{width} mask = \(0xff >> shift\);\n\t\tmask = mask [^\n]+;\n\n\t\t\*\(u{width}\*\)address = [^\n]+;'
            match=re.search(pat,d); assert match, (file,width)
            endian='BigEndian64' if width==64 else 'BigEndian'
            new=(f'\t\tu{width} word;\n\t\tstd::memcpy(&word, readpos, sizeof(word));\n'
                 f'\t\tword = {endian}(({endian}(word) << shift) | (static_cast<u{width}>(readpos[{width//8}]) >> (8 - shift)));\n'
                 '\t\tstd::memcpy(address, &word, sizeof(word));')
            change(file,match.group(),new); d=p.read_text()
    # Common single-quadword FIFO path: fixed-size copies compile to an
    # unaligned vector load/store, with the original wrap and DMA side effects.
    fifo='pcsx2/IPU/IPU_Fifo.cpp'
    for arg in ('pMem','value'):
        old=f'\tmemcpy(&data[writepos], {arg}, first_words << 2);\n\t{arg} += first_words;'
        new=f'\tif (transfer_size == 1 && first_words == 4)\n\t\tstd::memcpy(&data[writepos], {arg}, 16);\n\telse\n\t\tmemcpy(&data[writepos], {arg}, first_words << 2);\n\t{arg} += first_words;'
        change(fifo,old,new)
    change(fifo,'\tmemcpy(value, &data[readpos], first_words << 2);','\tif (size == 1 && first_words == 4)\n\t\tstd::memcpy(value, &data[readpos], 16);\n\telse\n\t\tmemcpy(value, &data[readpos], first_words << 2);')

# Separate diagnostic build. Sample every 64th invocation per site, staggered
# by site, with atomic aggregate counters. Nested times are inclusive.
if profile=='sample':
    Path('pcsx2/CrowEEProfile.h').write_text(r"""// CrowPS2 opt-in diagnostic. Not enabled in the normal build.
#pragma once
#include <atomic>
#include <chrono>
#include <cstdint>
namespace CrowEEProfile {
using Clock = std::chrono::steady_clock;
enum Unit { Event, IOP, IPU, Compile, Count };
struct Counter { std::atomic<std::uint64_t> ns{0}, samples{0}; };
inline Counter counters[Count];
struct Scope {
    Unit unit;
    bool active;
    Clock::time_point start;
    Scope(Unit u, unsigned& seq) : unit(u), active((++seq & 63u) == 0) {
        if (active) start = Clock::now();
    }
    ~Scope() {
        if (!active) return;
        const auto elapsed = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
        counters[unit].ns.fetch_add(static_cast<std::uint64_t>(elapsed), std::memory_order_relaxed);
        counters[unit].samples.fetch_add(1, std::memory_order_relaxed);
    }
};
}
""", encoding='utf-8')
    ee='pcsx2/R5900.cpp'; jit='pcsx2/x86/ix86-32/iR5900.cpp'; host='pcsx2-uwp/src/UWPHost.cpp'
    change(ee,'#include "R5900.h"','#include "R5900.h"\n#include "CrowEEProfile.h"')
    change(ee,'__fi void _cpuEventTest_Shared()\n{','__fi void _cpuEventTest_Shared()\n{\n\tstatic thread_local unsigned crow_event_seq = 0;\n\tCrowEEProfile::Scope crow_event(CrowEEProfile::Event, crow_event_seq);')
    change(ee,'\t\tEEsCycle = psxCpu->ExecuteBlock(EEsCycle);','\t\t{\n\t\t\tstatic thread_local unsigned crow_iop_seq = 17;\n\t\t\tCrowEEProfile::Scope crow_iop(CrowEEProfile::IOP, crow_iop_seq);\n\t\t\tEEsCycle = psxCpu->ExecuteBlock(EEsCycle);\n\t\t}')
    change(ipu,'#include "IPU/IPU.h"','#include "IPU/IPU.h"\n#include "CrowEEProfile.h"')
    change(ipu,'__noinline void IPUWorker()\n{','__noinline void IPUWorker()\n{\n\tstatic thread_local unsigned crow_ipu_seq = 31;\n\tCrowEEProfile::Scope crow_ipu(CrowEEProfile::IPU, crow_ipu_seq);')
    change(jit,'#include "Common.h"','#include "Common.h"\n#include "CrowEEProfile.h"')
    change(jit,'static void recRecompile(const u32 startpc)\n{','static void recRecompile(const u32 startpc)\n{\n\tstatic thread_local unsigned crow_compile_seq = 47;\n\tCrowEEProfile::Scope crow_compile(CrowEEProfile::Compile, crow_compile_seq);')
    change(host,'#include "pcsx2/PerformanceMetrics.h"','#include "pcsx2/PerformanceMetrics.h"\n#include "pcsx2/CrowEEProfile.h"')
    change(host,'void Host::OnPerformanceMetricsUpdated()\n{','''static void CrowLogEEProfile()
{
	static auto last = CrowEEProfile::Clock::now();
	const auto now = CrowEEProfile::Clock::now();
	const double seconds = std::chrono::duration<double>(now-last).count();
	if (seconds < 10.0) return;
	last = now;
	static constexpr const char* names[] = {"EE event (inclusive)", "IOP block", "IPU worker", "EE JIT compile"};
	for (unsigned i=0; i<CrowEEProfile::Count; ++i)
	{
		auto& c = CrowEEProfile::counters[i];
		const auto ns = c.ns.exchange(0, std::memory_order_relaxed);
		const auto n = c.samples.exchange(0, std::memory_order_relaxed);
		if (n) Console.WriteLn(fmt::format("Crow CPU sample: {}: {} samples, mean {:.2f} us, estimated inclusive wall share {:.1f}%", names[i], n, double(ns)/double(n)/1000.0, double(ns)*64.0/1e7/seconds));
	}
}
void Host::OnPerformanceMetricsUpdated()
{
	CrowLogEEProfile();''')
print('CrowPS2 V5 CPU patches applied: IPU='+mode+', EE profiling='+profile)
PYTHON
git diff --check
