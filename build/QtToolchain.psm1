Set-StrictMode -Version Latest

function Find-ConfiguredExecutable {
    param(
        [Parameter(Mandatory)][string[]] $Names,
        [string[]] $EnvironmentNames = @(),
        [switch] $EnvironmentOnly
    )

    foreach ($environmentName in $EnvironmentNames) {
        $value = [Environment]::GetEnvironmentVariable($environmentName)
        if (-not $value) { continue }

        if (Test-Path -LiteralPath $value -PathType Leaf) {
            return (Resolve-Path -LiteralPath $value).Path
        }
        if (-not (Test-Path -LiteralPath $value -PathType Container)) { continue }

        foreach ($name in $Names) {
            foreach ($candidate in @((Join-Path $value $name), (Join-Path $value "bin/$name"))) {
                if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                    return (Resolve-Path -LiteralPath $candidate).Path
                }
            }
        }
    }

    if (-not $EnvironmentOnly) {
        foreach ($name in $Names) {
            $command = Get-Command $name -ErrorAction SilentlyContinue
            if ($command -and $command.Source) { return $command.Source }
        }
    }
    return $null
}

function Find-QtDeploymentTool {
    $environmentNames = @('QUOIN_QT_HOME', 'QTDIR', 'QT_HOME', 'QT_ROOT', 'QT_DIR', 'QT_BIN_DIR', 'Qt6_DIR', 'Qt6_ROOT')
    foreach ($environmentName in $environmentNames) {
        $candidate = [Environment]::GetEnvironmentVariable($environmentName)
        for ($depth = 0; $candidate -and $depth -lt 5; $depth++) {
            if (Test-Path -LiteralPath $candidate -PathType Container) {
                foreach ($name in @('windeployqt.exe', 'windeployqt6.exe')) {
                    $tool = Join-Path $candidate "bin/$name"
                    if (Test-Path -LiteralPath $tool -PathType Leaf) {
                        return (Resolve-Path -LiteralPath $tool).Path
                    }
                }
            }
            $parent = Split-Path -Parent $candidate
            if (-not $parent -or $parent -eq $candidate) { break }
            $candidate = $parent
        }
    }

    foreach ($name in @('windeployqt.exe', 'windeployqt6.exe')) {
        $command = Get-Command $name -ErrorAction SilentlyContinue
        if ($command -and $command.Source) { return $command.Source }
    }

    $roots = [System.Collections.Generic.List[string]]::new()
    foreach ($drive in Get-PSDrive -PSProvider FileSystem) {
        $roots.Add((Join-Path $drive.Root 'Qt'))
    }
    foreach ($programFiles in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($programFiles) { $roots.Add((Join-Path $programFiles 'Qt')) }
    }
    foreach ($root in ($roots | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        $candidates = [System.Collections.Generic.List[string]]::new()
        $candidates.Add($root)
        $levels = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'Tools' })
        foreach ($level in $levels) {
            $candidates.Add($level.FullName)
            Get-ChildItem -LiteralPath $level.FullName -Directory -ErrorAction SilentlyContinue |
                ForEach-Object { $candidates.Add($_.FullName) }
        }
        foreach ($candidate in $candidates) {
            foreach ($name in @('windeployqt.exe', 'windeployqt6.exe')) {
                $tool = Join-Path $candidate "bin/$name"
                if (Test-Path -LiteralPath $tool -PathType Leaf) {
                    return (Resolve-Path -LiteralPath $tool).Path
                }
            }
        }
    }
    return $null
}

function Get-ToolHome {
    param([Parameter(Mandatory)][string] $Executable)
    return (Split-Path -Parent (Split-Path -Parent $Executable))
}

function Find-MinGWCompiler {
    $compiler = Find-ConfiguredExecutable `
        -Names @('g++.exe', 'gcc.exe') `
        -EnvironmentNames @('QUOIN_MINGW_HOME', 'MINGW_HOME', 'MINGW_ROOT', 'MINGW_PREFIX', 'MINGW_DIR') `
        -EnvironmentOnly
    return $compiler
}

function Resolve-QtToolchain {
    $deploy = Find-QtDeploymentTool
    if (-not $deploy) {
        throw "Qt deployment tool not found. Set QUOIN_QT_HOME or QTDIR, or add Qt's bin directory to PATH."
    }
    $qtHome = Get-ToolHome -Executable $deploy

    $compiler = Find-MinGWCompiler
    if (-not $compiler) {
        $qtBase = Split-Path -Parent (Split-Path -Parent $qtHome)
        $tools = Join-Path $qtBase 'Tools'
        if (Test-Path -LiteralPath $tools -PathType Container) {
            $compiler = Get-ChildItem -LiteralPath $tools -Directory -Filter 'mingw*' |
                Sort-Object Name -Descending |
                ForEach-Object { Join-Path $_.FullName 'bin/g++.exe' } |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
                Select-Object -First 1
        }
    }
    if (-not $compiler) {
        $compiler = Find-ConfiguredExecutable -Names @('g++.exe', 'gcc.exe')
    }
    if (-not $compiler) {
        throw "MinGW compiler not found. Set QUOIN_MINGW_HOME or add MinGW's bin directory to PATH."
    }
    $mingwHome = Get-ToolHome -Executable $compiler

    $cmake = Find-ConfiguredExecutable `
        -Names @('cmake.exe', 'cmake') `
        -EnvironmentNames @('QUOIN_CMAKE_EXE', 'CMAKE_EXE', 'CMAKE_HOME')
    $ninja = Find-ConfiguredExecutable `
        -Names @('ninja.exe', 'ninja') `
        -EnvironmentNames @('QUOIN_NINJA_EXE', 'NINJA_EXE', 'NINJA_HOME')

    $qtBase = Split-Path -Parent (Split-Path -Parent $qtHome)
    $tools = Join-Path $qtBase 'Tools'
    if ((-not $cmake -or -not $ninja) -and (Test-Path -LiteralPath $tools -PathType Container)) {
        if (-not $cmake) {
            $cmake = Get-ChildItem -LiteralPath $tools -Filter 'cmake.exe' -File -Recurse -ErrorAction SilentlyContinue |
                Select-Object -First 1 -ExpandProperty FullName
        }
        if (-not $ninja) {
            $ninja = Get-ChildItem -LiteralPath $tools -Filter 'ninja.exe' -File -Recurse -ErrorAction SilentlyContinue |
                Select-Object -First 1 -ExpandProperty FullName
        }
    }

    if (-not $cmake) { throw 'CMake not found. Add it to PATH or set QUOIN_CMAKE_EXE.' }
    if (-not $ninja) { throw 'Ninja not found. Add it to PATH or set QUOIN_NINJA_EXE.' }

    return [pscustomobject]@{
        QtHome = $qtHome
        MinGWHome = $mingwHome
        CMake = $cmake
        Ninja = $ninja
        Windeployqt = $deploy
    }
}

Export-ModuleMember -Function Resolve-QtToolchain
