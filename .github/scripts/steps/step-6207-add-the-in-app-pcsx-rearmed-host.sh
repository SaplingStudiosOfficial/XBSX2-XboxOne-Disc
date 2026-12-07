python - <<'PYTHON'
from pathlib import Path
import base64, zlib
source = base64.b64decode(
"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"
)
header = base64.b64decode(
"eNpNUNFKw0AQfO59xUJfUjCp4lsUQSzWQoWQKPStXO4m7cHlLuxdqkX8d88WtG87w+zM7M7n1FSLTb42Ci4gX2m4aDoDLmlZrfPb"
"4jr3nFsZwWI6sNz1krxTEGJqnLKjBt2HyMbtHoRwskcYpAJV4bOG5B76xYcovsRknpKi5Bgo7kHt6LSFpuqp2eQ1HuvXBKxpGZE9"
"Kc+gzjNJqpobMr3coaC3tHcaSTp9MsQBfKTOWBCjAyMV09QeyaQYNYLCHogkk1uIaVGTcbT2StpUJaYIwyEWYtJ6b8/tshB1WZ4P"
"OodtBxn3V3TJt8aHrTYMFT0fZ3eXBgsTVPZLHbzRifJD9idYhXp0Ljn8CxYsPxKidMyySZ9hSH1FHfuenkdrg2LAva/KsobT4GxW"
"iG/xAzxzkcY="
)
source_text = zlib.decompress(source).decode('utf-8')
def replace_once(text, old, new, label):
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f'{label}: expected one source anchor, found {count}')
    return text.replace(old, new, 1)

source_text = replace_once(
    source_text,
    '#include <winrt/Windows.Gaming.Input.h>',
    '#include <winrt/Windows.Foundation.Collections.h>\n#include <winrt/Windows.Gaming.Input.h>',
    'WinRT collections include')
source_text = replace_once(
    source_text,
    '#include "common/Path.h"',
    '#include "common/Path.h"\n#include "common/FileSystem.h"\n#include "common/RedtapeWindows.h"\n#include <cwchar>',
    'PS1 BIOS filesystem includes')
source_text = replace_once(
    source_text,
    'ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoInputs | ImGuiWindowFlags_NoBackground);',
    'ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoInputs);',
    'progress panel background')
source_text = replace_once(
    source_text,
    'return (b & button) != B::None ? 1 : 0;',
    'return (static_cast<unsigned>(b) & static_cast<unsigned>(button)) != 0 ? 1 : 0;',
    'gamepad button flags')
source_text = replace_once(
    source_text,
    'r->system_dir = Host::GetBaseStringSettingValue("Folders", "Bios", UWP::GetLocalFolder() + "\\\\bios");',
    'const std::string default_system_dir = UWP::GetLocalFolder() + "\\\\bios";\nr->system_dir = Host::GetBaseStringSettingValue("Folders", "Bios", default_system_dir.c_str());',
    'default BIOS directory')
