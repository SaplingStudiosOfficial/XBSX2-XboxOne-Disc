python - <<'PYTHON'
from pathlib import Path

def change(file, old, new):
    p=Path(file); data=p.read_bytes(); nl=b'\r\n' if b'\r\n' in data else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert data.count(a)==1,(file,old[:100],data.count(a))
    p.write_bytes(data.replace(a,b))

bios='pcsx2/ps2/BiosTools.cpp'
change(bios, '#include "common/StringUtil.h"', '#include "common/StringUtil.h"\n#if defined(WINRT_XBOX)\n#include "common/RedtapeWindows.h"\n#include "common/MD5Digest.h"\n#include <cwchar>\n#endif')
cpp = r'''#if defined(WINRT_XBOX)
// Only called during BIOS selection/VM startup, never from a running game.
// The existing file browser exposes D: through Z: on Xbox. Enumerate the
// same readable roots (USB hard disks may report DRIVE_FIXED).
static bool CrowValidBios(const std::string& path)
{
	const s64 size = FileSystem::GetPathFileSize(path.c_str());
	if (size < MIN_BIOS_SIZE || size > MAX_BIOS_SIZE)
		return false;
	u32 version = 0, region = 0;
	std::string description, zone;
	return IsBIOS(path.c_str(), version, description, region, zone);
}

static std::string CrowBiosCacheRoot()
{
	return Path::Combine(EmuFolders::DataRoot, "crow-auto-bios");
}

static std::string CrowFindImportedBios()
{
	const std::string root = CrowBiosCacheRoot();
	FileSystem::FindResultsArray dirs;
	FileSystem::FindFiles(root.c_str(), "*", FILESYSTEM_FIND_FOLDERS | FILESYSTEM_FIND_SORT_BY_NAME, &dirs);
	for (const auto& dir : dirs)
	{
		const std::string path = Path::Combine(dir.FileName, "bios.bin");
		if (CrowValidBios(path))
			return path;
	}
	return {};
}

// Save a validated, bounded-size copy under a content-derived directory name.
// Keep writable NVM/MEC files beside the private copy, not on the user's USB.
// The source is never renamed, modified or deleted. Do not overwrite valid
// previously imported firmware or its companion files.
static std::string CrowImportBios(const std::string& source)
{
	auto fp = FileSystem::OpenManagedCFile(source.c_str(), "rb");
	if (!fp)
		return {};
	const s64 size = FileSystem::FSize64(fp.get());
	if (size < MIN_BIOS_SIZE || size > MAX_BIOS_SIZE)
		return {};
	std::vector<u8> bytes(static_cast<size_t>(size));
	if (FileSystem::FSeek64(fp.get(), 0, SEEK_SET) != 0 ||
		std::fread(bytes.data(), 1, bytes.size(), fp.get()) != bytes.size())
		return {};
	fp.reset();
	MD5Digest digest; // content identifier, not an authenticity/security check
	u8 hash[16];
	digest.Update(bytes.data(), static_cast<u32>(bytes.size()));
	digest.Final(hash);
	const std::string dir = Path::Combine(CrowBiosCacheRoot(), StringUtil::EncodeHex(hash, sizeof(hash)));
	const std::string dest = Path::Combine(dir, "bios.bin");
	const std::string temp = Path::Combine(dir, "bios.pending");
	if (CrowValidBios(dest))
		return dest;
	if (!FileSystem::CreateDirectoryPath(dir.c_str(), true))
		return {};
	if (!FileSystem::WriteBinaryFile(temp.c_str(), bytes.data(), bytes.size()) || !CrowValidBios(temp))
	{
		FileSystem::DeleteFilePath(temp.c_str());
		return {};
	}
	// Preserve ROM1/ROM2 dumps when present, using the same two names as LoadExtraRom.
	for (const char* ext : {"rom1", "rom2"})
	{
		const std::string out = Path::ReplaceExtension(dest, ext);
		if (FileSystem::FileExists(out.c_str()))
			continue;
		std::string in = source + "." + ext;
		s64 extra_size = FileSystem::GetPathFileSize(in.c_str());
		if (extra_size <= 0)
		{
			in = Path::ReplaceExtension(source, ext);
			extra_size = FileSystem::GetPathFileSize(in.c_str());
		}
		if (extra_size > 0 && extra_size <= MAX_BIOS_SIZE)
		{
			if (!FileSystem::CopyFilePath(in.c_str(), out.c_str(), false))
				Console.Warning("CrowPS2: optional BIOS companion could not be imported: %s", ext);
		}
	}
	if (!FileSystem::RenamePath(temp.c_str(), dest.c_str()))
	{
		FileSystem::DeleteFilePath(temp.c_str());
		return {};
	}
	Console.WriteLn("CrowPS2: imported a validated PS2 BIOS from %s", source.c_str());
	return dest;
}

// Iterative traversal with early exit. Never descend into reparse points or
// protected system directories. No extension restriction: a renamed firmware
// dump works as long as its size and actual PS2 ROM contents validate.
static std::string CrowScanBiosTree(const std::string& root, bool import, bool recursive)
{
	const DWORD attr = GetFileAttributesW(FileSystem::GetWin32Path(root).c_str());
	if (attr == INVALID_FILE_ATTRIBUTES || !(attr & FILE_ATTRIBUTE_DIRECTORY) ||
		(attr & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_SYSTEM)))
		return {};
	std::vector<std::string> pending{root};
	while (!pending.empty())
	{
		std::string folder = std::move(pending.back());
		pending.pop_back();
		WIN32_FIND_DATAW fd{};
		const HANDLE handle = FindFirstFileW(FileSystem::GetWin32Path(Path::Combine(folder, "*")).c_str(), &fd);
		if (handle == INVALID_HANDLE_VALUE)
			continue;
		std::string found;
		do
		{
			if (fd.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_SYSTEM))
				continue;
			if (std::wcscmp(fd.cFileName, L".") == 0 || std::wcscmp(fd.cFileName, L"..") == 0)
				continue;
			std::string name;
			if (!StringUtil::WideStringToUTF8String(name, fd.cFileName))
				continue;
			const std::string path = Path::Combine(folder, name);
			if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)
			{
				if (recursive)
					pending.push_back(path);
				continue;
			}
			const u64 size = (static_cast<u64>(fd.nFileSizeHigh) << 32) | fd.nFileSizeLow;
			if (size < MIN_BIOS_SIZE || size > MAX_BIOS_SIZE || !CrowValidBios(path))
				continue;
			found = import ? CrowImportBios(path) : path;
			if (!found.empty())
				break;
		} while (FindNextFileW(handle, &fd));
		FindClose(handle);
		if (!found.empty())
			return found;
	}
	return {};
}

static std::string CrowFindBiosAutomatically()
{
	if (std::string cached = CrowFindImportedBios(); !cached.empty())
		return cached;
	// Also allow nested subdirectories in the configured BIOS directory.
	if (!EmuFolders::Bios.empty())
	{
		if (std::string local = CrowScanBiosTree(EmuFolders::Bios, false, true); !local.empty())
			return local;
	}
	// The UWP file selector probes these same lettered drive roots. Prefer
	// removable media, but do not miss USB SSDs reporting as fixed disks.
	std::vector<std::string> removable, other;
	for (char letter = 'D'; letter <= 'Z'; ++letter)
	{
		const std::string root = std::string(1, letter) + ":\\";
		if (!FileSystem::DirectoryExists(root.c_str()))
			continue;
		const UINT type = GetDriveTypeW(StringUtil::UTF8StringToWideString(root).c_str());
		if (type == DRIVE_REMOVABLE)
			removable.push_back(root);
		else if (type == DRIVE_FIXED || type == DRIVE_UNKNOWN || type == DRIVE_NO_ROOT_DIR)
			other.push_back(root);
	}
	removable.insert(removable.end(), other.begin(), other.end());
	Console.WriteLn("CrowPS2: searching accessible drive roots for PS2 BIOS firmware...");
	// Fast path for BIOS files placed at the root or in common BIOS folders.
	for (const auto& root : removable)
	{
		for (const char* relative : {"bios", "PS2\\bios", "Game Vault\\bios", "RetroArch\\system", "system"})
		{
			if (std::string found = CrowScanBiosTree(Path::Combine(root, relative), true, true); !found.empty())
				return found;
		}
		if (std::string found = CrowScanBiosTree(root, true, false); !found.empty())
			return found;
	}
	// Full recursive fallback: arbitrary folder names and nesting are supported.
	for (const auto& root : removable)
	{
		if (std::string found = CrowScanBiosTree(root, true, true); !found.empty())
			return found;
	}
	return {};
}
#endif
'''
change(bios, 'static std::string FindBiosImage()\n{', cpp + '\nstatic std::string FindLocalBiosImage()\n{')
change(bios, 'Console.Error("Unable to auto locate a BIOS image");\n\treturn std::string();\n}', 'return std::string();\n}\n\nstatic std::string FindBiosImage()\n{\n\tstd::string path = FindLocalBiosImage();\n#if defined(WINRT_XBOX)\n\tif (path.empty()) path = CrowFindBiosAutomatically();\n#endif\n\tif (path.empty()) Console.Error("Unable to auto locate a BIOS image");\n\treturn path;\n}')
# Update the existing error rather than adding a new modal or changing autoboot.
vm='pcsx2/VMManager.cpp'
change(vm, 'XBSX2 will be able to run once you\'ve placed your BIOS image inside the folder named \\"bios\\" within the data directory ', 'CrowPS2 searches its BIOS folder and readable USB drives automatically. Insert a USB drive containing your extracted PS2 BIOS and retry Start Disc (A). You can also place it in the local BIOS folder ')
change(vm, 'XBSX2 requires a PlayStation 2 BIOS in order to run.', 'CrowPS2 requires a PlayStation 2 BIOS in order to run.')
change(vm, '(Dev Portal -> File Explorer -> LocalAppData -> XBSX2 -> LocalState).', '(Dev Portal -> File Explorer -> LocalAppData -> CrowPS2 -> LocalState -> bios).')
print('CrowPS2 V4.1 automatic BIOS search and local import applied')
PYTHON
git diff --check
