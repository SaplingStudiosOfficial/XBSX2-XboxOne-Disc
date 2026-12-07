python - <<'PYTHON'
from pathlib import Path

def change(file, old, new):
    p = Path(file)
    data = p.read_bytes()
    newline = b'\r\n' if b'\r\n' in data else b'\n'
    a = old.encode('utf-8').replace(b'\n', newline)
    b = new.encode('utf-8').replace(b'\n', newline)
    if data.count(a) != 1:
        raise RuntimeError(f'{file}: expected one match, found {data.count(a)}: {old[:100]!r}')
    p.write_bytes(data.replace(a,b))

# Read only: never use global CDVD state for a probe. Validate PS2 SYSTEM.CNF/BOOT2
# in a bounded ISO9660 root directory scan (ordinary retail PS2 CDs and DVDs).
Path('pcsx2/CDVD/Windows/XboxAutoBootProbe.h').write_text(r'''// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <string_view>

namespace XboxAutoBoot
{
using Byte = std::uint8_t;
using U32 = std::uint32_t;
enum class DiscKind { Unreadable, Other, PS1, PS2 };
inline U32 LE32(const Byte* p)
{
    return U32(p[0]) | (U32(p[1]) << 8) | (U32(p[2]) << 16) | (U32(p[3]) << 24);
}
inline char Upper(char c) { return c >= 'a' && c <= 'z' ? char(c - 'a' + 'A') : c; }
inline bool EqualsIgnoreCase(std::string_view a, std::string_view b)
{
    return a.size() == b.size() && std::equal(a.begin(), a.end(), b.begin(), [](char x, char y) { return Upper(x) == Upper(y); });
}
inline bool HasBootKey(std::string_view text, std::string_view boot_key)
{
    while (!text.empty())
    {
        const auto end = text.find_first_of("\r\n");
        auto line = text.substr(0, end);
        const auto start = line.find_first_not_of(" \t");
        if (start != std::string_view::npos)
        {
            line.remove_prefix(start);
            const auto eq = line.find('=');
            if (eq != std::string_view::npos)
            {
                auto key = line.substr(0, eq);
                const auto last = key.find_last_not_of(" \t");
                if (last != std::string_view::npos && EqualsIgnoreCase(key.substr(0, last + 1), boot_key))
                {
                    auto value = line.substr(eq + 1);
                    const auto first = value.find_first_not_of(" \t");
                    if (first != std::string_view::npos && value[first] != '\0')
                        return true;
                }
            }
        }
        if (end == std::string_view::npos) break;
        text.remove_prefix(end + 1);
    }
    return false;
}
// read(lba, buffer) reads exactly one 2048-byte logical sector.
template<typename Read> DiscKind IdentifyPlayStationDisc(Read&& read)
{
    std::array<Byte, 2048> sector{};
    U32 root = 0, bytes = 0, volume = 0;
    for (U32 lba = 16; lba < 32; ++lba)
    {
        if (!read(lba, sector.data())) return DiscKind::Unreadable;
        if (std::memcmp(sector.data() + 1, "CD001", 5) != 0) return DiscKind::Other;
        if (sector[0] == 255) return DiscKind::Other;
        if (sector[0] != 1) continue;
        if (sector[156] < 34 || sector[128] != 0 || sector[129] != 8) return DiscKind::Other;
        volume = LE32(sector.data() + 80);
        root = LE32(sector.data() + 158);
        bytes = LE32(sector.data() + 166);
        break;
    }
    if (!root || !bytes || root >= volume) return DiscKind::Other;
    const U32 blocks = (bytes - 1) / 2048 + 1;
    if (blocks > 64 || blocks > volume - root) return DiscKind::Other;
    bool has_psx_exe = false;
    for (U32 block = 0; block < blocks; ++block)
    {
        if (!read(root + block, sector.data())) return DiscKind::Unreadable;
        const U32 limit = std::min<U32>(2048, bytes - block * 2048);
        for (U32 pos = 0; pos < limit; )
        {
            const U32 len = sector[pos];
            if (!len) break;
            if (len < 34 || len > limit - pos) return DiscKind::Other;
            const Byte* e = sector.data() + pos;
            const U32 name_len = e[32];
            if (name_len > len - 33) return DiscKind::Other;
            std::string_view name(reinterpret_cast<const char*>(e + 33), name_len);
            name = name.substr(0, name.find(';'));
            if (!(e[25] & 2) && EqualsIgnoreCase(name, "PSX.EXE"))
                has_psx_exe = true;
            if (!(e[25] & 2) && EqualsIgnoreCase(name, "SYSTEM.CNF"))
            {
                const U32 file = LE32(e + 2), size = LE32(e + 10);
                if (!size || size > 8192 || file >= volume || ((size - 1) / 2048 + 1) > volume - file)
                    return DiscKind::Other;
                std::array<Byte, 8192> cnf{};
                for (U32 b = 0; b < (size - 1) / 2048 + 1; ++b)
                    if (!read(file + b, cnf.data() + 2048 * b)) return DiscKind::Unreadable;
                const std::string_view config(reinterpret_cast<const char*>(cnf.data()), size);
                if (HasBootKey(config, "BOOT2")) return DiscKind::PS2;
                if (HasBootKey(config, "BOOT")) return DiscKind::PS1;
                return DiscKind::Other;
            }
            pos += len;
        }
    }
    return has_psx_exe ? DiscKind::PS1 : DiscKind::Other;
}
} // namespace XboxAutoBoot
''', encoding='utf-8')

