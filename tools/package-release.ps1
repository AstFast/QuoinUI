[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Version,
    [ValidateSet('windows', 'web')][string[]] $Platform = @('windows', 'web'),
    [string] $Target = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'out'
$release = Join-Path $out "release/v$Version"
if (Test-Path -LiteralPath $release) {
    if (Get-ChildItem -LiteralPath $release -Force | Select-Object -First 1) {
        throw "release output already exists: $release"
    }
}

$targetRoot = Join-Path $out 'cargo'
if ($Target) { $targetRoot = Join-Path $targetRoot $Target }
$cargo = Join-Path $targetRoot 'release'
$qt = Join-Path $out 'qt'
if ($Platform -contains 'windows') {
    foreach ($path in @(
        (Join-Path $qt 'quoin_desktop.exe'),
        (Join-Path $cargo 'quoin.exe'),
        (Join-Path $cargo 'quoin_libretro.dll'),
        (Join-Path $root 'crates/libretro/quoin_libretro.info')
    )) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "missing Windows release input: $path"
        }
    }
}
if ($Platform -contains 'web' -and -not (Test-Path -LiteralPath (Join-Path $out 'web/index.html') -PathType Leaf)) {
    throw "missing Web release input: $(Join-Path $out 'web/index.html')"
}
New-Item -ItemType Directory -Force -Path $release | Out-Null

if ($Platform -contains 'windows') {
    $stage = Join-Path $release "Quoin-$Version-Windows-x64"
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    foreach ($path in @(
        (Join-Path $qt 'quoin_desktop.exe'),
        (Join-Path $qt 'qt.conf'),
        (Join-Path $cargo 'quoin.exe'),
        (Join-Path $cargo 'quoin_libretro.dll'),
        (Join-Path $root 'crates/libretro/quoin_libretro.info'),
        (Join-Path $root 'README.md'),
        (Join-Path $root 'LICENSE')
    )) {
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            Copy-Item -LiteralPath $path -Destination $stage
        }
    }
    foreach ($dll in Get-ChildItem -LiteralPath $qt -File -Filter '*.dll') {
        Copy-Item -LiteralPath $dll.FullName -Destination $stage
    }
    # Only deployment directories belong in a release. The build tree can also contain
    # application data, test workspaces and generated metadata with host paths.
    $runtimeDirs = @('generic', 'iconengines', 'imageformats', 'networkinformation', 'platforms',
        'qml', 'qmltooling', 'sqldrivers', 'styles', 'tls', 'translations')
    foreach ($name in $runtimeDirs) {
        $source = Join-Path $qt $name
        if (Test-Path -LiteralPath $source -PathType Container) {
            Copy-Item -LiteralPath $source -Destination $stage -Recurse
        }
    }
    foreach ($doc in @('Credit.md', 'DISCLAIMER.txt')) {
        $source = Join-Path $root "docs/$doc"
        if (Test-Path -LiteralPath $source -PathType Leaf) {
            $docs = Join-Path $stage 'docs'
            New-Item -ItemType Directory -Force -Path $docs | Out-Null
            Copy-Item -LiteralPath $source -Destination $docs
        }
    }
    $zip = Join-Path $release "Quoin-$Version-Windows-x64.zip"
    Compress-Archive -Path $stage -DestinationPath $zip -CompressionLevel Optimal
    Write-Host "Windows package: $zip"
}

if ($Platform -contains 'web') {
    $web = Join-Path $out 'web'
    $zip = Join-Path $release "Quoin-$Version-Web.zip"
    Compress-Archive -Path (Join-Path $web '*') -DestinationPath $zip -CompressionLevel Optimal
    Write-Host "Web package: $zip"
}

$sumPath = Join-Path $release 'SHA256SUMS.txt'
Get-ChildItem -LiteralPath $release -File -Filter '*.zip' |
    Sort-Object Name |
    ForEach-Object {
        $hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        "$hash  $($_.Name)"
    } | Set-Content -LiteralPath $sumPath -Encoding ascii
Write-Host "Release packages: $release"
