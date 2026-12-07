python - <<'PYTHON'
from pathlib import Path

def add(file, old, new):
    p=Path(file)
    data=p.read_bytes()
    eol=b'\r\n' if b'\r\n' in data else b'\n'
    a=old.encode().replace(b'\n',eol)
    b=new.encode().replace(b'\n',eol)
    assert data.count(a)==1,(file,old,data.count(a))
    p.write_bytes(data.replace(a,b))

device='pcsx2/GS/Renderers/DX11/GSDevice11'
gs='pcsx2/GS/GS.cpp'
vm='pcsx2/VMManager.cpp'
add(device+'.h','void SetupPS(const PSSelector& sel, const GSHWDrawConfig::PSConstantBuffer* cb, PSSamplerSelector ssel);',
'''void SetupPS(const PSSelector& sel, const GSHWDrawConfig::PSConstantBuffer* cb, PSSamplerSelector ssel
#ifdef WINRT_XBOX
		, bool warmup = false
#endif
	);
#ifdef WINRT_XBOX
	std::unordered_set<PSSelector, GSHWDrawConfig::PSSelectorHash> m_game_shaders;
	std::string m_game_shader_path;
	bool m_game_shaders_dirty = false;
#endif''')
add(device+'.h','#pragma once','#pragma once\n\n#ifdef WINRT_XBOX\n#include <unordered_set>\n#endif')
add(device+'.h','\n\tRenderAPI GetRenderAPI() const override;',
'''\n#ifdef WINRT_XBOX
	bool BeginGameShaderWarmup(u32 crc);
	void WarmGameShaders();
	void SaveGameShaderHistory();
#endif
	RenderAPI GetRenderAPI() const override;''')
add(device+'.cpp','#include "common/Error.h"','#include "common/Error.h"\n#include "common/FileSystem.h"')
add(device+'.cpp','void GSDevice11::Destroy()\n{','''void GSDevice11::Destroy()
{
#ifdef WINRT_XBOX
	SaveGameShaderHistory();
#endif''')
add(device+'.cpp','void GSDevice11::SetupPS(const PSSelector& sel, const GSHWDrawConfig::PSConstantBuffer* cb, PSSamplerSelector ssel)\n{',
'''#ifdef WINRT_XBOX
static constexpr size_t MAX_GAME_SHADER_KEYS = 256;

bool GSDevice11::BeginGameShaderWarmup(u32 crc)
{
	SaveGameShaderHistory();
	m_game_shaders.clear();
	m_game_shader_path.clear();
	m_game_shaders_dirty = false;
	if (!crc || GSConfig.DisableShaderCache)
		return false;

	m_game_shader_path = Path::Combine(EmuFolders::Cache, fmt::format("crow-dx11-ps-v1-{:08X}.bin", crc));
	const s64 size = FileSystem::GetPathFileSize(m_game_shader_path.c_str());
	if (size <= 0 || size > static_cast<s64>(MAX_GAME_SHADER_KEYS * sizeof(PSSelector)) ||
		size % sizeof(PSSelector) != 0)
		return false;

	const auto data = FileSystem::ReadBinaryFile(m_game_shader_path.c_str());
	if (!data || data->size() != static_cast<size_t>(size))
		return false;

	for (size_t offset = 0; offset < data->size(); offset += sizeof(PSSelector))
	{
		PSSelector selector;
		std::memcpy(&selector, data->data() + offset, sizeof(selector));
		m_game_shaders.insert(selector);
	}
	return std::any_of(m_game_shaders.begin(), m_game_shaders.end(),
		[this](const PSSelector& selector) { return !m_ps.contains(selector); });
}

void GSDevice11::WarmGameShaders()
{
	for (const PSSelector& selector : m_game_shaders)
		SetupPS(selector, nullptr, {}, true);
}

void GSDevice11::SaveGameShaderHistory()
{
	if (!m_game_shaders_dirty || m_game_shader_path.empty())
		return;

	const std::vector<PSSelector> selectors(m_game_shaders.begin(), m_game_shaders.end());
	const std::string temporary = m_game_shader_path + ".tmp";
	if (FileSystem::WriteBinaryFile(temporary.c_str(), selectors.data(), selectors.size() * sizeof(PSSelector)) &&
		FileSystem::RenamePath(temporary.c_str(), m_game_shader_path.c_str()))
		m_game_shaders_dirty = false;
}
#endif

void GSDevice11::SetupPS(const PSSelector& sel, const GSHWDrawConfig::PSConstantBuffer* cb, PSSamplerSelector ssel
#ifdef WINRT_XBOX
	, bool warmup
#endif
)
{''')
add(device+'.cpp','\t\ti = m_ps.try_emplace(sel, std::move(ps)).first;\n\t}\n\n\tif (cb',
'''		i = m_ps.try_emplace(sel, std::move(ps)).first;
	}

#ifdef WINRT_XBOX
	if (warmup)
	{
		// Leave a failed warmup eligible for the normal draw-time path.
		if (!i->second)
			m_ps.erase(i);
		return;
	}
	if (i->second && !m_game_shader_path.empty() && m_game_shaders.size() < MAX_GAME_SHADER_KEYS)
		m_game_shaders_dirty |= m_game_shaders.insert(sel).second;
#endif

	if (cb''')
