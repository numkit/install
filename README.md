# NumKit Installer & Toolchain Bootstrapper (`numkit/install`)

Official cross-platform source bootstrapper and C++20 build-toolchain provisioner for the **NumKit** scientific computing runtime (`numkit/bundle`), its **AOT C++20 transpiler (`numkit/codegen`)**, optional desktop **IDE (`numkit/ide`)**, and all 8 official domain toolboxes.

`numkit/install` provides:
1. **One-command NumKit Runtime & SDK installation** (`install.sh`, `install.ps1`, `install.cmd`) — builds requested modules in a single CMake superbuild pass and installs `<prefix>/{bin,lib,include,modules,lib/cmake/numkitSdk}`.
2. **Standalone OS-specific C++20 Toolchain installers** (`windows/`, `linux/`, `macos/`) — modular scripts to diagnose or install **Visual Studio 2022 Build Tools (MSVC)**, **GCC / Clang**, **Xcode CLT**, **Zig C++**, **CMake**, **Ninja**, and **Git** individually or all at once.

## SAST Tools

[![PVS-Studio](https://img.shields.io/badge/PVS--Studio-SAST%20Verified-01a8e5?style=for-the-badge)](https://pvs-studio.com/pvs-studio/?utm_source=website&utm_medium=github&utm_campaign=open_source)

[PVS-Studio](https://pvs-studio.com/pvs-studio/?utm_source=website&utm_medium=github&utm_campaign=open_source) - static code analyzer for Enterprise (C, C++, C#, Go, and Java) and Web (JS and TS) development.

## Quick Install (NumKit Runtime & SDK)

### Linux & macOS
```sh
curl -fsSL https://raw.githubusercontent.com/numkit/install/main/install.sh | sh
```

With all 8 official toolboxes (`signal`, `control`, `stats`, `wavelet`, `audio`, `comm`, `image`, `cas`):
```sh
curl -fsSL https://raw.githubusercontent.com/numkit/install/main/install.sh | sh -s -- --all-toolboxes
```

With selected toolboxes and the desktop IDE:
```sh
curl -fsSL https://raw.githubusercontent.com/numkit/install/main/install.sh | sh -s -- --toolboxes signal,cas --with-ide
```

### Windows (PowerShell / `cmd.exe` / Explorer Double-Click)
From PowerShell (web one-liner):
```powershell
irm https://raw.githubusercontent.com/numkit/install/main/install.ps1 | iex
```

With options:
```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/numkit/install/main/install.ps1))) -AllToolboxes
```

From a local checkout, double-click **`install.cmd`** in Explorer or run in `cmd.exe`:
```bat
install.cmd -AllToolboxes
```

## Standalone C++20 Toolchain Scripts (`windows/`, `linux/`, `macos/`)

You can provision or check the complete C++20 build environment (for developing `numkit`, `keelcpp`, `stemcpp`, or `guikit`) without installing NumKit itself:

```text
install/
├── install.cmd / install.ps1 / install.sh
├── windows/
│   ├── toolchain.cmd        # Full Windows toolchain (-Check, -Compiler auto|msvc|zig|all)
│   ├── msvc.cmd             # Visual Studio 2022 C++ Build Tools (VCTools + Windows SDK)
│   ├── zig.cmd              # Portable Zig C++20 toolchain (x64 / ARM64, no admin required)
│   ├── cmake.cmd            # Portable CMake (>= 3.21) + Ninja (x64 / ARM64)
│   ├── git.cmd              # Git (winget or portable MinGit without admin rights)
│   └── ps1/                 # PowerShell implementations backing windows/*.cmd & irm | iex
├── linux/
│   ├── toolchain.sh         # Full Linux toolchain (--check, --compiler auto|system|zig|all)
│   ├── compiler.sh          # System g++ / clang++, make, pkg-config, libcurl-dev
│   ├── zig.sh               # Portable Zig C++20 (x86_64 / aarch64)
│   ├── cmake.sh             # Portable CMake + Ninja (x86_64 / aarch64)
│   └── git.sh               # System Git & archive utilities (apt/dnf/pacman/zypper/apk)
└── macos/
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

## NumKit Installer Options

| POSIX (`install.sh`) | Windows (`install.cmd` / `install.ps1`) | Description |
|---|---|---|
| `--prefix <dir>` | `-Prefix <dir>` | Target installation prefix (default: `$NUMKIT_PREFIX` or `~/.numkit`) |
| `--version <ref>` | `-Version <ref>` | Specific release tag, branch, or commit to install |
| `--head` | `-Head` | Install latest `main` branch instead of latest SemVer release tag |
| `--all-toolboxes` | `-AllToolboxes` | Build and install all 8 official domain toolboxes |
| `--toolboxes <list>` | `-Toolboxes <list>` | Comma-separated subset of official toolboxes (`signal,cas,...`) |
| `--with-ide` | `-WithIde` | Build and install the desktop IDE (`numkit_ide`) |
| `--no-codegen` | `-NoCodegen` | Skip building `numkit-codegen` AOT C++20 transpiler |
| `--no-simd` | `-NoSimd` | Disable Google Highway SIMD acceleration |
| `--compiler <mode>` | `-Compiler <mode>` | `auto` (default), `msvc`/`system`, `zig`, or `all` |
| `--use-zig` | `-UseZig` | Shorthand for `--compiler zig` / `-Compiler zig` |
| `--keep-build` | `-KeepBuild` | Keep intermediate `src/bundle/build/` directory after `cmake --install` |
| `-j, --jobs <N>` | `-Jobs <N>` | Parallel build thread count |

## Installed SDK & Runtime Layout (`~/.numkit/`)

- `~/.numkit/bin/` — `numkit` CLI/REPL, `numkit-codegen` AOT transpiler, shared C-ABI runtimes (`numkit_c`, `numkit_value_c`), and optional `numkit_ide`
- `~/.numkit/lib/` — precompiled static archives (`numkit`, `numkit_engine`, `numkit_value`, `numkit_sys`, L1 domain modules, `keelcpp`, `stemcpp`, `hwy`) and versioned CMake SDK configs (`~/.numkit/lib/cmake/numkitSdk/numkitSdkConfig.cmake`)
- `~/.numkit/include/` — C and C++20 SDK headers (`<numkit/...>`, `<keel/...>`, `<stem/...>`, `numkit_codegen_rt.h`) for standalone plugins, embedded applications, and `numkit build` AOT compilation
- `~/.numkit/modules/` — installed shared toolbox plugins (`.dll` / `.so` / `.dylib`) with version-stamped `manifest.json` descriptors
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
| [`numkit/codegen`](https://github.com/numkit/codegen) | Transpiler (L2/L3) | Ahead-of-time (AOT) C++20 transpiler (`numkit-codegen` / `numkit build`), static type inference, and runtime bridge |
| [`numkit/ide`](https://github.com/numkit/ide) | Desktop IDE (L3) | Optional native desktop IDE (`numkit_ide`, enabled via `--with-ide` / `-WithIde`) |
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
numkit pkg install signal
numkit pkg install cas
numkit pkg list
```
