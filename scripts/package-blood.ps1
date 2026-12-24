#requires -Version 7.0
<#
.SYNOPSIS
Package the last successful Windows x64 release build into a ZIP and SHA-256 file.
.DESCRIPTION
The default archive uses an external Nikon SDK. For a local, self-contained
copy, use -IncludeNikonRuntime. This produces a distinct -with-sdk archive.
#>
[CmdletBinding()]
param(
    [string]$OutputDir = (Join-Path $PSScriptRoot '../dist'),
    [switch]$IncludeNikonRuntime
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$build = Join-Path $PSScriptRoot '../build-blood'
$marker = Join-Path $build '.complete'
if (!(Test-Path -LiteralPath $marker -PathType Leaf) -or
    (Get-Content -LiteralPath $marker -Raw).Trim() -notmatch '^([0-9]+\.[0-9]+\.[0-9]+) (ON|OFF) Release$') {
    throw 'Run scripts/build-blood.ps1 without -Dev or -BridgeOnly before packaging.'
}
$name = "nd2-viewer-$($Matches[1])-windows-x64"
$czi = $Matches[2] -eq 'ON'
if (!$czi) { $name += '-nd2-only' }
if ($IncludeNikonRuntime) { $name += '-with-sdk' }

# A reused build directory can contain old DLLs as well as the SDK. Only
# publish the current CMake manifest and keep each dependency class distinct.
$runtime = @{}
foreach ($entry in Get-Content -LiteralPath (Join-Path $build '.windows-runtime')) {
    if ($entry -notmatch '^(bridge|czi|nikon) ([^/\\:]+\.dll)$') {
        throw "Invalid Windows runtime manifest entry '$entry'."
    }
    $kind, $dll = $Matches[1], $Matches[2]
    if ($runtime.ContainsKey($dll) -or
        ($kind -eq 'bridge' -and $dll -ne 'nd2bridge.dll') -or
        ($kind -eq 'czi' -and (!$czi -or $dll -notin 'libCZI.dll','turbojpeg.dll','spng.dll','libz.dll','zstd.dll','libzstd.dll'))) {
        throw "Unexpected or duplicate runtime '$entry'."
    }
    $runtime[$dll] = $kind
}
if ($runtime['nd2bridge.dll'] -ne 'bridge' -or ($czi -and $runtime['libCZI.dll'] -ne 'czi') -or
    (($runtime['spng.dll'] -eq 'czi') -ne ($runtime['libz.dll'] -eq 'czi')) -or
    ($IncludeNikonRuntime -and ($runtime['nd2readsdk-shared.dll'] -ne 'nikon' -or
                                $runtime['limfile-shared.dll'] -ne 'nikon'))) {
    throw 'Incomplete Windows runtime manifest. Rebuild before packaging.'
}

$output = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir))
$stage = Join-Path $output.FullName ".package-$([guid]::NewGuid())"
$app = Join-Path $stage $name
$cleanup = $true

function Copy-ProjectNotice([string]$File) {
    $source = Join-Path $PSScriptRoot "../notices/$File"
    if (!(Test-Path -LiteralPath $source -PathType Leaf) -or !(Get-Item -LiteralPath $source).Length) {
        throw "Missing project notice '$File'."
    }
    $target = Join-Path $app "notices/$File"
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
    Copy-Item -LiteralPath $source -Destination $target
}

