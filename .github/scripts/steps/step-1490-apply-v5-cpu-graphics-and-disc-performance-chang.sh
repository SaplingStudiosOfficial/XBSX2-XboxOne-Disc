python - <<'PYTHON'
from pathlib import Path
import os

# Exact, fail-closed edits against the pinned source. Preserve source line endings and BOM.
def change(file, old, new):
    p = Path(file)
    data = p.read_bytes()
    newline = b'\r\n' if b'\r\n' in data else b'\n'
    a = old.encode('utf-8').replace(b'\n', newline)
    b = new.encode('utf-8').replace(b'\n', newline)
    if data.count(a) != 1:
        raise RuntimeError(f'{file}: expected one match, found {data.count(a)}: {old[:100]!r}')
    p.write_bytes(data.replace(a,b))

# Preserve a generic control build, and let the Jaguar build use only Family 16h features.
tune = os.environ.get('CPU_TUNING', 'AMD64')
assert tune in ('AMD64', 'blend')
change('common/vsprops/CodeGen_Release.props',
    '      <FavorSizeOrSpeed>Speed</FavorSizeOrSpeed>',
    '      <FavorSizeOrSpeed>Speed</FavorSizeOrSpeed>\n'
    f'      <AdditionalOptions Condition="\'$(Platform)\'==\'x64\' And !$(Configuration.Contains(Clang))">/favor:{tune} %(AdditionalOptions)</AdditionalOptions>')

# Do not submit GPU timestamp queries unless the GPU usage overlay requests them.
# FPS, emulation speed, CPU counters and optional pipeline statistics remain independent.
change('pcsx2/GS/GS.cpp',
    'if (!g_gs_device->SetGPUTimingEnabled(true))\n\t\tGSConfig.OsdShowGPU = false;',
    'if (GSConfig.OsdShowGPU && !g_gs_device->SetGPUTimingEnabled(true))\n\t\tGSConfig.OsdShowGPU = false;')
change('pcsx2/GS/GS.cpp',
    'if (GSConfig.OsdShowGPU && !old_config.OsdShowGPU)\n\t{\n\t\tif (!g_gs_device->SetGPUTimingEnabled(true))',
    'if (GSConfig.OsdShowGPU != old_config.OsdShowGPU)\n\t{\n\t\tif (!g_gs_device->SetGPUTimingEnabled(GSConfig.OsdShowGPU))')
# DX11: end the outstanding end timestamp and disjoint query when turning profiling off.
# The start timestamp [1] has already been issued by KickTimestampQuery().
change('pcsx2/GS/Renderers/DX11/GSDevice11.cpp',
    'if (m_timestamp_query_started)\n\t\tm_ctx->End(m_timestamp_queries[m_write_timestamp_query][1].get());',
    'if (m_timestamp_query_started)\n\t{\n\t\tm_ctx->End(m_timestamp_queries[m_write_timestamp_query][2].get());\n\t\tm_ctx->End(m_timestamp_queries[m_write_timestamp_query][0].get());\n\t}')
change('pcsx2/GS/Renderers/DX11/GSDevice11.cpp',
    'm_gpu_timing_enabled = enabled;\n\tif (m_gpu_timing_enabled)\n\t{\n\t\treturn CreateTimestampQueries();\n\t}',
    'm_gpu_timing_enabled = enabled;\n\tif (m_gpu_timing_enabled)\n\t{\n\t\tm_gpu_timing_enabled = CreateTimestampQueries();\n\t\treturn m_gpu_timing_enabled;\n\t}')

# V4's cache stores aligned blocks. Index by block number rather than repeatedly
# folding bits of an aligned LSN; every sequential run of CacheSize blocks maps uniquely.
# A full LSN tag is still checked for each hit, so a collision cannot return another block.
change('pcsx2/CDVD/CDVDdiscThread.cpp',
    '''u32 t = 0;

	int i = 32;
	u32 m = CacheSize - 1;

	while (i >= 0)
	{
		t ^= lsn & m;
		lsn >>= CACHE_SIZE;
		i -= CACHE_SIZE;
	}

	return t & m;''',
    'return (lsn / sectors_per_read) & (CacheSize - 1);')