change('pcsx2/CDVD/CDVDdiscReader.h', 'void GetValidDrive(std::string& drive);', '''void GetValidDrive(std::string& drive);
#if defined(WINRT_XBOX)
// Standalone read-only probe; never changes the emulator's active CDVD source.
enum class XboxDiscProbeResult { Unknown, NoMedia, Ready, OtherDisc, PS1Disc, PS2Disc };
XboxDiscProbeResult XboxProbeDiscForAutoBoot(bool inspect);
#endif''')
change('pcsx2/CDVD/Windows/IOCtlSrcXbox.inl', '#include <algorithm>\n#include <atomic>\n#include <cstring>', '#include <algorithm>\n#include <atomic>\n#include <cstring>\n#include "XboxAutoBootProbe.h"')
change('pcsx2/CDVD/Windows/IOCtlSrcXbox.inl', 'u32 timeout_seconds = 20)\n\t{\n\t\tif (!d', 'u32 timeout_seconds = 20, u8* no_media_asc = nullptr)\n\t{\n\t\tif (no_media_asc) *no_media_asc = 0;\n\t\tif (!d')
change('pcsx2/CDVD/Windows/IOCtlSrcXbox.inl', '''			if (spt.ScsiStatus != 0)
				return -1;''', '''			if (spt.ScsiStatus != 0)
			{
				// Only a confirmed MEDIUM NOT PRESENT re-arms auto-boot. A temporary
				// spin-up, timeout, or unit-attention must not boot the same disc twice.
				if (no_media_asc && spt.SenseInfoLength >= 4 && n >= sizeof(SCSI_PASS_THROUGH) + 4)
				{
					const u8* sense = d->out.data() + sizeof(SCSI_PASS_THROUGH);
					const u8 response = sense[0] & 0x7f;
					if ((response == 0x70 || response == 0x71) && spt.SenseInfoLength >= 14 &&
						n >= sizeof(SCSI_PASS_THROUGH) + 14 && (sense[2] & 0x0f) == 2)
						*no_media_asc = sense[12];
					else if ((response == 0x72 || response == 0x73) && (sense[1] & 0x0f) == 2)
						*no_media_asc = sense[2];
				}
				return -1;
			}''')
