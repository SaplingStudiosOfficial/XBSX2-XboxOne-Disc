python - <<'PYTHON'
from pathlib import Path

def change(file, old, new):
    p=Path(file); d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert d.count(a)==1,(file,old[:120],d.count(a))
    p.write_bytes(d.replace(a,b))

# Existing adaptive rate setting and new independently opt-in cycle skipping.
settings='pcsx2/ImGui/FullscreenUI_Settings.cpp'
change(settings, '"UI", "CrowAdaptiveEE", false);', '''"UI", "CrowAdaptiveEE", false);
\tDrawToggleSetting(bsi, "Adaptive EE Cycle Skipping", "EXPERIMENTAL: Adaptive profile tests Mild, Moderate and Maximum Underclock (cycle skipping 1-3). Can cause stutter, bad timing or lower game FPS. Restores normal timing when disabled. Enable separately or with Adaptive EE Underclocking.", "UI", "CrowAdaptiveEESkip", false);''')
change(settings, 'Compares queue depth and accurate readbacks, or tests EE timing when Adaptive EE Underclocking is enabled. GPU API and MTVU remain manual.', 'Tests graphics settings, or EE timing if either adaptive EE option is enabled. GPU API and MTVU remain manual.')
# Encoding: choice = skip * 3 + rate level. Existing rate-only choices 0..2 unchanged.
vm='pcsx2/VMManager.cpp'
change('pcsx2/VMManager.h','\tbool CrowAdaptiveEEMode();','\tbool CrowAdaptiveEEMode();\n\tbool CrowAdaptiveEERateEnabled();\n\tbool CrowAdaptiveEESkipEnabled();')
change(vm,'static bool s_crow_ee_mode = false;', '''static bool s_crow_ee_mode = false;
static bool s_crow_ee_rate = false, s_crow_ee_skip = false, s_crow_ee_blocked = false;''')
change(vm,'bool VMManager::CrowAdaptiveEEMode() { return s_crow_ee_mode; }','''bool VMManager::CrowAdaptiveEEMode() { return s_crow_ee_mode; }
bool VMManager::CrowAdaptiveEERateEnabled() { return s_crow_ee_rate; }
bool VMManager::CrowAdaptiveEESkipEnabled() { return s_crow_ee_skip; }''')
change(vm,'return s_crow_ee_mode && EmuConfig.Speedhacks.EECycleRate == -s_crow_ee_level && EmuConfig.Speedhacks.EECycleSkip == 0;', '''return s_crow_ee_mode && !s_crow_ee_blocked &&
        EmuConfig.Speedhacks.EECycleRate == -(s_crow_ee_level % 3) &&
        EmuConfig.Speedhacks.EECycleSkip == s_crow_ee_level / 3;''')
change(vm,'s_crow_ee_mode = false; s_crow_ee_level = 0;', 's_crow_ee_mode = false; s_crow_ee_level = 0;\n    s_crow_ee_rate = s_crow_ee_skip = s_crow_ee_blocked = false;')
change(vm,'choice < 0 || choice > 3)', 'choice < 0 || choice > (s_crow_ee_mode ? 11 : 3))')
change(vm,'if (choice > 2 || choice == s_crow_ee_level || !CrowAdaptiveEEAllowed()) return;', '''if (choice == s_crow_ee_level || !CrowAdaptiveEEAllowed() ||
            (!s_crow_ee_rate && choice % 3 != 0) || (!s_crow_ee_skip && choice / 3 != 0)) return;''')
change(vm,'Console.WriteLn(fmt::format("CrowPS2 Adaptive EE: requested cycle rate {}, effective {}", -choice, int(EmuConfig.Speedhacks.EECycleRate)));', '''Console.WriteLn(fmt::format("CrowPS2 Adaptive EE: requested rate {}, skip {}; effective rate {}, skip {}", -(choice % 3), choice / 3, int(EmuConfig.Speedhacks.EECycleRate), int(EmuConfig.Speedhacks.EECycleSkip)));''')
change(vm,'''const bool ee_requested = enabled && si.GetBoolValue("UI", "CrowAdaptiveEE", false) &&
        EmuConfig.Speedhacks.EECycleRate == 0 && EmuConfig.Speedhacks.EECycleSkip == 0;''','''const bool timing_default = EmuConfig.Speedhacks.EECycleRate == 0 && EmuConfig.Speedhacks.EECycleSkip == 0;
    s_crow_ee_rate = enabled && timing_default && si.GetBoolValue("UI", "CrowAdaptiveEE", false);
    s_crow_ee_skip = enabled && timing_default && si.GetBoolValue("UI", "CrowAdaptiveEESkip", false);
    const bool ee_requested = s_crow_ee_rate || s_crow_ee_skip;''')
change(vm,'if (ee_requested) s_crow_adaptive_key += "_ee_trial";', 'if (ee_requested) s_crow_adaptive_key += fmt::format("_ee_trial_rate{}_skip{}", int(s_crow_ee_rate), int(s_crow_ee_skip));')
change(vm,'if (old_key != s_crow_adaptive_key)\n    {\n        s_crow_ee_level = 0;', 'if (old_key != s_crow_adaptive_key)\n    {\n        s_crow_ee_blocked = false;\n        s_crow_ee_level = 0;')
change(vm,'''s_crow_ee_mode = ee_requested;
    if (s_crow_ee_mode)
        EmuConfig.Speedhacks.EECycleRate = -s_crow_ee_level;
    else
        s_crow_ee_level = 0;''','''s_crow_ee_mode = ee_requested;
    if (s_crow_ee_mode && !s_crow_ee_blocked)
    {
        EmuConfig.Speedhacks.EECycleRate = -(s_crow_ee_level % 3);
        EmuConfig.Speedhacks.EECycleSkip = s_crow_ee_level / 3;
    }
    else
        s_crow_ee_level = 0;''')
