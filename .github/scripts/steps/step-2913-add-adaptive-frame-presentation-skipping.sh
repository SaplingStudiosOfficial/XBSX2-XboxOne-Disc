python - <<'PYTHON'
from pathlib import Path

def change(file, old, new):
    p=Path(file); data=p.read_bytes(); nl=b'\r\n' if b'\r\n' in data else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert data.count(a)==1,(file,old[:100],data.count(a))
    p.write_bytes(data.replace(a,b))

# Keep the new setting in the GS configuration so it is loaded, compared, and
# propagated on the GS thread using the same mechanisms as other GS toggles.
change('pcsx2/Config.h', 'OrganizeVideoCaptureByGame : 1;', 'OrganizeVideoCaptureByGame : 1,\n\t\t\t\t\tCrowAdaptiveFrameSkip : 1;')
change('pcsx2/Pcsx2Config.cpp', 'SkipDuplicateFrames = true;', 'SkipDuplicateFrames = true;\n\tCrowAdaptiveFrameSkip = false;')
change('pcsx2/Pcsx2Config.cpp', 'SettingsWrapBitBool(SkipDuplicateFrames);', 'SettingsWrapBitBool(SkipDuplicateFrames);\n\tSettingsWrapBitBool(CrowAdaptiveFrameSkip);')

# Standalone state machine, also suitable for host-side tests.
Path('pcsx2/GS/Renderers/Common/CrowAdaptivePresent.h').write_text(r"""// SPDX-License-Identifier: GPL-3.0+
#pragma once

// CrowPS2: adaptive *presentation* skip. Never skip guest GS commands or Merge().
// One observation per approximately one second. Levels aim at a total skip
// fraction of 1/4, 1/2, or 2/3, including already skipped duplicate frames.
class CrowAdaptivePresent
{
public:
	void Reset()
	{
		*this = CrowAdaptivePresent{};
	}

	void Observe(double speed)
	{
		if (!(speed > 0.0 && speed < 300.0))
			return;
		if (m_cooldown > 0)
		{
			--m_cooldown;
			return;
		}
		if (speed < 96.0)
		{
			m_good = 0;
			if (m_level == 0)
			{
				if (m_slow == 0)
					m_baseline = speed;
				else
					m_baseline = (m_baseline + speed) * 0.5;
			}
			if (++m_slow >= 2 && m_level < 3)
			{
				SetLevel(m_level + 1);
				m_slow = 0;
				m_max_samples = 0;
				m_max_sum = 0.0;
			}
			else if (m_level == 3)
			{
				m_max_sum += speed;
				if (++m_max_samples >= 4)
				{
					// No meaningful benefit: restore normal presentation, then
					// allow a new trial in a different gameplay scene.
					if (m_max_sum / m_max_samples < m_baseline + 2.0)
					{
						Reset();
						m_cooldown = 8;
						return;
					}
					m_max_samples = 0;
					m_max_sum = 0.0;
				}
			}
		}
		else if (speed >= 99.0)
		{
			m_slow = 0;
			m_max_samples = 0;
			m_max_sum = 0.0;
			if (++m_good >= 5 && m_level > 0)
			{
				SetLevel(m_level - 1);
				m_good = 0;
			}
			if (m_level == 0)
				m_good = 0;
		}
		else
		{
			m_slow = m_good = m_max_samples = 0;
			m_max_sum = 0.0;
		}
	}

	// Account for duplicate skipping so a 30-fps game does not unnecessarily
	// lose additional unique frames at the lower skip levels.
	bool ShouldSkip(bool duplicate)
	{
		if (m_level == 0)
		{
			m_consecutive = duplicate ? (m_consecutive < 3 ? m_consecutive + 1 : 3) : 0;
			return duplicate;
		}
		constexpr int credits[4] = {0, 3, 6, 8};
		m_credit += credits[m_level];
		if (m_credit > 24)
			m_credit = 24;
		const bool skip = m_consecutive < 2 && (duplicate || m_credit >= 12);
		if (skip)
		{
			m_credit -= 12;
			if (m_credit < -12)
				m_credit = -12;
			++m_consecutive;
		}
		else
		{
			m_consecutive = 0;
		}
		return skip;
	}

	int Level() const { return m_level; }

private:
	void SetLevel(int level)
	{
		m_level = level;
		m_credit = 0;
	}

	int m_level = 0;
	int m_credit = 0;
	int m_consecutive = 0;
	int m_slow = 0;
	int m_good = 0;
	int m_cooldown = 0;
	int m_max_samples = 0;
	double m_baseline = 0.0;
	double m_max_sum = 0.0;
};
""", encoding='utf-8')
change('pcsx2/GS/Renderers/Common/GSRenderer.h', '#include "GS/GSState.h"', '#include "GS/GSState.h"\n#include "CrowAdaptivePresent.h"')
change('pcsx2/GS/Renderers/Common/GSRenderer.h', 'u32 m_skipped_duplicate_frames = 0;', r'''u32 m_skipped_duplicate_frames = 0;
#if defined(WINRT_XBOX)
	CrowAdaptivePresent m_crow_adaptive_present;
	u64 m_crow_sample_start = 0;
	u32 m_crow_sample_frames = 0;
#endif''')
change('pcsx2/GS/Renderers/Common/GSRenderer.cpp', 'void GSRenderer::Reset(bool hardware_reset)\n{', r'''void GSRenderer::Reset(bool hardware_reset)
{
#if defined(WINRT_XBOX)
	m_crow_adaptive_present.Reset();
	m_crow_sample_start = 0;
	m_crow_sample_frames = 0;
#endif''')
# Do not skip Merge, GS command execution, guest timing, or framebuffer feedback.
# Only skip the final presentation using the existing skip path.
change('pcsx2/GS/Renderers/Common/GSRenderer.cpp', '\tconst bool blank_frame = !Merge(field);', r'''	bool crow_extra_skip = false;
#if defined(WINRT_XBOX)
	const float crow_target = VMManager::GetTargetSpeed();
	const float crow_rate = VMManager::GetFrameRate();
	const bool crow_eligible = GSConfig.CrowAdaptiveFrameSkip && VMManager::GetState() == VMState::Running &&
		crow_target >= 0.99f && crow_target <= 1.01f && crow_rate > 0.0f && !GSConfig.VsyncEnable &&
		!FullscreenUI::HasActiveWindow() && !GSCapture::IsCapturing() && !GSDumpReplayer::IsReplayingDump() &&
		!GSConfig.DumpGSData && !m_dump && m_snapshot.empty();
	if (crow_eligible)
	{
		const u64 now = Common::Timer::GetCurrentValue();
		if (!m_crow_sample_start)
			m_crow_sample_start = now;
		else
		{
			++m_crow_sample_frames;
			const double elapsed = Common::Timer::ConvertValueToSeconds(now - m_crow_sample_start);
			if (elapsed >= 1.0)
			{
				if (elapsed <= 3.0)
					m_crow_adaptive_present.Observe(100.0 * m_crow_sample_frames / (elapsed * crow_rate));
				else
					m_crow_adaptive_present.Reset();
				m_crow_sample_start = now;
				m_crow_sample_frames = 0;
			}
		}
		const bool decision = m_crow_adaptive_present.ShouldSkip(skip_frame);
		crow_extra_skip = decision && !skip_frame;
		skip_frame = decision;
	}
	else
	{
		m_crow_adaptive_present.Reset();
		m_crow_sample_start = 0;
		m_crow_sample_frames = 0;
	}
#endif
	const bool blank_frame = !Merge(field);''')
