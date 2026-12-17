#!/usr/bin/env sh
# linux/git.sh — Standalone Git locator & package-manager installer for Linux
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
            echo "Usage: git.sh [--check] [--quiet] [--print-path]"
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
        echo "Error: root privileges or 'sudo' required to install system packages ($*)." >&2
        exit 1
    fi
}

GIT_BIN=""
if command -v git >/dev/null 2>&1; then
    GIT_BIN="$(command -v git)"
fi

if [ "$CHECK" -eq 1 ]; then
    if [ -n "$GIT_BIN" ]; then
        ver="$("$GIT_BIN" --version 2>/dev/null || true)"
        log_info "  [OK]      Git       : $GIT_BIN ($ver)"
        if [ "$PRINT_PATH" -eq 1 ]; then echo "$GIT_BIN"; fi
        exit 0
    else
        log_info "  [MISSING] Git       : not installed"
        exit 1
    fi
fi

if [ -z "$GIT_BIN" ]; then
    log_info "==> Installing Git & archive utilities via system package manager..."
    if command -v apt-get >/dev/null 2>&1; then
        run_root apt-get update >&2
        run_root apt-get install -y git curl ca-certificates tar xz-utils unzip >&2
    elif command -v dnf >/dev/null 2>&1; then
        run_root dnf install -y git curl ca-certificates tar xz unzip >&2
    elif command -v yum >/dev/null 2>&1; then
        run_root yum install -y git curl ca-certificates tar xz unzip >&2
    elif command -v pacman >/dev/null 2>&1; then
        run_root pacman -Sy --noconfirm git curl ca-certificates tar xz unzip >&2
    elif command -v zypper >/dev/null 2>&1; then
        run_root zypper --non-interactive install git curl ca-certificates tar xz unzip >&2
    elif command -v apk >/dev/null 2>&1; then
        run_root apk add --no-cache git curl ca-certificates tar xz unzip >&2
    else
        echo "Error: 'git' not found and no supported Linux package manager detected." >&2
        exit 1
    fi
    GIT_BIN="$(command -v git)"
fi

ver="$("$GIT_BIN" --version 2>/dev/null || true)"
log_info "==> Git ready: $GIT_BIN ($ver)"
if [ "$PRINT_PATH" -eq 1 ]; then
    echo "$GIT_BIN"
fi
