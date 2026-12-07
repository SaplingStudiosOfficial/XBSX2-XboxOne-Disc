python - <<'PYTHON'
from pathlib import Path

def change(file, old, new):
    path = Path(file)
    raw = path.read_bytes()
    eol = b'\r\n' if b'\r\n' in raw else b'\n'
    before = old.encode().replace(b'\n', eol)
    assert raw.count(before) == 1, (file, old)
    path.write_bytes(raw.replace(before, new.encode().replace(b'\n', eol)))

host = 'pcsx2-uwp/src/UWPHost.cpp'
ui = 'pcsx2/ImGui/FullscreenUI.cpp'
header = 'pcsx2/ImGui/FullscreenUI.h'
drive = 'pcsx2/CDVD/Windows/IOCtlSrcXbox.inl'
reader = 'pcsx2/CDVD/CDVDdiscReader.h'

change(reader, 'XboxDiscProbeResult XboxProbeDiscForAutoBoot(bool inspect);',
       'XboxDiscProbeResult XboxProbeDiscForAutoBoot(bool inspect);\nbool XboxConsumeDiscEjection();')
change(drive, '#include <algorithm>', '#include <algorithm>\n#include <atomic>')
change(drive, 'XboxDiscProbeResult XboxProbeDiscForAutoBoot(bool inspect)', '''static std::atomic_bool s_xbox_disc_ejected{false};

bool XboxConsumeDiscEjection()
{
	return s_xbox_disc_ejected.exchange(false, std::memory_order_acq_rel);
}

static bool XboxReportsNoMedia(XboxDrive* drive, u8 asc)
{
	if (asc == 0x3a)
		return true;

	// Some drive bridges provide media status without sense data.
	const u8 event_cdb[10] = {0x4A, 1, 0, 0, 0x10, 0, 0, 0, 8, 0};
	u8 event[8] = {};
	return XboxScsi(drive, event_cdb, 10, event, sizeof(event), 2) == 8 &&
		(event[2] & 0x87) == 4 && ((event[5] & 2) == 0 || (event[5] & 1) != 0);
}

XboxDiscProbeResult XboxProbeDiscForAutoBoot(bool inspect)''')
change(drive, '''			if (asc == 0x3a) return XboxDiscProbeResult::NoMedia;
			// Some bridges omit sense data. Ask for the MMC media status, when supported.
			// Only a valid media-class response explicitly reporting no disc re-arms boot.
			const u8 event_cdb[10] = {0x4A, 1, 0, 0, 0x10, 0, 0, 0, 8, 0};
			u8 event[8] = {};
			if (XboxScsi(drive.get(), event_cdb, 10, event, sizeof(event), 2) == 8 &&
				(event[2] & 0x87) == 4 && ((event[5] & 2) == 0 || (event[5] & 1) != 0))
				return XboxDiscProbeResult::NoMedia;
			return XboxDiscProbeResult::Unknown;''',
'''			return XboxReportsNoMedia(drive.get(), asc) ? XboxDiscProbeResult::NoMedia : XboxDiscProbeResult::Unknown;''')
change(drive, 'ready = XboxScsi(XBOX_DRIVE, test_unit_ready, 6, nullptr, 0) == 0;', '''u8 asc = 0;
		ready = XboxScsi(XBOX_DRIVE, test_unit_ready, 6, nullptr, 0, 2, &asc) == 0;
		if (!ready && XboxReportsNoMedia(XBOX_DRIVE, asc))
			s_xbox_disc_ejected.store(true, std::memory_order_release);''')

