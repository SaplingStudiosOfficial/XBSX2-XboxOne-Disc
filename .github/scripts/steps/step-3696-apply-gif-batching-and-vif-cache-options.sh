python - <<'PYTHON'
from pathlib import Path
import os

def change(file, old, new, count=1):
    p=Path(file); data=p.read_bytes(); nl=b'\r\n' if b'\r\n' in data else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert data.count(a)==count,(file,old[:100],data.count(a),count)
    p.write_bytes(data.replace(a,b))

pipe=os.environ.get('CROW_PIPELINE','stock')
assert pipe in ('batched','stock')

if pipe=='batched':
    gif='pcsx2/Gif_Unit.h'
    change(gif,'#include <deque>','#include <deque>\n#include <bit>')
    # Only skip bookkeeping on non-AD words. Every byte is still delivered to GS.
    change(gif,'\t__ri void setTag(u8* pMem, bool analyze = false)', '''\t// The sentinel marks the end of this register group. No layout change (savestate safe).
	__ri u32 adMaskWithEnd() const
	{
		u32 mask = 1u << nRegs;
#ifdef ARCH_X86
		const __m128i v = _mm_loadu_si128(reinterpret_cast<const __m128i*>(regs));
		mask |= static_cast<u32>(_mm_movemask_epi8(_mm_cmpeq_epi8(v, _mm_set1_epi8(GIF_REG_A_D)))) & ((1u << nRegs) - 1u);
#else
		for (u32 i = 0; i < nRegs; ++i)
			if (regs[i] == GIF_REG_A_D) mask |= 1u << i;
#endif
		return mask;
	}

	__ri u32 advanceNonAD(u32 mask, u32 available)
	{
		const u32 run = std::min(available, static_cast<u32>(std::countr_zero(mask >> nRegIdx)));
		nRegIdx += run;
		if (nRegIdx == nRegs)
		{
			nRegIdx = 0;
			--nLoop;
		}
		return run;
	}

	__ri void setTag(u8* pMem, bool analyze = false)''')
    change(gif,'\t\t\t\tbool dblSIGNAL = false;\n\t\t\t\twhile (gifTag.nLoop && !dblSIGNAL)', '\t\t\t\tbool dblSIGNAL = false;\n\t\t\t\tconst u32 ad_mask = gifTag.adMaskWithEnd();\n\t\t\t\twhile (gifTag.nLoop && !dblSIGNAL)')
    change(gif,'\t\t\t\t\tif (gifTag.curReg() == GIF_REG_A_D)\n\t\t\t\t\t{\n\t\t\t\t\t\tif (!isMTVU())\n\t\t\t\t\t\t\tdblSIGNAL = Gif_HandlerAD(&buffer[curOffset]);\n\t\t\t\t\t}', '''\t\t\t\t\tif (gifTag.curReg() == GIF_REG_A_D)
					{
						if (!isMTVU())
							dblSIGNAL = Gif_HandlerAD(&buffer[curOffset]);
					}
					else
					{
						const u32 run = gifTag.advanceNonAD(ad_mask, (curSize - curOffset) / 16);
						incTag(curOffset, gsPack.size, run * 16);
						continue;
					}''')
    change(gif,'\t\t\t\twhile (gifTag.nLoop)\n', '\t\t\t\tconst u32 ad_mask = gifTag.adMaskWithEnd();\n\t\t\t\twhile (gifTag.nLoop)\n')
    change(gif,'\t\t\t\t\t\tGif_HandlerAD_MTVU(&buffer[curOffset]);\n\t\t\t\t\t}', '''\t\t\t\t\t\tGif_HandlerAD_MTVU(&buffer[curOffset]);
					}
					else
					{
						const u32 run = gifTag.advanceNonAD(ad_mask, (curSize - curOffset) / 16);
						incTag(curOffset, gsPack.size, run * 16);
						continue;
					}''')
    # Common FIFO write: constant-size memcpy can be inlined without requiring alignment.
    change(gif,'\t\tmemcpy(&buffer[curSize], pMem, size);','\t\tif (size == 16)\n\t\t\tmemcpy(&buffer[curSize], pMem, 16);\n\t\telse\n\t\t\tmemcpy(&buffer[curSize], pMem, size);')
    # VIF microprogram cache: sparse buckets and recent hit. Clear the cached pointer
    # before every mutation; never return a zero-code sentinel for a zero-valued key.
    vif='pcsx2/Vif_HashBucket.h'
    change(vif,'\tstd::array<nVifBlock*, hSize> m_bucket;','\tstd::array<nVifBlock*, hSize> m_bucket;\n\tnVifBlock* m_last = nullptr;')
    change(vif,'''\t\tnVifBlock* chainpos = m_bucket[dataPtr.hash_key];

		while (true)
		{
			if (chainpos->key0 == dataPtr.key0 && chainpos->key1 == dataPtr.key1)
				return chainpos;

			if (chainpos->startPtr == 0)
				return nullptr;

			chainpos++;
		}''','''\t\tif (m_last && m_last->hash_key == dataPtr.hash_key && m_last->key0 == dataPtr.key0 && m_last->key1 == dataPtr.key1)
			return m_last;
		nVifBlock* chainpos = m_bucket[dataPtr.hash_key];
		while (chainpos && chainpos->startPtr != 0)
		{
			if (chainpos->key0 == dataPtr.key0 && chainpos->key1 == dataPtr.key1)
				return m_last = chainpos;
			++chainpos;
		}
		return nullptr;''')
    change(vif,'\t\tu32 b = dataPtr.hash_key;','\t\tm_last = nullptr;\n\t\tu32 b = dataPtr.hash_key;')
    change(vif,'\t\twhile (chainpos->startPtr != 0)','\t\twhile (chainpos && chainpos->startPtr != 0)')
    change(vif,'\t\tfor (auto& bucket : m_bucket)\n\t\t\tsafe_aligned_free(bucket);','\t\tm_last = nullptr;\n\t\tfor (auto& bucket : m_bucket)\n\t\t\tif (bucket) safe_aligned_free(bucket);')
    change(vif,'''\t\t// Allocate an empty cell for all buckets
		for (auto& bucket : m_bucket)
		{
			if ((bucket = (nVifBlock*)_aligned_malloc(sizeof(nVifBlock), 16)) == nullptr)
			{
				pxFailRel("Failed to allocate HashBucket Chain on reset");
			}

			memset(bucket, 0, sizeof(nVifBlock));
		}''','\t\t// Buckets are allocated on first insertion, not 65,536 allocations per reset.')

