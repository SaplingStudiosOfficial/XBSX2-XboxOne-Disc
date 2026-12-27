$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$work = Join-Path $env:RUNNER_TEMP 'crowcss-build'
New-Item -ItemType Directory -Force $work | Out-Null
Copy-Item (Join-Path $root 'libdvdcss-upstream/src') (Join-Path $work 'src') -Recurse -Force
Set-Content -Encoding ascii (Join-Path $work 'config.h') "#define _CRT_SECURE_NO_WARNINGS 1`n#define PATH_MAX 4096"
Set-Content -Encoding ascii (Join-Path $work 'src/dvdcss/version.h') '#define DVDCSS_VERSION_STRING "1.3.0"'
Copy-Item (Join-Path $root 'libdvdcss-upstream/COPYING') (Join-Path $PSScriptRoot 'COPYING.libdvdcss') -Force
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Visual C++ tools not found' }
$devcmd = Join-Path $vs 'Common7/Tools/VsDevCmd.bat'
$target = Join-Path $root 'CrowRipper/CrowCss.dll'
$source = Join-Path $PSScriptRoot 'CrowCss.c'
$batch = Join-Path $work 'compile.cmd'
@"
@echo off
call "$devcmd" -arch=x64 -host_arch=x64
if errorlevel 1 exit /b 1
cd /d "$work"
cl /nologo /LD /MT /O2 /Gy /DWINAPI_FAMILY=WINAPI_FAMILY_APP /D_CRT_APP=1 /I"$work" /I"$work/src" /I"$work/src/dvdcss" "$source" /link /APPCONTAINER /OPT:REF /OUT:"$target"
exit /b %errorlevel%
"@ | Set-Content -Encoding ascii $batch
& cmd.exe /d /c $batch
if ($LASTEXITCODE -ne 0) { throw "cl failed with exit code $LASTEXITCODE" }
if (!(Test-Path $target)) { throw 'CrowCss.dll was not created' }