change(header, 'bool ConsumeCrowDiscRetry();', 'bool ConsumeCrowDiscRetry();\n\tvoid SetCrowDiscInserting(bool inserting);')
change(ui, '#include <atomic>', '#include <algorithm>\n#include <atomic>')
change(ui, 'static std::atomic_bool s_crow_disc_retry{false};', '''static std::atomic_bool s_crow_disc_retry{false};
static std::atomic_bool s_crow_disc_inserting{false};

void FullscreenUI::SetCrowDiscInserting(bool inserting)
{
	s_crow_disc_inserting.store(inserting, std::memory_order_release);
}''')
change(ui, '''		const ImVec2 center(display.x * 0.5f, height * 0.42f);
		const float radius = LayoutScale(65.0f);
		const ImU32 disc = IM_COL32(222, 226, 232, 255);''', '''		const bool inserting = s_crow_disc_inserting.load(std::memory_order_acquire);
		static double insertion_start = -1.0;
		if (inserting && insertion_start < 0.0)
			insertion_start = ImGui::GetTime();
		else if (!inserting)
			insertion_start = -1.0;

		const float elapsed = inserting ? static_cast<float>(ImGui::GetTime() - insertion_start) : 0.0f;
		const float t = inserting ? std::clamp(elapsed / 0.60f, 0.0f, 1.0f) : 1.0f;
		const float remaining = (1.0f - t) * (1.0f - t) * (1.0f - t);
		const ImVec2 center(display.x * 0.5f, height * 0.42f - LayoutScale(55.0f) * remaining);
		const float radius = LayoutScale(65.0f) * (1.0f - 0.22f * remaining);
		const ImU32 disc = inserting ? IM_COL32(170, 224, 255, 255) : IM_COL32(222, 226, 232, 255);''')
change(ui, '\t\tconst char* text = "Insert PS2 Game";', '''		if (inserting)
		{
			const float angle = elapsed * 9.0f;
			for (int i = 0; i < 3; i++)
			{
				const float start = angle + static_cast<float>(i) * 2.0943951f;
				dl->PathArcTo(center, radius * 0.90f, start, start + 0.70f, 16);
				dl->PathStroke(IM_COL32(92, 190, 246, 255), LayoutScale(2.5f));
			}
		}
		const char* text = inserting ? "Reading PS2 Disc" : "Insert PS2 Game";''')

change(host, 'static std::chrono::steady_clock::time_point s_auto_disc_next{};', '''static std::chrono::steady_clock::time_point s_auto_disc_next{};
static std::chrono::steady_clock::time_point s_auto_disc_boot_at{};

static void PollXboxDiscEjection(EmuThread& thread)
{
	const VMState state = VMManager::GetState();
	if ((state == VMState::Running || state == VMState::Paused) &&
		CDVDsys_GetSourceType() == CDVD_SourceType::Disc && XboxConsumeDiscEjection())
	{
		s_auto_disc_consumed = false;
		thread.shutdownVM(false);
	}
}''')
change(host, '''	using namespace std::chrono;
	// Explicit A-button retry''', '''	using namespace std::chrono;
	if (s_auto_disc_boot_at != steady_clock::time_point{})
	{
		if (XboxAutoDiscEligible() && steady_clock::now() < s_auto_disc_boot_at)
			return;

		s_auto_disc_boot_at = {};
		FullscreenUI::SetCrowDiscInserting(false);
		if (!XboxAutoDiscEligible())
			return;

		s_auto_disc_consumed = true;
		FullscreenUI::ConsumeCrowDiscRetry();
		VMBootParameters params;
		params.filename = "disc:";
		params.source_type = CDVD_SourceType::Disc;
		thread.startVM(std::move(params));
		return;
	}
	// Explicit A-button retry''')
change(host, '''			s_auto_disc_consumed = true; // latch before boot, including a failed BIOS/game startup
			VMBootParameters params;
			params.filename = "disc:";
			params.source_type = CDVD_SourceType::Disc;
			thread.startVM(std::move(params));''', '''			s_auto_disc_boot_at = steady_clock::now() + milliseconds(800);
			FullscreenUI::SetCrowDiscInserting(true);''')
change(host, '''			PollXboxAutoDisc(*this);
		VMManager::IdlePollUpdate();''', '''			PollXboxAutoDisc(*this);
		PollXboxDiscEjection(*this);
		VMManager::IdlePollUpdate();''')
change(host, '''	if (const auto thread = UWPHost::GetEmuThread())
		thread->processEventQueue();
}

void Host::RunOnCPUThread''', '''	if (const auto thread = UWPHost::GetEmuThread())
	{
		thread->processEventQueue();
		PollXboxDiscEjection(*thread);
	}
}

void Host::RunOnCPUThread''')
change(host, 'void Host::OnVMStarting()\n{', '''void Host::OnVMStarting()
{
	XboxConsumeDiscEjection();
	s_auto_disc_boot_at = {};
	FullscreenUI::SetCrowDiscInserting(false);''')
PYTHON