# Skip duplicate consecutive queued requests. Do not discard distinct requests or change emulated timing.
change('pcsx2/CDVD/CDVDdiscThread.cpp',
    '\t\ts_request_queue.push(sector);',
    '\t\tif (!s_request_queue.empty() && s_request_queue.back() == sector)\n\t\t\treturn;\n\t\ts_request_queue.push(sector);')
# V4 copies 2352 bytes on DVD hits; only 2048 are consumed by ordinary DVD reads.
# Keep V4 copy length for uncommon raw DVD modes, preserving existing behavior.
change('pcsx2/CDVD/CDVDdiscThread.cpp',
    'static bool cdvdCacheFetch(u32 lsn, u8* data, u32 offset)',
    'static bool cdvdCacheFetch(u32 lsn, u8* data, u32 offset, u32 bytes)')
change('pcsx2/CDVD/CDVDdiscThread.cpp',
    'memcpy(data + offset, Cache[entry].data + offset, 2352);',
    'memcpy(data + offset, Cache[entry].data + offset, bytes);')
change('pcsx2/CDVD/CDVDdiscThread.cpp',
    'if (!cdvdCacheFetch(sector_block, buffer, cache_offset))',
    'if (!cdvdCacheFetch(sector_block, buffer, cache_offset,\n\t\t(src->GetMediaType() >= 0 && mode == CDVD_MODE_2048) ? 2048 : 2352))')
change('pcsx2/CDVD/CDVDdiscThread.cpp',
    'if (!cdvdCacheFetch(sector_block, data, cache_offset))',
    'if (!cdvdCacheFetch(sector_block, data, cache_offset, src->GetMediaType() >= 0 ? 2048 : 2352))')

# New install only: no VSync forced on, native resolution, hardware renderer and
# CPU/FPS/speed indicators for measurement. Preserve automatic MTVU decision and game database.
change('pcsx2-uwp/src/UWPHost.cpp',
    's_base_settings_interface->SetIntValue("EmuCore/GS", "VsyncEnable", 1);',
    '''s_base_settings_interface->SetBoolValue("EmuCore/GS", "VsyncEnable", false);
		s_base_settings_interface->SetIntValue("EmuCore/GS", "Renderer", static_cast<int>(GSRendererType::DX11));
		s_base_settings_interface->SetFloatValue("EmuCore/GS", "upscale_multiplier", 1.0f);
		s_base_settings_interface->SetBoolValue("EmuCore/GS", "OsdShowSpeed", true);
		s_base_settings_interface->SetBoolValue("EmuCore/GS", "OsdShowFPS", true);
		s_base_settings_interface->SetBoolValue("EmuCore/GS", "OsdShowCPU", true);''')
