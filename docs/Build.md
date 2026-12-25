# Building QuoinUI

This guide covers the Windows build and the separate application builds. Build products are written under the ignored `out/` directory.

## Full Windows build

Keep the QuoinHLE and QuoinUI repositories side by side:

```text
workspace/
├── QuoinHLE/
└── QuoinUI/
```

Open PowerShell 7, enter `QuoinUI`, and run:

```powershell
cd .\QuoinUI
.\build.ps1
```

The root script builds the CLI, libretro core, Web app, and Qt desktop app. It deploys the Qt, QML, and MinGW runtime files beside `out/qt/quoin_desktop.exe`, so that app can run from the output directory without finding a separate Qt installation.

The build reads its version from `QuoinHLE/VERSION`. It synchronizes version metadata in both repositories before compiling, so a build can modify files in the working trees. Pass `-Version X.Y.Z` to choose a version explicitly.

## Requirements

- Rust and Cargo for the host target.
- The QuoinHLE checkout next to QuoinUI.
- For the default JIT build, an x86-64 target and the initialized Rynarmic submodule in QuoinHLE. Run `git submodule update --init` in QuoinHLE if needed; use `-NoJit` for an interpreter-only build.
- For Qt, a Qt MinGW kit, its matching MinGW compiler, CMake, Ninja, and `windeployqt`.
- For Web, Node.js/npm, the `wasm32-unknown-unknown` Rust target, wasm-pack, wasm-bindgen CLI `0.2.130`, and LLVM Clang/llvm-ar. The root build skips Web if its required Web tools are missing.

The Qt build script detects tools from common Qt and MinGW environment variables, `PATH`, standard Qt installation directories, and Qt's `Tools` directory. If automatic detection does not find your installation, set explicit paths before building:

```powershell
$env:QUOIN_QT_HOME = 'D:\Qt\6.12.1\mingw_64'
$env:QUOIN_MINGW_HOME = 'D:\Qt\Tools\mingw1510_64'
$env:QUOIN_CMAKE_EXE = 'D:\Qt\Tools\CMake_64\bin\cmake.exe'
$env:QUOIN_NINJA_EXE = 'D:\Qt\Tools\Ninja\ninja.exe'
```

The MinGW compiler must match the Qt kit. The build prefers an explicit `QUOIN_MINGW_HOME`, then a MinGW toolchain under the detected Qt installation, then MinGW on `PATH`.

## Build options

```powershell
# Build CLI and libretro, skipping Web; Qt still builds and deploys.
.\build.ps1 -NoWeb

# Build CLI and Qt only.
.\build.ps1 -NoCore -NoWeb

# Skip Qt. This is useful for a CLI/libretro/Web-only build.
.\build.ps1 -NoQt

# Build the Debug profile.
.\build.ps1 -Profile debug

# Build without JIT.
.\build.ps1 -NoJit

# Create the CLI/libretro release archive under out/release/ after building.
.\build.ps1 -Package
```

`-Package` currently creates the CLI/libretro archive; the separately deployed Qt app remains in `out/qt/`. Use `-PackageDir <path>` to choose another archive directory. `-Check` and `-Test` run the Rust checks and tests before compilation. `-EnvironmentOnly` reports the detected build environment without building.

## Build one application at a time

### CLI and libretro

Use the root script to build just the CLI and libretro core while retaining the normal output layout:

```powershell
.\build.ps1 -NoWeb -NoQt
```

To build a single Cargo package directly, set the target directory first:

```powershell
$env:CARGO_TARGET_DIR = Join-Path $PWD 'out/cargo'
cargo build --locked --release -p quoin-cli
cargo build --locked --release -p quoin_libretro
```

The CLI enables egui by default. `quoin-egui` is a library used by the CLI, not a separate executable.

### Qt desktop app

Build and deploy Qt on its own:

```powershell
.\tools\build.ps1
```

The script accepts `-Profile Debug` or `-Profile Release`; it runs CMake, builds the app, then runs `windeployqt --compiler-runtime` with the project QML directory. The complete runnable app is in `out/qt/`.

### Web app

From the repository root, the root build includes Web unless `-NoWeb` is supplied. To build Web directly:

```powershell
cd .\apps\web
npm ci
npm run build
```

The final bundle is in `out/web/`; the generated wasm-pack bundle is staged in `out/web-wasm/`.

### Android and iOS

`apps/android/` and `apps/ios/` currently contain platform entry templates. They do not yet have standalone build scripts.

## Output directories

| Path | Contents |
| --- | --- |
| `out/cargo/` | Root Cargo workspace artifacts, including `quoin.exe` and the libretro core |
| `out/qt/` | Qt executable, deployed Qt/QML files, compiler runtime, and codec DLLs |
| `out/web-wasm/` | Generated wasm-pack output used by the Web build |
| `out/web/` | Final Web site bundle |
| `out/release/` | CLI/libretro release archive when `-Package` is used |

## Windows and Web release packages

Build the release binaries and Web bundle, then assemble the Windows and Web archives:

```powershell
.\build.ps1 -Version 0.0.1
.\tools\package-release.ps1 -Version 0.0.1
```

The archives and `SHA256SUMS.txt` are written to `out/release/v0.0.1/`.
