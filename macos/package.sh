#!/usr/bin/env sh
# macos/package.sh — macOS Release Packager for NumKit (NumKit.app .tar.gz, portable .tar.gz, and -sdk.tar.gz)
set -eu

OUT_DIR=""
SOURCE_DIR=""
BUILD_DIR=""
PREFIX="${NUMKIT_PREFIX:-$HOME/.numkit}"
BUNDLE_URL="${NUMKIT_BUNDLE_URL:-https://github.com/numkit/bundle.git}"
INSTALL_BASE_URL="${NUMKIT_INSTALL_BASE_URL:-https://raw.githubusercontent.com/numkit/install/main}"
VERSION_REF=""
FORCE_HEAD=0
MODE="all"
WITH_SIMD="ON"
WITH_CODEGEN=1
WITH_IDE=1
NO_TOOLBOXES=0
TOOLBOXES=""
COMPILER_MODE="auto"
USE_ZIG=0
KEEP_BUILD=0
JOBS=""

OFFICIAL_TOOLBOXES="signal control stats wavelet audio comm image cas"

print_help() {
    cat <<'EOF'
Usage: macos/package.sh [options]

Builds a clean Release distribution of NumKit on macOS and produces:
  - numkit-<ver>-macos-<arch>.tar.gz           (relocatable NumKit.app bundle + CLI/toolboxes)
  - numkit-<ver>-macos-<arch>-sdk.tar.gz       (full C++/CMake SDK + runtime archive)
  - *.sha256                                   (SHA-256 checksum files)

Options:
  --out-dir <dir>                        Output directory for release artifacts (default: ./dist)
  --source <dir>                         Existing numkit/bundle checkout (optional)
  --build-dir <dir>                      Existing or persistent CMake build directory (optional)
  --prefix <dir>                         Toolchain cache prefix (default: $NUMKIT_PREFIX or ~/.numkit)
  --version <ref>                        Git tag, branch, or commit to package
  --head                                 Package latest 'main' branch instead of latest release tag
  --mode <all|runtime|sdk>               Artifact set to produce (default: all)
  --no-toolboxes                         Skip building official domain toolboxes
  --toolboxes <list>                     Build only a comma-separated subset of official toolboxes
  --no-ide                               Skip building NumKit desktop IDE (packages Unix runtime tree)
  --no-codegen                           Skip building numkit_codegen AOT transpiler
  --no-simd                              Disable Google Highway SIMD acceleration
  --compiler <auto|system|zig>           Toolchain compiler mode (default: auto)
  --use-zig                              Shorthand for '--compiler zig'
  --keep-build                           Retain temporary build workspace on exit
  -j, --jobs <N>                         Parallel build job count
  -h, --help                             Show this help message
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --out-dir)      OUT_DIR="$2"; shift 2 ;;
        --source)       SOURCE_DIR="$2"; shift 2 ;;
        --build-dir)    BUILD_DIR="$2"; shift 2 ;;
        --prefix)       PREFIX="$2"; shift 2 ;;
        --version)      VERSION_REF="$2"; shift 2 ;;
        --head)         FORCE_HEAD=1; shift ;;
        --mode)         MODE="$2"; shift 2 ;;
        --no-simd)      WITH_SIMD="OFF"; shift ;;
        --no-codegen)   WITH_CODEGEN=0; shift ;;
        --no-ide)       WITH_IDE=0; shift ;;
        --no-toolboxes) NO_TOOLBOXES=1; shift ;;
        --toolboxes)    TOOLBOXES="$TOOLBOXES $(printf '%s' "$2" | tr ',;' '  ')"; shift 2 ;;
        --compiler)     COMPILER_MODE="$2"; shift 2 ;;
        --use-zig)      USE_ZIG=1; COMPILER_MODE="zig"; shift ;;
        --keep-build)   KEEP_BUILD=1; shift ;;
        -j|--jobs)      JOBS="$2"; shift 2 ;;
        -h|--help)      print_help; exit 0 ;;
        *)
            echo "Error: Unknown option '$1' (run with --help for usage)." >&2
            exit 1
            ;;
    esac
done

case "$MODE" in
    all|runtime|app|tarball|sdk) ;;
    *)
        echo "Error: Invalid --mode '$MODE' (expected all, runtime, or sdk)." >&2
        exit 1
        ;;
esac

