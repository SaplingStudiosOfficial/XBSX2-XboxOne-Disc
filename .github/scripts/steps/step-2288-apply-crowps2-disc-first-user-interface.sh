python - <<'PYTHON'
from pathlib import Path
import re

def change(file, old, new):
    p = Path(file); data=p.read_bytes(); nl=b'\r\n' if b'\r\n' in data else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert data.count(a)==1, (file,old[:100],data.count(a))
    p.write_bytes(data.replace(a,b))

def read(p): return Path(p).read_text(encoding='utf-8')
def replace_between(p, start, end, replacement):
    text=read(p); assert text.count(start)==1, (p,start)
    i=text.index(start); j=text.index(end,i+len(start)); change(p,text[i:j],replacement)

ui='pcsx2/ImGui/FullscreenUI.cpp'
settings='pcsx2/ImGui/FullscreenUI_Settings.cpp'
internal='pcsx2/ImGui/FullscreenUI_Internal.h'
header='pcsx2/ImGui/FullscreenUI.h'
host='pcsx2-uwp/src/UWPHost.cpp'

# Reuse V6's exact preset implementation; remove OSD changes so the metric toggle remains independent.
s=read(settings)
a=s.index('\tconst auto apply_xbox_perf = [](SettingsInterface* bsi, int level) {')
b=s.index('\n\t};', a)+len('\n\t};')
body=s[a:b].split('\n',1)[1].rsplit('\n\t};',1)[0]
body='\n'.join(line[1:] if line.startswith('\t') else line for line in body.splitlines())
body='\n'.join(line for line in body.splitlines() if '"OsdShow' not in line)
# Keep guest CPU timing and full texture caching in all profiles. Renderer and MTVU
# are independent A/B settings, not reset by choosing a profile.
body='\n'.join(line for line in body.splitlines() if '"Renderer"' not in line and '"vuThread"' not in line and 'const bool fast' not in line)
for old,new in [
    ('max ? -2 : fast ? -1 : 0', '0'),
    ('fast ? TexturePreloadingLevel::Partial : TexturePreloadingLevel::Full', 'TexturePreloadingLevel::Full'),
    ('max ? AccBlendLevel::Minimum : AccBlendLevel::Basic', 'level >= 1 ? AccBlendLevel::Minimum : AccBlendLevel::Basic'),
    ('"hw_mipmap", !max', '"hw_mipmap", true'),
]:
    assert body.count(old)==1, old
    body=body.replace(old,new)