ps1_bios_helpers = zlib.decompress(base64.b64decode("eNrFV21v4jgQ/t5fYZCum7Qs6sv2dIKyEiWwi44FDkLZPVWKQmJKtCFGtunLtfz3G9sJeSFhS+/D9UNbOzPPjGfGz4wRQohxm3sOmhHioy67tX3PHbLzG48wzSEB4yDg1mqMUy+4P0Yrmy/0I1BDL/K3+KGYr2mAOp6Px8+M42Wt9gXzIUjKLe8frAm1qmMBiqbrqNFAV+cX6ASdn118qkuczZH8EzqTMIlCZ1q2s8Ad4rsYIPIdEBZrtRZZzrwAa5PpUPrRI47tR4oVVF6xp48zACzrv7LcXa4I5XuCwciaOjjrzY4gmkvrqJF7lvoeRRfDRiNzMIUGJ2HOanF1dXZehe3yXpwVDlz4a80hH2/AC8WTmN4caZnqEM5BMsPgK5S0QilZEi2KbY4Nj2KHE/osfAhNR4VRQZyucQz5sonhkkgG9jHHYkeCJA+3rbF9jpDV81ZZpTD2IA+sgua2z7COXl9RKROEpLyub43G1fDfnE9UdzIam7fEReTnLfEY4cBeFntTQSmg/+GMLahnAqpT6nHcC7Ryi5LH4fiihjx5Q7GLhuNzdNMdjNGckiX6jZUrKJ3ZhL2cgi3mgLFjB2GuTYpxHgtQQnhF8SfU9poy76GAE4zpYGRIecvmXBAC8JMIUxNW3mzNMZtqGRqdesHlhQyj0NMLEprAbKBu/7bZ6xpWp9trW03THHVvJmZ7LMs3IXmM0gKW0R21W+Zg9ENUeio9KS0tozZqD5ujcdsaDrp9E71mUcc/xmb7m55/rWUgHyQjXCeC+jnMDnsRhhPyjwvBYFop/FzFyxV/1gqLMpeE5eaSPETMx6oz2/m5U5LRxxVZWUog/X3a7V9eQIz7hmU0zeYUzd3kyeKsf232jV4bLezAlezb8QK341EmM78n3wUsfVLW9fhuHs/djF+iHCJbcS0oJyxYTNq6cIx7wRrXC6NFMVv7PP3dJallOtSR6blbdR/TNf3+milwNLIlHX50mLNcCbuOMNsHLqugXrlalnPGmaj6vXKR4D5jycgIssx3pzSWEhPu+bXa1HOxWptkYnb+UP9rgTSbdGLvKXNaOVRFYQsX6Hr9gLwUMsAOxm62t9yzJb34zqzZQl0aOS/Wc3WLT73JPQEcdmXTMKgDCi3F9jPp/HguUpqai9SmORJlX2qg1tgcWe2/Js3er8O+/v0TYjC9Qrg11Rosx2b8GvY/C8NBNN5+9e4XOrq+RpcXQJ0o+alHHgtqVwCXkoNw7nghwrfPU3VPwcP0sFoQdlmlSmVLnWgGg9nPtOwmIlrBVX38FFKVohVFOhl0IdjyCcOhUA4p7RgO+0GWajZHBVNBcZcW1sOjN9ecLIWA7fvPee0atube/Zpi11Llmu3V0tcdqd1Wk2KhbZNZBy5kI2dsSMOFs24dlaTKTlDk7r6R3hfPGmvb1HJfO+kZ4S1+pmklaQM6j3o1Heh5YYcXnZ1VQAtasT0TZUX4IvmCmBOKNGdhUwTTJJen/GB8qEera1j+DcvTU7VRNAPshk5YjuYAtaUBRYQo6BSVa3d35Zz6TY240Tum/eQxzuSAFM/IBRdWuTIRLY8/r7Ca/wwK1GnC8h2jX+SaQmsgY9S9Fc312+C2edNr63F0E5QswdIYGJ43OUCd7ve2IWgpvT3p/9kfTPu6SlgxcuIii1ynRq+tY8nBXEhVvYBhyjW1gJeDmHKUoRm+94J4Kb/p2XrJn89RTaEXFUlCV1TcCQTOBxJ5wKD4ogofLgC8Mu7u4sX3ePEF2g+6tYHH4r0R5pQ0qbO4u2MyqWIz/G+jFw80B11R9fiIvD30ch5iV1lSL+G34m/emZzD/Tro2Dt95V9sxqSN")).decode('utf-8')
source_text = replace_once(source_text, '\tvoid CoreLoop(Runtime* r, std::string image)\n\t{', ps1_bios_helpers + '\tvoid CoreLoop(Runtime* r, std::string image)\n\t{', 'automatic PS1 BIOS discovery helpers')
source_text = replace_once(source_text, '\t\tif (!r->system_dir.empty() && r->system_dir.back() != \'\\\\\') r->system_dir.push_back(\'\\\\\');\n\t\tstd::error_code ec;\n\t\tconst std::filesystem::path bios_path = std::filesystem::path(r->system_dir) / "scph5501.bin";\n\t\tif (!std::filesystem::exists(bios_path, ec) || ec || std::filesystem::file_size(bios_path, ec) != 512 * 1024 || ec)\n\t\t{\n\t\t\tSetLoading("PS1 BIOS scph5501.bin is missing or invalid", -1);\n\t\t\tHost::ReportErrorAsync("PS1 BIOS required", "Place a valid 512 KB scph5501.bin in the configured BIOS folder, then relaunch the PS1 game.");\n\t\t\tr->running.store(false, std::memory_order_release);\n\t\t\treturn;\n\t\t}', '\t\tconst std::string configured_system_dir = r->system_dir;\n\t\tSetLoading("Searching for PS1 BIOS", 82);\n\t\tr->system_dir = FindPs1BiosAutomatically(configured_system_dir);\n\t\tif (r->system_dir.empty())\n\t\t{\n\t\t\tSetLoading("PS1 BIOS scph5501.bin was not found", -1);\n\t\t\tHost::ReportErrorAsync("PS1 BIOS required", "CrowPS2 searched the configured BIOS folder, app storage, and accessible drives. Add a valid 512 KB scph5501.bin and retry.");\n\t\t\tr->running.store(false, std::memory_order_release);\n\t\t\treturn;\n\t\t}\n\t\tif (r->system_dir.back() != \'\\\\\') r->system_dir.push_back(\'\\\\\');\n\t\tSetLoading("PS1 BIOS found; starting game", 90);\n\t\tstd::error_code ec;', 'automatic PS1 BIOS discovery/use')
start_marker = '\tbool StartDisc()\n\t{'
end_marker = '\n\tvoid Stop()'
if source_text.count(start_marker) != 1:
    raise RuntimeError('PS1 disc startup function anchor is not unique')
