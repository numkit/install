#!/usr/bin/env sh
# linux/cmake.sh — Standalone CMake (>= 3.21) & Ninja locator/installer for Linux
set -eu

PREFIX="${NUMKIT_PREFIX:-$HOME/.numkit}"
CMAKE_VER="3.30.5"
NINJA_VER="1.12.1"
FORCE_PORTABLE=0
SKIP_NINJA=0
CHECK=0
QUIET=0
PRINT_VARS=0

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) PREFIX="$2"; shift 2 ;;
        --cmake-version) CMAKE_VER="$2"; shift 2 ;;
        --ninja-version) NINJA_VER="$2"; shift 2 ;;
        --force-portable) FORCE_PORTABLE=1; shift ;;
        --skip-ninja) SKIP_NINJA=1; shift ;;
        --check) CHECK=1; shift ;;
        --quiet) QUIET=1; shift ;;
        --print-vars) PRINT_VARS=1; shift ;;
        -h|--help)
            echo "Usage: cmake.sh [--prefix <dir>] [--force-portable] [--skip-ninja] [--check] [--quiet]"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

log_info() {
    if [ "$QUIET" -eq 0 ]; then
        echo "$1" >&2
    fi
}

ARCH="$(uname -m)"
case "$ARCH" in
    x86_64|amd64) PKG_ARCH="x86_64" ;;
    aarch64|arm64) PKG_ARCH="aarch64" ;;
    *) PKG_ARCH="$ARCH" ;;
esac

TOOLCHAIN_DIR="$PREFIX/toolchain"
PORTABLE_CMAKE="$TOOLCHAIN_DIR/cmake/bin/cmake"
PORTABLE_NINJA="$TOOLCHAIN_DIR/ninja/ninja"

cmake_meets_min_version() {
    exe="$1"
    if [ ! -x "$exe" ]; then return 1; fi
    ver_str="$("$exe" --version 2>/dev/null | sed -n '1s/.*[^0-9]\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')"
    if [ -z "$ver_str" ]; then return 1; fi
    maj="${ver_str%%.*}"
    min="${ver_str#*.}"
    if [ "$maj" -gt 3 ] 2>/dev/null; then return 0; fi
    if [ "$maj" -eq 3 ] && [ "$min" -ge 21 ] 2>/dev/null; then return 0; fi
    return 1
}

find_cmake() {
    if cmake_meets_min_version "$PORTABLE_CMAKE"; then
        echo "$PORTABLE_CMAKE"
        return
    fi
    if [ "$FORCE_PORTABLE" -eq 0 ] && command -v cmake >/dev/null 2>&1; then
        sys_cmake="$(command -v cmake)"
        if cmake_meets_min_version "$sys_cmake"; then
            echo "$sys_cmake"
            return
        fi
    fi
    echo ""
}

find_ninja() {
    if [ -x "$PORTABLE_NINJA" ]; then
        echo "$PORTABLE_NINJA"
        return
    fi
    if [ "$FORCE_PORTABLE" -eq 0 ] && command -v ninja >/dev/null 2>&1; then
        command -v ninja
        return
    fi
    echo ""
}

extract_zip() {
    zip_file="$1"
    dest_dir="$2"
    if command -v unzip >/dev/null 2>&1; then
        unzip -qo "$zip_file" -d "$dest_dir"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -m zipfile -e "$zip_file" "$dest_dir"
    elif command -v bsdtar >/dev/null 2>&1; then
        bsdtar -xf "$zip_file" -C "$dest_dir"
    else
        echo "Error: 'unzip' or 'python3' required to extract $zip_file." >&2
        exit 1
    fi
}

CMAKE_BIN="$(find_cmake)"
NINJA_BIN=""
if [ "$SKIP_NINJA" -eq 0 ]; then
    NINJA_BIN="$(find_ninja)"
fi

