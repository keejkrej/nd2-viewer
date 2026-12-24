#Requires -Version 7.0
<#
.SYNOPSIS
Build the x64 Windows viewer and, optionally, run the native tests.
.EXAMPLE
pwsh -File scripts/build-blood.ps1 -Dev -Test
.EXAMPLE
pwsh -File scripts/build-blood.ps1 -ExternalSdk
.EXAMPLE
./scripts/build-blood.ps1 -Run -ViewerArgs @('C:\data\image.nd2', '--3d')
#>
[CmdletBinding()]
param(
    [switch]$Dev,
    [switch]$Nd2Only,
    [switch]$ExternalSdk,
    [switch]$Test,
    [switch]$BridgeOnly,
    [switch]$Run,
    [string[]]$ViewerArgs = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or [System.Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture -ne 'X64') {
    throw 'Use x64 PowerShell 7 on Windows 10 or 11.'
}
if ($BridgeOnly -and ($Run -or $Test)) { throw '-BridgeOnly cannot be combined with -Run or -Test.' }
if ($ViewerArgs.Count -and -not $Run) { throw '-ViewerArgs requires -Run.' }

$root = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root 'build-blood'
$cache = if ($env:ND2_VIEWER_CACHE) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($env:ND2_VIEWER_CACHE) }
         else { Join-Path $env:LOCALAPPDATA 'nd2-viewer' }
$toolchain = '0.0.22'
$manifest = Get-Content -Raw -LiteralPath (Join-Path $root 'package.blood')
$version = [regex]::Match($manifest, '(?m)^\s*version:\s*"([^"]+)"').Groups[1].Value
if (-not $version -or $manifest -notmatch ('(?m)^\s*toolchain:\s*"' + [regex]::Escape($toolchain) + '"')) {
    throw 'Check the version and pinned toolchain in package.blood against scripts/build-blood.ps1.'
}

function Invoke-BuildTool([string]$Command, [string[]]$Arguments) {
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Command failed with exit code $LASTEXITCODE." }
}

