python - <<'PYTHON'
from pathlib import Path

def change(file, old, new):
    p=Path(file); d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert d.count(a)==1,(file,old[:100],d.count(a))
    p.write_bytes(d.replace(a,b))

settings='pcsx2/ImGui/FullscreenUI_Settings.cpp'
change(settings, '\tMenuHeading("Performance Testing (optional)");', '''\tMenuHeading("Performance Testing (optional)");
\tDrawToggleSetting(bsi, "Adaptive EE Underclocking", "EXPERIMENTAL: with Adaptive profile only, compare guest EE cycle rates 100%, 75%, and 60%. Can affect timing, audio and compatibility. Changes reset CPU caches and can hitch. Off restores normal configured timing.", "UI", "CrowAdaptiveEE", false);''')
change(settings, 'Automatically compares queue depth and accurate readbacks. Learns per disc; GPU API and MTVU remain manual.', 'Compares queue depth and accurate readbacks, or tests EE timing when Adaptive EE Underclocking is enabled. GPU API and MTVU remain manual.')
vm='pcsx2/VMManager.cpp'
change('pcsx2/VMManager.h','\tint CrowAdaptiveChoice();','\tint CrowAdaptiveChoice();\n\tbool CrowAdaptiveEEMode();\n\tbool CrowAdaptiveEEAllowed();')
change(vm,'static int s_crow_adaptive_choice = 0, s_crow_override = 0;', '''static int s_crow_adaptive_choice = 0, s_crow_override = 0;
static bool s_crow_ee_mode = false;
static int s_crow_ee_level = 0;''')
change(vm,'int VMManager::CrowAdaptiveChoice() { return s_crow_adaptive_choice; }', '''int VMManager::CrowAdaptiveChoice() { return s_crow_ee_mode ? s_crow_ee_level : s_crow_adaptive_choice; }
bool VMManager::CrowAdaptiveEEMode() { return s_crow_ee_mode; }
bool VMManager::CrowAdaptiveEEAllowed()
{
    // Game DB fixes are applied after our override. Do not fight a conflicting fix.
    return s_crow_ee_mode && EmuConfig.Speedhacks.EECycleRate == -s_crow_ee_level && EmuConfig.Speedhacks.EECycleSkip == 0;
}''')
change(vm,'s_crow_adaptive_choice = s_crow_override = 0;','s_crow_adaptive_choice = s_crow_override = 0;\n    s_crow_ee_mode = false; s_crow_ee_level = 0;')
change(vm,'    const std::string key = s_crow_adaptive_key;\n    s_crow_override_key = key;', '''    if (s_crow_ee_mode)
    {
        if (choice > 2 || choice == s_crow_ee_level || !CrowAdaptiveEEAllowed()) return;
        // Normal settings path waits for GS/VU and invalidates CPU caches when
        // Speedhacks change. Never change the clock directly from the GS thread.
        s_crow_ee_level = choice;
        ApplySettings();
        Console.WriteLn(fmt::format("CrowPS2 Adaptive EE: requested cycle rate {}, effective {}", -choice, int(EmuConfig.Speedhacks.EECycleRate)));
        return; // Do not persist guest timing trials to disk.
    }
    const std::string key = s_crow_adaptive_key;
    s_crow_override_key = key;''')
change(vm,'    s_crow_adaptive_choice = 0;\n    if (!enabled)', '''    s_crow_adaptive_choice = 0;
    const bool ee_requested = enabled && si.GetBoolValue("UI", "CrowAdaptiveEE", false) &&
        EmuConfig.Speedhacks.EECycleRate == 0 && EmuConfig.Speedhacks.EECycleSkip == 0;
    s_crow_ee_mode = false;
    if (!enabled)''')
# Clear on every early exit.
change(vm,'    if (!enabled)\n    {\n        s_crow_override_key.clear();','    if (!enabled)\n    {\n        s_crow_ee_level = 0;\n        s_crow_override_key.clear();')
change(vm,'    if (serial.empty() || !crc || (EmuConfig.GS.Renderer != GSRendererType::DX11 && EmuConfig.GS.Renderer != GSRendererType::DX12))\n    {\n        s_crow_override_key.clear();','    if (serial.empty() || !crc || (EmuConfig.GS.Renderer != GSRendererType::DX11 && EmuConfig.GS.Renderer != GSRendererType::DX12))\n    {\n        s_crow_ee_level = 0;\n        s_crow_override_key.clear();')
change(vm,'    if (old_key != s_crow_adaptive_key)\n    {\n        ++s_crow_adaptive_epoch;','''    // Keep learned graphics settings separate from transient EE trials.
    const std::string graphics_key = s_crow_adaptive_key;
    if (ee_requested) s_crow_adaptive_key += "_ee_trial";
    if (old_key != s_crow_adaptive_key)
    {
        s_crow_ee_level = 0;
        ++s_crow_adaptive_epoch;''')
