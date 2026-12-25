param([string]$QtBin = '', [string]$Report = '')
$ErrorActionPreference = 'Stop'
$uiRoot = Split-Path -Parent $PSScriptRoot
$imports = Join-Path $uiRoot 'out/qt/ui-test-imports'
$module = Join-Path $imports 'Quoin'
New-Item -ItemType Directory -Force -Path $module | Out-Null
$types = @('Theme', 'LibraryView', 'HandsetView', 'DeviceFields', 'ToggleSwitch', 'Segmented')
foreach ($type in $types) {
    $file = "$type.qml"
    Copy-Item -LiteralPath (Join-Path $uiRoot "apps/qt/qt/qml/$file") -Destination $module -Force
}
$moduleLines = @('module Quoin', 'singleton Theme 1.0 Theme.qml')
foreach ($type in $types | Where-Object { $_ -ne 'Theme' }) { $moduleLines += "$type 1.0 $type.qml" }
$moduleLines |
    Set-Content -LiteralPath (Join-Path $module 'qmldir') -Encoding utf8
if ($QtBin) {
    $runner = Join-Path $QtBin 'qmltestrunner.exe'
} else {
    $runner = (Get-Command qmltestrunner -ErrorAction Stop).Source
}
$runnerArgs = @('-platform', 'offscreen', '-input', (Join-Path $uiRoot 'apps/qt/qt/tests'), '-import', $imports)
if ($Report) { $runnerArgs += @('-o', "$Report,txt") }
$previousStyle = $env:QT_QUICK_CONTROLS_STYLE
try {
    $env:QT_QUICK_CONTROLS_STYLE = 'Material'
    & $runner @runnerArgs
    $result = $LASTEXITCODE
} finally { $env:QT_QUICK_CONTROLS_STYLE = $previousStyle }
exit $result
