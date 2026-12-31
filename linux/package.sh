#!/usr/bin/env sh
# linux/package.sh — Linux Release Packager for NumKit (.AppImage, portable .tar.gz, and -sdk.tar.gz)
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
Usage: linux/package.sh [options]

Builds a clean Release distribution of NumKit on Linux and produces:
  - numkit-<ver>-linux-<arch>.AppImage         (single-file desktop IDE + multi-call CLI/codegen)
  - numkit_<ver>_<amd64|arm64>.deb             (Debian/Ubuntu/WSL native package)
  - numkit-<ver>-linux-<arch>.tar.gz           (portable runtime archive without SDK bloat)
  - numkit-<ver>-linux-<arch>-sdk.tar.gz       (full C++/CMake SDK + runtime archive)
  - *.sha256                                   (SHA-256 checksum files)

Options:
  --out-dir <dir>                        Output directory for release artifacts (default: ./dist)
  --source <dir>                         Existing numkit/bundle checkout (optional)
  --build-dir <dir>                      Existing or persistent CMake build directory (optional)
  --prefix <dir>                         Toolchain cache prefix (default: $NUMKIT_PREFIX or ~/.numkit)
  --version <ref>                        Git tag, branch, or commit to package
  --head                                 Package latest 'main' branch instead of latest release tag
  --mode <all|runtime|appimage|deb|tarball|sdk>
                                         Artifact set to produce (default: all)
  --no-toolboxes                         Skip building official domain toolboxes
  --toolboxes <list>                     Build only a comma-separated subset of official toolboxes
  --no-ide                               Skip building NumKit desktop IDE (numkit_ide)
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
    all|runtime|appimage|deb|tarball|sdk) ;;
    *)
        echo "Error: Invalid --mode '$MODE' (expected all, runtime, appimage, deb, tarball, or sdk)." >&2
        exit 1
        ;;
esac

if [ "$(uname -s)" != "Linux" ]; then
    echo "Error: linux/package.sh must be run on Linux." >&2
    exit 1
fi

RAW_ARCH="$(uname -m)"
case "$RAW_ARCH" in
    x86_64|amd64)
        PKG_ARCH="x86_64"
        APPIMAGE_ARCH="x86_64"
        DEB_ARCH="amd64"
        ;;
    aarch64|arm64)
        PKG_ARCH="aarch64"
        APPIMAGE_ARCH="aarch64"
        DEB_ARCH="arm64"
        ;;
    *)
        echo "Error: Unsupported Linux architecture '$RAW_ARCH'." >&2
        exit 1
        ;;
esac

if [ -z "$JOBS" ]; then
    if command -v nproc >/dev/null 2>&1; then
        JOBS="$(nproc)"
    else
        JOBS=4
    fi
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
    tc_cache="$PREFIX/toolchain/scripts/linux"
    mkdir -p "$tc_cache"
    dest="$tc_cache/toolchain.sh"
    curl -fsSL "${INSTALL_BASE_URL%/}/linux/toolchain.sh" -o "$dest"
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

WORK_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/numkit_pkg_linux.XXXXXX")"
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
    if command -v sha256sum >/dev/null 2>&1; then
        hash="$(cd "$file_dir" && sha256sum "$file_base" | awk '{print $1}')"
    elif command -v shasum >/dev/null 2>&1; then
        hash="$(cd "$file_dir" && shasum -a 256 "$file_base" | awk '{print $1}')"
    else
        hash="$(openssl dgst -sha256 "$file_path" | awk '{print $NF}')"
    fi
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

echo "==> NumKit Linux Release Packager"
echo "    Source:    $RESOLVED_SOURCE"
echo "    Build:     $ACTIVE_BUILD"
echo "    Output:    $OUT_DIR"
echo "    Mode:      $MODE"
echo "    Arch:      linux-$PKG_ARCH"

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
case "$VERSION_REF" in
    v[0-9]*|[0-9]*) VER_LABEL="${VERSION_REF#v}" ;;
    *)
        case "$RESOLVED_REF" in
            v[0-9]*) VER_LABEL="${RESOLVED_REF#v}" ;;
            *)
                if [ -n "$SHORT_SHA" ]; then
                    VER_LABEL="1.0.0-$SHORT_SHA"
                fi
                ;;
        esac
        ;;
esac

ensure_appimagetool() {
    if command -v appimagetool >/dev/null 2>&1; then
        command -v appimagetool
        return
    fi
    tool_dir="$PREFIX/toolchain/appimagetool"
    tool_bin="$tool_dir/appimagetool-$APPIMAGE_ARCH.AppImage"
    if [ ! -x "$tool_bin" ]; then
        mkdir -p "$tool_dir"
        tool_url="https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-${APPIMAGE_ARCH}.AppImage"
        echo "==> Downloading appimagetool ($APPIMAGE_ARCH)..." >&2
        curl -fsSL "$tool_url" -o "$tool_bin.tmp"
        chmod +x "$tool_bin.tmp"
        mv "$tool_bin.tmp" "$tool_bin"
    fi
    echo "$tool_bin"
}

STAGE_PARENT="$WORK_ROOT/stage"
mkdir -p "$STAGE_PARENT"
PRODUCED=""