assert '"EECycleRate", 0' in body and '"EECycleSkip", 0' in body
# The old detailed Emulation page is not reachable, but keep its original implementation valid.
helper='''// CrowPS2 shares these actions between the home settings and the pause menu.
#if defined(WINRT_XBOX)
static constexpr const char* s_crow_profiles[] = {"Balanced", "Performance", "Maximum"};
static constexpr const char* s_crow_metrics[] = {"OsdShowSpeed", "OsdShowFPS", "OsdShowVPS", "OsdShowResolution",
	"OsdShowHardwareInfo", "OsdShowGSStats", "OsdShowCPU", "OsdShowGPU", "OsdShowGPUDebug", "OsdShowGPUStats", "OsdShowFrameTimes"};

static void CrowSetMetrics(SettingsInterface* bsi, bool enabled)
{
	for (const char* key : s_crow_metrics)
		bsi->SetBoolValue("EmuCore/GS", key, enabled);
	bsi->SetBoolValue("UI", "CrowMetrics", enabled);
}

static void CrowApplyPreset(SettingsInterface* bsi, int level)
{
'''+body+'''
	bsi->SetIntValue("UI", "CrowProfile", level);
}

void FullscreenUI::CrowInitializeSettings()
{
	// Only called while idle, before the first automatic disc boot.
	static bool initialized = false;
	if (initialized) return;
	initialized = true;
	auto lock = Host::GetSettingsLock();
	SettingsInterface* bsi = GetEditingSettingsInterface(false);
	if (bsi->GetIntValue("UI", "CrowProfile", -1) < 0)
	{
		CrowApplyPreset(bsi, 0);
		CrowSetMetrics(bsi, false);
		SetSettingsChanged(bsi);
	}
}

void FullscreenUI::DrawCrowProfileAndMetrics(SettingsInterface* bsi)
{
	// Caller holds Host::GetSettingsLock(). Dialog callbacks reacquire it on a later frame.
	const int raw = bsi->GetIntValue("UI", "CrowProfile", 0);
	const int profile = (raw >= 0 && raw <= 2) ? raw : 0;
	if (ImGuiFullscreen::ActiveButtonWithRightText("Performance Profile", s_crow_profiles[profile], false))
	{
		ImGuiFullscreen::ChoiceDialogOptions choices;
		for (int i = 0; i < 3; i++) choices.emplace_back(s_crow_profiles[i], i == profile);
		OpenChoiceDialog("Performance Profile", false, std::move(choices), [](s32 index, const std::string&, bool) {
			CloseChoiceDialog();
			if (index < 0 || index > 2) return;
			const auto apply = [index]() {
				auto lock = Host::GetSettingsLock();
				SettingsInterface* global = GetEditingSettingsInterface(false);
				CrowApplyPreset(global, index);
				SetSettingsChanged(global);
			};
			if (index == 2)
				OpenConfirmMessageDialog("Maximum Performance", "Maximum uses unsynchronized GPU readbacks and minimum blending. Visual effects may be incorrect. Apply anyway?",
					[apply](bool confirmed) { if (confirmed) apply(); });
			else
				apply();
		});
	}
	const bool metrics = bsi->GetBoolValue("UI", "CrowMetrics", false);
	if (ImGuiFullscreen::ActiveButtonWithRightText("Performance Metrics", metrics ? "On" : "Off", false))
	{
		CrowSetMetrics(bsi, !metrics);
		SetSettingsChanged(bsi);
	}
}
#endif

'''
change(settings,'void FullscreenUI::DrawInterfaceSettingsPage()\n{',helper+'void FullscreenUI::DrawInterfaceSettingsPage()\n{')
change(internal,'\tvoid DrawInterfaceSettingsPage();','''	void DrawInterfaceSettingsPage();
#if defined(WINRT_XBOX)
	void CrowInitializeSettings();
	void DrawCrowProfileAndMetrics(SettingsInterface* bsi);
#endif''')
# Restrict visible settings tabs, leaving underlying functionality intact.
replace_between(settings,'\t\tstatic constexpr const char* global_icons[] = {','\t\tstatic constexpr const char* per_game_icons[] = {','''		static constexpr const char* global_icons[] = {
			ICON_FA_TV,
			ICON_PF_MICROCHIP,
			ICON_PF_GAMEPAD_ALT,
			ICON_PF_MEMORY_CARD,
		};
''')
replace_between(settings,'\t\tstatic constexpr SettingsPage global_pages[] = {','\t\tstatic constexpr SettingsPage per_game_pages[] = {','''		static constexpr SettingsPage global_pages[] = {
			SettingsPage::Interface,
			SettingsPage::BIOS,
			SettingsPage::Controller,
			SettingsPage::MemoryCard,
		};
''')
change(settings,'FSUI_NSTR("Interface Settings"),','FSUI_NSTR("CrowPS2 Settings"),')
# Basic page; BIOS, memory cards and controller pages retain existing tested code.
replace_between(settings,'void FullscreenUI::DrawInterfaceSettingsPage()\n{','void FullscreenUI::DrawBIOSSettingsPage()','''void FullscreenUI::DrawInterfaceSettingsPage()
{
	SettingsInterface* bsi = GetEditingSettingsInterface(false);
	BeginMenuButtons();
#if defined(WINRT_XBOX)
	MenuHeading("Play");
	DrawCrowProfileAndMetrics(bsi);
	if (MenuButton("Open Game File", "Optional: play a PS2 disc image from USB or storage.", !VMManager::HasValidVM()))
		DoStartFile();
	MenuHeading("Display and Sound");
	DrawStringListSetting(bsi, "Aspect Ratio", "Choose the screen shape.", "EmuCore/GS", "AspectRatio", "Auto 4:3/3:2",
		Pcsx2Config::GSOptions::AspectRatioNames, Pcsx2Config::GSOptions::AspectRatioNames, 0, false);
	DrawIntRangeSetting(bsi, "Volume", "Game audio volume.", "SPU2/Output", "StandardVolume", 100, 0, 100, "%d%%");
	MenuHeading("Saves");
	DrawFolderSetting(bsi, "Save States Directory", "Folders", "Savestates", EmuFolders::Savestates);
	MenuHeading("Performance Testing (optional)");
	static constexpr const char* renderer_labels[] = {"Direct3D 11", "Direct3D 12"};
	static constexpr const char* renderer_values[] = {"3", "15"};
	DrawStringListSetting(bsi, "Graphics API", "Compare DX11 and DX12; restart the game for a clean test.", "EmuCore/GS", "Renderer", "3",
		renderer_labels, renderer_values, std::size(renderer_labels), false);
	DrawToggleSetting(bsi, "Multithreaded VU1", "Normally on. Compare off if the game is slower or unstable.", "EmuCore/Speedhacks", "vuThread", true);
	MenuHeading("CPU Scheduling (optional)");
	DrawToggleSetting(bsi, "Thread Pinning", "Leave off unless testing improves performance.", "EmuCore", "EnableThreadPinning", false);
	static constexpr const char* layouts[] = {"Ordered physical cores", "Shared L2", "Split GS / EE+VU"};
	DrawIntListSetting(bsi, "CPU Layout", "Only used with thread pinning enabled.", "EmuCore", "XboxOneAffinityLayout", 0,
		layouts, std::size(layouts), false, 0, bsi->GetBoolValue("EmuCore", "EnableThreadPinning", false));
#endif
	EndMenuButtons();
}

''')
# Clear any stale per-game editing state when entering settings from home (existing SwitchToSettings does that).
# Avoid entering the library from configuration, regardless of old ini values.
change(ui,'return Host::GetBaseBoolSettingValue("UI", "FullscreenUIDefaultToGameList", false);','return false; // CrowPS2 always starts at the disc screen.')
# Disc retry is queued via the CPU idle loop to avoid overlapping the asynchronous optical probe.
change(header,'\tbool IsDiscAutoBootMenu(); // atomic snapshot, safe on CPU thread','''	bool IsDiscAutoBootMenu(); // atomic snapshot, safe on CPU thread
	bool IsCrowDiscRetryRequested();
	bool ConsumeCrowDiscRetry();''')
