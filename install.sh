#!/usr/bin/env sh
# install.sh — Official POSIX source bootstrapper for NumKit (Linux & macOS)
set -eu

PREFIX="${NUMKIT_PREFIX:-$HOME/.numkit}"
BUNDLE_URL="${NUMKIT_BUNDLE_URL:-https://github.com/numkit/bundle.git}"
INSTALL_BASE_URL="${NUMKIT_INSTALL_BASE_URL:-https://raw.githubusercontent.com/numkit/install/main}"
VERSION_REF=""
FORCE_HEAD="${NUMKIT_HEAD:-0}"
WITH_SIMD="ON"
WITH_CODEGEN=1
WITH_IDE=1
NO_TOOLBOXES=0
ALL_TOOLBOXES=0
TOOLBOXES=""
COMPILER_MODE="auto"
USE_ZIG=0
KEEP_BUILD=0
JOBS=""

OFFICIAL_TOOLBOXES="signal control stats wavelet audio comm image cas"

print_help() {
    cat <<'EOF'
Usage: install.sh [options]

By default, installs the full NumKit suite: core runtime, CLI, AOT transpiler
(numkit-codegen), desktop IDE (numkit_ide), C++/CMake SDK, and all 8 official
domain toolboxes (signal, control, stats, wavelet, audio, comm, image, cas).

Options:
  --prefix <dir>                     Installation prefix (default: $NUMKIT_PREFIX or ~/.numkit)
  --version <ref>                    Git tag, branch, or commit to install
  --head                             Install latest 'main' branch instead of latest release tag
  --no-toolboxes                     Skip building official domain toolboxes
  --toolboxes <list>                 Build only a comma-separated subset of official toolboxes
                                     (signal,control,stats,wavelet,audio,comm,image,cas)
  --no-ide                           Skip building NumKit desktop IDE (numkit_ide)
  --no-codegen                       Skip building numkit-codegen AOT C++20 transpiler
  --no-simd                          Disable Google Highway SIMD acceleration
  --compiler <auto|system|zig|all>   Toolchain compiler mode (default: auto)
  --use-zig                          Shorthand for '--compiler zig' (portable Zig C++ + Ninja)
  --keep-build                       Retain intermediate CMake build directory after install
  -j, --jobs <N>                     Parallel build job count
  -h, --help                         Show this help message
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix)
            PREFIX="$2"
            shift 2
            ;;
        --version)
            VERSION_REF="$2"
            shift 2
            ;;
        --head)
            FORCE_HEAD=1
            shift
            ;;
        --no-simd)
            WITH_SIMD="OFF"
            shift
            ;;
        --no-codegen)
            WITH_CODEGEN=0
            shift
            ;;
        --no-ide)
            WITH_IDE=0
            shift
            ;;
        --with-ide)
            WITH_IDE=1
            shift
            ;;
        --no-toolboxes)
            NO_TOOLBOXES=1
            shift
            ;;
        --all-toolboxes)
            ALL_TOOLBOXES=1
            NO_TOOLBOXES=0
            shift
            ;;
        --toolboxes)
            TOOLBOXES="$TOOLBOXES $(printf '%s' "$2" | tr ',;' '  ')"
            shift 2
            ;;
        --compiler)
            COMPILER_MODE="$2"
            shift 2
            ;;
        --use-zig)
            USE_ZIG=1
            COMPILER_MODE="zig"
            shift
            ;;
        --keep-build)
            KEEP_BUILD=1
            shift
            ;;
        -j|--jobs)
            JOBS="$2"
            shift 2
            ;;
        -h|--help)
            print_help
            exit 0
            ;;
        *)
            echo "Unknown option: $1 (use --help for usage)" >&2
            exit 1
            ;;
    esac
done

if [ -z "$JOBS" ]; then
    if command -v nproc >/dev/null 2>&1; then
        JOBS="$(nproc)"
    elif command -v sysctl >/dev/null 2>&1; then
        JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
    else
        JOBS=4
    fi
fi

is_official_toolbox() {
    candidate="$1"
    for valid in $OFFICIAL_TOOLBOXES; do
        if [ "$valid" = "$candidate" ]; then
            return 0
        fi
    done
    return 1
}

SELECTED_TOOLBOXES=""
if [ "$NO_TOOLBOXES" -eq 1 ]; then
    SELECTED_TOOLBOXES=""
