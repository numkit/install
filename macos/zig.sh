#!/usr/bin/env sh
# macos/zig.sh — Standalone portable Zig C++20 toolchain installer for macOS
set -eu

PREFIX="${NUMKIT_PREFIX:-$HOME/.numkit}"
ZIG_VER="0.13.0"
FORCE_PORTABLE=0
CHECK=0
QUIET=0
PRINT_PATH=0

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) PREFIX="$2"; shift 2 ;;
        --zig-version) ZIG_VER="$2"; shift 2 ;;
        --force-portable) FORCE_PORTABLE=1; shift ;;
        --check) CHECK=1; shift ;;
        --quiet) QUIET=1; shift ;;
        --print-path) PRINT_PATH=1; shift ;;
        -h|--help)
            echo "Usage: zig.sh [--prefix <dir>] [--zig-version <ver>] [--force-portable] [--check] [--quiet]"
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
    x86_64|amd64) ZIG_ARCH="x86_64" ;;
    aarch64|arm64) ZIG_ARCH="aarch64" ;;
    *) ZIG_ARCH="$ARCH" ;;
esac

TOOLCHAIN_DIR="$PREFIX/toolchain"
PORTABLE_ZIG="$TOOLCHAIN_DIR/zig/zig"

ZIG_BIN=""
if [ -x "$PORTABLE_ZIG" ]; then
    ZIG_BIN="$PORTABLE_ZIG"
elif [ "$FORCE_PORTABLE" -eq 0 ] && command -v zig >/dev/null 2>&1; then
    ZIG_BIN="$(command -v zig)"
fi

if [ "$CHECK" -eq 1 ]; then
    if [ -n "$ZIG_BIN" ]; then
        ver="$("$ZIG_BIN" version 2>/dev/null || true)"
        log_info "  [OK]      Zig C++   : $ZIG_BIN (zig $ver)"
        if [ "$PRINT_PATH" -eq 1 ]; then echo "$ZIG_BIN"; fi
        exit 0
    else
        log_info "  [MISSING] Zig C++   : not installed"
        exit 1
    fi
fi

if [ -z "$ZIG_BIN" ]; then
    mkdir -p "$TOOLCHAIN_DIR"
    ZIG_PKG="zig-macos-${ZIG_ARCH}-${ZIG_VER}"
    ZIG_URL="https://ziglang.org/download/${ZIG_VER}/${ZIG_PKG}.tar.xz"
    log_info "==> Downloading portable Zig C++ toolchain ($ZIG_VER, macos-$ZIG_ARCH)..."
    curl -fsSL "$ZIG_URL" -o "$TOOLCHAIN_DIR/${ZIG_PKG}.tar.xz"
    rm -rf "$TOOLCHAIN_DIR/zig_tmp" "$TOOLCHAIN_DIR/zig"
    mkdir -p "$TOOLCHAIN_DIR/zig_tmp"
    tar -xJf "$TOOLCHAIN_DIR/${ZIG_PKG}.tar.xz" -C "$TOOLCHAIN_DIR/zig_tmp"
    mv "$TOOLCHAIN_DIR/zig_tmp/${ZIG_PKG}" "$TOOLCHAIN_DIR/zig"
    rm -rf "$TOOLCHAIN_DIR/zig_tmp" "$TOOLCHAIN_DIR/${ZIG_PKG}.tar.xz"
    ZIG_BIN="$PORTABLE_ZIG"
fi

ver="$("$ZIG_BIN" version 2>/dev/null || true)"
log_info "==> Zig C++ ready: $ZIG_BIN (zig $ver)"
if [ "$PRINT_PATH" -eq 1 ]; then
    echo "$ZIG_BIN"
fi