if [ "$MODE" = "all" ] || [ "$MODE" = "runtime" ] || [ "$MODE" = "appimage" ]; then
    APPDIR="$STAGE_PARENT/NumKit.AppDir"
    rm -rf "$APPDIR"
    mkdir -p "$APPDIR/usr/share/applications" \
             "$APPDIR/usr/share/icons/hicolor/512x512/apps" \
             "$APPDIR/usr/share/icons/hicolor/scalable/apps"

    echo "==> Staging AppDir ($APPDIR)..."
    "$CMAKE_BIN" --install "$ACTIVE_BUILD" --prefix "$APPDIR/usr" --component runtime --config Release >/dev/null
    printf '%s' "$VER_LABEL" > "$APPDIR/usr/VERSION"

    # Smoke-test staged binary inside AppDir
    "$APPDIR/usr/bin/numkit" --version >/dev/null

    APPRUN_SRC="$(resolve_asset AppRun)"
    DESKTOP_SRC="$(resolve_asset numkit.desktop)"
    ICON_PNG_SRC="$(resolve_asset numkit.png)"
    ICON_SVG_SRC="$(resolve_asset numkit.svg)"

    cp "$APPRUN_SRC" "$APPDIR/AppRun"
    chmod +x "$APPDIR/AppRun"
    cp "$DESKTOP_SRC" "$APPDIR/numkit.desktop"
    if [ ! -x "$APPDIR/usr/bin/numkit_ide" ]; then
        sed 's/^Terminal=false$/Terminal=true/' "$DESKTOP_SRC" > "$APPDIR/numkit.desktop"
    fi
    cp "$APPDIR/numkit.desktop" "$APPDIR/usr/share/applications/numkit.desktop"
    cp "$ICON_PNG_SRC" "$APPDIR/numkit.png"
    cp "$ICON_PNG_SRC" "$APPDIR/usr/share/icons/hicolor/512x512/apps/numkit.png"
    cp "$ICON_SVG_SRC" "$APPDIR/usr/share/icons/hicolor/scalable/apps/numkit.svg"
    ln -sf numkit.png "$APPDIR/.DirIcon"

    APPIMAGETOOL="$(ensure_appimagetool)"
    APPIMAGE_OUT="$OUT_DIR/numkit-${VER_LABEL}-linux-${PKG_ARCH}.AppImage"
    rm -f "$APPIMAGE_OUT"

    echo "==> Building AppImage ($APPIMAGE_OUT)..."
    ARCH="$APPIMAGE_ARCH" APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL" "$APPDIR" "$APPIMAGE_OUT"
    chmod +x "$APPIMAGE_OUT"
    write_sha256 "$APPIMAGE_OUT"
    PRODUCED="${PRODUCED:+$PRODUCED
}$APPIMAGE_OUT"
fi

if [ "$MODE" = "all" ] || [ "$MODE" = "runtime" ] || [ "$MODE" = "tarball" ]; then
    RT_NAME="numkit-${VER_LABEL}-linux-${PKG_ARCH}"
    RT_STAGE="$STAGE_PARENT/$RT_NAME"
    rm -rf "$RT_STAGE"
    echo "==> Staging portable runtime archive ($RT_NAME)..."
    "$CMAKE_BIN" --install "$ACTIVE_BUILD" --prefix "$RT_STAGE" --component runtime --config Release >/dev/null
    printf '%s' "$VER_LABEL" > "$RT_STAGE/VERSION"
    "$RT_STAGE/bin/numkit" --version >/dev/null

    cat > "$RT_STAGE/numkit" <<'EOF'
#!/usr/bin/env sh
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
exec "$HERE/bin/numkit" "$@"
EOF
    chmod +x "$RT_STAGE/numkit"

    if [ -x "$RT_STAGE/bin/numkit_ide" ]; then
        cat > "$RT_STAGE/numkit-ide" <<'EOF'
#!/usr/bin/env sh
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
exec "$HERE/bin/numkit_ide" "$@"
EOF
        chmod +x "$RT_STAGE/numkit-ide"
    fi

    RT_TAR="$OUT_DIR/${RT_NAME}.tar.gz"
    rm -f "$RT_TAR"
    tar -czf "$RT_TAR" -C "$STAGE_PARENT" "$RT_NAME"
    write_sha256 "$RT_TAR"
    PRODUCED="${PRODUCED:+$PRODUCED
}$RT_TAR"
fi

