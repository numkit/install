# NumKit Installer & Toolchain Bootstrapper (`numkit/install`)

Official cross-platform source bootstrapper and C++20 build-toolchain provisioner for the **NumKit** scientific computing runtime (`numkit/bundle`), its **AOT C++20 transpiler (`numkit/codegen`)**, desktop **IDE (`numkit/ide`)**, and all 8 official domain toolboxes.

`numkit/install` provides:
1. **One-command Full NumKit Suite & SDK installation** (`install.sh`, `install.ps1`, `install.cmd`) — **binary-first by default**: downloads and verifies (SHA-256) the latest prebuilt GitHub Release (**core runtime + `numkit` CLI/AOT + `numkit_ide` + all 8 official toolboxes + C++/CMake `numkitSdk`**) in seconds, with automatic fallback (or explicit `--from-source` / `-FromSource`) to a single-pass CMake source build.
2. **Portable Release Packagers** (`package.cmd`, `package.ps1`, `package.sh`) — produces Windows **Inno Setup `.exe`**, portable **`.zip`**, Linux **`.AppImage`**, **`.deb`**, `.tar.gz`, macOS **`NumKit.app`**, optional **`-sdk` archives**, and `.sha256` checksums.
3. **Standalone OS-specific C++20 Toolchain installers** (`windows/`, `linux/`, `macos/`) — modular scripts to diagnose or install **Visual Studio 2022 Build Tools (MSVC)**, **GCC / Clang**, **Xcode CLT**, **Zig C++**, **CMake**, **Ninja**, and **Git** individually or all at once.

## SAST Tools

