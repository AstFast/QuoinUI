param(
    [switch]$Release,
    [switch]$Clean,
    [switch]$Check,
    [switch]$NoJit,
    [string]$NdkPath = $(if ($env:ANDROID_NDK_HOME) { $env:ANDROID_NDK_HOME } else { $env:ANDROID_NDK_ROOT }),
    [string]$SdkPath = $env:ANDROID_HOME,
    [string]$JavaPath = $env:JAVA_HOME
)
$ErrorActionPreference = 'Stop'
if (!$NdkPath -or !(Test-Path -LiteralPath (Join-Path $NdkPath 'source.properties'))) { throw 'Provide -NdkPath or set ANDROID_NDK_HOME to an Android NDK.' }
if (!$SdkPath -or !(Test-Path -LiteralPath (Join-Path $SdkPath 'platforms/android-36/android.jar'))) { throw 'Provide -SdkPath with Android SDK platform 36 installed.' }
$writableJdk = Join-Path $SdkPath 'build/quoin-slint/jdk17'
if ((Test-Path -LiteralPath (Join-Path $writableJdk 'bin/java.exe')) -and $JavaPath -eq $env:JAVA_HOME) { $JavaPath = $writableJdk }
$env:ANDROID_NDK_HOME = $NdkPath
$env:ANDROID_NDK_ROOT = $NdkPath
$env:ANDROID_HOME = $SdkPath
$env:ANDROID_PLATFORM = 'android-36'
$env:ANDROID_JAR = Join-Path $SdkPath 'platforms/android-36/android.jar'
$env:ANDROID_BUILD_TOOLS_VERSION = '36.0.0'
$env:ANDROID_D8_JAR = Join-Path $SdkPath 'build-tools/36.0.0/lib/d8.jar'
if (!(Test-Path -LiteralPath $env:ANDROID_D8_JAR)) { throw 'Install Android Build Tools 36.0.0.' }
if ($JavaPath) { $env:JAVA_HOME=$JavaPath; $env:PATH=(Join-Path $JavaPath 'bin')+';'+$env:PATH }
Push-Location $PSScriptRoot
try {
    $variant = if ($Release) { 'release' } else { 'debug' }
    $applicationId = if ($Release) { 'org.quoin.mobile' } else { 'org.quoin.mobile.debug' }
    [string[]]$mode = if ($Release) { @('--release') } else { @() }
    [string[]]$jitFeatures = if ($NoJit) { @() } else { @('--features', 'native-jit') }
    # Checking then building in one shell must keep the same Cargo fingerprint.
    $existingFlags = $env:RUSTFLAGS -replace '(?:^|\s)-C\s+link-arg=-Wl,-z,max-page-size=16384(?=\s|$)', ''
    $env:RUSTFLAGS=($existingFlags.Trim()+' -C link-arg=-Wl,-z,max-page-size=16384').Trim()
    $env:CARGO_TARGET_DIR = Join-Path $PSScriptRoot "../../out/slint-target"
    if ($Check) {
        cargo ndk -t arm64-v8a -P 26 check --lib @mode @jitFeatures
        if ($LASTEXITCODE) { throw 'Android Rust/Slint check failed.' }
        return
    }
    cargo ndk -t arm64-v8a -P 26 -o android/app/src/main/jniLibs build --lib @mode @jitFeatures
    if ($LASTEXITCODE) { throw 'Rust Android build failed. Install cargo-ndk and the aarch64-linux-android target.' }
    Push-Location android
    try {
        $task = if ($Release) { ':app:assembleRelease' } else { ':app:assembleDebug' }
        $cache = Join-Path $SdkPath "build/quoin-slint/gradle-project-cache"
        $aapt2 = Join-Path $SdkPath 'build-tools/36.0.0/aapt2.exe'
        [string[]]$gradleTasks = if ($Clean) { @(':app:clean', $task) } else { @($task) }
        gradle --no-daemon --project-cache-dir $cache "-Pandroid.aapt2FromMavenOverride=$aapt2" @gradleTasks
        if ($LASTEXITCODE) { throw 'APK build failed. Check Android SDK and Gradle/JDK compatibility.' }
        $output = Join-Path $PSScriptRoot '../../out/android'
        New-Item -ItemType Directory -Force $output | Out-Null
        $apkDirectory = Join-Path $PWD "app/build/outputs/apk/$variant"
        $metadata = Get-Content -LiteralPath (Join-Path $apkDirectory 'output-metadata.json') -Raw | ConvertFrom-Json
        if ($metadata.applicationId -ne $applicationId -or $metadata.variantName -ne $variant) {
            throw "Unexpected APK variant: $($metadata.variantName), package $($metadata.applicationId); expected $variant, $applicationId."
        }
        if (@($metadata.elements).Count -eq 0) { throw 'Gradle produced no APK outputs.' }
        foreach ($element in $metadata.elements) {
            $apk = Join-Path $apkDirectory $element.outputFile
            $destination = Join-Path $output ('quoin-mobile-' + [System.IO.Path]::GetFileName($apk))
            Copy-Item -LiteralPath $apk -Destination $destination
            Write-Host "APK ($variant, arm64-v8a, $applicationId): $destination"
        }
    } finally { Pop-Location }
} finally { Pop-Location }
