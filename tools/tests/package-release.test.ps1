$ErrorActionPreference = 'Stop'
$tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$fixture = Join-Path $tempRoot ('quoin-package-test-' + [guid]::NewGuid().ToString('N'))
try {
    $files = @(
        'out/qt/quoin_desktop.exe', 'out/qt/qt.conf', 'out/qt/Qt6Core.dll',
        'out/qt/platforms/qwindows.dll', 'out/qt/qml/QtQuick/qmldir',
        'out/cargo/x86_64-pc-windows-gnu/release/quoin.exe',
        'out/cargo/x86_64-pc-windows-gnu/release/quoin_libretro.dll',
        'crates/libretro/quoin_libretro.info', 'README.md', 'LICENSE'
    )
    foreach ($name in $files) {
        $path = Join-Path $fixture $name
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
        [System.IO.File]::WriteAllText($path, 'synthetic deployment input')
    }
    $privateFiles = @('data/private-save.dat', 'workspace-self-test/settings.json',
        '.qt/local-build-metadata.json', 'future-build-directory/host-path.txt')
    foreach ($name in $privateFiles) {
        $path = Join-Path $fixture "out/qt/$name"
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
        [System.IO.File]::WriteAllText($path, 'private fixture must remain outside the archive')
    }
    $tools = Join-Path $fixture 'tools'
    New-Item -ItemType Directory -Path $tools | Out-Null
    $script = Join-Path $tools 'package-release.ps1'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../package-release.ps1') -Destination $script
    & $script -Version '0.0.2' -Platform windows -Target x86_64-pc-windows-gnu

    $zip = Join-Path $fixture 'out/release/v0.0.2/Quoin-0.0.2-Windows-x64.zip'
    $archive = [System.IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $entries = @($archive.Entries | ForEach-Object { $_.FullName.Replace('\', '/') })
        foreach ($required in @('platforms/qwindows.dll', 'qml/QtQuick/qmldir',
                'quoin_desktop.exe', 'quoin.exe', 'quoin_libretro.dll', 'Qt6Core.dll')) {
            if (-not ($entries | Where-Object { $_.EndsWith('/' + $required) })) {
                throw "Missing runtime input in the archive: $required"
            }
        }
        if ($entries | Where-Object { $_ -match '/(?:data|workspace-self-test|\.qt|future-build-directory)/' }) {
            throw 'Release archive contains application data or build metadata.'
        }
    } finally {
        $archive.Dispose()
    }
    foreach ($name in $privateFiles) {
        $path = Join-Path $fixture "out/qt/$name"
        if ([System.IO.File]::ReadAllText($path) -ne 'private fixture must remain outside the archive') {
            throw 'Packaging changed a source fixture.'
        }
    }
    Write-Host 'Release archive boundary test passed.'
} finally {
    $resolved = [System.IO.Path]::GetFullPath($fixture)
    if ((Split-Path -Parent $resolved).TrimEnd('\', '/') -ne $tempRoot.TrimEnd('\', '/') -or
        (Split-Path -Leaf $resolved) -notlike 'quoin-package-test-*') {
        throw 'Refusing to remove an unexpected test directory.'
    }
    if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