change(ui,'static std::atomic_bool s_disc_autoboot_menu{false};','''static std::atomic_bool s_disc_autoboot_menu{false};
static std::atomic_bool s_crow_disc_retry{false};
bool FullscreenUI::IsCrowDiscRetryRequested()
{
	return s_crow_disc_retry.load(std::memory_order_acquire);
}
bool FullscreenUI::ConsumeCrowDiscRetry()
{
	return s_crow_disc_retry.exchange(false, std::memory_order_acq_rel);
}''')
change(ui,'\ts_disc_autoboot_menu.store(false, std::memory_order_release);\n#endif','\ts_disc_autoboot_menu.store(false, std::memory_order_release);\n\ts_crow_disc_retry.store(false, std::memory_order_release);\n#endif')
# Only the new home is an auto-boot surface; block dialogs.
change(ui,'''(s_current_main_window == MainWindowType::Landing || s_current_main_window == MainWindowType::StartGame ||
		 s_current_main_window == MainWindowType::GameList) && !AreAnyDialogsOpen()''','''s_current_main_window == MainWindowType::Landing && !AreAnyDialogsOpen()''')
change(host,'FullscreenUI::IsDiscAutoBootMenu() && Host::GetBaseBoolSettingValue("UI", "XboxDiscAutoBoot", true);','FullscreenUI::IsDiscAutoBootMenu(); // CrowPS2 is disc-first; auto-boot is always enabled.')
change(host,'''using namespace std::chrono;
	if (s_auto_disc_probe.valid())''','''using namespace std::chrono;
	// Explicit A-button retry: wait for the existing probe to finish, then use the normal physical disc boot path.
	if (FullscreenUI::IsCrowDiscRetryRequested() && XboxAutoDiscEligible())
	{
		if (s_auto_disc_probe.valid())
		{
			if (s_auto_disc_probe.wait_for(milliseconds(0)) != std::future_status::ready) return;
			try { (void)s_auto_disc_probe.get(); } catch (...) {}
		}
		if (!XboxAutoDiscEligible() || !FullscreenUI::ConsumeCrowDiscRetry()) return;
		s_auto_disc_consumed = true;
		VMBootParameters params;
		params.filename = "disc:";
		params.source_type = CDVD_SourceType::Disc;
		thread.startVM(std::move(params));
		return;
	}
	if (s_auto_disc_probe.valid())''')