add(gs,'#include "ImGui/ImGuiManager.h"','#include "ImGui/ImGuiManager.h"\n#if defined(WINRT_XBOX)\n#include "ImGui/ImGuiFullscreen.h"\n#endif')
add(gs,'void GSGameChanged()','''#if defined(WINRT_XBOX)
void GSWarmGameShaders(u32 crc, const std::string& title)
{
	if (!g_gs_device || g_gs_device->GetRenderAPI() != RenderAPI::D3D11 ||
		!static_cast<GSDevice11*>(g_gs_device.get())->BeginGameShaderWarmup(crc))
		return;

	constexpr const char* dialog = "crow_shader_warmup";
	ImGuiFullscreen::OpenProgressDialog(dialog, fmt::format("Precompiling shaders for {}", title), 0, 0, 0);
	GSPresentCurrentFrame();
	if (g_gs_device && g_gs_device->GetRenderAPI() == RenderAPI::D3D11)
		static_cast<GSDevice11*>(g_gs_device.get())->WarmGameShaders();
	ImGuiFullscreen::CloseProgressDialog(dialog);
}

void GSSaveGameShaderHistory()
{
	if (g_gs_device && g_gs_device->GetRenderAPI() == RenderAPI::D3D11)
		static_cast<GSDevice11*>(g_gs_device.get())->SaveGameShaderHistory();
}
#endif

void GSGameChanged()''')
add('pcsx2/GS/GS.h','void GSPresentCurrentFrame();','''void GSPresentCurrentFrame();
#if defined(WINRT_XBOX)
void GSWarmGameShaders(u32 crc, const std::string& title);
void GSSaveGameShaderHistory();
#endif''')
add(vm,'#include "GS.h"','#include "GS.h"\n#if defined(WINRT_XBOX)\n#include "GS/GS.h"\n#endif')
add(vm,'\tConsole.WriteLn("Opening SPU2...");','''#if defined(WINRT_XBOX)
	MTGS::RunOnGSThread([crc = GetDiscCRC(), title = GetTitle(false)]() {
		GSWarmGameShaders(crc, title);
	});
	MTGS::WaitGS(false, false, false);
#endif

	Console.WriteLn("Opening SPU2...");''')
add(vm,'\t// If the fullscreen UI is running, do a hardware reset on the GS','''#if defined(WINRT_XBOX)
	MTGS::RunOnGSThread(GSSaveGameShaderHistory);
	MTGS::WaitGS(false, false, false);
#endif

	// If the fullscreen UI is running, do a hardware reset on the GS''')
PYTHON