# Post-game-fix verification. When either field conflicts, remove both transient overrides,
# then reapply the original game fixes. Block new timing trials until settings key/session changes.
change(vm,'\tstatic void ApplyGameFixes();','''\tstatic void ApplyGameFixes();
#if defined(WINRT_XBOX)
\tstatic void CrowCheckAdaptiveTiming();
#endif''')
# ApplyGameFixes is called in LoadSettings and ApplyCoreSettings; same lock is held.
p=Path(vm); d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'
a=b'\t\tApplyGameFixes();'; b=a+nl+b'#if defined(WINRT_XBOX)'+nl+b'\t\tCrowCheckAdaptiveTiming();'+nl+b'#endif'
assert d.count(a)==2; p.write_bytes(d.replace(a,b))
change(vm,'void VMManager::ApplySettings()\n{','''#if defined(WINRT_XBOX)
void VMManager::CrowCheckAdaptiveTiming()
{
    if (!s_crow_ee_mode || s_crow_ee_blocked || CrowAdaptiveEEAllowed()) return;
    Console.WriteLn("CrowPS2 Adaptive EE: conflicting game timing fix; disabling timing trials for this configuration.");
    s_crow_ee_level = 0;
    s_crow_ee_blocked = true;
    ++s_crow_adaptive_epoch;
    // We only enter timing mode with a normal base/patch cycle rate and skip.
    EmuConfig.Speedhacks.EECycleRate = 0;
    EmuConfig.Speedhacks.EECycleSkip = 0;
    ApplyGameFixes();
}
#endif

void VMManager::ApplySettings()
{''')
# The adaptive controller tests only one dimension at a time. It can explore higher
# skipping settings even when rate or milder skip trials fail; never persists timing.
h='pcsx2-uwp/src/CrowAdaptiveTuner.h'
change(h,'void Start(int choice, bool ee = false)', 'void Start(int choice, bool ee = false, bool rate = true, bool skip = false)')
change(h,'''m_ee = ee;
        m_best = std::clamp(choice, 0, ee ? 2 : 3);''','''m_ee = ee;
        m_rate = rate; m_skip = skip;
        m_best = std::clamp(choice, 0, ee ? 11 : 3);
        if (m_ee && !TimingChoiceAllowed(m_best)) m_best = 0;''')
change(h,'''                // A single conservative restoration probe when there is ample headroom.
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
                return {m_trial, false};''','''                // Restore more accurate timing when there is spare CPU time. A bounded
                // probe for each incumbent/dimension avoids continuously resetting caches.
                if (avg.speed >= 98.5 && avg.ee < 85.0 && m_best > 0)
                {
                    const std::array<int,2> recovery = {m_best / 3 > 0 ? m_best - 3 : -1,
                        m_best % 3 > 0 ? m_best - 1 : -1};
                    for (int candidate : recovery)
                    {
                        if (candidate < 0 || m_recovery_tried[m_best][candidate]) continue;
                        m_recovery_tried[m_best][candidate] = true;
                        m_trial = candidate; m_before = avg; m_phase = Trial; m_restoring = true;
                        return {m_trial, false};
                    }
                    return {};
                }
                if (avg.speed >= 98.5 || avg.ee < 90.0) return {};
                // Prefer mild changes, but do not require a mild trial to win before
                // trying another level. Keep the other timing parameter unchanged.
                const std::array<int,12> order = {1,3,2,6,4,9,5,7,8,10,11,0};
                for (int candidate : order)
                {
                    if (!TimingChoiceAllowed(candidate) || m_tried[candidate] ||
                        (candidate % 3 != m_best % 3 && candidate / 3 != m_best / 3)) continue;
                    m_tried[candidate] = true; m_trial = candidate; m_before = avg; m_phase = Trial; m_restoring = false;
                    return {m_trial, false};
                }
                return {};''')
change(h,'const bool ee_win = guest_ok && (m_trial < m_best ?', 'const bool ee_win = guest_ok && (m_restoring ?')
change(h,'            m_best = m_trial;\n            return {m_best, !m_ee};',"""            m_best = m_trial;
            if (m_ee && m_restoring)
            {
                // A less demanding scene allowed timing restoration. Rearm
                // trials so a later demanding scene can underclock again.
                m_tried.fill(false); m_tried[m_best] = true;
                m_recovery_tried = {};
            }
            return {m_best, !m_ee};""")
change(h,'bool m_ee = false, m_recovery_tried = false;', '''bool TimingChoiceAllowed(int choice) const
    {
        return choice >= 0 && choice <= 11 && (m_rate || choice % 3 == 0) && (m_skip || choice / 3 == 0);
    }
    bool m_ee = false, m_rate = true, m_skip = false, m_restoring = false;
    std::array<std::array<bool,12>,12> m_recovery_tried{};''')
change(h,'std::array<bool,4> m_tried{};', 'std::array<bool,12> m_tried{};')
# Existing CPU-thread callbacks continue to apply changes through normal VM settings path.
change('pcsx2-uwp/src/UWPHost.cpp','tuner.Start(VMManager::CrowAdaptiveChoice(), VMManager::CrowAdaptiveEEMode());','''tuner.Start(VMManager::CrowAdaptiveChoice(), VMManager::CrowAdaptiveEEMode(),
                    VMManager::CrowAdaptiveEERateEnabled(), VMManager::CrowAdaptiveEESkipEnabled());''')
print('CrowPS2 V6.8 adaptive EE rate + cycle skipping patch applied')
PYTHON
git diff --check
