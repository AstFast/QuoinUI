#!/usr/bin/env pwsh
# Build the desktop Qt front end against the Qt install on this machine.
# Paths are caller-supplied in spirit: edit the four variables, not the code.
[CmdletBinding()]
param(
    [ValidateSet('Debug', 'Release')]
    [string] $Profile = 'Release'
)

$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$desktop = Split-Path -Parent $here
Import-Module (Join-Path $desktop 'build/QtToolchain.psm1') -Force
$toolchain = Resolve-QtToolchain
$qt = $toolchain.QtHome
$mingw = $toolchain.MinGWHome
$cmake = $toolchain.CMake
$ninja = $toolchain.Ninja
$windeployqt = $toolchain.Windeployqt
Write-Host "Qt installation: $qt"
Write-Host "MinGW toolchain: $mingw"

$env:Path = "$qt\bin;$mingw\bin;$env:Path"

$qtSource = Join-Path $desktop 'apps/qt/qt'
$qtBuild = Join-Path $desktop 'out/qt'
Push-Location $qtSource
try {
    & $cmake -S . -B $qtBuild -G Ninja "-DCMAKE_BUILD_TYPE=$Profile" `
        -DCMAKE_PREFIX_PATH="$qt" `
        -DCMAKE_C_COMPILER="$mingw\bin\gcc.exe" `
        -DCMAKE_CXX_COMPILER="$mingw\bin\g++.exe" `
        -DCMAKE_MAKE_PROGRAM="$ninja"
    if ($LASTEXITCODE -ne 0) { throw "CMake configure failed ($LASTEXITCODE)" }

    & $cmake --build $qtBuild
    if ($LASTEXITCODE -ne 0) { throw "Build failed ($LASTEXITCODE)" }
} finally {
    Pop-Location
}

$exe = Join-Path $qtBuild 'quoin_desktop.exe'
$deploymentMode = if ($Profile -eq 'Debug') { '--debug' } else { '--release' }
& $windeployqt $deploymentMode --compiler-runtime --qmldir (Join-Path $qtSource 'qml') $exe
if ($LASTEXITCODE -ne 0) { throw "Qt deployment failed ($LASTEXITCODE)" }

Write-Host "Built and deployed: $exe"