elif [ -n "$TOOLBOXES" ] && [ "$ALL_TOOLBOXES" -eq 0 ]; then
    for raw_tb in $TOOLBOXES; do
        clean_tb="$(printf '%s' "$raw_tb" | tr '[:upper:]' '[:lower:]')"
        clean_tb="${clean_tb#numkit-}"
        if ! is_official_toolbox "$clean_tb"; then
            echo "Error: Unknown official toolbox '$raw_tb'." >&2
            echo "       Valid toolboxes: $OFFICIAL_TOOLBOXES" >&2
            echo "       For third-party plugins, run 'numkit pkg install <repo>' after installation." >&2
            exit 1
        fi
        case " $SELECTED_TOOLBOXES " in
            *" $clean_tb "*) ;;
            *) SELECTED_TOOLBOXES="${SELECTED_TOOLBOXES:+$SELECTED_TOOLBOXES }$clean_tb" ;;
        esac
    done
else
    SELECTED_TOOLBOXES="$OFFICIAL_TOOLBOXES"
fi

mkdir -p "$PREFIX"
PREFIX="$(cd "$PREFIX" && pwd)"

SRC_DIR="$PREFIX/src"
BIN_DIR="$PREFIX/bin"
LIB_DIR="$PREFIX/lib"
INC_DIR="$PREFIX/include"
MOD_DIR="$PREFIX/modules"
CACHE_DIR="$PREFIX/cache"
TOOLCHAIN_DIR="$PREFIX/toolchain"
mkdir -p "$SRC_DIR" "$BIN_DIR" "$LIB_DIR" "$INC_DIR" "$MOD_DIR" "$TOOLCHAIN_DIR"

OS="$(uname -s)"
case "$OS" in
    Linux)  OS_DIR="linux" ;;
    Darwin) OS_DIR="macos" ;;
    *)
        echo "Error: unsupported POSIX operating system '$OS'." >&2
        exit 1
        ;;
esac

resolve_toolchain_script() {
    if [ -f "$0" ]; then
        root_dir="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd || true)"
        if [ -n "$root_dir" ] && [ -f "$root_dir/$OS_DIR/toolchain.sh" ]; then
            echo "$root_dir/$OS_DIR/toolchain.sh"
            return
        fi
    fi
    tc_cache="$TOOLCHAIN_DIR/scripts/$OS_DIR"
    mkdir -p "$tc_cache"
    dest="$tc_cache/toolchain.sh"
    curl -fsSL "${INSTALL_BASE_URL%/}/$OS_DIR/toolchain.sh" -o "$dest"
    chmod +x "$dest"
    echo "$dest"
}

TOOLCHAIN_SCRIPT="$(resolve_toolchain_script)"
TC_VARS="$(sh "$TOOLCHAIN_SCRIPT" --prefix "$PREFIX" --compiler "$COMPILER_MODE" --print-vars)"

GIT_BIN="$(printf '%s\n' "$TC_VARS" | sed -n 's/^GIT_BIN=//p')"
CMAKE_BIN="$(printf '%s\n' "$TC_VARS" | sed -n 's/^CMAKE_BIN=//p')"
NINJA_BIN="$(printf '%s\n' "$TC_VARS" | sed -n 's/^NINJA_BIN=//p')"
ZIG_BIN="$(printf '%s\n' "$TC_VARS" | sed -n 's/^ZIG_BIN=//p')"
TC_USE_ZIG="$(printf '%s\n' "$TC_VARS" | sed -n 's/^USE_ZIG=//p')"
if [ -n "$TC_USE_ZIG" ]; then
    USE_ZIG="$TC_USE_ZIG"
fi

resolve_numkit_version() {
    if [ "$FORCE_HEAD" -eq 1 ]; then
        echo "main"
        return
    fi
    if [ -n "$VERSION_REF" ]; then
        echo "$VERSION_REF"
        return
    fi
    latest_tag="$("$GIT_BIN" ls-remote --tags --refs "$BUNDLE_URL" 2>/dev/null \
        | sed -n 's|.*refs/tags/\(v[0-9][0-9]*\.[0-9][0-9]*\(\.[0-9][0-9]*\)\{0,1\}\)$|\1|p' \
        | sort -V 2>/dev/null | tail -n 1 || true)"
    if [ -n "$latest_tag" ]; then
        echo "$latest_tag"
    else
        echo "main"
    fi
}

RESOLVED_REF="$(resolve_numkit_version)"
printf "%s" "$RESOLVED_REF" > "$PREFIX/VERSION"