# Do not rewrite any existing setting automatically. The user explicitly chooses a preset.
# All presets preserve game database fixes, original guest refresh rate, and normal speed.
# The two aggressive presets are only offered in per-game settings.
change('pcsx2/ImGui/FullscreenUI_Settings.cpp',
    'MenuHeading(FSUI_CSTR("Speed Control"));\n\n\tDrawFloatListSetting(bsi, FSUI_ICONSTR(ICON_FA_PLAY, "Normal Speed")',
    '''#if defined(WINRT_XBOX)
	MenuHeading("Xbox One V5 Performance Presets");
	const bool per_game = IsEditingGameSettings(bsi);
	const auto apply_xbox_perf = [bsi](int level) {
		const bool fast = level >= 1;
		const bool max = level >= 2;
		const char* gs = "EmuCore/GS";
		const char* hacks = "EmuCore/Speedhacks";
		const char* rec = "EmuCore/CPU/Recompiler";
		bsi->SetFloatValue("Framerate", "NominalScalar", 1.0f);
		bsi->SetIntValue(gs, "Renderer", static_cast<int>(GSRendererType::DX11));
		bsi->SetFloatValue(gs, "upscale_multiplier", 1.0f);
		bsi->SetBoolValue(gs, "VsyncEnable", false);
		bsi->SetBoolValue(gs, "SyncToHostRefreshRate", false);
		bsi->SetBoolValue(gs, "UseVSyncForTiming", false);
		bsi->SetIntValue(gs, "VsyncQueueSize", 2);
		bsi->SetIntValue(gs, "accurate_blending_unit", static_cast<int>(max ? AccBlendLevel::Minimum : AccBlendLevel::Basic));
		bsi->SetIntValue(gs, "texture_preloading", static_cast<int>(fast ? TexturePreloadingLevel::Partial : TexturePreloadingLevel::Full));
		bsi->SetIntValue(gs, "HWDownloadMode", static_cast<int>(max ? GSHardwareDownloadMode::Unsynchronized : GSHardwareDownloadMode::Enabled));
		bsi->SetBoolValue(gs, "hw_mipmap", !max);
		bsi->SetIntValue(gs, "MaxAnisotropy", 0);
		bsi->SetBoolValue(gs, "fxaa", false);
		bsi->SetBoolValue(gs, "ShadeBoost", false);
		bsi->SetIntValue(gs, "CASMode", static_cast<int>(GSCASMode::Disabled));
		bsi->SetIntValue(gs, "TVShader", 0);
		bsi->SetBoolValue(gs, "DisableShaderCache", false);
		bsi->SetBoolValue(gs, "DisableVertexShaderExpand", false);
		bsi->SetBoolValue(gs, "DisableFramebufferFetch", false);
		bsi->SetBoolValue(gs, "HWSpinCPUForReadbacks", false);
		bsi->SetBoolValue(gs, "HWSpinGPUForReadbacks", false);
		bsi->SetBoolValue(gs, "UseBlitSwapChain", false);
		bsi->SetBoolValue(gs, "SkipDuplicateFrames", true);
		bsi->SetBoolValue(gs, "LoadTextureReplacements", false);
		bsi->SetBoolValue(gs, "DumpReplaceableTextures", false);
		bsi->SetBoolValue(gs, "OsdShowGPU", false);
		bsi->SetBoolValue(gs, "OsdShowGPUStats", false);
		bsi->SetBoolValue(gs, "OsdShowSpeed", true);
		bsi->SetBoolValue(gs, "OsdShowFPS", true);
		bsi->SetBoolValue(gs, "OsdShowCPU", true);
		bsi->SetIntValue(hacks, "EECycleRate", max ? -2 : fast ? -1 : 0);
		// Cycle skipping can reduce actual game FPS. Leave it an explicit per-game experiment.
		bsi->SetIntValue(hacks, "EECycleSkip", 0);
		bsi->SetBoolValue(hacks, "vuThread", true);
		bsi->SetBoolValue(hacks, "vu1Instant", true);
		bsi->SetBoolValue(hacks, "WaitLoop", true);
		bsi->SetBoolValue(hacks, "IntcStat", true);
		bsi->SetBoolValue(hacks, "vuFlagHack", true);
		bsi->SetBoolValue(hacks, "fastCDVD", false);
		for (const char* key : {"EnableEE", "EnableIOP", "EnableVU0", "EnableVU1", "EnableFastmem"})
			bsi->SetBoolValue(rec, key, true);
		bsi->SetBoolValue("EmuCore", "EnableGameFixes", true);
		bsi->SetBoolValue("EmuCore", "EnableWideScreenPatches", false);
		bsi->SetBoolValue("EmuCore", "CdvdPrecache", false);
		// Affinity is hardware/OS dependent; retain the user's existing pinning preference.
	};
	if (MenuButton(FSUI_ICONSTR(ICON_FA_GAUGE_HIGH, "V5 Balanced"),
			"Native resolution, recompilers, normal guest CPU timing and accurate readbacks."))
	{
		apply_xbox_perf(0);
		SetSettingsChanged(bsi);
	}
	if (MenuButton(FSUI_ICONSTR(ICON_FA_GAUGE_HIGH, "V5 Performance"),
			"Per-game only: 75% EE clock, lighter texture preloading. May affect game timing.", per_game))
	{
		apply_xbox_perf(1);
		SetSettingsChanged(bsi);
	}
	if (MenuButton(FSUI_ICONSTR(ICON_FA_GAUGE_HIGH, "V5 Maximum (Experimental)"),
			"Per-game only: 60% EE clock, minimal blending, no mipmapping, unsynchronized readbacks. May break graphics or gameplay.", per_game))
	{
		apply_xbox_perf(2);
		SetSettingsChanged(bsi);
	}
#endif
	MenuHeading(FSUI_CSTR("Speed Control"));

	DrawFloatListSetting(bsi, FSUI_ICONSTR(ICON_FA_PLAY, "Normal Speed")''')
print('V5 source edits applied; CPU compiler tuning:', tune)
PYTHON
git diff --check
git diff --stat