# Preserve the normal bookkeeping on newly skipped presentations; the upstream
# duplicate-frame skip path remains unchanged when the feature is disabled.
change('pcsx2/GS/Renderers/Common/GSRenderer.cpp', '\tif (skip_frame || g_gs_device->ShouldSkipPresentingFrame())\n\t{\n\t\tif (BeginPresentFrame(true))', r'''	if (skip_frame || g_gs_device->ShouldSkipPresentingFrame())
	{
		if (crow_extra_skip)
		{
			if (!idle_frame)
				g_gs_device->AgePool();
			g_perfmon.EndFrame(idle_frame);
			if ((g_perfmon.GetFrame() & 0x1f) == 0)
				g_perfmon.Update();
		}
		if (BeginPresentFrame(true))''')
# Settings only: no new pause-menu rows, and profile switches do not override it.
change('pcsx2/ImGui/FullscreenUI_Settings.cpp', '\tMenuHeading("Performance Testing (optional)");', r'''	MenuHeading("Performance Testing (optional)");
	DrawToggleSetting(bsi, "Adaptive Frame Skip", "Experimental: targets full speed by dropping some displayed frames. Does not skip PS2 graphics commands. Requires VSync off; may not help CPU-bound games.", "EmuCore/GS", "CrowAdaptiveFrameSkip", false);''')
print('CrowPS2 V3.2 adaptive presentation patch applied')
PYTHON
git diff --check