change('pcsx2/CDVD/Windows/IOCtlSrcXbox.inl', '#define XBOX_DRIVE static_cast<XboxDrive*>(m_xbox)', '''XboxDiscProbeResult XboxProbeDiscForAutoBoot(bool inspect)
{
	try
	{
		std::unique_ptr<XboxDrive> drive(XboxOpenDrive(nullptr));
		if (!drive) return XboxDiscProbeResult::Unknown;
		const u8 tur[6] = {};
		u8 asc = 0;
		if (XboxScsi(drive.get(), tur, 6, nullptr, 0, 2, &asc) != 0)
		{
			if (asc == 0x3a) return XboxDiscProbeResult::NoMedia;
			// Some bridges omit sense data. Ask for the MMC media status, when supported.
			// Only a valid media-class response explicitly reporting no disc re-arms boot.
			const u8 event_cdb[10] = {0x4A, 1, 0, 0, 0x10, 0, 0, 0, 8, 0};
			u8 event[8] = {};
			if (XboxScsi(drive.get(), event_cdb, 10, event, sizeof(event), 2) == 8 &&
				(event[2] & 0x87) == 4 && ((event[5] & 2) == 0 || (event[5] & 1) != 0))
				return XboxDiscProbeResult::NoMedia;
			return XboxDiscProbeResult::Unknown;
		}
		if (!inspect) return XboxDiscProbeResult::Ready;
		// Try ordinary 2048-byte DVD reads first; Mode 2 PS2 CDs need raw reads.
		bool use_raw = false;
		auto read = [&](u32 lba, u8* dest) {
			if (!use_raw)
			{
				const u8 cdb[10] = {0x28, 0, static_cast<u8>(lba >> 24), static_cast<u8>(lba >> 16),
					static_cast<u8>(lba >> 8), static_cast<u8>(lba), 0, 0, 1, 0};
				if (XboxScsi(drive.get(), cdb, 10, dest, 2048, 3) == 2048) return true;
			}
			u8 raw[2352];
			const u8 cdb[12] = {0xBE, 0, static_cast<u8>(lba >> 24), static_cast<u8>(lba >> 16),
				static_cast<u8>(lba >> 8), static_cast<u8>(lba), 0, 0, 1, 0xF8, 0, 0};
			if (XboxScsi(drive.get(), cdb, 12, raw, sizeof(raw), 3) != sizeof(raw)) return false;
			if (raw[15] != 1 && raw[15] != 2) return false;
			use_raw = true;
			std::memcpy(dest, raw + (raw[15] == 2 ? 24 : 16), 2048);
			return true;
		};
		switch (XboxAutoBoot::IdentifyPlayStationDisc(read))
		{
			case XboxAutoBoot::DiscKind::PS1: return XboxDiscProbeResult::PS1Disc;
			case XboxAutoBoot::DiscKind::PS2: return XboxDiscProbeResult::PS2Disc;
			case XboxAutoBoot::DiscKind::Other: return XboxDiscProbeResult::OtherDisc;
			default: return XboxDiscProbeResult::Unknown;
		}
	}
	catch (...) { return XboxDiscProbeResult::Unknown; }
}

#define XBOX_DRIVE static_cast<XboxDrive*>(m_xbox)''')

# Publish menu eligibility from the graphics thread using an atomic; do not read ImGui state from the CPU thread.
change('pcsx2/ImGui/FullscreenUI.h', '\tbool HasActiveWindow();', '''	bool HasActiveWindow();
#if defined(WINRT_XBOX)
	bool IsDiscAutoBootMenu(); // atomic snapshot, safe on CPU thread
#endif''')
change('pcsx2/ImGui/FullscreenUI.cpp', '#include "fmt/chrono.h"', '''#include "fmt/chrono.h"
#include <atomic>
#if defined(WINRT_XBOX)
#include "../../pcsx2-uwp/src/PsxRearmedHost.h"
static std::atomic_bool s_disc_autoboot_menu{false};
bool FullscreenUI::IsDiscAutoBootMenu()
{
	return s_disc_autoboot_menu.load(std::memory_order_acquire);
}
#endif''')
change('pcsx2/ImGui/FullscreenUI.cpp', '\ts_initialized = false;\n\ts_tried_to_initialize = false;', '''#if defined(WINRT_XBOX)
	s_disc_autoboot_menu.store(false, std::memory_order_release);
#endif
	s_initialized = false;
	s_tried_to_initialize = false;''')
# There is only one EndLayout in Render? use surrounding settings changed anchor.
change('pcsx2/ImGui/FullscreenUI.cpp', '\tImGuiFullscreen::EndLayout();\n\n\tif (s_settings_changed.load', '''	ImGuiFullscreen::EndLayout();
#if defined(WINRT_XBOX)
	// Render PS1 load progress and the active PCSX-ReARMed frame on the UI thread.
\tPsxRearmedHost::Draw();
\t// Only auto-boot from the normal idle library/landing screens, not settings or modal dialogs.
	s_disc_autoboot_menu.store(VMManager::GetState() == VMState::Shutdown &&
		(s_current_main_window == MainWindowType::Landing || s_current_main_window == MainWindowType::StartGame ||
		 s_current_main_window == MainWindowType::GameList) && !AreAnyDialogsOpen() &&
		!ImGuiFullscreen::IsMessageBoxDialogOpen() && !ImGuiFullscreen::IsInputDialogOpen(), std::memory_order_release);
#endif

	if (s_settings_changed.load''')
change('pcsx2/ImGui/FullscreenUI_Settings.cpp', '\tMenuHeading(FSUI_CSTR("Behaviour"));\n#if !defined(WINRT_XBOX)', '''	MenuHeading(FSUI_CSTR("Behaviour"));
#if defined(WINRT_XBOX)
	DrawToggleSetting(bsi, FSUI_ICONSTR(ICON_FA_COMPACT_DISC, "Auto-Launch PS2 Discs"),
		"Starts a PS2 disc when the emulator is idle at the main menu. Eject it before auto-booting again.",
		"UI", "XboxDiscAutoBoot", true);
#endif
#if !defined(WINRT_XBOX)''')