function Get-BloodIncludePath {
    # Setting INCLUDE replaces Clang's automatic MSVC and SDK discovery. In
    # plain PowerShell, obtain the normal x64 paths from a child developer shell.
    $includes = $env:INCLUDE
    if (-not $includes) {
        $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
        if (Test-Path -LiteralPath $vswhere -PathType Leaf) {
            $dev = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -find 'Common7\Tools\VsDevCmd.bat'
            if ($dev) {
                $line = & $env:ComSpec /d /c "call `"$dev`" -no_logo -arch=x64 -host_arch=x64 >nul && set INCLUDE" |
                    Where-Object { $_ -like 'INCLUDE=*' } | Select-Object -First 1
                if ($line) { $includes = $line.Substring('INCLUDE='.Length) }
            }
        }
        if (-not $includes) { throw 'Run the build in x64 Developer PowerShell with a Windows SDK installed.' }
    }
    return (Join-Path $root 'native\windows\blood-ucrt') + ';' + $includes
}

function Resolve-BloodCompiler {
    $destination = Join-Path $cache "blood\v$toolchain"
    $installed = Join-Path $destination 'bin\blood.exe'
    $candidates = if ($env:BLOOD_BIN) { $env:BLOOD_BIN } else {
        Get-Command blood.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
        Join-Path $env:LOCALAPPDATA 'Programs\Blood\bin\blood.exe'
        $installed
    }
    foreach ($path in $candidates) {
        if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
            $banner = & $path --version
            if ($LASTEXITCODE -eq 0 -and $banner -match ('^blood ' + [regex]::Escape($toolchain) + '(\s|$)')) {
                return (Resolve-Path -LiteralPath $path).Path
            }
        }
    }
    if ($env:BLOOD_BIN) { throw "Set BLOOD_BIN to the Blood $toolchain executable." }

    # Upstream's installer restores the std-store proof timestamps and checks
    # both the release manifest and the archive against our pinned digest.
    $installer = Join-Path $stage 'install-blood.ps1'
    Invoke-WebRequest "https://raw.githubusercontent.com/anomalyco/blood/v$toolchain/tools/install/install.ps1" -OutFile $installer
    if ((Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash -ne 'da5754a5722f46c3a09663583363e41b76fb5e22ee559320ab98e50e41f2ea63') {
        throw 'Blood installer checksum mismatch.'
    }
    $archiveHash = '52292dd17861f8f33edab7b8f395e52487d184c5da01c6e2392d2cb2132cfbff'
    Invoke-BuildTool (Join-Path $PSHOME 'pwsh.exe') @(
        '-NoProfile', '-NonInteractive', '-File', $installer, '-Version', $toolchain, '-InstallRoot', $destination,
        '-ExpectedSha256', $archiveHash, '-NoPathUpdate'
    ) | Out-Host
    return $installed
}

function Resolve-CziPrefix {
    if ($env:LIBCZI_ROOT) { return (Resolve-Path -LiteralPath $env:LIBCZI_ROOT).Path }

    $vcpkg = Get-Command vcpkg.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
    $candidates = @($env:VCPKG_ROOT, (Join-Path $HOME 'vcpkg'))
    if ($vcpkg) { $candidates += Split-Path -Parent $vcpkg }
    foreach ($dir in $candidates) {
        if ($dir -and (Test-Path -LiteralPath (Join-Path $dir 'vcpkg.exe'))) {
            $vcpkg = (Resolve-Path -LiteralPath (Join-Path $dir 'vcpkg.exe')).Path
            break
        }
    }
    $prefixes = @((Join-Path $root 'vcpkg_installed\x64-windows'))
    if ($vcpkg) { $prefixes += Join-Path (Split-Path -Parent $vcpkg) 'installed\x64-windows' }
    foreach ($prefix in $prefixes) {
        if (Test-Path -LiteralPath (Join-Path $prefix 'bin\libCZI.dll')) { return $prefix }
    }
    if (-not $vcpkg) { throw 'Set LIBCZI_ROOT to shared libCZI, or install vcpkg and set VCPKG_ROOT.' }

    $installed = Join-Path $cache 'vcpkg_installed'
    Invoke-BuildTool $vcpkg @('install', '--triplet=x64-windows', "--x-manifest-root=$root\native\windows",
                              "--x-install-root=$installed") | Out-Host
    return Join-Path $installed 'x64-windows'
}

function Copy-BuildNotices([string]$Source, [string]$Name, [string[]]$Files) {
    $target = Join-Path $stage "notices\$Name"
    foreach ($file in $Files) {
        $notice = Join-Path $Source $file
        if (Test-Path -LiteralPath $notice) {
            [void][IO.Directory]::CreateDirectory($target)
            Copy-Item -LiteralPath $notice -Destination $target -Recurse
        }
    }
}

$configuration = if ($Dev) { 'Debug' } else { 'Release' }
# The shared libCZI interface passes STL objects. Match the release port's C++
# runtime and iterator ABI even when building the viewer in development mode.
$nativeConfig = if ($Dev) { 'RelWithDebInfo' } else { 'Release' }
$czi = if ($Nd2Only) { 'OFF' } else { 'ON' }
$external = if ($ExternalSdk) { 'ON' } else { 'OFF' }
$sdk = if ($env:ND2SDK_ROOT) { (Resolve-Path -LiteralPath $env:ND2SDK_ROOT).Path }
       elseif ($ExternalSdk) { '' }
       else { Join-Path $env:ProgramFiles 'nd2readsdk-shared' }
if ($sdk -and -not (Test-Path -LiteralPath $sdk -PathType Container)) {
    throw 'Install the shared Nikon SDK, set ND2SDK_ROOT to its unpacked directory or use -ExternalSdk.'
}
$app = Join-Path $build 'nd2-viewer.exe'
$marker = Join-Path $build '.complete'
$runtimeList = Join-Path $build '.windows-runtime'
$stage = Join-Path $build ('.stage.' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($stage)
$originalPath = $env:PATH
$originalInclude = $env:INCLUDE
$originalSdk = $env:ND2SDK_ROOT
$originalToolchain = $env:BLOOD_TOOLCHAIN
$originalCohort = $env:BLOOD_TEST_COHORT
$originalVerdict = $env:BLOOD_NO_VERDICT_CACHE
$caller = Get-Location
Push-Location
try {
    if ($originalSdk) { $env:ND2SDK_ROOT = $sdk }
    if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker -Force }
    $cziRoot = if ($Nd2Only) { '' } else { Resolve-CziPrefix }
    $native = Join-Path $build 'native'
    $configure = @('-S', (Join-Path $root 'native'), '-B', $native, "-DCMAKE_BUILD_TYPE=$nativeConfig",
                   "-DND2SDK_ROOT:PATH=$sdk", "-DND2_EXTERNAL_SDK:BOOL=$external",
                   "-DND2_WITH_CZI=$czi", "-DLIBCZI_ROOT:PATH=$cziRoot")
    if (-not $env:CMAKE_GENERATOR -or $env:CMAKE_GENERATOR -like 'Visual Studio*') {
        $configure += @('-A', 'x64')
    }
    Invoke-BuildTool cmake $configure
    Invoke-BuildTool cmake @('--build', $native, '--config', $nativeConfig, '--parallel')
    Invoke-BuildTool cmake @('--install', $native, '--config', $nativeConfig, '--prefix', $stage)

    # Remove only previously installed DLLs, leaving other build products alone.
    if (Test-Path -LiteralPath $runtimeList) {
        foreach ($line in Get-Content -LiteralPath $runtimeList) {
            if ($line -notmatch '^(bridge|nikon|czi) ([^\\/:]+\.dll)$') { throw 'Invalid .windows-runtime entry.' }
            $old = Join-Path $build $Matches[2]
            if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force }
        }
    }
    [void][IO.Directory]::CreateDirectory((Join-Path $build 'lib'))
    Copy-Item -LiteralPath (Join-Path $stage 'lib\nd2bridge.lib') -Destination (Join-Path $build 'lib') -Force
    Get-ChildItem -LiteralPath $stage -Filter '*.dll' -File | Copy-Item -Destination $build -Force
    Copy-Item -LiteralPath (Join-Path $stage '.windows-runtime') -Destination $runtimeList -Force
    if ($BridgeOnly) { return }

    $env:BLOOD_TOOLCHAIN = 'local'
    $blood = Resolve-BloodCompiler
    Set-Location -LiteralPath $root
    Invoke-BuildTool $blood @('--version')
    Invoke-BuildTool $blood @('pkg', 'fetch')
    # Scope the UCRT compatibility header to Blood's native UI compilation.
    $env:INCLUDE = Get-BloodIncludePath
    if ($Test) {
        Invoke-BuildTool $blood @('check')
        $env:PATH = "$build;$originalPath"
        $env:BLOOD_TEST_COHORT = '0'
        $env:BLOOD_NO_VERDICT_CACHE = '1'
        Invoke-BuildTool $blood @('--db', (Join-Path $build 'test-store'), 'test')
        $env:PATH = $originalPath
    }
    $arguments = @('build')
    if ($Dev) { $arguments += '--dev' }
    $arguments += @('-o', (Join-Path $stage 'nd2-viewer.exe'))
    Invoke-BuildTool $blood $arguments
    $env:INCLUDE = $originalInclude

    $compilerDir = Split-Path -Parent $blood
    if (-not (Test-Path -LiteralPath (Join-Path $compilerDir 'LICENSE'))) { $compilerDir = Split-Path -Parent $compilerDir }
    [void][IO.Directory]::CreateDirectory((Join-Path $stage 'notices'))
    Copy-BuildNotices $compilerDir 'blood' @('LICENSE', 'THIRD-PARTY-NOTICES.md', 'UNICODE-LICENSE.txt')
    if (-not $Nd2Only) {
        $ports = @('libczi', 'libjpeg-turbo', 'zstd', 'eigen3')
        if ((Get-Content -LiteralPath $runtimeList) -contains 'czi spng.dll') {
            $ports += 'libspng', 'zlib'
        }
        foreach ($port in $ports) {
            Copy-BuildNotices (Join-Path $cziRoot "share\$port") $port @('copyright', 'COPYING', 'LICENSES', 'THIRD_PARTY_LICENSES.txt')
        }
    }
    $notices = Join-Path $build 'notices'
    if (Test-Path -LiteralPath $notices) { Remove-Item -LiteralPath $notices -Recurse -Force }
    Move-Item -LiteralPath (Join-Path $stage 'notices') -Destination $notices
    Move-Item -LiteralPath (Join-Path $stage 'nd2-viewer.exe') -Destination $app -Force
    Invoke-BuildTool $app @('--help') | Out-Null
    Set-Content -LiteralPath $marker -Value "$version $czi $configuration" -Encoding utf8NoBOM
    Write-Host "Built $app ($configuration)"
    if ($Run) {
        Set-Location -LiteralPath $caller.Path
        Invoke-BuildTool $app $ViewerArgs
    }
} finally {
    Pop-Location
    $env:PATH = $originalPath
    $env:INCLUDE = $originalInclude
    $env:ND2SDK_ROOT = $originalSdk
    $env:BLOOD_TOOLCHAIN = $originalToolchain
    $env:BLOOD_TEST_COHORT = $originalCohort
    $env:BLOOD_NO_VERDICT_CACHE = $originalVerdict
    Remove-Item -LiteralPath $stage -Recurse -Force
}