if [ "$CHECK" -eq 1 ]; then
    rc=0
    if [ -n "$CMAKE_BIN" ]; then
        cver="$("$CMAKE_BIN" --version 2>/dev/null | head -n 1)"
        log_info "  [OK]      CMake     : $CMAKE_BIN ($cver)"
    else
        log_info "  [MISSING] CMake     : >= 3.21 not installed"
        rc=1
    fi
    if [ "$SKIP_NINJA" -eq 0 ]; then
        if [ -n "$NINJA_BIN" ]; then
            nver="$("$NINJA_BIN" --version 2>/dev/null | head -n 1)"
            log_info "  [OK]      Ninja     : $NINJA_BIN (ninja $nver)"
        else
            log_info "  [MISSING] Ninja     : not installed"
            rc=1
        fi
    fi
    if [ "$PRINT_VARS" -eq 1 ]; then
        echo "CMAKE_BIN=$CMAKE_BIN"
        echo "NINJA_BIN=$NINJA_BIN"
    fi
    exit "$rc"
fi

mkdir -p "$TOOLCHAIN_DIR"

if [ -z "$CMAKE_BIN" ]; then
    CMAKE_PKG="cmake-${CMAKE_VER}-linux-${PKG_ARCH}"
    CMAKE_URL="https://github.com/Kitware/CMake/releases/download/v${CMAKE_VER}/${CMAKE_PKG}.tar.gz"
    log_info "==> Downloading portable CMake ($CMAKE_VER, linux-$PKG_ARCH)..."
    rm -rf "$TOOLCHAIN_DIR/cmake_tmp" "$TOOLCHAIN_DIR/cmake"
    mkdir -p "$TOOLCHAIN_DIR/cmake_tmp"
    curl -fsSL "$CMAKE_URL" -o "$TOOLCHAIN_DIR/cmake.tar.gz"
    tar -xzf "$TOOLCHAIN_DIR/cmake.tar.gz" -C "$TOOLCHAIN_DIR/cmake_tmp"
    mv "$TOOLCHAIN_DIR/cmake_tmp/${CMAKE_PKG}" "$TOOLCHAIN_DIR/cmake"
    rm -rf "$TOOLCHAIN_DIR/cmake_tmp" "$TOOLCHAIN_DIR/cmake.tar.gz"
    CMAKE_BIN="$PORTABLE_CMAKE"
fi

if [ "$SKIP_NINJA" -eq 0 ] && [ -z "$NINJA_BIN" ]; then
    if [ "$PKG_ARCH" = "aarch64" ]; then
        NINJA_ZIP="ninja-linux-aarch64.zip"
    else
        NINJA_ZIP="ninja-linux.zip"
    fi
    log_info "==> Downloading portable Ninja ($NINJA_VER, linux-$PKG_ARCH)..."
    mkdir -p "$TOOLCHAIN_DIR/ninja"
    curl -fsSL "https://github.com/ninja-build/ninja/releases/download/v${NINJA_VER}/${NINJA_ZIP}" -o "$TOOLCHAIN_DIR/ninja.zip"
    extract_zip "$TOOLCHAIN_DIR/ninja.zip" "$TOOLCHAIN_DIR/ninja"
    chmod +x "$PORTABLE_NINJA"
    rm -f "$TOOLCHAIN_DIR/ninja.zip"
    NINJA_BIN="$PORTABLE_NINJA"
fi

cver="$("$CMAKE_BIN" --version 2>/dev/null | head -n 1)"
log_info "==> CMake ready: $CMAKE_BIN ($cver)"
if [ "$SKIP_NINJA" -eq 0 ] && [ -n "$NINJA_BIN" ]; then
    nver="$("$NINJA_BIN" --version 2>/dev/null | head -n 1)"
    log_info "==> Ninja ready: $NINJA_BIN (ninja $nver)"
fi

if [ "$PRINT_VARS" -eq 1 ]; then
    echo "CMAKE_BIN=$CMAKE_BIN"
    echo "NINJA_BIN=$NINJA_BIN"
fi
