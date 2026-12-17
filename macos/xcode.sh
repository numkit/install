#!/usr/bin/env sh
# macos/xcode.sh — Xcode Command Line Tools (AppleClang C++20 + Git) locator & installer for macOS
set -eu

CHECK=0
QUIET=0
PRINT_VARS=0

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) shift 2 ;;
        --check) CHECK=1; shift ;;
        --quiet) QUIET=1; shift ;;
        --print-vars) PRINT_VARS=1; shift ;;
        -h|--help)
            echo "Usage: xcode.sh [--check] [--quiet] [--print-vars]"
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

has_clt() {
    xcode-select -p >/dev/null 2>&1
}

GIT_BIN=""
CXX_BIN=""
if has_clt; then
    if command -v git >/dev/null 2>&1; then GIT_BIN="$(command -v git)"; fi
    if command -v clang++ >/dev/null 2>&1; then CXX_BIN="$(command -v clang++)"; fi
else
    for p in /opt/homebrew/bin/git /usr/local/bin/git; do
        if [ -x "$p" ]; then GIT_BIN="$p"; break; fi
    done
    for p in /opt/homebrew/opt/llvm/bin/clang++ /usr/local/opt/llvm/bin/clang++; do
        if [ -x "$p" ]; then CXX_BIN="$p"; break; fi
    done
fi

if [ "$CHECK" -eq 1 ]; then
    rc=0
    if [ -n "$GIT_BIN" ]; then
        gver="$("$GIT_BIN" --version 2>/dev/null || true)"
        log_info "  [OK]      Git       : $GIT_BIN ($gver)"
    else
        log_info "  [MISSING] Git       : Xcode Command Line Tools not installed"
        rc=1
    fi
    if [ -n "$CXX_BIN" ]; then
        cver="$("$CXX_BIN" --version 2>/dev/null | head -n 1)"
        log_info "  [OK]      AppleClang: $CXX_BIN ($cver)"
    else
        log_info "  [MISSING] AppleClang: Xcode Command Line Tools not installed"
        rc=1
    fi
    if [ "$PRINT_VARS" -eq 1 ]; then
        echo "GIT_BIN=$GIT_BIN"
        echo "CXX_BIN=$CXX_BIN"
    fi
    exit "$rc"
fi

if [ -z "$GIT_BIN" ] || [ -z "$CXX_BIN" ]; then
    if command -v brew >/dev/null 2>&1 && [ -z "$GIT_BIN" ]; then
        log_info "==> Installing Git via Homebrew..."
        brew install git >&2
    fi
    if ! has_clt; then
        log_info "==> Triggering Xcode Command Line Tools installation..."
        xcode-select --install >&2 || true
        echo "Please complete the Xcode Command Line Tools dialog if prompted, then re-run." >&2
        if ! has_clt; then
            exit 1
        fi
    fi
    if command -v git >/dev/null 2>&1; then GIT_BIN="$(command -v git)"; fi
    if command -v clang++ >/dev/null 2>&1; then CXX_BIN="$(command -v clang++)"; fi
fi

if [ -z "$GIT_BIN" ]; then
    echo "Error: 'git' is still unavailable on macOS." >&2
    exit 1
fi

log_info "==> Xcode Command Line Tools ready (git: $GIT_BIN, c++: ${CXX_BIN:-none})"
if [ "$PRINT_VARS" -eq 1 ]; then
    echo "GIT_BIN=$GIT_BIN"
    echo "CXX_BIN=$CXX_BIN"
fi