# Main screen: no library, logo header, clock, or menu tiles. Draw a simple vector disc.
replace_between(ui,'void FullscreenUI::DrawLandingWindow()\n{','void FullscreenUI::DrawStartGameWindow()','''void FullscreenUI::DrawLandingWindow()
{
#if defined(WINRT_XBOX)
	CrowInitializeSettings();
	const ImVec2 display = ImGui::GetIO().DisplaySize;
	const float height = display.y - LayoutScale(LAYOUT_FOOTER_HEIGHT);
	if (BeginFullscreenWindow(ImVec2(0, 0), ImVec2(display.x, height), "crow_home", ImVec4(0.035f, 0.043f, 0.055f, 1.0f)))
	{
		ResetFocusHere();
		ImDrawList* dl = ImGui::GetWindowDrawList();
		const ImVec2 center(display.x * 0.5f, height * 0.42f);
		const float radius = LayoutScale(65.0f);
		const ImU32 disc = IM_COL32(222, 226, 232, 255);
		dl->AddCircle(center, radius, disc, 96, LayoutScale(3.0f));
		dl->AddCircle(center, radius * 0.31f, disc, 48, LayoutScale(2.0f));
		dl->AddCircleFilled(center, radius * 0.12f, disc, 32);
		dl->AddCircle(center, radius * 0.78f, IM_COL32(85, 96, 111, 255), 64, LayoutScale(1.0f));
		const char* text = "Insert PS2 Game";
		const float font_size = g_large_font.second * 1.25f;
		const ImVec2 ts = g_large_font.first->CalcTextSizeA(font_size, FLT_MAX, 0.0f, text);
		dl->AddText(g_large_font.first, font_size, ImVec2((display.x - ts.x) * 0.5f, center.y + radius + LayoutScale(32.0f)), disc, text);
		if (!AreAnyDialogsOpen() && !ImGuiFullscreen::IsMessageBoxDialogOpen() && !ImGuiFullscreen::IsInputDialogOpen())
		{
			if (WantsToCloseMenu())
			{
				s_crow_disc_retry.store(false, std::memory_order_release);
				s_disc_autoboot_menu.store(false, std::memory_order_release);
				s_current_main_window = MainWindowType::Exit;
				DoRequestExit();
			}
			else if (ImGui::IsKeyPressed(ImGuiKey_GamepadBack, false) || ImGui::IsKeyPressed(ImGuiKey_F1, false))
			{
				s_crow_disc_retry.store(false, std::memory_order_release);
				s_disc_autoboot_menu.store(false, std::memory_order_release);
				SwitchToSettings();
				QueueResetFocus(FocusResetType::WindowChanged);
			}
			else if (ImGui::IsKeyPressed(ImGuiKey_GamepadFaceDown, false) || ImGui::IsKeyPressed(ImGuiKey_Enter, false))
			{
				s_crow_disc_retry.store(true, std::memory_order_release);
			}
		}
	}
	EndFullscreenWindow();
	const auto glyphs = GetGamepadGlyphs();
	SetFullscreenFooterText(std::array{
		std::make_pair(glyphs.south, FSUI_VSTR("Start Disc")),
		std::make_pair(glyphs.select, FSUI_VSTR("Settings")),
		std::make_pair(glyphs.east, FSUI_VSTR("Exit")),
	});
#endif
}

''')
# Exit window should never reveal the old tiles while the quit request is pending.
replace_between(ui,'void FullscreenUI::DrawExitWindow()\n{','static void DrawShadowedText(','''void FullscreenUI::DrawExitWindow()
{
	// Keep a clean dark screen during the host's asynchronous exit request.
	const ImVec2 display = ImGui::GetIO().DisplaySize;
	BeginFullscreenWindow(ImVec2(0, 0), display, "crow_exit", ImVec4(0.035f, 0.043f, 0.055f, 1.0f));
	EndFullscreenWindow();
}

''')
# Replace the visible pause UI with exactly six actionable rows. Preserve original state selectors and guarded shutdown.
replace_between(ui,'void FullscreenUI::DrawPauseMenu(MainWindowType type)\n{','void FullscreenUI::InitializePlaceholderSaveStateListEntry(','''void FullscreenUI::DrawPauseMenu(MainWindowType type)
{
	(void)type;
#if defined(WINRT_XBOX)
	const ImVec2 display = ImGui::GetIO().DisplaySize;
	ImGui::GetBackgroundDrawList()->AddRectFilled(ImVec2(0, 0), display, IM_COL32(0, 0, 0, 145));
	const ImVec2 size = LayoutScale(580.0f, 440.0f);
	const ImVec2 pos((display.x - size.x) * 0.5f, (display.y - size.y) * 0.5f);
	if (BeginFullscreenWindow(pos, size, "crow_pause", ImVec4(0.045f, 0.055f, 0.07f, 0.98f), LayoutScale(12.0f), ImVec2(12.0f, 12.0f)))
	{
		const bool focused = ResetFocusHere();
		BeginMenuButtons(6, 0.5f, LAYOUT_MENU_BUTTON_X_PADDING, LAYOUT_MENU_BUTTON_Y_PADDING, LAYOUT_MENU_BUTTON_HEIGHT_NO_SUMMARY);
		const bool can_save = s_current_disc_crc != 0;
		const bool can_load = can_save && !Achievements::IsHardcoreModeActive();
		if (focused) ImGui::SetFocusID(ImGui::GetID("Resume Game"), ImGui::GetCurrentWindow());
		const bool no_dialog = !AreAnyDialogsOpen() && !ImGuiFullscreen::IsMessageBoxDialogOpen() && !ImGuiFullscreen::IsInputDialogOpen();
		if (ActiveButton("Resume Game", false) || (no_dialog && WantsToCloseMenu()))
			ClosePauseMenu();
		if (ActiveButton("Save State", false, can_save))
		{
			if (OpenSaveStateSelector(false)) s_current_main_window = MainWindowType::None;
		}
		if (ActiveButton("Load State", false, can_load))
		{
			if (OpenSaveStateSelector(true)) s_current_main_window = MainWindowType::None;
		}
		{
			auto lock = Host::GetSettingsLock();
			DrawCrowProfileAndMetrics(GetEditingSettingsInterface(false));
		}
		if (ActiveButton("Exit Game", false))
			OpenConfirmMessageDialog("Exit Game?", "Return to the disc screen? Save your progress first.", [](bool confirmed) {
				if (confirmed) RequestShutdown(false);
			});
		EndMenuButtons();
	}
	EndFullscreenWindow();
	const auto glyphs = GetGamepadGlyphs();
	SetFullscreenFooterText(std::array{
		std::make_pair(glyphs.dpad_ud, FSUI_VSTR("Navigate")),
		std::make_pair(glyphs.south, FSUI_VSTR("Select")),
		std::make_pair(glyphs.east, FSUI_VSTR("Resume")),
	});
#endif
}

''')
# Replace only user-visible branding, preserve existing third-party attribution and license files.
change('pcsx2-uwp/Package.appxmanifest','Description="XBSX2 (PlayStation 2 emulator by SternXD, based on PCSX2) built for Game Vault: plays from any USB drive and from the console\'s disc drive"','Description="CrowPS2: disc-first Xbox interface based on XBSX2, Game Vault and PCSX2"')
# Metrics default off before first menu initialization; profile switches no longer override them.
for key in ('OsdShowSpeed','OsdShowFPS','OsdShowCPU'):
    change(host,f's_base_settings_interface->SetBoolValue("EmuCore/GS", "{key}", true);',f's_base_settings_interface->SetBoolValue("EmuCore/GS", "{key}", false);')
