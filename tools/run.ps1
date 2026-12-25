#!/usr/bin/env pwsh
# Run the desktop front end with the Qt and MinGW runtime on PATH.
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$desktop = Split-Path -Parent $here

$qt = $env:QUOIN_QT_HOME
$mingw = $env:QUOIN_MINGW_HOME

if (-not $qt) { throw 'Set QUOIN_QT_HOME to the Qt installation root.' }
if (-not $mingw) { throw 'Set QUOIN_MINGW_HOME to the MinGW installation root.' }

$env:Path = "$qt\bin;$mingw\bin;$env:Path"

$exe = "$desktop\out\qt\quoin_desktop.exe"
if (-not (Test-Path $exe)) { throw "not built: $exe" }

& $exe @args
exit $LASTEXITCODE