[![PVS-Studio](https://img.shields.io/badge/PVS--Studio-SAST%20Verified-01a8e5?style=for-the-badge)](https://pvs-studio.com/pvs-studio/?utm_source=website&utm_medium=github&utm_campaign=open_source)

[PVS-Studio](https://pvs-studio.com/pvs-studio/?utm_source=website&utm_medium=github&utm_campaign=open_source) - static code analyzer for Enterprise (C, C++, C#, Go, and Java) and Web (JS and TS) development.

## Quick Install (Full Suite by Default)

### Linux & macOS
Install the full suite (core, AOT transpiler, desktop IDE, and all 8 toolboxes: `signal`, `control`, `stats`, `wavelet`, `audio`, `comm`, `image`, `cas`):
```sh
curl -fsSL https://raw.githubusercontent.com/numkit/install/main/install.sh | sh
```

Minimal headless CLI install (without IDE or toolboxes):
```sh
curl -fsSL https://raw.githubusercontent.com/numkit/install/main/install.sh | sh -s -- --no-ide --no-toolboxes
```

With a specific subset of toolboxes:
```sh
curl -fsSL https://raw.githubusercontent.com/numkit/install/main/install.sh | sh -s -- --toolboxes signal,cas
```

### Windows (Explorer Double-Click / `cmd.exe` / PowerShell)
From a local checkout, simply double-click **`install.cmd`** in Explorer (or run `install.cmd` in `cmd.exe`) to install the full suite!

From PowerShell (web one-liner):
```powershell
irm https://raw.githubusercontent.com/numkit/install/main/install.ps1 | iex
```

Minimal headless CLI install:
```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/numkit/install/main/install.ps1))) -NoIde -NoToolboxes
```

## Standalone C++20 Toolchain Scripts (`windows/`, `linux/`, `macos/`)

You can provision or check the complete C++20 build environment (for developing `numkit`, `keelcpp`, `stemcpp`, or `guikit`) without installing NumKit itself:

```text
install/
├── install.cmd / install.ps1 / install.sh
├── package.cmd / package.ps1 / package.sh
├── assets/                  # Linux AppImage multi-call AppRun, .desktop & SVG icon
├── windows/
│   ├── package.cmd          # Portable Windows .zip + -sdk.zip release packager
│   ├── toolchain.cmd        # Full Windows toolchain (-Check, -Compiler auto|msvc|zig|all)
│   ├── msvc.cmd             # Visual Studio 2022 C++ Build Tools (VCTools + Windows SDK)
│   ├── zig.cmd              # Portable Zig C++20 toolchain (x64 / ARM64, no admin required)
│   ├── cmake.cmd            # Portable CMake (>= 3.21) + Ninja (x64 / ARM64)
│   ├── git.cmd              # Git (winget or portable MinGit without admin rights)
│   └── ps1/                 # PowerShell implementations backing windows/*.cmd & irm | iex
├── linux/
│   ├── package.sh           # Linux .AppImage + portable .tar.gz + -sdk.tar.gz packager
│   ├── toolchain.sh         # Full Linux toolchain (--check, --compiler auto|system|zig|all)
│   ├── compiler.sh          # System g++ / clang++, make, pkg-config, libcurl-dev
│   ├── zig.sh               # Portable Zig C++20 (x86_64 / aarch64)
│   ├── cmake.sh             # Portable CMake + Ninja (x86_64 / aarch64)
│   └── git.sh               # System Git & archive utilities (apt/dnf/pacman/zypper/apk)
└── macos/
    ├── package.sh           # macOS NumKit.app .tar.gz + -sdk.tar.gz packager
    ├── toolchain.sh         # Full macOS toolchain (--check, --compiler auto|system|zig|all)
    ├── xcode.sh             # Xcode Command Line Tools (AppleClang + Git)
    ├── cmake.sh             # Universal macOS CMake + Ninja
    └── zig.sh               # Portable Zig C++20 (arm64 / x86_64)
```

### Examples: Toolchain Only

**Windows (double-click any `windows\*.cmd`, or run from `cmd.exe` / PowerShell):**
```bat
:: Check installed compilers & build tools without installing anything
windows\toolchain.cmd -Check

:: Install full hermetic toolchain (Git + CMake + Ninja + Zig C++) without Admin rights
windows\toolchain.cmd -Compiler zig

:: Install Visual Studio 2022 C++ Build Tools (MSVC + Windows SDK) + Git + CMake + Ninja
windows\toolchain.cmd -Compiler msvc

:: Activate toolchain + MSVC vcvars64 in any cmd.exe session
call "%USERPROFILE%\.numkit\toolchain\env.cmd"
```

Or directly from the web in PowerShell:
```powershell
irm https://raw.githubusercontent.com/numkit/install/main/windows/ps1/toolchain.ps1 | iex
```

**Linux:**
```sh
# Check current C++20 build readiness
./linux/toolchain.sh --check

# Provision complete toolchain from the web (auto: system C++ if present, else portable Zig C++)
curl -fsSL https://raw.githubusercontent.com/numkit/install/main/linux/toolchain.sh | sh

# Install system g++/clang++ + dev headers + CMake + Ninja + Git
curl -fsSL https://raw.githubusercontent.com/numkit/install/main/linux/toolchain.sh | sh -s -- --compiler system
```

**macOS:**
```sh
curl -fsSL https://raw.githubusercontent.com/numkit/install/main/macos/toolchain.sh | sh
```

## Portable Release Packaging (`.zip` / `AppImage` / `NumKit.app`)

`package.cmd`, `package.ps1`, and `package.sh` build NumKit in `Release` mode once and stage clean, zero-bloat redistributable artifacts into `./dist/` using CMake install components (`COMPONENT runtime` vs `COMPONENT sdk`):

- **Windows (`package.cmd` / `package.ps1`):**
  - `numkit-<ver>-windows-<x64|arm64>-setup.exe` — Inno Setup Windows installer (Start Menu / Desktop shortcuts, PATH integration, no console window for IDE).
  - `numkit-<ver>-windows-<x64|arm64>.zip` — portable folder with `NumKit IDE.cmd`, `NumKit CLI.cmd`, `bin/` (`numkit.exe` with `build` / `codegen`, `numkit_ide.exe`, C-ABI & MSVC runtime DLLs), and all 8 `modules/<tb>/` plugins (no static `.lib` or `include/` bloat).
  - `numkit-<ver>-windows-<x64|arm64>-sdk.zip` — full C++/CMake SDK + runtime archive.
- **Linux (`./package.sh` / `./linux/package.sh`):**
  - `numkit-<ver>-linux-<x86_64|aarch64>.AppImage` — single-file self-contained executable with relative `$ORIGIN` RPATHs and a multi-call `AppRun`:
    - `./numkit-*.AppImage` launches `numkit_ide` on desktop sessions (or CLI REPL on headless terminals).
    - `./numkit-*.AppImage --cli ...` (or invoking via a `ln -s numkit-*.AppImage numkit` symlink) runs the `numkit` CLI directly.
    - `./numkit-*.AppImage --codegen ...` (or `./numkit-*.AppImage codegen ...`) runs the AOT C++20 transpiler.
  - `numkit_<ver>_<amd64|arm64>.deb` — Debian / Ubuntu / WSL package.
  - `numkit-<ver>-linux-<x86_64|aarch64>.tar.gz` — portable runtime tarball.
  - `numkit-<ver>-linux-<x86_64|aarch64>-sdk.tar.gz` — full C++/CMake SDK + runtime tarball.
- **macOS (`./package.sh` / `./macos/package.sh`):**
  - `numkit-<ver>-macos-<arm64|x86_64>.tar.gz` — relocatable `NumKit.app` bundle (`@loader_path` RPATHs) ready to drag to `/Applications`.
  - `numkit-<ver>-macos-<arm64|x86_64>-sdk.tar.gz` — full C++/CMake SDK + runtime tarball.

```bat
:: Windows: build portable .zip + -sdk.zip into .\dist\ (or double-click package.cmd)
package.cmd

:: Windows: build only the slim portable runtime .zip from an existing local checkout
package.cmd -Mode runtime -SourceDir ..\bundle
```

```sh
# Linux: build AppImage + portable .tar.gz + -sdk.tar.gz into ./dist/
./package.sh

# Linux: build only the single-file AppImage
./package.sh --mode appimage
```

## NumKit Installer Options

| POSIX (`install.sh`) | Windows (`install.cmd` / `install.ps1`) | Description |
|---|---|---|
| `--prefix <dir>` | `-Prefix <dir>` | Target installation prefix (default: `$NUMKIT_PREFIX` or `~/.numkit`) |
| `--version <ref>` | `-Version <ref>` | Specific release tag (e.g. `v1.0.0-preview.1`), branch, or commit to install |
| `--prerelease` | `-Prerelease` | Prefer the latest pre-release binary if newer than stable |
| `--runtime-only` | `-RuntimeOnly` | Download slim runtime + IDE archive (skip C++/CMake SDK) |
| `--from-source` | `-FromSource` | Force compiling from source instead of downloading a prebuilt binary |
| `--head` | `-Head` | Build latest `main` branch from source instead of latest release |
| `--no-toolboxes` | `-NoToolboxes` | Skip building the 8 official domain toolboxes (all 8 enabled by default) |
| `--toolboxes <list>` | `-Toolboxes <list>` | Build only a comma-separated subset of official toolboxes (`signal,cas,...`) |
| `--no-ide` | `-NoIde` | Skip building the desktop IDE `numkit_ide` (enabled by default) |
| `--no-codegen` | `-NoCodegen` | Skip building AOT/JIT C++20 codegen backends (enabled by default) |
| `--no-simd` | `-NoSimd` | Disable Google Highway SIMD acceleration |
| `--compiler <mode>` | `-Compiler <mode>` | `auto` (default), `msvc`/`system`, `zig`, or `all` |
| `--use-zig` | `-UseZig` | Shorthand for `--compiler zig` / `-Compiler zig` |
| `--keep-build` | `-KeepBuild` | Keep intermediate `src/bundle/build/` directory after `cmake --install` |
| `-j, --jobs <N>` | `-Jobs <N>` | Parallel build thread count |

## Installed SDK & Runtime Layout (`~/.numkit/`)

- `~/.numkit/bin/` — `numkit` CLI/REPL (`numkit build` / `numkit codegen` AOT transpiler), `numkit_ide` desktop IDE (`numkit_filesystem`, `numkit_workspace`, `numkit_figures`, `numkit_terminal`), and shared C-ABI runtimes (`numkit_engine_c`, `numkit_graphics_c`)
- `~/.numkit/lib/` — precompiled static archives (`numkit`, `numkit_engine`, `numkit_value`, `numkit_sys`, L1 domain modules, `keelcpp`, `stemcpp`, `hwy`) and versioned CMake SDK configs (`~/.numkit/lib/cmake/numkitSdk/numkitSdkConfig.cmake`)
- `~/.numkit/include/` — C and C++20 SDK headers (`<numkit/...>`, `<keel/...>`, `<stem/...>`, `numkit_codegen_rt.h`) for standalone plugins, embedded applications, and `numkit build` AOT compilation
- `~/.numkit/modules/` — installed shared toolbox plugins (`.dll` / `.so` / `.dylib`) with ABI- and version-stamped `manifest.json` descriptors
- `~/.numkit/toolchain/` — portable hermetic `zig`, `cmake`, `ninja`, `git`, and shell activation scripts (`env.cmd`, `env.ps1`, `env.sh`)
- `~/.numkit/src/bundle/` — shallow source checkout of `numkit/bundle` and initialized submodules

## Architecture & Repositories

NumKit is organized as a layered C++20 multi-repository ecosystem orchestrated by [`numkit/bundle`](https://github.com/numkit/bundle):

| Repository | Layer | Description |
|---|---|---|
| [`numkit/bundle`](https://github.com/numkit/bundle) | Superbuild & CLI (L3) | Unified CMake superbuild, standard library composition, C-ABI (`numkit_c`), `numkit` CLI/REPL, and SDK installer |
| [`numkit/value`](https://github.com/numkit/value) | Foundation (L0) | N-dimensional array container (`Value`), custom allocators, sparse/struct/cell/object types, `numkit_value_c` ABI |
| [`numkit/sys`](https://github.com/numkit/sys) | Foundation (L0) | Virtual filesystem, toolchain discovery (`zig c++`, `msvc`, `clang`, `gcc`, `cmake`, `ninja`), process runner, `PluginContext` ABI |
| `math`, `linalg`, `ode`, `optim`, `dsp`, `io`, `hdf5`, `str`, `time`, `table`, `crypto` | Domain Compute (L1) | Pure zero-STL C++20 compute & I/O libraries powered by `keelcpp`, `stemcpp`, and Google Highway SIMD |
| [`numkit/engine`](https://github.com/numkit/engine) | Core Engine (L2) | Lexer, parser, AST, bytecode compiler & VM, OOP/MException runtime, reactive sessions, and `PluginLoader` |
| [`numkit/pkg`](https://github.com/numkit/pkg) | Package Manager (L2) | Source package manager (`numkit pkg`) using the installed `numkitSdk` CMake package |
| [`numkit/graphics`](https://github.com/numkit/graphics) & [`numkit/ide_worker`](https://github.com/numkit/ide_worker) | Graphics & IPC (L2) | Handle Graphics scene/renderer and NKIP out-of-process worker protocol |
| [`numkit/codegen`](https://github.com/numkit/codegen) | Transpiler (L1/L2) | Ahead-of-time (AOT) C++20 transpiler core (`numkit build` / `numkit codegen`), static type inference, and runtime bridge |
| [`numkit/ide`](https://github.com/numkit/ide) | Desktop IDE (L3) | Native desktop IDE (`numkit_ide`, installed by default; disable via `--no-ide` / `-NoIde`) |
| [`numkit/signal`](https://github.com/numkit/signal) | Toolbox Plugin | Signal Processing Toolbox (`numkit_signal`) |
| [`numkit/control`](https://github.com/numkit/control) | Toolbox Plugin | Control System Toolbox (`numkit_control`) |
| [`numkit/stats`](https://github.com/numkit/stats) | Toolbox Plugin | Statistics and Machine Learning Toolbox (`numkit_stats`) |
| [`numkit/wavelet`](https://github.com/numkit/wavelet) | Toolbox Plugin | Wavelet Toolbox (`numkit_wavelet`) |
| [`numkit/audio`](https://github.com/numkit/audio) | Toolbox Plugin | Audio Toolbox (`numkit_audio`) |
| [`numkit/comm`](https://github.com/numkit/comm) | Toolbox Plugin | Communications Toolbox (`numkit_comm`) |
| [`numkit/image`](https://github.com/numkit/image) | Toolbox Plugin | Image Processing Toolbox (`numkit_image`) |
| [`numkit/cas`](https://github.com/numkit/cas) | Toolbox Plugin | Symbolic Math Toolbox (`numkit_cas`) |

## Managing Toolboxes After Installation

Once `numkit` is installed, you can inspect, install, update, or remove official or third-party toolboxes directly from the CLI or REPL — `numkit pkg` automatically links against the pre-installed `numkitSdk` in `~/.numkit`:

```sh
numkit pkg avail
numkit pkg list
numkit pkg update
numkit pkg install alice/custom-toolbox
```
