$ErrorActionPreference = 'Stop'
$diag = Join-Path $env:GITHUB_WORKSPACE 'CrowBuildDiagnostics'
New-Item -ItemType Directory -Force $diag | Out-Null
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Llvm.ClangToolset -property installationPath | Select-Object -First 1
if (-not $vs) { throw 'Visual Studio ClangCL MSBuild support not found on this runner.' }
$candidates = @((Join-Path $vs 'VC\Tools\Llvm\x64\bin\clang-cl.exe'),(Join-Path $vs 'VC\Tools\Llvm\bin\clang-cl.exe'))
$clang = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $clang) { $cmd = Get-Command clang-cl.exe -ErrorAction SilentlyContinue; if ($cmd) { $clang = $cmd.Source } }
if (-not $clang) { throw 'No clang-cl executable found.' }
$llvm = Split-Path (Split-Path $clang -Parent) -Parent
"CROW_LLVM_DIR=$llvm\" | Out-File -FilePath $env:GITHUB_ENV -Encoding utf8 -Append
"clang=$clang`nllvm=$llvm`nvs=$vs" | Set-Content (Join-Path $diag 'toolchain.txt')
& $clang --version
if ($LASTEXITCODE -ne 0) { throw 'clang-cl version check failed.' }
if ($env:CROW_COMPILER -eq 'clang-jaguar') {
    $flags = @('/clang:-march=btver2')
} else {
    $flags = @('/clang:-march=nehalem','/clang:-mno-avx','/clang:-mno-avx2','/clang:-mno-fma','/clang:-mno-bmi','/clang:-mno-bmi2')
}
$probe = Join-Path $env:RUNNER_TEMP 'crow65-isa.cpp'
$obj = Join-Path $env:RUNNER_TEMP 'crow65-isa.obj'
@'
#include "CrowJaguarBuildGuard.h"
int crow_probe(int a, int b) {
    try { if (a < 0) throw a; return a + b; }
    catch (int e) { return e; }
}
'@ | Set-Content -Encoding ascii $probe
& $clang '--target=x86_64-pc-windows-msvc' /nologo /c /O2 /EHsc /std:c++20 /D_HAS_EXCEPTIONS=0 /clang:-Werror=unused-command-line-argument @flags "/I$env:GITHUB_WORKSPACE\pcsx2" "/Fo$obj" $probe
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $obj)) { throw 'Jaguar/SSE4/C++ exception compile probe failed.' }
Write-Host "Clang compiler, $env:CROW_COMPILER ISA guard and C++ throw/catch probe passed."