change(vm,'base->GetIntValue("CrowAdaptiveV4", s_crow_adaptive_key.c_str(), 0)', 'base->GetIntValue("CrowAdaptiveV4", graphics_key.c_str(), 0)')
change(vm,'    s_crow_adaptive_active.store(true, std::memory_order_release);\n}', '''    s_crow_ee_mode = ee_requested;
    if (s_crow_ee_mode)
        EmuConfig.Speedhacks.EECycleRate = -s_crow_ee_level;
    else
        s_crow_ee_level = 0;
    s_crow_adaptive_active.store(true, std::memory_order_release);
}''')
# Extend existing bounded A/B/A controller. Graphics mode remains exactly the old logic.
h='pcsx2-uwp/src/CrowAdaptiveTuner.h'
change(h,'void Start(int choice)\n    {\n        *this = Tuner{};\n        m_best = std::clamp(choice, 0, 3);','void Start(int choice, bool ee = false)\n    {\n        *this = Tuner{};\n        m_ee = ee;\n        m_best = std::clamp(choice, 0, ee ? 2 : 3);')
change(h,'            if (avg.speed >= 98.5) return {};','''            if (m_ee)
            {
                // A single conservative restoration probe when there is ample headroom.
                if (avg.speed >= 98.5 && avg.ee < 70.0 && m_best > 0 && !m_recovery_tried)
                {
                    m_recovery_tried = true;
                    m_trial = m_best - 1; m_before = avg; m_phase = Trial;
                    return {m_trial, false};
                }
                if (avg.speed >= 97.0 || avg.ee < 90.0) return {};
                // Test nominal 75% then 60% only if 75% proved beneficial.
                const int candidate = m_best + 1;
                if (candidate > 2 || m_tried[candidate]) return {};
                m_tried[candidate] = true; m_trial = candidate; m_before = avg; m_phase = Trial;
                return {m_trial, false};
            }
            if (avg.speed >= 98.5) return {};''')
change(h,'        if (comparable && (speed_win || fps_win))','''        // Guest FPS per unit of emulated time is another guard against a
        // misleading increase in VPS. It cannot prove game logic is correct.
        const double ref_guest = std::max(m_before.fps / m_before.speed, avg.fps / avg.speed);
        const bool guest_ok = m_candidate.fps / m_candidate.speed >= ref_guest * 0.95;
        const bool ee_win = guest_ok && (m_trial < m_best ?
            (m_candidate.speed >= 98.0 && m_candidate.fps >= ref_fps * 0.99) : speed_win);
        if (comparable && (m_ee ? ee_win : (speed_win || fps_win)))''')
change(h,'            return {m_best, true};','            return {m_best, !m_ee};')
change(h,'    Phase m_phase = Baseline;','    bool m_ee = false, m_recovery_tried = false;\n    Phase m_phase = Baseline;')
# Longer EE windows allow recompiler caches to warm after rate changes.
change(h,'        if (++m_n < 10) return {};','        if (++m_n < (m_ee ? 12 : 10)) return {};')
change(h,'m_warmup = 4;\n        m_min_speed', 'm_warmup = m_ee ? 8 : 4;\n        m_min_speed')
# Handle a game fix that enforces a different cycle rate without repeatedly trying.
host='pcsx2-uwp/src/UWPHost.cpp'
change(host,'            tuner.Start(VMManager::CrowAdaptiveChoice());','            tuner.Start(VMManager::CrowAdaptiveChoice(), VMManager::CrowAdaptiveEEMode());')
change(host,'        if (last && now - last > 2500)','        if (VMManager::CrowAdaptiveEEMode() && !VMManager::CrowAdaptiveEEAllowed()) return;\n        if (last && now - last > 2500)')
print('CrowPS2 V6.6.1 optional adaptive EE patch applied')
PYTHON
git diff --check
