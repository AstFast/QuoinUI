Set-StrictMode -Version Latest

function Invoke-External {
    param(
        [Parameter(Mandatory)][string] $Executable,
        [string[]] $Arguments = @(),
        [Parameter(Mandatory)][string] $WorkingDirectory
    )
    Push-Location $WorkingDirectory
    try {
        & $Executable @Arguments
        if ($LASTEXITCODE -ne 0) {
            throw "$Executable exited with $LASTEXITCODE"
        }
    } finally {
        Pop-Location
    }
}

function Get-CargoOptions {
    param(
        [ValidateSet('debug', 'release')][string] $Profile = 'release',
        [string[]] $Features = @(),
        [switch] $AllFeatures,
        [switch] $NoDefaultFeatures,
        [int] $Jobs = 0,
        [string] $Target = '',
        [switch] $Locked,
        [switch] $Offline
    )
    $options = @()
    if ($Profile -eq 'release') {
        $options += '--release'
    } else {
        $options += @('--profile', 'dev')
    }
    if ($AllFeatures) {
        $options += '--all-features'
    } elseif ($Features.Count -gt 0) {
        $options += @('--features', ($Features -join ','))
    }
    if ($NoDefaultFeatures) {
        $options += '--no-default-features'
    }
    if ($Jobs -gt 0) {
        $options += @('--jobs', ([string]$Jobs))
    }
    if ($Target) {
        $options += @('--target', $Target)
    }
    if ($Locked) {
        $options += '--locked'
    }
    if ($Offline) {
        $options += '--offline'
    }
    return @($options)
}

function Invoke-BinaryBuild {
    param(
        [Parameter(Mandatory)][string] $Root,
        [ValidateSet('debug', 'release')][string] $Profile = 'release',
        [string[]] $Features = @(),
        [switch] $AllFeatures,
        [switch] $NoDefaultFeatures,
        [int] $Jobs = 0,
        [string] $Target = '',
        [switch] $Locked,
        [switch] $Offline
    )
    # The binary is its own package. Building at the workspace root would build
    # only the `quoin` library, because that is the workspace's default member;
    # `quoin.exe`, its `ui` feature and the feature forwarding all live in
    # `quoin-cli`, so name that package explicitly.
    $arguments = @('build', '-p', 'quoin-cli') + (Get-CargoOptions -Profile $Profile -Features $Features `
        -AllFeatures:$AllFeatures -NoDefaultFeatures:$NoDefaultFeatures -Jobs $Jobs `
        -Target $Target -Locked:$Locked -Offline:$Offline)
    Invoke-External -Executable 'cargo' -Arguments $arguments -WorkingDirectory $Root
}