# Extend the pre-existing optional profiler regardless of CPU mode.
if os.environ.get('CROW_PROFILE','off')=='sample':
    prof='pcsx2/CrowEEProfile.h'
    change(prof,'enum Unit { Event, IOP, IPU, Compile, Count };','enum Unit { Event, IOP, IPU, Compile, GIF, VIF0, VIF1, Count };')
    change('pcsx2-uwp/src/UWPHost.cpp','"EE event (inclusive)", "IOP block", "IPU worker", "EE JIT compile"','"EE event (inclusive)", "IOP block", "IPU worker", "EE JIT compile", "GIF DMA", "VIF0 transfer", "VIF1 transfer"')
    change('pcsx2/Gif.cpp','#include "Common.h"','#include "Common.h"\n#include "CrowEEProfile.h"')
    change('pcsx2/Gif.cpp','void GIFdma()\n{','void GIFdma()\n{\n\tstatic thread_local unsigned crow_seq = 5;\n\tCrowEEProfile::Scope crow_scope(CrowEEProfile::GIF, crow_seq);')
    change('pcsx2/Vif_Transfer.cpp','#include "Common.h"','#include "Common.h"\n#include "CrowEEProfile.h"')
    change('pcsx2/Vif_Transfer.cpp','_vifT void vifTransferLoop(u32* &data) {','_vifT void vifTransferLoop(u32* &data) {\n\tstatic thread_local unsigned crow_seq = 11;\n\tCrowEEProfile::Scope crow_scope(idx ? CrowEEProfile::VIF1 : CrowEEProfile::VIF0, crow_seq);')
print('V6.1 recovery: stock JIT; CPU graphics pipeline: '+pipe)
PYTHON
git diff --check
