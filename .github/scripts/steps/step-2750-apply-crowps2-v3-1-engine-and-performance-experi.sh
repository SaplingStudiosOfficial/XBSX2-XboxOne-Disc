python - <<'PYTHON'
from pathlib import Path
import os

def change(file, old, new):
    p=Path(file); d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert d.count(a)==1,(file,old[:100],d.count(a))
    p.write_bytes(d.replace(a,b))

# Submit one minimal contiguous span of changed shader-resource slots. Retain
# the existing hazard resolution and full CPU-side state cache.
dx11='pcsx2/GS/Renderers/DX11/GSDevice11.cpp'
change(dx11, '''		bool sr_changed = false;
		for (size_t i = 0; i < MAX_TEXTURES; ++i)
		{
			if (m_state.ps_current_srv[i] != m_state.ps_pending_srv[i])
			{
				sr_changed = true;
				break;
			}
		}

		if (sr_changed)
		{
			m_ctx->PSSetShaderResources(0, MAX_TEXTURES, m_state.ps_pending_srv.data());
			m_state.ps_current_srv = m_state.ps_pending_srv;
		}''', '''		UINT first = 0;
		while (first < MAX_TEXTURES && m_state.ps_current_srv[first] == m_state.ps_pending_srv[first])
			++first;
		if (first < MAX_TEXTURES)
		{
			UINT end = MAX_TEXTURES;
			while (end > first + 1 && m_state.ps_current_srv[end - 1] == m_state.ps_pending_srv[end - 1])
				--end;
			m_ctx->PSSetShaderResources(first, end - first, m_state.ps_pending_srv.data() + first);
			m_state.ps_current_srv = m_state.ps_pending_srv;
		}''')
# Poll optional pipeline statistics without flushing pending GPU work.
change(dx11,'m_pipeline_statistics_queries[m_read_pipeline_statistics_query].get(), &stats, sizeof(stats), 0);',
    'm_pipeline_statistics_queries[m_read_pipeline_statistics_query].get(), &stats, sizeof(stats), D3D11_ASYNC_GETDATA_DONOTFLUSH);')

# Coalesce background and demand reads: re-check the cache after acquiring
# the fill mutex. Never hold the cache mutex across a physical drive command.
cd='pcsx2/CDVD/CDVDdiscThread.cpp'
change(cd,'static std::mutex s_cache_lock;', 'static std::mutex s_cache_lock;\nstatic std::mutex s_cache_fill_lock;')
change(cd,'''static void cdvdCacheReset()
{
	std::lock_guard<std::mutex> guard(s_cache_lock);''','''static void cdvdCacheReset()
{
	std::lock_guard<std::mutex> fill(s_cache_fill_lock);
	std::lock_guard<std::mutex> guard(s_cache_lock);''')
change(cd,'static void cdvdCallNewDiscCB()\n{','''// Both the background prefetcher and synchronous readers use this path.
// bytes == 0 requests cache population only. Other callers need a sector
// slice in their own buffer; the second check copies that slice if ready.
static bool cdvdEnsureBlock(u32 lsn, u8* data, u32 offset = 0, u32 bytes = 0)
{
	const auto cached = [&]() { return bytes ? cdvdCacheFetch(lsn, data, offset, bytes) : cdvdCacheCheck(lsn); };
	if (cached())
		return true;
	std::lock_guard<std::mutex> fill(s_cache_fill_lock);
	if (cached())
		return true;
	if (!cdvdReadBlockOfSectors(lsn, data))
		return false;
	cdvdCacheUpdate(lsn, data);
	return true;
}

static void cdvdCallNewDiscCB()
{''')
change(cd, '''		if (!cdvdCacheCheck(request_lsn))
		{
			if (cdvdReadBlockOfSectors(request_lsn, buffer))
			{
				cdvdCacheUpdate(request_lsn, buffer);
			}
			else
			{
				// If the read fails, further reads are likely to fail too.
				prefetches_left = 0;
				next_poll = Clock::time_point::min();
				continue;
			}
		}''','''		if (!cdvdEnsureBlock(request_lsn, buffer))
		{
			prefetches_left = 0;
			next_poll = Clock::time_point::min();
			continue;
		}''')
change(cd, '''	if (!cdvdCacheFetch(sector_block, buffer, cache_offset,
		(src->GetMediaType() >= 0 && mode == CDVD_MODE_2048) ? 2048 : 2352))
		if (cdvdReadBlockOfSectors(sector_block, buffer))
			cdvdCacheUpdate(sector_block, buffer);''','''	if (!cdvdEnsureBlock(sector_block, buffer, cache_offset,
		(src->GetMediaType() >= 0 && mode == CDVD_MODE_2048) ? 2048 : 2352))
		return nullptr;''')
change(cd, '''	if (!cdvdCacheFetch(sector_block, data, cache_offset, src->GetMediaType() >= 0 ? 2048 : 2352))
	{
		if (cdvdReadBlockOfSectors(sector_block, data))
			cdvdCacheUpdate(sector_block, data);
	}''','''	if (!cdvdEnsureBlock(sector_block, data, cache_offset, src->GetMediaType() >= 0 ? 2048 : 2352))
		return -1;''')