# App tile name stays CrowPS2, while the boot/splash branding uses a circular raven logo with a PSX2 wordmark.
change('pcsx2-uwp/Package.appxmanifest', 'ShortName="XBSX2"', 'ShortName="CrowPS2"')
change('pcsx2-uwp/Package.appxmanifest', 'Version="2.0.9.23"', 'Version="1.0.13.6"')
import base64, io
from PIL import Image, ImageDraw, ImageOps, ImageFont, ImageFilter

SOURCE_B85 = Path("crow_brand.b85").read_text(encoding="ascii").replace("\n", "").replace(":", "$")
assert __import__("hashlib").sha256(base64.b85decode(SOURCE_B85)).hexdigest() == "71d38dfcaf4aa7b7fdd48d852e80f229148824003839c63206bbe6b05c4954b1"
Path("crow_brand.b85").unlink()

def load_font(pixel_height):
    candidates = [
        'C:/Windows/Fonts/arialbd.ttf',
        'C:/Windows/Fonts/segoeuib.ttf',
        '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
    ]
    for path in candidates:
        try:
            return ImageFont.truetype(path, size=max(12, int(pixel_height)))
        except Exception:
            pass
    return ImageFont.load_default()

source = Image.open(io.BytesIO(base64.b85decode(SOURCE_B85))).convert('RGBA')

