python - <<'PYTHON'
from pathlib import Path
import os

def change(file, old, new):
    p = Path(file)
    data = p.read_bytes()
    nl = b'\r\n' if b'\r\n' in data else b'\n'
    a,b = (s.encode('utf-8').replace(b'\n',nl) for s in (old,new))
    if data.count(a) != 1:
        raise RuntimeError(f'{file}: expected one match, found {data.count(a)}: {old[:100]!r}')
    p.write_bytes(data.replace(a,b))

# Use the actual thread handle, valid process CPUs, and Win32's actual success return.
# Xbox uses a single processor group. Fail closed if the platform denies the query.
change('common/Windows/WinThreads.cpp', '''\tif (processor_mask == 0)
\t\tprocessor_mask = ~processor_mask;

\treturn (SetThreadAffinityMask(GetCurrentThread(), (DWORD_PTR)processor_mask) != 0 || GetLastError() != ERROR_SUCCESS);''', '''\tif (!m_native_handle)
\t\treturn false;
\tDWORD_PTR process_mask = 0, system_mask = 0;
\tif (!GetProcessAffinityMask(GetCurrentProcess(), &process_mask, &system_mask) || !process_mask)
\t\treturn false;
\tconst DWORD_PTR requested = processor_mask ? static_cast<DWORD_PTR>(processor_mask) : process_mask;
\tif (!requested || (requested & process_mask) != requested)
\t\treturn false;
\treturn SetThreadAffinityMask(static_cast<HANDLE>(m_native_handle), requested) != 0;''')

# Persist the user-selected scheduling policy through the normal global/per-game config path.
change('pcsx2/Config.h', '\tint PINESlot;', '\tint PINESlot;\n\tint XboxOneAffinityLayout = 0; // 0=ordered, 1=shared L2, 2=split GS')
change('pcsx2/Pcsx2Config.cpp', '\tSettingsWrapEntry(PINESlot);', '\tSettingsWrapEntry(PINESlot);\n\tSettingsWrapEntry(XboxOneAffinityLayout);')

