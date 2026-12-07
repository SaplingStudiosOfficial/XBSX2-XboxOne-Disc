python - <<'PYTHON'
from pathlib import Path

def edit(name, changes):
    p = Path(name)
    raw = p.read_bytes()
    eol = b"\r\n" if b"\r\n" in raw else b"\n"
    source = raw.decode().replace("\r\n", "\n")
    for old, new in changes:
        assert source.count(old) == 1, (name, old)
        source = source.replace(old, new)
    p.write_bytes(source.encode().replace(b"\n", eol))

edit("pcsx2-uwp/src/CrowAdaptiveTuner.h", [
    ("struct Result { int choice = -1; bool remember = false; };", """struct Result
{
    int choice = -1;
    bool remember = false;
    const char* reason = nullptr;
    int tested = -1;
    Sample before{}, trial{}, after{};
};"""),
    ("        const int best = m_best;", """        const int best = m_best;
        if (m_ee && restore) m_cooldown = 2;"""),
    ("return {restore ? best : -1, false};", """return {restore ? best : -1, false,
            m_ee && restore ? "interrupted or unstable window" : nullptr,
            restore ? m_trial : -1, m_before, m_candidate, {}};"""),
    ("                // Reconsider old decisions", """                if (m_cooldown > 0)
                {
                    --m_cooldown;
                    return {};
                }
                // Reconsider old decisions"""),
    ("if (avg.speed >= 99.5) return {};", """// Low EE usage during a slowdown often indicates a wait elsewhere.
                if (avg.speed >= 99.5 || avg.ee < 85.0) return {};"""),
    ("m_tried[candidate] = true; m_trial = candidate; m_before = avg; m_phase = Trial; m_restoring = false;", """m_tried[candidate] = true; m_trial = candidate; m_before = avg; m_candidate = {};
                    m_phase = Trial; m_restoring = false;"""),
    ("m_trial = candidate; m_before = avg; m_phase = Trial; m_restoring = true;", """m_trial = candidate; m_before = avg; m_candidate = {};
                        m_phase = Trial; m_restoring = true;"""),
    ("return {m_best, !m_ee};\n        }\n        return {};", """return {m_best, !m_ee, m_ee ? "accepted" : nullptr, m_trial, m_before, m_candidate, avg};
        }
        if (m_ee)
        {
            m_cooldown = 2;
            const char* reason = !comparable ? "baseline changed" :
                (!guest_ok || m_candidate.fps < ref_fps * 0.99 ? "internal FPS fell" : "speed gain too small");
            return {-1, false, reason, m_trial, m_before, m_candidate, avg};
        }
        return {};"""),
    ("    int m_best = 0,", "    int m_cooldown = 0;\n    int m_best = 0,"),
])
edit("pcsx2-uwp/src/UWPHost.cpp", [
    ("        if (last && now - last > 2500)", """        const auto log_trial = [](const CrowAdaptive::Result& result) {
            if (!result.reason) return;
            Console.WriteLn(fmt::format("CrowPS2 Adaptive EE trial: rate {}, skip {}, {} | before {:.1f}% / {:.1f} FPS; "
                "trial {:.1f}% / {:.1f} FPS; after {:.1f}% / {:.1f} FPS (0 = unmeasured)",
                -(result.tested % 3), result.tested / 3, result.reason, result.before.speed, result.before.fps,
                result.trial.speed, result.trial.fps, result.after.speed, result.after.fps));
        };
        if (last && now - last > 2500)"""),
    ("            const auto restore = tuner.Interrupt();", "            const auto restore = tuner.Interrupt();\n            log_trial(restore);"),
    ("        const auto result = tuner.Observe(sample);", "        const auto result = tuner.Observe(sample);\n        log_trial(result);"),
])
PYTHON