def circular_logo(canvas_size, transparent_bg=False):
    w, h = canvas_size
    bg = (9, 11, 14, 0 if transparent_bg else 255)
    img = Image.new('RGBA', (w, h), bg)
    draw = ImageDraw.Draw(img)
    diameter = int(min(w, h) * 0.78)
    cx, cy = w // 2, h // 2
    shadow = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    sdraw = ImageDraw.Draw(shadow)
    offset = max(2, min(w, h) // 40)
    box = (cx - diameter // 2, cy - diameter // 2, cx + diameter // 2, cy + diameter // 2)
    sdraw.ellipse((box[0] + offset, box[1] + offset, box[2] + offset, box[3] + offset), fill=(0, 0, 0, 100))
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=max(1, min(w, h) // 60)))
    img.alpha_composite(shadow)
    ring_w = max(2, min(w, h) // 48)
    draw.ellipse(box, fill=(17, 20, 26, 255), outline=(236, 240, 244, 255), width=ring_w)
    inner = max(4, diameter // 16)
    logo_size = max(16, diameter - inner * 2)
    logo = ImageOps.fit(source, (logo_size, logo_size), method=Image.LANCZOS, centering=(0.5, 0.5))
    mask = Image.new('L', (logo_size, logo_size), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, logo_size - 1, logo_size - 1), fill=255)
    logo.putalpha(mask)
    img.alpha_composite(logo, (cx - logo_size // 2, cy - logo_size // 2))
    return img

def wordmark_asset(canvas_size):
    w, h = canvas_size
    img = Image.new('RGBA', (w, h), (9, 11, 14, 255))
    icon_size = int(h * 0.78)
    icon = circular_logo((icon_size, icon_size), transparent_bg=True)
    pad_x = int(w * 0.08)
    icon_y = (h - icon_size) // 2
    img.alpha_composite(icon, (pad_x, icon_y))
    draw = ImageDraw.Draw(img)
    text = 'PSX2'
    font = load_font(icon_size * 0.50)
    bbox = draw.textbbox((0, 0), text, font=font)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    tx = min(w - tw - pad_x, pad_x + icon_size + int(h * 0.14))
    ty = (h - th) // 2 - bbox[1]
    shadow_off = max(1, h // 80)
    draw.text((tx + shadow_off, ty + shadow_off), text, font=font, fill=(0, 0, 0, 150))
    draw.text((tx, ty), text, font=font, fill=(236, 240, 244, 255))
    return img

for path in Path('pcsx2-uwp/Assets').glob('*.png'):
    if 'backup' in path.name:
        continue
    with Image.open(path) as ref:
        size = ref.size
    transparent = ('unplated' in path.name or 'LockScreen' in path.name)
    if path.name.startswith('Wide310x150') or path.name.startswith('SplashScreen'):
        out = wordmark_asset(size)
    else:
        out = circular_logo(size, transparent_bg=transparent)
    out.save(path)
print('CrowPS2 UX patch applied')
PYTHON
git diff --check
git diff --stat
