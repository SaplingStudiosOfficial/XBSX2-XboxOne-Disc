# Experimental local build. Run in a VS 2022 Developer PowerShell (x64).
$ErrorActionPreference = 'Stop'
Set-Location $env:GITHUB_WORKSPACE
function Run-Native {
    param([string]$Exe, [string[]]$Arguments)
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe failed ($LASTEXITCODE)" }
}
foreach ($tool in @('msbuild.exe','nuget.exe','git.exe')) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "Missing $tool. See SSE4-TEST-README.txt." }
}
if (-not (Test-Path 'deps\include') -or -not (Test-Path 'deps\lib') -or -not (Test-Path 'deps\bin')) {
    $env:DEBUG = '0'
    Run-Native 'cmd.exe' @('/c','.github\workflows\scripts\uwp\build-dependencies-uwp.bat')
}
$diag = Join-Path $env:GITHUB_WORKSPACE 'CrowBuildDiagnostics'
New-Item -ItemType Directory -Force $diag | Out-Null
$toolArgs = @('/p:PlatformToolset=v143')
if ($env:CROW_COMPILER -in 'clang-jaguar','clang-generic') {
    if (-not $env:CROW_LLVM_DIR) { throw 'Missing verified LLVM installation path.' }
    $toolArgs = @('/p:DefaultPlatformToolset=v143','/p:WholeProgramOptimization=false',"/p:LLVMInstallDir=$($env:CROW_LLVM_DIR.TrimEnd('\'))/")
} elseif ($env:CROW_COMPILER -ne 'msvc') { throw 'Unknown compiler mode.' }
Write-Host "CrowPS2 Hail Mary: $env:CROW_COMPILER / Release / x64"
Run-Native 'nuget.exe' @('restore','PCSX2_qt.sln')
Run-Native 'msbuild.exe' (@('PCSX2_qt.sln','/m','/v:m','/p:Configuration=Release','/p:Platform=x64','/t:restore','/p:RestorePackagesConfig=true',"/flp:logfile=$diag\restore-errors.txt;errorsonly") + $toolArgs)
# Inspect evaluated toolsets before committing to a full compilation.
if ($env:CROW_COMPILER -ne 'msvc') {
    foreach ($pair in @(@('pcsx2\pcsx2.vcxproj','ClangCL'),@('common\common.vcxproj','v143'),@('pcsx2-uwp\pcsx2-uwp.vcxproj','v143'))) {
        $project = $pair[0]; $expected = $pair[1]
        $result = & msbuild.exe $project /nologo /getProperty:PlatformToolset '/p:Configuration=Release' '/p:Platform=x64' "/p:SolutionDir=$env:GITHUB_WORKSPACE/" @toolArgs
        if ($LASTEXITCODE -ne 0) { throw "Toolset evaluation failed for $project" }
        $value = ($result | Out-String).Trim()
        "$project => $value (expected $expected)" | Tee-Object -FilePath (Join-Path $diag 'evaluated-toolsets.txt') -Append
        if ($value -ne $expected) { throw "Wrong evaluated toolset for $project" }
    }
}
# Generate a new local signing certificate; never use the upstream developer's key.
$subject = 'CN=CrowPS2-V610-LocalTest'
$cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert | Where-Object { $_.Subject -eq $subject -and $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date).AddDays(1) } | Sort-Object NotAfter -Descending | Select-Object -First 1
if (-not $cert) {
    $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $subject -CertStoreLocation 'Cert:\CurrentUser\My' -HashAlgorithm SHA256 -KeyAlgorithm RSA -KeyLength 2048 -KeyExportPolicy Exportable -NotAfter (Get-Date).AddYears(2)
}
$out = Join-Path $env:GITHUB_WORKSPACE 'SSE4-AppPackages'
New-Item -ItemType Directory -Force $out | Out-Null
Export-Certificate -Cert $cert -FilePath (Join-Path $out 'CrowPS2-V610-LocalTest.cer') | Out-Null
$pw = [Guid]::NewGuid().ToString('N')
$secure = ConvertTo-SecureString $pw -AsPlainText -Force
$pfx = Join-Path $env:TEMP ('XBSX2-SSE4-' + [Guid]::NewGuid().ToString('N') + '.pfx')
try {
    Export-PfxCertificate -Cert $cert -FilePath $pfx -Password $secure | Out-Null
    $arguments = @('PCSX2_qt.sln','/m','/v:m','/nologo','/p:Configuration=Release','/p:Platform=x64','/t:pcsx2-uwp','/p:AppxBundle=Always','/p:AppxBundlePlatforms=x64','/p:AppxPackageSigningEnabled=true',"/p:PackageCertificateKeyFile=$pfx","/p:PackageCertificatePassword=$pw","/p:PackageCertificateThumbprint=$($cert.Thumbprint)","/p:AppxPackageDir=$out\",'/p:AppxSymbolPackageEnabled=false')
    # Never upload binary logs containing the temporary signing password.
Run-Native 'msbuild.exe' ($arguments + $toolArgs + @('/fl',"/flp:logfile=$diag\build-errors.txt;errorsonly"))
} finally {
    Remove-Item $pfx -Force -ErrorAction SilentlyContinue
}
Get-ChildItem $out -Recurse -File | Where-Object { $_.Extension -in '.appxbundle','.msixbundle','.appx','.msix','.cer' } | Select-Object FullName
Write-Host "Build completed. Inspect $out for the bundle and dependencies."
