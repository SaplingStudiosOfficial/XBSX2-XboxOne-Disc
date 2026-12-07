python - <<'PYTHON'
from pathlib import Path

path = Path("pcsx2/x86/ix86-32/iR5900.cpp")
raw = path.read_bytes()
eol = b"\r\n" if b"\r\n" in raw else b"\n"
source = raw.decode().replace("\r\n", "\n")

def replace(before, after):
    global source
    assert source.count(before) == 1, before
    source = source.replace(before, after)

replace("// Event exits supply a guest resume PC,", '''// Keep per-session dumps small, even if a game recompiles the same block often.
static void CrowDumpEEBlock(const BASEBLOCKEX& block, u32 crc)
{
	constexpr size_t max_dumps = 48;
	static std::array<u32, max_dumps> dumped{};
	static size_t count = 0;
	static u32 last_crc = 0;
	if (last_crc != crc)
	{
		last_crc = crc;
		count = 0;
	}
	const auto seen_end = dumped.begin() + count;
	if (count == max_dumps || std::find(dumped.begin(), seen_end, block.startpc) != seen_end)
		return;

	// Only read mapped EE RAM and the live recompiler buffer. Never read guest
	// MMIO or invoke a guest memory handler just to produce diagnostics.
	const uptr rec_begin = reinterpret_cast<uptr>(SysMemory::GetEERec());
	const uptr rec_end = reinterpret_cast<uptr>(SysMemory::GetEERecEnd());
	if ((block.startpc & 3) || block.startpc >= Ps2MemSize::ExposedRam ||
		!block.size || block.size > (Ps2MemSize::ExposedRam - block.startpc) / 4 ||
		!block.x86size || block.fnptr < rec_begin || block.fnptr >= rec_end ||
		block.x86size > rec_end - block.fnptr)
		return;

	constexpr u32 max_guest_words = 64;
	constexpr u32 max_host_bytes = 1024;
	const u32 guest_words = std::min(block.size, max_guest_words);
	const u32 host_bytes = std::min(block.x86size, max_host_bytes);
	dumped[count++] = block.startpc;
	Console.WriteLn(fmt::format("CrowPS2 EE block {:08X}: guest RAM {}/{} words, x64 {}/{} bytes at {:016X}, event {:016X}, dispatch {:016X}",
		block.startpc, guest_words, block.size, host_bytes, block.x86size, block.fnptr,
		reinterpret_cast<uptr>(DispatcherEvent), reinterpret_cast<uptr>(DispatcherReg)));

	for (u32 offset = 0; offset < guest_words; offset += 8)
	{
		std::string words;
		for (u32 i = offset; i < std::min(offset + 8, guest_words); ++i)
		{
			u32 word;
			const u32 guest_address = block.startpc + i * 4;
			std::memcpy(&word, eeMem->Main + guest_address, sizeof(word));
			words += fmt::format(" {:08X}", word);
		}
		Console.WriteLn(fmt::format("  EE words {:08X}:{}", block.startpc + offset * 4, words));
	}
	const u8* code = reinterpret_cast<const u8*>(block.fnptr);
	for (u32 offset = 0; offset < host_bytes; offset += 32)
	{
		std::string bytes;
		for (u32 i = offset; i < std::min(offset + 32, host_bytes); ++i)
			bytes += fmt::format(" {:02X}", code[i]);
		Console.WriteLn(fmt::format("  x64 +{:04X}:{}", offset, bytes));
	}
}

// Event exits supply a guest resume PC,''')

replace('''	for (size_t i = 0; i < 10 && entries[i].hits; ++i)''', '''	// Capture the Naruto blocks already seen in sustained slow windows first.
	// Also collect leading blocks from other scenes and games.
	if (game_crc == 0xE0A817F8u)
	{
		for (const u32 pc : {0x00081FC0u, 0x00214AF0u, 0x00214B00u, 0x00214C28u,
			0x001068E8u, 0x0016D938u, 0x0016E638u})
		{
			const BASEBLOCKEX* block = recBlocks.Get(pc);
			if (block && block->startpc == pc)
				CrowDumpEEBlock(*block, game_crc);
		}
	}
	for (size_t i = 0; i < 10 && entries[i].hits; ++i)''')
replace('''				entry.pc, entry.hits, block->startpc, physical - block->startpc, block->size, block->x86size));''', '''				entry.pc, entry.hits, block->startpc, physical - block->startpc, block->size, block->x86size));
			if (i < 3)
				CrowDumpEEBlock(*block, game_crc);''')
path.write_bytes(source.encode().replace(b"\n", eol))
PYTHON