# Pure CPU selection helper. No guessed core numbers or assumed Xbox OS reservations.
Path('pcsx2/XboxOneAffinity.h').write_text(r'''// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <cstdint>
#include <vector>
#include <array>
#include <cstddef>

namespace XboxOneAffinity
{
struct Core
{
    unsigned id;
    std::uintptr_t l2; // nonzero only if runtime reports an actual L2 cache object
};
struct Layout
{
    std::uint64_t ee = 0, vu = 0, gs = 0;
    bool valid = false;
};
inline Layout Select(const std::vector<Core>& input, std::uint64_t allowed, bool mtvu, int mode)
{
    std::vector<Core> cores;
    std::uint64_t seen = 0;
    for (const Core& core : input)
    {
        if (core.id >= 64) continue;
        const std::uint64_t bit = std::uint64_t{1} << core.id;
        if (!(allowed & bit) || (seen & bit)) continue;
        seen |= bit;
        cores.push_back(core);
    }
    const std::size_t needed = mtvu ? 3 : 2;
    if (cores.size() < needed) return {};
    std::array<std::size_t, 3> order{0, 1, mtvu ? std::size_t{2} : std::size_t{1}};
    // Search all small-console CPU combinations. Favor the first equal-scoring
    // candidate, preserving cpuinfo's frequency ordering for ties.
    // If topology is unknown, mode 1/2 falls back to ordinary ordering.
    int best = -1;
    if (mode == 1 || mode == 2)
    {
        for (std::size_t e = 0; e < cores.size(); ++e)
        for (std::size_t v = 0; v < (mtvu ? cores.size() : 1); ++v)
        for (std::size_t g = 0; g < cores.size(); ++g)
        {
            if (e == g || (mtvu && (e == v || v == g))) continue;
            const auto ec = cores[e].l2, gc = cores[g].l2;
            const auto vc = mtvu ? cores[v].l2 : ec;
            int score = 0;
            if (ec && vc && gc)
            {
                if (mode == 1) score = (ec == vc ? 3 : 0) + (ec == gc ? 2 : 0);
                else score = (ec == vc ? 3 : 0) + (ec != gc ? 2 : 0);
            }
            if (score > best)
            {
                best = score;
                if (score > 0) order = {e, v, g};
            }
        }
    }
    return {std::uint64_t{1} << cores[order[0]].id,
            mtvu ? std::uint64_t{1} << cores[order[1]].id : 0,
            std::uint64_t{1} << cores[order[2]].id, true};
}
} // namespace XboxOneAffinity
''', encoding='utf-8')
change('pcsx2/VMManager.cpp', '#include "VMManager.h"', '#include "VMManager.h"\n#if defined(WINRT_XBOX)\n#include "XboxOneAffinity.h"\n#endif')
change('pcsx2/VMManager.cpp', '''\tif (HasValidVM() && (EmuConfig.EnableThreadPinning != old_config.EnableThreadPinning ||
\t\t\t\t\t\t\t(s_thread_affinities_set && EmuConfig.Speedhacks.vuThread != old_config.Speedhacks.vuThread)))''', '''\tif (HasValidVM() && (EmuConfig.EnableThreadPinning != old_config.EnableThreadPinning ||
\t\t\t\t\t\t\t(EmuConfig.EnableThreadPinning && (EmuConfig.Speedhacks.vuThread != old_config.Speedhacks.vuThread ||
\t\t\t\t\t\t\t\tEmuConfig.XboxOneAffinityLayout != old_config.XboxOneAffinityLayout))))''')
change('pcsx2/VMManager.cpp', '''\tconst bool new_pin_enable = (GetState() != VMState::Shutdown && EmuConfig.EnableThreadPinning);
\tif (s_thread_affinities_set == new_pin_enable)
\t\treturn;

\ts_thread_affinities_set = EmuConfig.EnableThreadPinning;

\tEnsureCPUInfoInitialized();''', '''\tconst bool new_pin_enable = (GetState() != VMState::Shutdown && EmuConfig.EnableThreadPinning);
#if defined(WINRT_XBOX)
\t// Reapply when MTVU or the layout changes. Never pin to guessed reserved cores.
\tconst auto clear_affinities = []() {
\t\tMTGS::GetThreadHandle().SetAffinity(0);
\t\tvu1Thread.GetThreadHandle().SetAffinity(0);
\t\ts_vm_thread_handle.SetAffinity(0);
\t\ts_software_renderer_processor_list.clear();
\t\ts_thread_affinities_set = false;
\t};
\tif (!new_pin_enable)
\t{
\t\tif (s_thread_affinities_set) clear_affinities();
\t\treturn;
\t}
\tEnsureCPUInfoInitialized();
\tDWORD_PTR process_mask = 0, system_mask = 0;
\tif (!GetProcessAffinityMask(GetCurrentProcess(), &process_mask, &system_mask) || !process_mask)
\t{
\t\tif (s_thread_affinities_set) clear_affinities();
\t\tWARNING_LOG("V6: CPU affinity mask unavailable; leaving scheduling to the OS.");
\t\treturn;
\t}
\tstd::vector<XboxOneAffinity::Core> cores;
\t// Match actual Windows processor IDs, not cpuinfo array indices. Xbox is single group.
\t// If cpuinfo failed, decline to guess topology or physical/SMT relationships.
\tfor (const u32 id : s_processor_list)
\t{
\t\tfor (u32 i = 0; i < cpuinfo_get_processors_count(); ++i)
\t\t{
\t\t\tconst cpuinfo_processor* proc = cpuinfo_get_processor(i);
\t\t\tif (!proc || proc->windows_group_id != 0 || proc->windows_processor_id != id || proc->smt_id != 0)
\t\t\t\tcontinue;
\t\t\tcores.push_back({id, reinterpret_cast<std::uintptr_t>(proc->cache.l2)});
\t\t\tbreak;
\t\t}
\t}
\tconst bool mtvu = EmuConfig.Speedhacks.vuThread;
\tconst auto layout = XboxOneAffinity::Select(cores, static_cast<u64>(process_mask), mtvu, EmuConfig.XboxOneAffinityLayout);
\tif (!layout.valid)
\t{
\t\tif (s_thread_affinities_set) clear_affinities();
\t\tWARNING_LOG("V6: insufficient eligible physical cores; leaving scheduling to the OS.");
\t\treturn;
\t}
\tconst bool ee_ok = s_vm_thread_handle.SetAffinity(layout.ee);
\tconst bool gs_ok = MTGS::GetThreadHandle().SetAffinity(layout.gs);
\tconst bool vu_ok = !mtvu || vu1Thread.GetThreadHandle().SetAffinity(layout.vu);
\tif (!mtvu && vu1Thread.GetThreadHandle()) vu1Thread.GetThreadHandle().SetAffinity(0);
\tif (!(ee_ok && gs_ok && vu_ok))
\t{
\t\tclear_affinities();
\t\tWARNING_LOG("V6: affinity request rejected; attempted to restore OS scheduling.");
\t\treturn;
\t}
\ts_thread_affinities_set = true;
\t// Do not force software renderer workers onto guessed cache groups on Xbox.
\ts_software_renderer_processor_list.clear();
\tINFO_LOG("V6 CPU layout {}: allowed=0x{:x} EE=0x{:x} VU=0x{:x} GS=0x{:x}",
\t\tEmuConfig.XboxOneAffinityLayout, static_cast<u64>(process_mask), layout.ee, layout.vu, layout.gs);
\treturn;
#else
\tif (!new_pin_enable && !s_thread_affinities_set)
\t\treturn;
\ts_thread_affinities_set = new_pin_enable;
\tEnsureCPUInfoInitialized();''')
change('pcsx2/VMManager.cpp', '''\t\ts_software_renderer_processor_list.push_back(proc_index);
\t}
}

const std::vector<u32>& VMManager::Internal::GetSoftwareRendererProcessorList()''', '''\t\ts_software_renderer_processor_list.push_back(proc_index);
\t}
#endif
}

const std::vector<u32>& VMManager::Internal::GetSoftwareRendererProcessorList()''')
# Add scheduling UI next to existing toggle. Deliberately not enabled by presets.
change('pcsx2/ImGui/FullscreenUI_Settings.cpp', '''\t\t"EnableThreadPinning", false);
\tDrawToggleSetting(''', '''\t\t"EnableThreadPinning", false);
#if defined(WINRT_XBOX)
\tstatic constexpr const char* xbox_affinity_layouts[] = {"Ordered physical cores", "Shared L2 (experimental)", "Split GS / EE+VU (experimental)"};
\tDrawIntListSetting(bsi, "V6 CPU Thread Layout", "Used only when Enable Thread Pinning is on. Test each layout; OS scheduling may be faster.",
\t\t"EmuCore", "XboxOneAffinityLayout", 0, xbox_affinity_layouts, std::size(xbox_affinity_layouts), true, 0);
#endif
\tDrawToggleSetting(''')

