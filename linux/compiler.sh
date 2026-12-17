#!/usr/bin/env sh
# linux/compiler.sh — System C++20 compiler (g++ / clang++) & build libraries installer for Linux
set -eu

CHECK=0
QUIET=0
PRINT_PATH=0

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) shift 2 ;;
        --check) CHECK=1; shift ;;
        --quiet) QUIET=1; shift ;;
        --print-path) PRINT_PATH=1; shift ;;
        -h|--help)
            echo "Usage: compiler.sh [--check] [--quiet] [--print-path]"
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

run_root() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
    elif command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    else
        echo "Error: root privileges or 'sudo' required to install system C++20 compiler." >&2
        exit 1
    fi
}

find_cxx() {
    for cand in g++ clang++ c++; do
        if command -v "$cand" >/dev/null 2>&1; then
            command -v "$cand"
            return
        fi
    done
    echo ""
}

CXX_BIN="$(find_cxx)"

if [ "$CHECK" -eq 1 ]; then
    if [ -n "$CXX_BIN" ]; then
        ver="$("$CXX_BIN" --version 2>/dev/null | head -n 1)"
        log_info "  [OK]      System C++: $CXX_BIN ($ver)"
        if [ "$PRINT_PATH" -eq 1 ]; then echo "$CXX_BIN"; fi
        exit 0
    else
        log_info "  [MISSING] System C++: g++ / clang++ not installed (optional if using Zig C++)"
        exit 1
    fi
fi

if [ -z "$CXX_BIN" ]; then
    log_info "==> Installing system C++20 compiler & development packages..."
    if command -v apt-get >/dev/null 2>&1; then
        run_root apt-get update >&2
        run_root apt-get install -y build-essential pkg-config libcurl4-openssl-dev >&2
    elif command -v dnf >/dev/null 2>&1; then
        run_root dnf install -y gcc-c++ make pkgconf-pkg-config libcurl-devel >&2
    elif command -v yum >/dev/null 2>&1; then
        run_root yum install -y gcc-c++ make pkgconfig libcurl-devel >&2
    elif command -v pacman >/dev/null 2>&1; then
        run_root pacman -Sy --noconfirm base-devel pkgconf curl >&2
    elif command -v zypper >/dev/null 2>&1; then
        run_root zypper --non-interactive install gcc-c++ make pkg-config libcurl-devel >&2
    elif command -v apk >/dev/null 2>&1; then
        run_root apk add --no-cache build-base pkgconf curl-dev >&2
    else
        echo "Error: no supported Linux package manager found to install g++/clang++." >&2
        exit 1
    fi
    CXX_BIN="$(find_cxx)"
fi

if [ -z "$CXX_BIN" ]; then
    echo "Error: C++ compiler installation failed." >&2
    exit 1
fi

ver="$("$CXX_BIN" --version 2>/dev/null | head -n 1)"
log_info "==> System C++ ready: $CXX_BIN ($ver)"
if [ "$PRINT_PATH" -eq 1 ]; then
    echo "$CXX_BIN"
fi