# Poll from the existing CPU idle event loop. All detection I/O happens on a single
# asynchronous worker; never wait for it on the emulation thread while playing.
change('pcsx2-uwp/src/UWPHost.cpp', '#include "pcsx2/Achievements.h"', '#include "pcsx2/Achievements.h"\n#include "pcsx2/CDVD/CDVDdiscReader.h"')
change('pcsx2-uwp/src/UWPHost.cpp', '#include <chrono>', '#include <chrono>\n#include <future>')
change('pcsx2-uwp/src/UWPHost.cpp', 'void EmuThread::idleEventLoop()\n{', '''// CPU-thread-owned auto-boot state. One insertion can cause at most one attempt.
static bool s_auto_disc_consumed = false;
static std::future<XboxDiscProbeResult> s_auto_disc_probe;
static u64 s_auto_disc_generation = 0;
static std::chrono::steady_clock::time_point s_auto_disc_next{};

static bool XboxAutoDiscEligible()
{
	return VMManager::GetState() == VMState::Shutdown &&
		s_window_active.load(std::memory_order_acquire) && !s_exit_requested.load(std::memory_order_acquire) &&
		FullscreenUI::IsDiscAutoBootMenu() && Host::GetBaseBoolSettingValue("UI", "XboxDiscAutoBoot", true);
}

static void PollXboxAutoDisc(EmuThread& thread)
{
	using namespace std::chrono;
	if (s_auto_disc_probe.valid())
	{
		if (s_auto_disc_probe.wait_for(milliseconds(0)) != std::future_status::ready) return;
		XboxDiscProbeResult result = XboxDiscProbeResult::Unknown;
		try { result = s_auto_disc_probe.get(); } catch (...) {}
		s_auto_disc_next = steady_clock::now() + seconds(2);
		// A manual launch, shutdown, or a menu change wins over an outstanding probe.
		if (s_auto_disc_generation != s_vm_generation.load(std::memory_order_acquire) || !XboxAutoDiscEligible()) return;
		if (result == XboxDiscProbeResult::NoMedia)
			s_auto_disc_consumed = false;
		else if (result == XboxDiscProbeResult::PS1Disc && !s_auto_disc_consumed)
		{
			s_auto_disc_consumed = true;
			Host::ReportErrorAsync("PS1 disc detected", "Streaming this disc to SwanStation is not available in this build.");
		}
		else if (result == XboxDiscProbeResult::OtherDisc)
			s_auto_disc_consumed = true;
		else if (result == XboxDiscProbeResult::PS2Disc && !s_auto_disc_consumed)
		{
			s_auto_disc_consumed = true; // latch before boot, including a failed BIOS/game startup
			VMBootParameters params;
			params.filename = "disc:";
			params.source_type = CDVD_SourceType::Disc;
			thread.startVM(std::move(params));
		}
		return;
	}
	if (s_auto_disc_next == steady_clock::time_point{})
	{
		s_auto_disc_next = steady_clock::now() + seconds(3);
		return;
	}
	if (steady_clock::now() < s_auto_disc_next || !XboxAutoDiscEligible()) return;
	s_auto_disc_next = steady_clock::now() + seconds(2);
	s_auto_disc_generation = s_vm_generation.load(std::memory_order_acquire);
	const bool inspect = !s_auto_disc_consumed;
	try { s_auto_disc_probe = std::async(std::launch::async, [inspect]() { return XboxProbeDiscForAutoBoot(inspect); }); }
	catch (...) {} // a failed probe must not prevent the user from starting games manually
}

void EmuThread::idleEventLoop()
{''')
change('pcsx2-uwp/src/UWPHost.cpp', '\t\tprocessEventQueue();\n\t\tVMManager::IdlePollUpdate();', '''		processEventQueue();
		if (VMManager::GetState() == VMState::Shutdown && !m_shutdown_flag.load(std::memory_order_acquire))
			PollXboxAutoDisc(*this);
		VMManager::IdlePollUpdate();''')
change('pcsx2-uwp/src/UWPHost.cpp', 'void Host::OnVMStarted()\n{', '''void Host::OnVMStarted()
{
	if (CDVDsys_GetSourceType() == CDVD_SourceType::Disc)
		s_auto_disc_consumed = true; // also remember a disc started manually or by a frontend''')
print('V5.1 automatic PS2 disc launch applied')
PYTHON
git diff --check
git diff --stat
