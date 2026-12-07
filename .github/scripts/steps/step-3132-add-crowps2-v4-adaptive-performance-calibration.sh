python - <<'PYTHON'
from pathlib import Path
TUNER_HEADER = '// SPDX-License-Identifier: GPL-3.0-or-later\n#pragma once\n#include <array>\n#include <cmath>\n#include <algorithm>\n\n// CPU-thread-owned controller. Samples represent guest VPS speed and internal FPS,\n// not displayed FPS. Every trial is bracketed by two incumbent measurements.\nnamespace CrowAdaptive\n{\nstruct Sample { double speed, fps, ee, vu, gs, gpu; };\nstruct Result { int choice = -1; bool remember = false; };\nclass Tuner\n{\npublic:\n    void Start(int choice)\n    {\n        *this = Tuner{};\n        m_best = std::clamp(choice, 0, 3);\n        m_tried[m_best] = true;\n    }\n    int Best() const { return m_best; }\n    // Interruptions discard incomplete trials and restore the verified incumbent.\n    Result Interrupt()\n    {\n        const bool restore = m_phase != Baseline;\n        const int best = m_best;\n        // Interrupted trials stay marked as attempted to bound overhead per session.\n        m_phase = Baseline;\n        ResetWindow();\n        return {restore ? best : -1, false};\n    }\n    Result Observe(const Sample& s)\n    {\n        if (!std::isfinite(s.speed) || !std::isfinite(s.fps) || s.speed <= 0 || s.speed > 110 || s.fps <= 0 || s.fps > 120)\n            return Interrupt();\n        if (m_warmup > 0) { --m_warmup; return {}; }\n        m_sum.speed += s.speed; m_sum.fps += s.fps;\n        m_sum.ee += s.ee; m_sum.vu += s.vu; m_sum.gs += s.gs; m_sum.gpu += s.gpu;\n        m_min_speed = std::min(m_min_speed, s.speed); m_max_speed = std::max(m_max_speed, s.speed);\n        if (++m_n < 10) return {};\n        Sample avg{m_sum.speed/m_n, m_sum.fps/m_n, m_sum.ee/m_n, m_sum.vu/m_n, m_sum.gs/m_n, m_sum.gpu/m_n};\n        const bool stable = (m_max_speed - m_min_speed <= 12.0);\n        ResetWindow();\n        if (!stable) return Interrupt();\n        if (m_phase == Baseline)\n        {\n            if (avg.speed >= 98.5) return {};\n            // If graphics thread is saturated, favor overlap; otherwise test full\n            // accurate readback first. CPU/GPU counters are hints, not proof.\n            const std::array<int,4> order = avg.gs >= 85.0 ? std::array<int,4>{1,3,2,0} : std::array<int,4>{2,3,1,0};\n            for (int candidate : order)\n            {\n                if (!m_tried[candidate])\n                {\n                    m_trial = candidate; m_tried[candidate] = true; m_before = avg;\n                    m_phase = Trial; return {m_trial, false};\n                }\n            }\n            return {}; // bounded: no continual expensive settings changes\n        }\n        if (m_phase == Trial)\n        {\n            m_candidate = avg; m_phase = Verify; return {m_best, false};\n        }\n        // Compare both speed and internal FPS with baseline measurements. Reject\n        // scene changes, regressions and marginal/noisy wins. A/B/A is not a\n        // controlled benchmark, but is more conservative than a single window.\n        m_phase = Baseline;\n        const double ref_speed = std::max(m_before.speed, avg.speed);\n        const double ref_fps = std::max(m_before.fps, avg.fps);\n        const bool comparable = std::abs(m_before.speed - avg.speed) <= 5.0 &&\n            std::abs(m_before.fps - avg.fps) <= std::max(1.0, ref_fps * 0.08);\n        const bool speed_win = m_candidate.speed >= ref_speed + 2.0 && m_candidate.fps >= ref_fps * 0.99;\n        const bool fps_win = m_candidate.fps >= ref_fps * 1.04 && m_candidate.speed >= ref_speed - 0.5;\n        if (comparable && (speed_win || fps_win))\n        {\n            m_best = m_trial;\n            return {m_best, true};\n        }\n        return {};\n    }\nprivate:\n    enum Phase { Baseline, Trial, Verify };\n    void ResetWindow()\n    {\n        m_sum = {}; m_n = 0; m_warmup = 4;\n        m_min_speed = 1000; m_max_speed = 0;\n    }\n    Phase m_phase = Baseline;\n    int m_best = 0, m_trial = 0, m_n = 0, m_warmup = 4;\n    std::array<bool,4> m_tried{};\n    Sample m_sum{}, m_before{}, m_candidate{};\n    double m_min_speed = 1000, m_max_speed = 0;\n};\n}\n'

