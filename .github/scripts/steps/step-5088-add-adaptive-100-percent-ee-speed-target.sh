python - <<'PYTHON'
from pathlib import Path

def edit(file, pairs):
    path = Path(file)
    raw = path.read_bytes()
    eol = b"\r\n" if b"\r\n" in raw else b"\n"
    source = raw.decode().replace("\r\n", "\n")
    for before, after in pairs:
        assert source.count(before) == 1, (file, before)
        source = source.replace(before, after)
    path.write_bytes(source.encode().replace(b"\n", eol))

edit('pcsx2/ImGui/FullscreenUI_Settings.cpp', [
    ('\tMenuHeading("EE Timing");', '''\tMenuHeading("EE Timing");
	DrawToggleSetting(bsi, "Adaptive Speed Target (100%)",
		"Automatically tests EE rate and cycle skipping during gameplay. Set manual EE timing to default to use this mode.",
		"UI", "CrowAdaptiveSpeedTarget", false);'''),
])
edit('pcsx2/VMManager.cpp', [
    ('''    const bool enabled = si.GetIntValue("UI", "CrowProfile", 0) == 3 && !Achievements::IsHardcoreModeActive() && !GSDumpReplayer::IsReplayingDump();''',
     '''    const bool allowed = !Achievements::IsHardcoreModeActive() && !GSDumpReplayer::IsReplayingDump();
    const bool enabled = allowed && si.GetIntValue("UI", "CrowProfile", 0) == 3;
    const bool speed_target = allowed && si.GetBoolValue("UI", "CrowAdaptiveSpeedTarget", false);'''),
    ('''    s_crow_ee_rate = enabled && timing_default && si.GetBoolValue("UI", "CrowAdaptiveEE", false);
    s_crow_ee_skip = enabled && timing_default && si.GetBoolValue("UI", "CrowAdaptiveEESkip", false);''',
     '''    s_crow_ee_rate = timing_default && (speed_target || (enabled && si.GetBoolValue("UI", "CrowAdaptiveEE", false)));
    s_crow_ee_skip = timing_default && (speed_target || (enabled && si.GetBoolValue("UI", "CrowAdaptiveEESkip", false)));'''),
    ('''    s_crow_ee_mode = false;
    if (!enabled)''', '''    s_crow_ee_mode = false;
    if (!enabled && !ee_requested)'''),
    ('    EmuConfig.GS.CrowAdaptiveFrameSkip = true;', '    if (enabled) EmuConfig.GS.CrowAdaptiveFrameSkip = true;'),
    ('    const int choice = std::clamp(s_crow_override_key == s_crow_adaptive_key ? s_crow_override : saved, 0, 3);',
     '    const int choice = enabled ? std::clamp(s_crow_override_key == s_crow_adaptive_key ? s_crow_override : saved, 0, 3) : 0;'),
])
edit('pcsx2-uwp/src/CrowAdaptiveTuner.h', [
    ('(m_ee ? 12 : 10)', '(m_ee ? 6 : 10)'),
    ('m_warmup = m_ee ? 8 : 4;', 'm_warmup = 4;'),
    ('''                // Restore more accurate timing when there is spare CPU time.''',
     '''                // Reconsider old decisions after a sustained change in the workload.
                // Compare internal FPS per unit of guest time, and retain the incumbent.
                if (m_workload.speed <= 0.0 || std::abs(avg.speed - m_workload.speed) > 8.0 ||
                    std::abs(avg.fps / avg.speed - m_workload.fps / m_workload.speed) > 0.04)
                {
                    m_workload = avg;
                    m_tried.fill(false);
                    m_tried[m_best] = true;
                    m_recovery_tried = {};
                }

                // Restore more accurate timing when there is spare CPU time.'''),
    ('avg.speed >= 98.5 && avg.ee < 85.0', 'avg.speed >= 99.5 && avg.ee < 85.0'),
    ('if (avg.speed >= 98.5 || avg.ee < 90.0) return {};',
     'if (avg.speed >= 99.5) return {};'),
    ('''                // Prefer mild changes, but do not require a mild trial to win before
                // trying another level. Keep the other timing parameter unchanged.
                const std::array<int,12> order = {1,3,2,6,4,9,5,7,8,10,11,0};''',
     '''                // Try rate changes early and allow combinations even if the
                // individual changes failed to improve this workload.
                const std::array<int,12> order = {1,2,3,4,5,6,7,8,9,10,11,0};'''),
    ('''                    if (!TimingChoiceAllowed(candidate) || m_tried[candidate] ||
                        (candidate % 3 != m_best % 3 && candidate / 3 != m_best / 3)) continue;''',
     '''                    if (!TimingChoiceAllowed(candidate) || m_tried[candidate]) continue;'''),
    ('''            (m_candidate.speed >= 98.0 && m_candidate.fps >= ref_fps * 0.99) : speed_win);''',
     '''            (m_candidate.speed >= 99.5 && m_candidate.fps >= ref_fps * 0.99) :
            (speed_win || (m_candidate.speed >= 99.5 && m_candidate.speed >= ref_speed + 0.5 &&
                m_candidate.fps >= ref_fps * 0.99)));'''),
    ('            m_best = m_trial;','            m_best = m_trial;\n            if (m_ee) m_workload = m_candidate;'),
    ('Sample m_sum{}, m_before{}, m_candidate{};', 'Sample m_sum{}, m_before{}, m_candidate{}, m_workload{};'),
])
PYTHON
