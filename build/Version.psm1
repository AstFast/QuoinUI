Set-StrictMode -Version Latest

function Test-ProjectVersion {
    param([Parameter(Mandatory)][string] $Version)
    return $Version -match '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
}

function Write-Utf8 {
    param([string] $Path, [string] $Text)
    $encoding = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($Path, $Text, $encoding)
}

function Replace-CargoVersion {
    param([string] $Path, [string] $Version)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $text = [System.IO.File]::ReadAllText($Path)
    $placement = 'version = "' + $Version + '"'
    $text = [regex]::Replace($text, '(?m)^version = "[^"]+"', $placement)
    Write-Utf8 $Path $text
}

function Replace-LockVersion {
    param([string] $Path, [string[]] $Names, [string] $Version)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $text = [System.IO.File]::ReadAllText($Path)
    foreach ($name in $Names) {
        $pattern = '(?s)(\[\[package\]\]\s*\r?\nname = "' + [regex]::Escape($name) + '"\s*\r?\nversion = ")[^"]*(")'
        $replacement = '${1}' + $Version + '${2}'
        $text = [regex]::Replace($text, $pattern, $replacement)
    }
    Write-Utf8 $Path $text
}

function Replace-NpmVersion {
    param([string] $Path, [string] $Version, [switch] $LockFile)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $text = [System.IO.File]::ReadAllText($Path)
    $rootPattern = '(?m)^(\s*"version"\s*:\s*")[^"]+("[,]?)'
    $text = ([regex]::new($rootPattern)).Replace($text, ('${1}' + $Version + '${2}'), 1)
    if ($LockFile) {
        $packagePattern = '(?s)("packages"\s*:\s*\{\s*""\s*:\s*\{\s*"name"\s*:\s*"[^"]+"\s*,\s*"version"\s*:\s*")[^"]+("[,]?)'
        $text = ([regex]::new($packagePattern)).Replace($text, ('${1}' + $Version + '${2}'), 1)
    }
    Write-Utf8 $Path $text
}

function Update-ProjectVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Root,
        [string] $Kernel = '',
        [Parameter(Mandatory)][string] $Version
    )

    if (-not (Test-ProjectVersion $Version)) {
        throw "not a version Cargo accepts: $Version"
    }
    if (-not $Kernel) { $Kernel = Join-Path (Split-Path -Parent $Root) 'QuoinHLE' }

    # This checkout's workspace version lives in `[workspace.package]`; the command line, the window
    # and the libretro core inherit it, so those manifests carry no literal to rewrite. `web` is
    # excluded from the workspace and keeps its own.
    Replace-CargoVersion (Join-Path $Root 'Cargo.toml') $Version
    Replace-CargoVersion (Join-Path $Root 'apps/web/Cargo.toml') $Version
    Replace-CargoVersion (Join-Path $Root 'apps/qt/bridge/Cargo.toml') $Version
    Replace-CargoVersion (Join-Path $Root 'apps/slint/Cargo.toml') $Version
    Replace-CargoVersion (Join-Path $Root 'crates/fonts/Cargo.toml') $Version
    Replace-CargoVersion (Join-Path $Root 'crates/audio/Cargo.toml') $Version

    # One lock file per workspace: the front ends' and the excluded Web bundle's.
    Replace-LockVersion (Join-Path $Root 'Cargo.lock') @('quoin', 'quoin-cli', 'quoin-egui', 'quoin_libretro', 'quoin-ui-fonts', 'quoin-host-audio') $Version
    Replace-LockVersion (Join-Path $Root 'apps/web/Cargo.lock') @('quoin', 'quoin_web', 'quoin-ui-fonts') $Version
    Replace-LockVersion (Join-Path $Root 'apps/qt/bridge/Cargo.lock') @('quoin', 'quoin_desktop_bridge', 'quoin-host-audio', 'quoin-ui-fonts') $Version
    Replace-LockVersion (Join-Path $Root 'apps/slint/Cargo.lock') @('quoin', 'quoin-mobile', 'quoin-host-audio', 'quoin-ui-fonts') $Version

    # The Web UI displays the version from package.json, and npm ci verifies the root package
    # entry in its lock file. Keep both in sync without reserializing the dependency lock data.
    Replace-NpmVersion (Join-Path $Root 'apps/web/package.json') $Version
    Replace-NpmVersion (Join-Path $Root 'apps/web/package-lock.json') $Version -LockFile

    # Android requires an increasing build code for upgrades; repeating a version sync
    # must not increment it again.
    $gradle = Join-Path $Root 'apps/slint/android/app/build.gradle'
    if (Test-Path -LiteralPath $gradle) {
        $text = [System.IO.File]::ReadAllText($gradle)
        $current = [regex]::Match($text, "versionName\s+'([^']+)'")
        if ($current.Success -and $current.Groups[1].Value -ne $Version) {
            $text = [regex]::Replace($text, '(versionCode\s+)(\d+)', {
                param($match)
                $match.Groups[1].Value + ([int]$match.Groups[2].Value + 1)
            })
        }
        $text = $text -replace "versionName\s+'[^']+'", ("versionName '" + $Version + "'")
        Write-Utf8 $gradle $text
    }

    # What RetroArch shows in its core list. It is a plain text field, so nothing
    # else in the build would notice it going stale.
    $info = Join-Path $Root 'crates/libretro/quoin_libretro.info'
    if (Test-Path -LiteralPath $info) {
        $text = [System.IO.File]::ReadAllText($info)
        $text = $text -replace '(?m)^display_version = "[^"]*"', ('display_version = "' + $Version + '"')
        Write-Utf8 $info $text
    }

    # The kernel owns the version the core reports and its own lock file. The mobile templates and
    # the plist shipped with the iOS app travel with the front ends.
    Replace-CargoVersion (Join-Path $Kernel 'Cargo.toml') $Version
    Replace-LockVersion (Join-Path $Kernel 'Cargo.lock') @('quoin') $Version
    $plist = Join-Path $Root 'apps/ios/Info.plist'
    if (Test-Path -LiteralPath $plist) {
        $text = [System.IO.File]::ReadAllText($plist)
        $text = $text -replace '(?s)(<key>CFBundleShortVersionString</key>\s*<string>)[^<]*(</string>)', ('${1}' + $Version + '${2}')
        Write-Utf8 $plist $text
    }
    Write-Utf8 (Join-Path $Kernel 'VERSION') ($Version + "`n")
}

Export-ModuleMember -Function Test-ProjectVersion, Update-ProjectVersion