if [ "$MODE" = "all" ] || [ "$MODE" = "runtime" ] || [ "$MODE" = "deb" ]; then
    if ! command -v dpkg-deb >/dev/null 2>&1; then
        if [ "$MODE" = "deb" ]; then
            echo "Error: dpkg-deb is required for --mode deb." >&2
            exit 1
        fi
        echo "==> [WARN] dpkg-deb not found; skipping .deb package." >&2
    else
        DEB_STAGE="$STAGE_PARENT/numkit_deb"
        rm -rf "$DEB_STAGE"
        mkdir -p "$DEB_STAGE/DEBIAN" \
                 "$DEB_STAGE/opt/numkit" \
                 "$DEB_STAGE/usr/bin" \
                 "$DEB_STAGE/usr/share/applications" \
                 "$DEB_STAGE/usr/share/icons/hicolor/512x512/apps" \
                 "$DEB_STAGE/usr/share/icons/hicolor/scalable/apps"

        echo "==> Staging Debian package ($DEB_STAGE)..."
        "$CMAKE_BIN" --install "$ACTIVE_BUILD" --prefix "$DEB_STAGE/opt/numkit" --component runtime --config Release >/dev/null
        printf '%s' "$VER_LABEL" > "$DEB_STAGE/opt/numkit/VERSION"
        "$DEB_STAGE/opt/numkit/bin/numkit" --version >/dev/null

        ln -sf /opt/numkit/bin/numkit "$DEB_STAGE/usr/bin/numkit"
        if [ -x "$DEB_STAGE/opt/numkit/bin/numkit_codegen" ]; then
            ln -sf /opt/numkit/bin/numkit_codegen "$DEB_STAGE/usr/bin/numkit_codegen"
        fi
        if [ -x "$DEB_STAGE/opt/numkit/bin/numkit_ide" ]; then
            ln -sf /opt/numkit/bin/numkit_ide "$DEB_STAGE/usr/bin/numkit_ide"
            ln -sf /opt/numkit/bin/numkit_ide "$DEB_STAGE/usr/bin/numkit-ide"
        fi

        DESKTOP_SRC="$(resolve_asset numkit.desktop)"
        ICON_PNG_SRC="$(resolve_asset numkit.png)"
        ICON_SVG_SRC="$(resolve_asset numkit.svg)"
        if [ -x "$DEB_STAGE/opt/numkit/bin/numkit_ide" ]; then
            cp "$DESKTOP_SRC" "$DEB_STAGE/usr/share/applications/numkit.desktop"
        else
            sed 's/^Exec=.*/Exec=numkit/; s/^TryExec=.*/TryExec=numkit/; s/^Terminal=false$/Terminal=true/' \
                "$DESKTOP_SRC" > "$DEB_STAGE/usr/share/applications/numkit.desktop"
        fi
        cp "$ICON_PNG_SRC" "$DEB_STAGE/usr/share/icons/hicolor/512x512/apps/numkit.png"
        cp "$ICON_SVG_SRC" "$DEB_STAGE/usr/share/icons/hicolor/scalable/apps/numkit.svg"
        chmod 0644 "$DEB_STAGE/usr/share/applications/numkit.desktop" \
                   "$DEB_STAGE/usr/share/icons/hicolor/512x512/apps/numkit.png" \
                   "$DEB_STAGE/usr/share/icons/hicolor/scalable/apps/numkit.svg"

        # Debian version policy: use '~' for prerelease suffixes so final 1.0.0 upgrades 1.0.0~preview.1 cleanly
        DEB_VER="$(printf '%s' "$VER_LABEL" | sed 's/-/~/')"
        INSTALLED_KB="$(du -sk "$DEB_STAGE/opt" "$DEB_STAGE/usr" | awk '{s+=$1} END {print s}')"

        cat > "$DEB_STAGE/DEBIAN/control" <<EOF
Package: numkit
Version: ${DEB_VER}
Section: science
Priority: optional
Architecture: ${DEB_ARCH}
Installed-Size: ${INSTALLED_KB}
Depends: libc6 (>= 2.35), libstdc++6 (>= 12), libgcc-s1
Maintainer: NumKit Contributors <https://github.com/numkit/bundle>
Homepage: https://github.com/numkit/bundle
Description: High-performance C++20 scientific computing runtime and desktop IDE
 NumKit provides a high-performance numerical computing CLI/REPL runtime,
 an ahead-of-time C++20 transpiler (numkit build / numkit codegen), a native GPU-accelerated
 desktop IDE with interactive 2D/3D plotting (numkit_ide), a package manager,
 and eight official domain toolboxes.
EOF

        cat > "$DEB_STAGE/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications 2>/dev/null || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
fi
EOF
        chmod 0755 "$DEB_STAGE/DEBIAN/postinst"

        cat > "$DEB_STAGE/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications 2>/dev/null || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
fi
EOF
        chmod 0755 "$DEB_STAGE/DEBIAN/postrm"

        DEB_OUT="$OUT_DIR/numkit_${VER_LABEL}_${DEB_ARCH}.deb"
        rm -f "$DEB_OUT"
        echo "==> Building Debian package ($DEB_OUT)..."
        if dpkg-deb --help 2>&1 | grep -q -- '--root-owner-group'; then
            dpkg-deb --root-owner-group --build "$DEB_STAGE" "$DEB_OUT" >/dev/null
        else
            dpkg-deb --build "$DEB_STAGE" "$DEB_OUT" >/dev/null
        fi
        write_sha256 "$DEB_OUT"
        PRODUCED="${PRODUCED:+$PRODUCED
}$DEB_OUT"
    fi
fi

if [ "$MODE" = "all" ] || [ "$MODE" = "sdk" ]; then
    SDK_NAME="numkit-${VER_LABEL}-linux-${PKG_ARCH}-sdk"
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