disc_start = source_text.index(start_marker)
disc_end = source_text.find(end_marker, disc_start)
if disc_end < 0:
    raise RuntimeError('PS1 disc startup function end was not found')
new_start_disc = r'''bool StartDisc()
{
    std::lock_guard lock(s_runtime_mutex);
    if (s_runtime.running.load(std::memory_order_acquire)) return false;
    if (s_runtime.thread.joinable()) s_runtime.thread.join();
    if (s_runtime.module) { FreeLibrary(s_runtime.module); s_runtime.module = nullptr; }
    s_runtime.source_image.clear();
    s_runtime.source_tracks.clear();
    s_runtime.running.store(true, std::memory_order_release);
    try
    {
        s_runtime.thread = std::thread([]()
        {
            const auto fail = [](const char* message)
            {
                SetLoading(message, -1);
                Host::ReportErrorAsync("PS1 disc startup failed", message);
                s_runtime.source_image.clear();
                s_runtime.source_tracks.clear();
                s_runtime.running.store(false, std::memory_order_release);
            };
            try
            {
                SetLoading("Reading PS1 disc into memory", 0);
                Error error;
                auto drive = std::make_unique<IOCtlSrc>(std::string());
                if (!drive->Reopen(&error) || drive->GetMediaType() >= 0 || !drive->GetSectorCount())
                {
                    fail("Could not open a PlayStation CD in the Xbox drive.");
                    return;
                }
                const u64 bytes = static_cast<u64>(drive->GetSectorCount()) * 2352ull;
                constexpr u64 memory_headroom = 1536ull * 1024ull * 1024ull;
                if (bytes > 900ull * 1024ull * 1024ull || GetAvailablePhysicalMemory() < bytes + memory_headroom)
                {
                    fail("Not enough available memory to cache this disc safely.");
                    return;
                }
                s_runtime.source_image.resize(static_cast<size_t>(bytes));
                // Fill the expanded 256 KiB raw-read request; the Xbox reader backs off if rejected.
                constexpr u32 sectors_per_read = 111;
                const auto disc_read_started = std::chrono::steady_clock::now();
                for (u32 sector = 0; sector < drive->GetSectorCount();)
                {
                    if (!s_runtime.running.load(std::memory_order_acquire))
                    {
                        SetLoading("", -1);
                        return;
                    }
                    const u32 count = std::min(sectors_per_read, drive->GetSectorCount() - sector);
                    if (!drive->ReadSectors2352(sector, count, s_runtime.source_image.data() + static_cast<size_t>(sector) * 2352))
                    {
                        fail("Disc read failed; remove scratches or retry.");
                        return;
                    }
                    sector += count;
                    SetLoading("Reading PS1 disc into memory", static_cast<int>(sector * 70ull / drive->GetSectorCount()));
                }
                const u64 read_elapsed_ms = static_cast<u64>(std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::steady_clock::now() - disc_read_started).count());
                const double read_mib_per_second = static_cast<double>(bytes) * 1000.0 /
                    (1024.0 * 1024.0 * static_cast<double>(std::max<u64>(read_elapsed_ms, 1)));
                Console.WriteLn("CrowPS2 PS1: read %u sectors (%.2f MiB/s)", drive->GetSectorCount(), read_mib_per_second);
                if (!s_runtime.running.load(std::memory_order_acquire))
                {
                    SetLoading("", -1);
                    return;
                }
                SetLoading("Saving PS1 disc cache", 72);
                const std::filesystem::path cache_dir = std::filesystem::path(UWP::GetLocalFolder()) / "psx-cache";
                std::error_code ec;
                std::filesystem::create_directories(cache_dir, ec);
                if (ec) { fail("Could not create PS1 cache folder."); return; }
                const auto bin_path = cache_dir / "disc.bin";
                const auto cue_path = cache_dir / "disc.cue";
                {
                    std::ofstream image(bin_path, std::ios::binary | std::ios::trunc);
                    if (!image || !image.write(reinterpret_cast<const char*>(s_runtime.source_image.data()),
                        static_cast<std::streamsize>(s_runtime.source_image.size())))
                    {
                        fail("Could not stage the cached disc for PCSX-ReARMed.");
                        return;
                    }
                }
                std::ofstream cue(cue_path, std::ios::trunc);
                if (!cue) { fail("Could not create the PS1 cue sheet."); return; }
                cue << "FILE \"disc.bin\" BINARY\n";
                const auto& toc = drive->ReadTOC();
                if (toc.empty())
                {
                    cue << "  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n";
                }
                else
                {
                    for (const toc_entry& entry : toc)
                    {
                        if (!entry.track || entry.lba >= drive->GetSectorCount()) continue;
                        const u8* sector = s_runtime.source_image.data() + static_cast<size_t>(entry.lba) * 2352;
                        const bool data_track = (entry.control & 0x04) != 0;
                        if (!data_track)
                            cue << "  TRACK " << (entry.track < 10 ? "0" : "") << static_cast<unsigned>(entry.track) << " AUDIO\n";
                        else
                            cue << "  TRACK " << (entry.track < 10 ? "0" : "") << static_cast<unsigned>(entry.track)
                                << ((sector[15] & 3) == 2 ? " MODE2/2352\n" : " MODE1/2352\n");
                        const u32 lba = entry.lba;
                        cue << "    INDEX 01 " << (lba / (75 * 60) < 10 ? "0" : "") << lba / (75 * 60) << ":"
                            << ((lba / 75) % 60 < 10 ? "0" : "") << (lba / 75) % 60 << ":"
                            << (lba % 75 < 10 ? "0" : "") << lba % 75 << "\n";
                    }
                }
                cue.close();
                if (!s_runtime.running.load(std::memory_order_acquire))
                {
                    SetLoading("", -1);
                    return;
                }
                SetLoading("Searching for PS1 BIOS", 82);
                CoreLoop(&s_runtime, cue_path.string());
            }
            catch (...)
            {
                fail("Unexpected error while reading or starting the PS1 disc.");
            }
        });
    }
    catch (...)
    {
        s_runtime.running.store(false, std::memory_order_release);
        SetLoading("Could not start PS1 disc loading", -1);
        return false;
    }
    return true;
}'''
source_text = source_text[:disc_start] + new_start_disc + source_text[disc_end:]
Path('pcsx2-uwp/src/PsxRearmedHost.cpp').write_text(source_text, encoding='utf-8')
Path('pcsx2-uwp/src/PsxRearmedHost.h').write_bytes(zlib.decompress(header))
project = Path('pcsx2-uwp/pcsx2-uwp.vcxproj')
data = project.read_text(encoding='utf-8')
data = data.replace('    <ClInclude Include="src\\UWPUtils.h" />', '    <ClInclude Include="src\\UWPUtils.h" />\n    <ClInclude Include="src\\PsxRearmedHost.h" />\n    <ClInclude Include="src\\libretro.h" />')
data = data.replace('    <ClCompile Include="src\\GameVaultHost.cpp" />', '    <ClCompile Include="src\\GameVaultHost.cpp" />\n    <ClCompile Include="src\\PsxRearmedHost.cpp" />')
assert 'src\\PsxRearmedHost.cpp' in data and 'src\\PsxRearmedHost.h' in data
project.write_text(data, encoding='utf-8')
host = Path('pcsx2-uwp/src/UWPHost.cpp')
data = host.read_bytes()
newline = b'\r\n' if b'\r\n' in data else b'\n'
anchor = b'\tsetFullscreen(fullscreen);\n\n\tauto hardcore_disable_callback'.replace(b'\n', newline)
replacement = b'\tsetFullscreen(fullscreen);\n\n\tconst auto ext = Path::GetExtension(boot_params.filename);\n\tif (StringUtil::EndsWithNoCase(ext, "cue") || StringUtil::EndsWithNoCase(ext, "bin") || StringUtil::EndsWithNoCase(ext, "pbp") || StringUtil::EndsWithNoCase(ext, "chd"))\n\t{\n\t\tif (!PsxRearmedHost::Start(boot_params.filename, {})) Host::ReportErrorAsync("PS1 startup failed", "PCSX-ReARMed could not start this image.");\n\t\treturn;\n\t}\n\n\tauto hardcore_disable_callback'.replace(b'\n', newline)
assert data.count(anchor) == 1, f'PS1 image route anchor count: {data.count(anchor)}'
data = data.replace(anchor, replacement)
if b'#include "PsxRearmedHost.h"' not in data:
    anchor = b'#include "UWPUtils.h"'
    assert data.count(anchor) == 1
    data = data.replace(anchor, anchor + newline + b'#include "PsxRearmedHost.h"')
host.write_bytes(data)
PYTHON
git diff --check