if [ "$(uname -s)" != "Darwin" ]; then
    echo "Error: macos/package.sh must be run on macOS." >&2
    exit 1
fi

RAW_ARCH="$(uname -m)"
case "$RAW_ARCH" in
    arm64|aarch64) PKG_ARCH="arm64" ;;
    x86_64|amd64)  PKG_ARCH="x86_64" ;;
    *)
        echo "Error: Unsupported macOS architecture '$RAW_ARCH'." >&2
        exit 1
        ;;
esac

if [ -z "$JOBS" ]; then
    JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
fi

is_official_toolbox() {
    candidate="$1"
    for valid in $OFFICIAL_TOOLBOXES; do
        if [ "$valid" = "$candidate" ]; then return 0; fi
    done
    return 1
}

SELECTED_TOOLBOXES=""
if [ "$NO_TOOLBOXES" -eq 1 ]; then
    SELECTED_TOOLBOXES=""
elif [ -n "$TOOLBOXES" ]; then
    for raw_tb in $TOOLBOXES; do
        clean_tb="$(printf '%s' "$raw_tb" | tr '[:upper:]' '[:lower:]')"
        clean_tb="${clean_tb#numkit-}"
        if ! is_official_toolbox "$clean_tb"; then
            echo "Error: Unknown official toolbox '$raw_tb'. Valid: $OFFICIAL_TOOLBOXES" >&2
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

SCRIPT_DIR=""
REPO_ROOT=""
if [ -f "$0" ]; then
    SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd || true)"
    if [ -n "$SCRIPT_DIR" ]; then
        REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." 2>/dev/null && pwd || true)"
    fi
fi

if [ -z "$OUT_DIR" ]; then
    if [ -n "$REPO_ROOT" ]; then
        OUT_DIR="$REPO_ROOT/dist"
    else
        OUT_DIR="$(pwd)/dist"
    fi
fi
mkdir -p "$OUT_DIR" "$PREFIX"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
PREFIX="$(cd "$PREFIX" && pwd)"