function Invoke-CoreBuild {
    param(
        [Parameter(Mandatory)][string] $Root,
        [ValidateSet('debug', 'release')][string] $Profile = 'release',
        [int] $Jobs = 0,
        [string] $Target = '',
        [switch] $Locked,
        [switch] $Offline
    )
    # A workspace member, so `-p` is enough. Unlike the command line package,
    # the core has no features of its own; those switches must not be forwarded.
    $arguments = @('build', '-p', 'quoin_libretro') + (Get-CargoOptions -Profile $Profile -Jobs $Jobs `
        -Target $Target -Locked:$Locked -Offline:$Offline)
    Invoke-External -Executable 'cargo' -Arguments $arguments -WorkingDirectory $Root
}

function Invoke-WebBuild {
    param(
        [Parameter(Mandatory)] $Environment,
        [ValidateSet('debug', 'release')][string] $Profile = 'release',
        [string[]] $Features = @(),
        [switch] $NoDefaultFeatures,
        [switch] $Locked,
        [switch] $Offline
    )
    if (-not $Environment.WasmTarget) {
        Write-Warning 'wasm32-unknown-unknown is not installed; skipped the Web build'
        return 'SKIPPED (wasm32-unknown-unknown is not installed)'
    }
    if (-not $Environment.Npm) {
        Write-Warning 'npm is not installed; skipped the Web build'
        return 'SKIPPED (npm is not installed)'
    }
    if (-not $Environment.WasmPack -or -not $Environment.WasmBindgen) {
        Write-Warning 'wasm-pack or wasm-bindgen is missing; skipped the Web build'
        return 'SKIPPED (run: cargo install wasm-pack; cargo install wasm-bindgen-cli --version 0.2.130)'
    }
    # `npm run dev` and `npm run build` set nothing, so the C toolchain bindings `ring` needs for
    # wasm32 are applied here as environment variables rather than assumed from the initializer.
    if ($Environment.LlvmBin) {
        $env:PATH = "$($Environment.LlvmBin);$env:PATH"
    }
    if ($Environment.Clang) {
        $env:CC_wasm32_unknown_unknown = $Environment.Clang
    }
    if ($Environment.LlvmAr) {
        $env:AR_wasm32_unknown_unknown = $Environment.LlvmAr
    } else {
        Write-Warning 'llvm-ar is missing; a wasm32 build of ring may fail'
    }
    # wasm-pack reads the crate's own dependency line, which already names `jit` and `jit-wasm`,
    # so the root build's feature switches have nothing to bind to here.
    if ($Features.Count -gt 0 -or $NoDefaultFeatures -or $Locked -or $Offline) {
        Write-Warning 'the Web bundle takes its cargo features from apps/web/Cargo.toml; -Features/-NoDefaultFeatures/-Locked/-Offline do not apply to it'
    }
    $web = Join-Path $Environment.Root 'apps/web'
    if (-not (Test-Path (Join-Path $web 'node_modules'))) {
        $install = if (Test-Path (Join-Path $web 'package-lock.json')) { @('ci') } else { @('install') }
        Invoke-External -Executable $Environment.Npm -Arguments $install -WorkingDirectory $web | Out-Host
    }
    # The wasm first: Vite's release plugin copies this generated bundle into the final Web output.
    # `--mode no-install` keeps wasm-pack from fetching a second wasm-bindgen from the network.
    $wasmArguments = @(
        'build', '--target', 'web', '--out-dir', '../../out/web-wasm', '--out-name', 'quoin_web',
        '--mode', 'no-install'
    )
    if ($Profile -ne 'release') {
        $wasmArguments += '--dev'
    }
    Invoke-External -Executable $Environment.WasmPack -Arguments $wasmArguments -WorkingDirectory $web | Out-Host
    Invoke-External -Executable $Environment.Npm -Arguments @('run', 'build') -WorkingDirectory $web | Out-Host
    return 'BUILT'
}

function Invoke-ProjectCheck {
    param(
        [Parameter(Mandatory)][string] $Root,
        [ValidateSet('debug', 'release')][string] $Profile = 'release',
        [string[]] $Features = @(),
        [switch] $AllFeatures,
        [switch] $NoDefaultFeatures,
        [int] $Jobs = 0,
        [string] $Target = '',
        [switch] $Locked,
        [switch] $Offline
    )
    # `ui` belongs to `quoin-cli`, not to the core library. Check the core's
    # own targets with that feature removed, then check the binary with the
    # caller's full feature set.
    $coreFeatures = @($Features | Where-Object { $_ -ne 'ui' })
    $coreArguments = @('check', '-p', 'quoin', '--lib', '--all-targets') + (Get-CargoOptions `
        -Profile $Profile -Features $coreFeatures -AllFeatures:$AllFeatures `
        -NoDefaultFeatures:$NoDefaultFeatures -Jobs $Jobs -Target $Target `
        -Locked:$Locked -Offline:$Offline)
    Invoke-External -Executable 'cargo' -Arguments $coreArguments -WorkingDirectory $Root

    $cliArguments = @('check', '-p', 'quoin-cli', '--all-targets') + (Get-CargoOptions `
        -Profile $Profile -Features $Features -AllFeatures:$AllFeatures `
        -NoDefaultFeatures:$NoDefaultFeatures -Jobs $Jobs -Target $Target `
        -Locked:$Locked -Offline:$Offline)
    Invoke-External -Executable 'cargo' -Arguments $cliArguments -WorkingDirectory $Root
}

function Invoke-ProjectTests {
    param(
        [Parameter(Mandatory)][string] $Root,
        [ValidateSet('debug', 'release')][string] $Profile = 'release',
        [string[]] $Features = @(),
        [switch] $AllFeatures,
        [switch] $NoDefaultFeatures,
        [int] $Jobs = 0,
        [string] $Target = '',
        [switch] $Locked,
        [switch] $Offline
    )
    # The core's unit suite and the command line's tests are in different
    # packages. Running only one of them after the crate split would either lose
    # the 1,800-odd core tests or the command line's own arguments tests.
    $coreFeatures = @($Features | Where-Object { $_ -ne 'ui' })
    Write-Host 'testing core library'
    $coreArguments = @('test', '-p', 'quoin', '--lib') + (Get-CargoOptions `
        -Profile $Profile -Features $coreFeatures -AllFeatures:$AllFeatures `
        -NoDefaultFeatures:$NoDefaultFeatures -Jobs $Jobs -Target $Target `
        -Locked:$Locked -Offline:$Offline)
    Invoke-External -Executable 'cargo' -Arguments $coreArguments -WorkingDirectory $Root

    Write-Host 'testing command line'
    $cliArguments = @('test', '-p', 'quoin-cli', '--bins') + (Get-CargoOptions `
        -Profile $Profile -Features $Features -AllFeatures:$AllFeatures `
        -NoDefaultFeatures:$NoDefaultFeatures -Jobs $Jobs -Target $Target `
        -Locked:$Locked -Offline:$Offline)
    Invoke-External -Executable 'cargo' -Arguments $cliArguments -WorkingDirectory $Root
}

Export-ModuleMember -Function Invoke-BinaryBuild, Invoke-CoreBuild, Invoke-WebBuild, Invoke-ProjectCheck, Invoke-ProjectTests