try {
    $null = [IO.Directory]::CreateDirectory($app)
    Copy-Item -LiteralPath (Join-Path $build 'nd2-viewer.exe') -Destination $app
    foreach ($dll in $runtime.Keys) {
        if ($runtime[$dll] -eq 'nikon' -and !$IncludeNikonRuntime) { continue }
        Copy-Item -LiteralPath (Join-Path $build $dll) -Destination $app
    }

    $notices = Join-Path $build 'notices'
    foreach ($file in 'LICENSE','THIRD-PARTY-NOTICES.md','UNICODE-LICENSE.txt') {
        if (!(Test-Path -LiteralPath (Join-Path $notices "blood/$file") -PathType Leaf)) {
            throw "Missing Blood notice '$file'."
        }
    }
    if ($czi -and !(Test-Path -LiteralPath (Join-Path $notices 'libczi/copyright') -PathType Leaf) -and
        !(Test-Path -LiteralPath (Join-Path $notices 'libczi/COPYING') -PathType Leaf)) {
        throw 'Missing libCZI notices. Check LIBCZI_ROOT/share/libczi and rebuild.'
    }
    if ($runtime['spng.dll'] -eq 'czi') {
        foreach ($port in 'libspng', 'zlib') {
            $copyright = Join-Path $notices "$port/copyright"
            if (!(Test-Path -LiteralPath $copyright -PathType Leaf) -or !(Get-Item -LiteralPath $copyright).Length) {
                throw "Missing $port notice. Check LIBCZI_ROOT/share/$port and rebuild."
            }
        }
    }
    Copy-Item -LiteralPath $notices -Destination $app -Recurse
    if ($czi) {
        # vcpkg's copyright includes COPYING, but omits the full GPLv3.
        Copy-ProjectNotice 'libczi/NOTICE.txt'
        Copy-ProjectNotice 'libczi/LICENSES/LGPL-3.0-or-later.txt'
    }

    $sdk = if ($IncludeNikonRuntime) {
        Copy-ProjectNotice 'nd2-runtime/NOTICE.txt'
        Copy-ProjectNotice 'nd2-runtime/CODECS.txt'
        'This local package includes the Nikon runtime. Check redistribution rights before sharing it.'
    } else {
        'For ND2 images, install the x64 Nikon shared SDK in %ProgramFiles%\nd2readsdk-shared or set ND2SDK_ROOT to its installation directory containing bin\nd2readsdk-shared.dll.'
    }
    @"
ND2 Viewer for Windows x64

Extract the entire ZIP before launching nd2-viewer.exe. Keep the DLLs beside the executable.
Use Windows 10 or 11 with AVX2, Direct3D 12 and the Microsoft Visual C++ x64 Redistributable.

$sdk

For MP4 export, set FFMPEG to the full path of ffmpeg.exe with libx264 support, or add it to PATH.
Third-party notices are in the notices folder.
"@ | Set-Content -LiteralPath (Join-Path $app 'README.txt') -Encoding utf8

    # A developer's PATH must not hide a missing dependency in the payload.
    $start = [Diagnostics.ProcessStartInfo]::new((Join-Path $app 'nd2-viewer.exe'))
    $start.UseShellExecute = $false
    $start.RedirectStandardError = $true
    $start.WorkingDirectory = $app
    $start.Environment['PATH'] = "$env:SystemRoot\System32;$env:SystemRoot"
    $null = $start.Environment.Remove('ND2SDK_ROOT')
    foreach ($mode in '--help','--inspect') {
        $start.ArgumentList.Clear()
        $start.ArgumentList.Add($mode)
        if ($mode -eq '--inspect') {
            if (!$IncludeNikonRuntime) { break }
            # --help skips the lazy SDK loader. Only a working reader reaches file open.
            $start.Environment['ND2SDK_ROOT'] = $app
            $start.ArgumentList.Add((Join-Path $stage 'missing.nd2'))
        }
        $process = [Diagnostics.Process]::Start($start)
        try {
            $stderr = $process.StandardError.ReadToEndAsync()
            if (!$process.WaitForExit(30000)) {
                $process.Kill($true)
                throw "Packaged viewer $mode timed out."
            }
            $message = $stderr.GetAwaiter().GetResult().TrimEnd([char[]]"`r`n")
            if ($mode -eq '--help' -and $process.ExitCode -ne 0) {
                throw "Packaged viewer failed to start ($($process.ExitCode)). $message"
            }
            if ($mode -eq '--inspect' -and ($process.ExitCode -ne 1 -or
                $message -cne 'The Nikon SDK could not open this ND2 file.')) {
                throw "Packaged Nikon SDK probe failed (exit $($process.ExitCode)) in $app. $message"
            }
        } finally {
            $process.Dispose()
        }
    }

    $zip = Join-Path $stage "$name.zip"
    [IO.Compression.ZipFile]::CreateFromDirectory($app, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $name.zip" | Set-Content -LiteralPath "$zip.sha256" -Encoding ascii
    $target = Join-Path $output.FullName "$name.zip"
    foreach ($path in $target,"$target.sha256") {
        if ((Test-Path -LiteralPath $path) -and
            ([IO.File]::GetAttributes($path) -band ([IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint))) {
            throw "Cannot replace a directory or link at $path."
        }
    }
    # Both renames stay on one volume. Restore the ZIP if the second fails.
    $previous = Join-Path $stage 'previous.zip'
    if ([IO.File]::Exists($target)) { [IO.File]::Copy($target, $previous) }
    [IO.File]::Move($zip, $target, $true)
    try {
        [IO.File]::Move("$zip.sha256", "$target.sha256", $true)
    } catch {
        if ([IO.File]::Exists($previous)) {
            $cleanup = $false
            [IO.File]::Move($previous, $target, $true)
            $cleanup = $true
        } else {
            [IO.File]::Delete($target)
        }
        throw
    }
    Write-Host "Created $target and $target.sha256"
} finally {
    if ($cleanup) { Remove-Item -LiteralPath $stage -Force -Recurse }
    else { Write-Warning "Could not restore $target. Previous ZIP retained at $previous." }
}