resolve_toolchain_script() {
    if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/toolchain.sh" ]; then
        echo "$SCRIPT_DIR/toolchain.sh"
        return
    fi
    tc_cache="$PREFIX/toolchain/scripts/macos"
    mkdir -p "$tc_cache"
    dest="$tc_cache/toolchain.sh"
    curl -fsSL "${INSTALL_BASE_URL%/}/macos/toolchain.sh" -o "$dest"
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

WORK_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/numkit_pkg_macos.XXXXXX")"
cleanup() {
    if [ "$KEEP_BUILD" -eq 1 ] && [ -z "$BUILD_DIR" ]; then
        echo "==> Retained temporary workspace: $WORK_ROOT"
    else
        rm -rf "$WORK_ROOT"
    fi
}
trap cleanup EXIT INT TERM

resolve_asset() {
    asset_name="$1"
    if [ -n "$REPO_ROOT" ] && [ -f "$REPO_ROOT/assets/$asset_name" ]; then
        echo "$REPO_ROOT/assets/$asset_name"
        return
    fi
    mkdir -p "$WORK_ROOT/assets"
    dest="$WORK_ROOT/assets/$asset_name"
    curl -fsSL "${INSTALL_BASE_URL%/}/assets/$asset_name" -o "$dest"
    echo "$dest"
}

write_sha256() {
    file_path="$1"
    file_dir="$(dirname -- "$file_path")"
    file_base="$(basename -- "$file_path")"
    hash="$(cd "$file_dir" && shasum -a 256 "$file_base" | awk '{print $1}')"
    printf '%s  %s\n' "$hash" "$file_base" > "$file_path.sha256"
    size_h="$(du -h "$file_path" | awk '{print $1}')"
    echo "==> Created $file_path ($size_h)"
    echo "    SHA256: $hash"
}

RESOLVED_SOURCE=""
RESOLVED_REF="local"
if [ -n "$SOURCE_DIR" ]; then
    RESOLVED_SOURCE="$(cd "$SOURCE_DIR" && pwd)"
    if [ ! -f "$RESOLVED_SOURCE/CMakeLists.txt" ]; then
        echo "Error: --source '$RESOLVED_SOURCE' does not contain CMakeLists.txt." >&2
        exit 1
    fi
elif [ -z "$VERSION_REF" ] && [ "$FORCE_HEAD" -eq 0 ] && [ -n "$REPO_ROOT" ] && [ -f "$REPO_ROOT/../bundle/CMakeLists.txt" ]; then
    RESOLVED_SOURCE="$(cd "$REPO_ROOT/../bundle" && pwd)"
else
    if [ "$FORCE_HEAD" -eq 1 ]; then
        RESOLVED_REF="main"
    elif [ -n "$VERSION_REF" ]; then
        RESOLVED_REF="$VERSION_REF"
    else
        latest_tag="$("$GIT_BIN" ls-remote --tags --refs "$BUNDLE_URL" 2>/dev/null \
            | sed -n 's|.*refs/tags/\(v[0-9][0-9]*\.[0-9][0-9]*\(\.[0-9][0-9]*\)\{0,1\}\)$|\1|p' \
            | sort -V 2>/dev/null | tail -n 1 || true)"
        RESOLVED_REF="${latest_tag:-main}"
    fi

    RESOLVED_SOURCE="$WORK_ROOT/bundle"
    echo "==> Cloning numkit/bundle ($RESOLVED_REF)..."
    if ! "$GIT_BIN" clone --depth 1 --branch "$RESOLVED_REF" "$BUNDLE_URL" "$RESOLVED_SOURCE"; then
        "$GIT_BIN" clone --depth 1 "$BUNDLE_URL" "$RESOLVED_SOURCE"
        "$GIT_BIN" -C "$RESOLVED_SOURCE" fetch --depth 1 origin "$RESOLVED_REF"
        "$GIT_BIN" -C "$RESOLVED_SOURCE" checkout --force FETCH_HEAD
    fi

    set -- \
        modules/value modules/sys modules/math modules/linalg \
        modules/ode modules/optim modules/dsp modules/io \
        modules/hdf5 modules/str modules/time modules/table \
        modules/crypto modules/engine modules/pkg modules/graphics \
        modules/ide_worker
    if [ "$WITH_CODEGEN" -eq 1 ]; then set -- "$@" modules/codegen; fi
    if [ "$WITH_IDE" -eq 1 ]; then set -- "$@" modules/ide; fi
    for tb in $SELECTED_TOOLBOXES; do set -- "$@" "modules/$tb"; done

    "$GIT_BIN" -C "$RESOLVED_SOURCE" submodule sync --recursive
    "$GIT_BIN" -c protocol.file.allow=always \
        -c url."https://github.com/".insteadOf="git@github.com:" \
        -C "$RESOLVED_SOURCE" submodule update --init --depth 1 -- "$@"
fi

SHORT_SHA=""
if [ -d "$RESOLVED_SOURCE/.git" ]; then
    SHORT_SHA="$("$GIT_BIN" -C "$RESOLVED_SOURCE" rev-parse --short HEAD 2>/dev/null || true)"
fi

if [ -n "$BUILD_DIR" ]; then
    mkdir -p "$BUILD_DIR"
    ACTIVE_BUILD="$(cd "$BUILD_DIR" && pwd)"
else
    ACTIVE_BUILD="$WORK_ROOT/build"
fi

CODEGEN_FLAG="OFF"
[ "$WITH_CODEGEN" -eq 1 ] && CODEGEN_FLAG="ON"
IDE_FLAG="OFF"
[ "$WITH_IDE" -eq 1 ] && IDE_FLAG="ON"
CMAKE_TBS="$(printf '%s' "$SELECTED_TOOLBOXES" | tr ' ' ';')"
MANIFEST_VER="main"
if [ -n "$VERSION_REF" ]; then
    MANIFEST_VER="$VERSION_REF"
elif [ "$RESOLVED_REF" != "local" ]; then
    MANIFEST_VER="$RESOLVED_REF"
fi

echo "==> NumKit macOS Release Packager"
echo "    Source:    $RESOLVED_SOURCE"
echo "    Build:     $ACTIVE_BUILD"
echo "    Output:    $OUT_DIR"
echo "    Mode:      $MODE"
echo "    Arch:      macos-$PKG_ARCH"

if [ "$USE_ZIG" -eq 1 ] && [ ! -f "$ACTIVE_BUILD/CMakeCache.txt" ] && [ -n "$NINJA_BIN" ]; then
    "$CMAKE_BIN" -Wno-deprecated -S "$RESOLVED_SOURCE" -B "$ACTIVE_BUILD" \
        -G Ninja \
        -DCMAKE_MAKE_PROGRAM="$NINJA_BIN" \
        -DCMAKE_CXX_COMPILER="$ZIG_BIN" \
        -DCMAKE_CXX_COMPILER_ARG1="c++" \
        -DCMAKE_C_COMPILER="$ZIG_BIN" \
        -DCMAKE_C_COMPILER_ARG1="cc" \
        -DCMAKE_BUILD_TYPE=Release \
        -DNUMKIT_BUNDLE_SYSTEM_RUNTIME=ON \
        -DNUMKIT_WITH_SIMD="$WITH_SIMD" \
        -DNUMKIT_BUILD_CLI=ON \
        -DNUMKIT_BUILD_CODEGEN="$CODEGEN_FLAG" \
        -DNUMKIT_BUILD_IDE="$IDE_FLAG" \
        -DNUMKIT_BUILD_TESTS=OFF \
        -DNKCAS_BUILD_TESTS=OFF \
        -DNUMKIT_TOOLBOXES="$CMAKE_TBS" \
        -DNUMKIT_INSTALL_VERSION_REF="$MANIFEST_VER"
else
    "$CMAKE_BIN" -Wno-deprecated -S "$RESOLVED_SOURCE" -B "$ACTIVE_BUILD" \
        -DCMAKE_BUILD_TYPE=Release \
        -DNUMKIT_BUNDLE_SYSTEM_RUNTIME=ON \
        -DNUMKIT_WITH_SIMD="$WITH_SIMD" \
        -DNUMKIT_BUILD_CLI=ON \
        -DNUMKIT_BUILD_CODEGEN="$CODEGEN_FLAG" \
        -DNUMKIT_BUILD_IDE="$IDE_FLAG" \
        -DNUMKIT_BUILD_TESTS=OFF \
        -DNKCAS_BUILD_TESTS=OFF \
        -DNUMKIT_TOOLBOXES="$CMAKE_TBS" \
        -DNUMKIT_INSTALL_VERSION_REF="$MANIFEST_VER"
fi

echo "==> Compiling Release targets ($JOBS jobs)..."
"$CMAKE_BIN" --build "$ACTIVE_BUILD" --config Release --parallel "$JOBS"

VER_LABEL="1.0.0"
SHORT_VER="1.0.0"
case "$VERSION_REF" in
    v[0-9]*|[0-9]*)
        VER_LABEL="${VERSION_REF#v}"
        SHORT_VER="$(printf '%s' "$VER_LABEL" | sed 's/-.*//')"
        ;;
    *)
        case "$RESOLVED_REF" in
            v[0-9]*)
                VER_LABEL="${RESOLVED_REF#v}"
                SHORT_VER="$(printf '%s' "$VER_LABEL" | sed 's/-.*//')"
                ;;
            *)
                if [ -n "$SHORT_SHA" ]; then
                    VER_LABEL="1.0.0-$SHORT_SHA"
                fi
                ;;
        esac
        ;;