def change(file, old, new):
    p=Path(file); data=p.read_bytes(); nl=b'\r\n' if b'\r\n' in data else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert data.count(a)==1,(file,old[:100],data.count(a))
    p.write_bytes(data.replace(a,b))

settings='pcsx2/ImGui/FullscreenUI_Settings.cpp'
change(settings,'static constexpr const char* s_crow_profiles[] = {"Balanced", "Performance", "Maximum"};','static constexpr const char* s_crow_profiles[] = {"Balanced", "Performance", "Maximum", "Adaptive (Target 100%)"};')
change(settings,'\tconst bool max = level >= 2;\n\tconst char* gs = "EmuCore/GS";', '\tconst bool max = level == 2;\n\tconst char* gs = "EmuCore/GS";')
change(settings,'static_cast<int>(level >= 1 ? AccBlendLevel::Minimum : AccBlendLevel::Basic)', 'static_cast<int>((level == 1 || level == 2) ? AccBlendLevel::Minimum : AccBlendLevel::Basic)')
change(settings,'\tconst int profile = (raw >= 0 && raw <= 2) ? raw : 0;', '\tconst int profile = (raw >= 0 && raw <= 3) ? raw : 0;')
change(settings,'for (int i = 0; i < 3; i++) choices.emplace_back(s_crow_profiles[i], i == profile);','for (int i = 0; i < 4; i++) choices.emplace_back(s_crow_profiles[i], i == profile);')
change(settings,'if (index < 0 || index > 2) return;\n\t\t\tconst auto apply = [index]() {','if (index < 0 || index > 3) return;\n\t\t\tconst auto apply = [index]() {')
change(settings,'\tMenuHeading("Performance Testing (optional)");','''\tMenuHeading("Performance Testing (optional)");
\t// The Adaptive profile enables presentation skipping and tests safe settings.
\t// No learned result is shared between different base renderer/CPU settings.
\tif (bsi->GetIntValue("UI", "CrowProfile", 0) == 3)
\t\tMenuButton("Adaptive Performance", "Automatically compares queue depth and accurate readbacks. Learns per disc; GPU API and MTVU remain manual.", false);
\tif (MenuButton("Reset Adaptive Learning", "Forget learned performance choices. Does not delete saves or change your manual settings.", !VMManager::HasValidVM()))
\t\tOpenConfirmMessageDialog("Reset Adaptive Learning?", "Forget all learned performance choices?", [](bool confirmed) {
\t\t\tif (!confirmed) return;
\t\t\tauto lock = Host::GetSettingsLock();
\t\t\tSettingsInterface* global = GetEditingSettingsInterface(false);
\t\t\tglobal->RemoveSection("CrowAdaptiveV4");
\t\t\tSetSettingsChanged(global);
\t\t});''')
change(settings, 'Experimental: targets full speed by dropping some displayed frames. Does not skip PS2 graphics commands. Requires VSync off; may not help CPU-bound games.', 'Automatically enabled by the Adaptive profile; optional with other profiles. Skips final presentation only, not guest graphics commands.')
# Header-only controller is also compiled by the host-side test harness.
Path('pcsx2-uwp/src/CrowAdaptiveTuner.h').write_text(TUNER_HEADER, encoding='utf-8')
# Runtime-only override, applied before normal compatibility fixes. No user base
# values are changed. Learned choice is keyed to disc CRC + base settings.
vm='pcsx2/VMManager.cpp'
change('pcsx2/VMManager.h','\tvoid ApplySettings();','''\tvoid ApplySettings();
#if defined(WINRT_XBOX)
\t// All except CrowAdaptiveActive are called only on the emulation CPU thread.
\tbool CrowAdaptiveActive();
\tstd::string CrowAdaptiveKey();
\tint CrowAdaptiveChoice();
	u64 CrowAdaptiveEpoch();
\tvoid CrowResetAdaptive();
\tvoid CrowSelectAdaptiveChoice(int choice, bool remember);
#endif''')
change(vm,'void VMManager::LoadCoreSettings(SettingsInterface& si)\n{',r'''#if defined(WINRT_XBOX)
static std::atomic<bool> s_crow_adaptive_active{false};
static std::string s_crow_adaptive_key, s_crow_override_key;
static int s_crow_adaptive_choice = 0, s_crow_override = 0;
static u64 s_crow_adaptive_epoch = 0;

bool VMManager::CrowAdaptiveActive() { return s_crow_adaptive_active.load(std::memory_order_acquire); }
std::string VMManager::CrowAdaptiveKey() { return s_crow_adaptive_key; }
int VMManager::CrowAdaptiveChoice() { return s_crow_adaptive_choice; }
u64 VMManager::CrowAdaptiveEpoch() { return s_crow_adaptive_epoch; }
void VMManager::CrowResetAdaptive()
{
    s_crow_adaptive_active.store(false, std::memory_order_release);
    s_crow_adaptive_key.clear(); s_crow_override_key.clear();
    ++s_crow_adaptive_epoch;
    s_crow_adaptive_choice = s_crow_override = 0;
}
void VMManager::CrowSelectAdaptiveChoice(int choice, bool remember)
{
    if (GetState() != VMState::Running || s_crow_adaptive_key.empty() || choice < 0 || choice > 3)
        return;
    const std::string key = s_crow_adaptive_key;
    s_crow_override_key = key;
    s_crow_override = choice;
    if (remember)
    {
        Host::SetBaseIntSettingValue("CrowAdaptiveV4", key.c_str(), choice);
        Host::CommitBaseSettingChanges();
    }
    if (choice != s_crow_adaptive_choice)
    {
        Console.WriteLn(fmt::format("CrowPS2 Adaptive: {} choice {} for {}", remember ? "accepted" : "testing/restoring", choice, key));
        ApplySettings();
    }
}

static void CrowLoadAdaptive(SettingsInterface& si)
{
    // Called under Host's settings lock. Do not call the locking Host getters here.
    const bool enabled = si.GetIntValue("UI", "CrowProfile", 0) == 3 && !Achievements::IsHardcoreModeActive() && !GSDumpReplayer::IsReplayingDump();
    s_crow_adaptive_active.store(false, std::memory_order_release);
    const std::string old_key = std::move(s_crow_adaptive_key);
    s_crow_adaptive_key.clear();
    s_crow_adaptive_choice = 0;
    if (!enabled)
    {
        s_crow_override_key.clear();
        if (!old_key.empty()) ++s_crow_adaptive_epoch;
        return;
    }
    // Frame skipping is presentation-only and remains subject to V3.2 safeguards.
    EmuConfig.GS.CrowAdaptiveFrameSkip = true;
    const auto serial = VMManager::GetDiscSerial();
    const auto crc = VMManager::GetDiscCRC();
    if (serial.empty() || !crc || (EmuConfig.GS.Renderer != GSRendererType::DX11 && EmuConfig.GS.Renderer != GSRendererType::DX12))
    {
        s_crow_override_key.clear();
        if (!old_key.empty()) ++s_crow_adaptive_epoch;
        return;
    }
    const auto& gs = EmuConfig.GS;
    s_crow_adaptive_key = fmt::format("{}_{:08X}_r{}_vu{}_pin{}_layout{}_q{}_rb{}_blend{}_res{}", serial, crc,
        static_cast<int>(gs.Renderer), int(EmuConfig.Speedhacks.vuThread), int(EmuConfig.EnableThreadPinning), EmuConfig.XboxOneAffinityLayout,
        gs.VsyncQueueSize, static_cast<int>(gs.HWDownloadMode), static_cast<int>(gs.AccurateBlendingUnit), gs.UpscaleMultiplier);
    if (old_key != s_crow_adaptive_key)
    {
        ++s_crow_adaptive_epoch;
        s_crow_override_key.clear();
    }
    const SettingsInterface* base = Host::Internal::GetBaseSettingsLayer();
    const int saved = base ? base->GetIntValue("CrowAdaptiveV4", s_crow_adaptive_key.c_str(), 0) : 0;
    const int choice = std::clamp(s_crow_override_key == s_crow_adaptive_key ? s_crow_override : saved, 0, 3);
    s_crow_adaptive_choice = choice;
    if (choice & 1) EmuConfig.GS.VsyncQueueSize = 3;
    if ((choice & 2) && EmuConfig.GS.HWDownloadMode == GSHardwareDownloadMode::Enabled)
        EmuConfig.GS.HWDownloadMode = GSHardwareDownloadMode::EnabledForceFull;
    s_crow_adaptive_active.store(true, std::memory_order_release);
}
#endif

void VMManager::LoadCoreSettings(SettingsInterface& si)
{''')
change(vm,'\t// Force MTVU off when playing back GS dumps, it doesn\'t get used.','''#if defined(WINRT_XBOX)
\tCrowLoadAdaptive(si);
#endif

\t// Force MTVU off when playing back GS dumps, it doesn't get used.''')
# GS-thread metric snapshot; enqueue at most one callback; only the CPU thread
# changes runtime settings. Track pause, boot, disc changes, and long sample gaps.
host='pcsx2-uwp/src/UWPHost.cpp'
change(host,'#include "GameVaultHost.h"','#include "GameVaultHost.h"\n#include "CrowAdaptiveTuner.h"\n#include "pcsx2/GS/GSCapture.h"')
change(host,'void Host::OnVMStarting()\n{\n\ts_vm_generation.fetch_add(1, std::memory_order_acq_rel);','void Host::OnVMStarting()\n{\n\tVMManager::CrowResetAdaptive();\n\ts_vm_generation.fetch_add(1, std::memory_order_acq_rel);')
change(host,'void Host::OnVMDestroyed()\n{\n\ts_gv_vm_start_ms.store(0, std::memory_order_release);','void Host::OnVMDestroyed()\n{\n\tVMManager::CrowResetAdaptive();\n\ts_gv_vm_start_ms.store(0, std::memory_order_release);')
change(host,'void Host::OnPerformanceMetricsUpdated()\n{',r'''static void CrowAdaptiveSample()
{
    static std::atomic<bool> pending{false};
    if (!VMManager::CrowAdaptiveActive() || VMManager::GetState() != VMState::Running ||
        FullscreenUI::HasActiveWindow() || GSCapture::IsCapturing() || GSDumpReplayer::IsReplayingDump() ||
        VMManager::GetTargetSpeed() < 0.99f || VMManager::GetTargetSpeed() > 1.01f)
        return;
    if (pending.exchange(true, std::memory_order_acq_rel)) return;
    const u64 generation = s_vm_generation.load(std::memory_order_acquire);
    const u64 now = GvNowMs();
    const CrowAdaptive::Sample sample{PerformanceMetrics::GetSpeed(), PerformanceMetrics::GetInternalFPS(),
        PerformanceMetrics::GetCPUThreadUsage(), PerformanceMetrics::GetVUThreadUsage(),
        PerformanceMetrics::GetGSThreadUsage(), PerformanceMetrics::GetGPUUsage()};
    Host::RunOnCPUThread([generation, now, sample]() {
        struct ClearPending { std::atomic<bool>& flag; ~ClearPending() { flag.store(false, std::memory_order_release); } } clear{pending};
        static CrowAdaptive::Tuner tuner;
        static std::string key;
        static u64 last = 0, last_generation = 0, last_epoch = 0;
        if (generation != s_vm_generation.load(std::memory_order_acquire) || VMManager::GetState() != VMState::Running ||
            !VMManager::CrowAdaptiveActive() || !VMManager::Internal::HasBootedELF() ||
            VMManager::GetTargetSpeed() < 0.99f || VMManager::GetTargetSpeed() > 1.01f)
            return;
        if (GvNowMs() - now > 2000) return; // discard delayed metrics
        const std::string current = VMManager::CrowAdaptiveKey();
        if (current.empty()) return;
        const u64 epoch = VMManager::CrowAdaptiveEpoch();
        if (current != key || generation != last_generation || epoch != last_epoch)
        {
            key = current; last_generation = generation; last_epoch = epoch; last = 0;
            tuner.Start(VMManager::CrowAdaptiveChoice());
        }
        if (last && now - last > 2500)
        {
            const auto restore = tuner.Interrupt();
            if (restore.choice >= 0) VMManager::CrowSelectAdaptiveChoice(restore.choice, false);
        }
        last = now;
        const auto result = tuner.Observe(sample);
        if (result.choice >= 0) VMManager::CrowSelectAdaptiveChoice(result.choice, result.remember);
    });
}

void Host::OnPerformanceMetricsUpdated()
{''')
change(host,'\t\tGvTracker();\n\t// OSD handles the numbers.', '\t\tGvTracker();\n\tCrowAdaptiveSample();\n\t// OSD handles the numbers.')
print('CrowPS2 V4 adaptive profile and calibration patch applied')
PYTHON
git diff --check