change('pcsx2/CDVD/CDVDdiscReader.cpp','\tmemcpy(dest, cdvdGetSector(csector, cmode), csize);','''	const u8* sector_data = cdvdGetSector(csector, cmode);
	if (!sector_data)
		return -1;
	memcpy(dest, sector_data, csize);''')
# Optional adaptive lookahead. Nearby forward cache misses justify a long
# sequential read; distant seeks use short speculative lookahead. Do not
# alter guest timing or the optical drive's transfer commands.
prefetch=os.environ.get('DISC_PREFETCH','adaptive')
assert prefetch in ('adaptive','fixed')
if prefetch=='adaptive':
    change(cd,'\tu32 prefetches_left = 0;','\tu32 prefetches_left = 0;\n\tu32 last_demand = std::numeric_limits<u32>::max();')
    change(cd,'\t\tif (not_ready)\n\t\t{\n\t\t\tprefetches_left = 0;', '\t\tif (not_ready)\n\t\t{\n\t\t\tprefetches_left = 0;\n\t\t\tlast_demand = std::numeric_limits<u32>::max();')
    change(cd,'''\t\t\tconst u32 max_prefetches = 16;
			u32 remaining = src->GetSectorCount() - next_prefetch_lsn;''','''			const bool nearby_forward = last_demand != std::numeric_limits<u32>::max() &&
				request_lsn >= last_demand && request_lsn - last_demand <= 17 * sectors_per_read;
			const u32 max_prefetches = nearby_forward ? 16u : 4u;
			last_demand = request_lsn;
			u32 remaining = src->GetSectorCount() - next_prefetch_lsn;''')

# Optional DX12 direct-upload experiment: only affects constant buffers.
# Existing automatic UMA detection remains the normal/default path.
upload=os.environ.get('DX12_UPLOAD','auto')
assert upload in ('auto','direct')
if upload=='direct':
    dx12='pcsx2/GS/Renderers/DX12/GSDevice12.cpp'
    change(dx12,'m_vertex_constant_buffer.Create(VERTEX_UNIFORM_BUFFER_SIZE, !m_uma)', 'm_vertex_constant_buffer.Create(VERTEX_UNIFORM_BUFFER_SIZE, false)')
    change(dx12,'m_pixel_constant_buffer.Create(FRAGMENT_UNIFORM_BUFFER_SIZE, !m_uma)', 'm_pixel_constant_buffer.Create(FRAGMENT_UNIFORM_BUFFER_SIZE, false)')

# Keep test controls out of the quick menu; profiles no longer reset queue depth.
settings='pcsx2/ImGui/FullscreenUI_Settings.cpp'
change(settings,'\tbsi->SetIntValue(gs, "VsyncQueueSize", 2);\n\tbsi->SetIntValue(gs, "accurate_blending_unit", static_cast<int>(level >= 1 ? AccBlendLevel::Minimum : AccBlendLevel::Basic));',
    '\t// V3: frame queue is independently configurable.\n\tbsi->SetIntValue(gs, "accurate_blending_unit", static_cast<int>(level >= 1 ? AccBlendLevel::Minimum : AccBlendLevel::Basic));')
change(settings,'\tMenuHeading("CPU Scheduling (optional)");','''	static constexpr const char* crow_queue[] = {"0 (Hard sync)", "1", "2 (Default)", "3 (More overlap)"};
	DrawIntListSetting(bsi, "Frame Queue", "Two frames is the default. Try three for more CPU/GS overlap; may increase input lag.",
		"EmuCore/GS", "VsyncQueueSize", 2, crow_queue, std::size(crow_queue), false, 0);
	static constexpr const char* crow_readback_labels[] = {"Accurate", "Accurate (Force Full)", "Unsynchronized (Experimental)"};
	static constexpr const char* crow_readback_values[] = {"0", "1", "3"};
	DrawStringListSetting(bsi, "GPU Readbacks", "Force Full can help repeated small downloads. Unsynchronized may cause visual errors. Profiles reset this option.",
		"EmuCore/GS", "HWDownloadMode", "0", crow_readback_labels, crow_readback_values, std::size(crow_readback_labels), false);
	MenuHeading("CPU Scheduling (optional)");''')
# Avoid falsely describing a GPU-disabled diagnostic as a GPU bottleneck.
host='pcsx2-uwp/src/UWPHost.cpp'
change(host,'static u64 s_line_ms = 0;\n\tstatic double s_fps', 'static u64 s_line_ms = 0;\n\tstatic u64 s_tracker_generation = 0;\n\tstatic double s_fps')
change(host,'''\tconst u64 now = GvNowMs();
	if (!s_line_ms)
		s_line_ms = now;''','''	const u64 now = GvNowMs();
	const u64 generation = s_vm_generation.load(std::memory_order_acquire);
	if (!s_line_ms || s_tracker_generation != generation)
	{
		s_tracker_generation = generation;
		s_line_ms = now;
		s_fps = s_game_fps = s_ee = s_gs = s_vu = s_gpu = s_speed = s_worst = 0;
		s_windows = s_slow = 0;
		for (u32& h : s_held) h = 0;
	}''')
print('CrowPS2 V3.1 engine and experiment patches applied')
PYTHON
git diff --check