esac

STAGE_PARENT="$WORK_ROOT/stage"
mkdir -p "$STAGE_PARENT"
PRODUCED=""

if [ "$MODE" = "all" ] || [ "$MODE" = "runtime" ] || [ "$MODE" = "app" ] || [ "$MODE" = "tarball" ]; then
    if [ "$WITH_IDE" -eq 1 ]; then
        APP_STAGE="$STAGE_PARENT/app_root"
        APP_BUNDLE="$APP_STAGE/NumKit.app"
        rm -rf "$APP_STAGE"
        mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources/usr"

        echo "==> Staging NumKit.app bundle ($APP_BUNDLE)..."
        "$CMAKE_BIN" --install "$ACTIVE_BUILD" --prefix "$APP_BUNDLE/Contents/Resources/usr" --component runtime --config Release >/dev/null
        printf '%s' "$VER_LABEL" > "$APP_BUNDLE/Contents/Resources/usr/VERSION"
        "$APP_BUNDLE/Contents/Resources/usr/bin/numkit" --version >/dev/null

        ICON_ICNS_SRC="$(resolve_asset numkit.icns)"
        cp "$ICON_ICNS_SRC" "$APP_BUNDLE/Contents/Resources/numkit.icns"

        cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>NumKit</string>
    <key>CFBundleDisplayName</key>
    <string>NumKit</string>
    <key>CFBundleIdentifier</key>
    <string>io.numkit.ide</string>
    <key>CFBundleVersion</key>
    <string>${VER_LABEL}</string>
    <key>CFBundleShortVersionString</key>
    <string>${SHORT_VER}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>NumKit</string>
    <key>CFBundleIconFile</key>
    <string>numkit.icns</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

        cat > "$APP_BUNDLE/Contents/MacOS/NumKit" <<'EOF'