# Global and per-game presets, with a confirmation for global Maximum. Never capture a
# settings pointer across frames. Existing reset-to-defaults action remains available.
change('pcsx2/ImGui/FullscreenUI_Settings.cpp', 'MenuHeading("Xbox One V5 Performance Presets");', 'MenuHeading("Xbox One V6 Performance Presets");')
change('pcsx2/ImGui/FullscreenUI_Settings.cpp', 'const auto apply_xbox_perf = [bsi](int level) {', 'const auto apply_xbox_perf = [](SettingsInterface* bsi, int level) {')
for level in range(3):
    change('pcsx2/ImGui/FullscreenUI_Settings.cpp', f'apply_xbox_perf({level});', f'apply_xbox_perf(bsi, {level});')
change('pcsx2/ImGui/FullscreenUI_Settings.cpp', '"V5 Balanced"', '"V6 Balanced / Restore preset defaults"')
change('pcsx2/ImGui/FullscreenUI_Settings.cpp', '"V5 Performance"', '"V6 Performance"')
change('pcsx2/ImGui/FullscreenUI_Settings.cpp', '"Per-game only: 75% EE clock, lighter texture preloading. May affect game timing.", per_game)', '"75% EE clock, lighter texture preloading. May affect timing; per-game overrides take priority.")')
change('pcsx2/ImGui/FullscreenUI_Settings.cpp', '''"V5 Maximum (Experimental)"),
\t\t\t"Per-game only: 60% EE clock, minimal blending, no mipmapping, unsynchronized readbacks. May break graphics or gameplay.", per_game))
\t{
\t\tapply_xbox_perf(bsi, 2);
\t\tSetSettingsChanged(bsi);
\t}''', '''"V6 Maximum (Experimental)"),
\t\t\t"60% EE clock, minimal blending, no mipmapping, unsynchronized readbacks. May break graphics or gameplay."))
\t{
\t\tif (per_game)
\t\t{
\t\t\tapply_xbox_perf(bsi, 2);
\t\t\tSetSettingsChanged(bsi);
\t\t}
\t\telse
\t\t{
\t\t\tOpenConfirmMessageDialog("Apply Maximum Globally?",
\t\t\t\t"Experimental speed hacks can break graphics, timing or gameplay. Existing per-game settings still take priority. Select Balanced to restore preset-owned settings.",
\t\t\t\t[apply_xbox_perf](bool confirmed) {
\t\t\t\t\tif (!confirmed) return;
\t\t\t\t\tauto lock = Host::GetSettingsLock();
\t\t\t\t\tSettingsInterface* global = GetEditingSettingsInterface(false);
\t\t\t\t\tapply_xbox_perf(global, 2);
\t\t\t\t\tSetSettingsChanged(global);
\t\t\t\t});
\t\t}
\t}''')
# Size-vs-speed A/B experiment: keep O2, SSE4, LTCG and floating point behavior unchanged.
layout = os.environ.get('CODE_LAYOUT', 'speed')
assert layout in ('speed', 'size')
if layout == 'size':
    change('common/vsprops/CodeGen_Release.props', '<FavorSizeOrSpeed>Speed</FavorSizeOrSpeed>', '<FavorSizeOrSpeed>Size</FavorSizeOrSpeed>')
print('V6 affinity, global presets, and compiler-layout changes applied:', layout)
PYTHON
git diff --check
git diff --stat