CODEGEN_FLAG="OFF"
if [ "$WITH_CODEGEN" -eq 1 ]; then
    CODEGEN_FLAG="ON"
fi

IDE_FLAG="OFF"
if [ "$WITH_IDE" -eq 1 ]; then
    IDE_FLAG="ON"
fi

TB_DISPLAY="(none)"
if [ -n "$SELECTED_TOOLBOXES" ]; then
    TB_DISPLAY="$SELECTED_TOOLBOXES"
fi

echo "==> NumKit Source Installer"
echo "    Prefix:    $PREFIX"
echo "    Bundle:    $BUNDLE_URL ($RESOLVED_REF)"
echo "    CMake:     $CMAKE_BIN"
echo "    Zig C++:   ${ZIG_BIN:-(not installed)}"
echo "    SIMD:      $WITH_SIMD"
echo "    Codegen:   $CODEGEN_FLAG"
echo "    IDE:       $IDE_FLAG"
echo "    Toolboxes: $TB_DISPLAY"
echo "    Jobs:      $JOBS"

# Clean obsolete pre-bundle checkouts in <prefix>/src/* (keep only src/bundle) and stale pkg build cache
for entry in "$SRC_DIR"/*; do
    [ -e "$entry" ] || continue
    if [ "$(basename "$entry")" != "bundle" ]; then
        echo "==> Removing legacy source directory '$entry'..."
        rm -rf "$entry"
    fi
done
rm -rf "$CACHE_DIR"

BUNDLE_SRC="$SRC_DIR/bundle"
if [ -d "$BUNDLE_SRC/.git" ]; then
    echo "==> Updating numkit/bundle ($RESOLVED_REF)..."
    "$GIT_BIN" -C "$BUNDLE_SRC" remote set-url origin "$BUNDLE_URL"
    "$GIT_BIN" -C "$BUNDLE_SRC" fetch --depth 1 origin "$RESOLVED_REF"
    "$GIT_BIN" -C "$BUNDLE_SRC" checkout --force FETCH_HEAD
else
    rm -rf "$BUNDLE_SRC"
    echo "==> Cloning numkit/bundle ($RESOLVED_REF)..."
    if ! "$GIT_BIN" clone --depth 1 --branch "$RESOLVED_REF" "$BUNDLE_URL" "$BUNDLE_SRC"; then
        "$GIT_BIN" clone --depth 1 "$BUNDLE_URL" "$BUNDLE_SRC"
        "$GIT_BIN" -C "$BUNDLE_SRC" fetch --depth 1 origin "$RESOLVED_REF"
        "$GIT_BIN" -C "$BUNDLE_SRC" checkout --force FETCH_HEAD
    fi
fi

set -- \
    modules/value \
    modules/sys \
    modules/math \
    modules/linalg \
    modules/ode \
    modules/optim \
    modules/dsp \
    modules/io \
    modules/hdf5 \
    modules/str \
    modules/time \
    modules/table \
    modules/crypto \
    modules/engine \
    modules/pkg \
    modules/graphics \
    modules/ide_worker

if [ "$WITH_CODEGEN" -eq 1 ]; then
    set -- "$@" modules/codegen
fi
if [ "$WITH_IDE" -eq 1 ]; then
    set -- "$@" modules/ide
fi
for tb in $SELECTED_TOOLBOXES; do
    set -- "$@" "modules/$tb"
done

echo "==> Synchronizing $# NumKit submodules..."
"$GIT_BIN" -C "$BUNDLE_SRC" submodule sync --recursive
"$GIT_BIN" -c protocol.file.allow=always \
    -c url."https://github.com/".insteadOf="git@github.com:" \
    -C "$BUNDLE_SRC" submodule update --init --depth 1 -- "$@"

BUNDLE_BUILD="$BUNDLE_SRC/build"
CMAKE_TOOLBOXES="$(printf '%s' "$SELECTED_TOOLBOXES" | tr ' ' ';')"

if [ -f "$BUNDLE_BUILD/CMakeCache.txt" ]; then
    cached_zig=0
    if grep -q "CMAKE_CXX_COMPILER_ARG1:STRING=c++" "$BUNDLE_BUILD/CMakeCache.txt" 2>/dev/null || \
       grep -q "CMAKE_CXX_COMPILER:FILEPATH=.*zig" "$BUNDLE_BUILD/CMakeCache.txt" 2>/dev/null; then
        cached_zig=1
    fi
    if [ "$USE_ZIG" -ne "$cached_zig" ]; then
        echo "==> Toolchain changed since previous build; resetting CMake cache..."
        rm -rf "$BUNDLE_BUILD"
    fi
fi

echo "==> Configuring NumKit bundle..."
if [ "$USE_ZIG" -eq 1 ] && [ ! -f "$BUNDLE_BUILD/CMakeCache.txt" ] && [ -n "$NINJA_BIN" ]; then
    "$CMAKE_BIN" -Wno-deprecated -S "$BUNDLE_SRC" -B "$BUNDLE_BUILD" \
        -G Ninja \
        -DCMAKE_MAKE_PROGRAM="$NINJA_BIN" \
        -DCMAKE_CXX_COMPILER="$ZIG_BIN" \
        -DCMAKE_CXX_COMPILER_ARG1="c++" \
        -DCMAKE_C_COMPILER="$ZIG_BIN" \
        -DCMAKE_C_COMPILER_ARG1="cc" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DNUMKIT_WITH_SIMD="$WITH_SIMD" \
        -DNUMKIT_BUILD_CLI=ON \
        -DNUMKIT_BUILD_CODEGEN="$CODEGEN_FLAG" \
        -DNUMKIT_BUILD_IDE="$IDE_FLAG" \
        -DNUMKIT_BUILD_TESTS=OFF \
        -DNKCAS_BUILD_TESTS=OFF \
        -DNUMKIT_TOOLBOXES="$CMAKE_TOOLBOXES" \
        -DNUMKIT_INSTALL_VERSION_REF="$RESOLVED_REF"
else
    "$CMAKE_BIN" -Wno-deprecated -S "$BUNDLE_SRC" -B "$BUNDLE_BUILD" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DNUMKIT_WITH_SIMD="$WITH_SIMD" \
        -DNUMKIT_BUILD_CLI=ON \
        -DNUMKIT_BUILD_CODEGEN="$CODEGEN_FLAG" \
        -DNUMKIT_BUILD_IDE="$IDE_FLAG" \
        -DNUMKIT_BUILD_TESTS=OFF \
        -DNKCAS_BUILD_TESTS=OFF \
        -DNUMKIT_TOOLBOXES="$CMAKE_TOOLBOXES" \
        -DNUMKIT_INSTALL_VERSION_REF="$RESOLVED_REF"
fi

echo "==> Building NumKit bundle (Release, $JOBS jobs)..."
"$CMAKE_BIN" --build "$BUNDLE_BUILD" --config Release --parallel "$JOBS"

# Clean selected toolbox destinations and remove ABI-incompatible legacy plugins
for tb in $SELECTED_TOOLBOXES; do
    rm -rf "$MOD_DIR/$tb"
done
for mod_entry in "$MOD_DIR"/*; do
    [ -d "$mod_entry" ] || continue
    if [ -f "$mod_entry/manifest.json" ]; then
        if ! grep -Eq '"abi_version"[[:space:]]*:[[:space:]]*3([^0-9]|$)' "$mod_entry/manifest.json" 2>/dev/null; then
            echo "==> Removing ABI-incompatible legacy plugin '$(basename "$mod_entry")'..."
            rm -rf "$mod_entry"
        fi
    fi
done

echo "==> Installing NumKit SDK & runtime into $PREFIX..."
"$CMAKE_BIN" --install "$BUNDLE_BUILD" --prefix "$PREFIX" --config Release

if [ "$KEEP_BUILD" -eq 0 ]; then
    echo "==> Cleaning up intermediate build artifacts (pass --keep-build to retain)..."
    rm -rf "$BUNDLE_BUILD"
fi

if [ ! -x "$BIN_DIR/numkit" ]; then
    echo "Error: Installation verification failed ('$BIN_DIR/numkit' missing)." >&2
    exit 1
fi
VER_OUT="$("$BIN_DIR/numkit" --version)"

echo ""
echo "==> NumKit installed successfully ($VER_OUT)"
echo "    CLI:       $BIN_DIR/numkit"
if [ "$WITH_CODEGEN" -eq 1 ]; then
    echo "    Codegen:   $BIN_DIR/numkit-codegen"
fi
if [ "$WITH_IDE" -eq 1 ]; then
    echo "    IDE:       $BIN_DIR/numkit_ide"
fi
echo "    Toolboxes: $TB_DISPLAY"
echo "    SDK CMake: $LIB_DIR/cmake/numkitSdk/numkitSdkConfig.cmake"
echo ""
echo "    Add to your PATH:"
echo "      export PATH=\"$BIN_DIR:\$PATH\""
