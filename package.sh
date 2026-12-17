#!/usr/bin/env sh
# package.sh — Cross-platform POSIX Release Packager for NumKit (Linux AppImage/tar.gz & macOS .app/tar.gz)
set -eu

OS="$(uname -s)"
case "$OS" in
    Linux)  OS_DIR="linux" ;;
    Darwin) OS_DIR="macos" ;;
    *)
        echo "Error: unsupported POSIX operating system '$OS' (use package.cmd on Windows)." >&2
        exit 1
        ;;
esac

if [ -f "$0" ]; then
    ROOT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd || true)"
    if [ -n "$ROOT_DIR" ] && [ -f "$ROOT_DIR/$OS_DIR/package.sh" ]; then
        exec sh "$ROOT_DIR/$OS_DIR/package.sh" "$@"
    fi
fi

PREFIX="${NUMKIT_PREFIX:-$HOME/.numkit}"
BASE_URL="${NUMKIT_INSTALL_BASE_URL:-https://raw.githubusercontent.com/numkit/install/main}"
DEST_DIR="$PREFIX/toolchain/scripts/$OS_DIR"
mkdir -p "$DEST_DIR"
DEST="$DEST_DIR/package.sh"
curl -fsSL "${BASE_URL%/}/$OS_DIR/package.sh" -o "$DEST"
chmod +x "$DEST"
exec sh "$DEST" "$@"