#!/usr/bin/env sh
set -eu
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
USR_DIR="$(CDPATH= cd -- "$HERE/../Resources/usr" && pwd)"
export NUMKIT_PREFIX="$USR_DIR"
export NUMKIT_MODULES_PATH="$USR_DIR/modules"
export PATH="$USR_DIR/bin:$PATH"
if [ $# -gt 0 ] && [ "$1" = "--cli" ]; then
    shift
    exec "$USR_DIR/bin/numkit" "$@"
fi
if [ -x "$USR_DIR/bin/numkit_ide" ]; then
    exec "$USR_DIR/bin/numkit_ide" "$@"
fi
exec "$USR_DIR/bin/numkit" "$@"
EOF
        chmod +x "$APP_BUNDLE/Contents/MacOS/NumKit"

        APP_TAR="$OUT_DIR/numkit-${VER_LABEL}-macos-${PKG_ARCH}.tar.gz"
        rm -f "$APP_TAR"
        tar -czf "$APP_TAR" -C "$APP_STAGE" "NumKit.app"
        write_sha256 "$APP_TAR"
        PRODUCED="${PRODUCED:+$PRODUCED
}$APP_TAR"
    else
        RT_NAME="numkit-${VER_LABEL}-macos-${PKG_ARCH}"
        RT_STAGE="$STAGE_PARENT/$RT_NAME"
        rm -rf "$RT_STAGE"
        echo "==> Staging portable runtime archive ($RT_NAME)..."
        "$CMAKE_BIN" --install "$ACTIVE_BUILD" --prefix "$RT_STAGE" --component runtime --config Release >/dev/null
        printf '%s' "$VER_LABEL" > "$RT_STAGE/VERSION"
        "$RT_STAGE/bin/numkit" --version >/dev/null

        RT_TAR="$OUT_DIR/${RT_NAME}.tar.gz"
        rm -f "$RT_TAR"
        tar -czf "$RT_TAR" -C "$STAGE_PARENT" "$RT_NAME"
        write_sha256 "$RT_TAR"
        PRODUCED="${PRODUCED:+$PRODUCED
}$RT_TAR"
    fi
fi

if [ "$MODE" = "all" ] || [ "$MODE" = "sdk" ]; then
    SDK_NAME="numkit-${VER_LABEL}-macos-${PKG_ARCH}-sdk"
    SDK_STAGE="$STAGE_PARENT/$SDK_NAME"
    rm -rf "$SDK_STAGE"
    echo "==> Staging full SDK + runtime archive ($SDK_NAME)..."
    "$CMAKE_BIN" --install "$ACTIVE_BUILD" --prefix "$SDK_STAGE" --config Release >/dev/null
    printf '%s' "$VER_LABEL" > "$SDK_STAGE/VERSION"
    if [ "$WITH_CODEGEN" -eq 1 ]; then
        test -f "$SDK_STAGE/include/numkit/codegen/rt_keel.hpp"
        test -f "$SDK_STAGE/include/keel/core.h"
        test ! -f "$SDK_STAGE/include/numkit/codegen/aot_config.hpp"
        if [ -x "$SDK_STAGE/bin/numkit_codegen" ]; then
            "$SDK_STAGE/bin/numkit_codegen" --help >/dev/null
        else
            "$SDK_STAGE/bin/numkit" codegen --help >/dev/null
        fi
    fi

    SDK_TAR="$OUT_DIR/${SDK_NAME}.tar.gz"
    rm -f "$SDK_TAR"
    tar -czf "$SDK_TAR" -C "$STAGE_PARENT" "$SDK_NAME"
    write_sha256 "$SDK_TAR"
    PRODUCED="${PRODUCED:+$PRODUCED
}$SDK_TAR"
fi

echo ""
echo "==> Packaging complete! Artifacts in $OUT_DIR:"
printf '%s\n' "$PRODUCED" | while IFS= read -r item; do
    [ -n "$item" ] && echo "    - $item"
done
