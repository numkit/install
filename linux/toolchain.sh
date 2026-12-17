#!/usr/bin/env sh
# linux/toolchain.sh — Complete C++20 build toolchain orchestrator & diagnostic tool for Linux
set -eu

PREFIX="${NUMKIT_PREFIX:-$HOME/.numkit}"
INSTALL_BASE_URL="${NUMKIT_INSTALL_BASE_URL:-https://raw.githubusercontent.com/numkit/install/main}"
COMPILER="auto"
CHECK=0
QUIET=0
PRINT_VARS=0

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) PREFIX="$2"; shift 2 ;;
        --compiler) COMPILER="$2"; shift 2 ;;
        --check) CHECK=1; shift ;;
        --quiet) QUIET=1; shift ;;
        --print-vars) PRINT_VARS=1; shift ;;
        -h|--help)
            cat <<'EOF'
Usage: linux/toolchain.sh [options]

Options:
  --prefix <dir>                     Toolchain prefix (default: $NUMKIT_PREFIX or ~/.numkit)
  --compiler <auto|system|zig|all>   Compiler provisioning mode (default: auto)
  --check                            Diagnose installed toolchain without modifying system
  --quiet                            Suppress informational logs
  -h, --help                         Show this help message
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

case "$COMPILER" in
    auto|system|zig|all) ;;
    *)
        echo "Error: invalid --compiler '$COMPILER' (expected auto, system, zig, or all)." >&2
        exit 1
        ;;
esac

log_info() {
    if [ "$QUIET" -eq 0 ]; then
        echo "$1" >&2
    fi
}

mkdir -p "$PREFIX"
PREFIX="$(cd "$PREFIX" && pwd)"
TOOLCHAIN_DIR="$PREFIX/toolchain"
SCRIPTS_CACHE="$TOOLCHAIN_DIR/scripts/linux"

SCRIPT_DIR=""
if [ -f "$0" ]; then
    cand_dir="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd || true)"
    if [ -n "$cand_dir" ] && [ -f "$cand_dir/cmake.sh" ]; then
        SCRIPT_DIR="$cand_dir"
    fi
fi

resolve_script() {
    name="$1"
    if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/$name.sh" ]; then
        echo "$SCRIPT_DIR/$name.sh"
        return
    fi
    mkdir -p "$SCRIPTS_CACHE"
    dest="$SCRIPTS_CACHE/$name.sh"
    curl -fsSL "${INSTALL_BASE_URL%/}/linux/$name.sh" -o "$dest"
    chmod +x "$dest"
    echo "$dest"
}

GIT_SCRIPT="$(resolve_script git)"
CMAKE_SCRIPT="$(resolve_script cmake)"
ZIG_SCRIPT="$(resolve_script zig)"
CXX_SCRIPT="$(resolve_script compiler)"

QUIET_FLAG=""
if [ "$QUIET" -eq 1 ]; then
    QUIET_FLAG="--quiet"
fi

if [ "$CHECK" -eq 1 ]; then
    log_info "==> NumKit Linux C++20 Toolchain Status (Prefix: $PREFIX)"
    git_ok=0; cmake_ok=0; cxx_ok=0; zig_ok=0
    GIT_BIN="$(sh "$GIT_SCRIPT" --check $QUIET_FLAG --print-path || true)"
    if [ -n "$GIT_BIN" ]; then git_ok=1; fi

    cmake_vars="$(sh "$CMAKE_SCRIPT" --prefix "$PREFIX" --check $QUIET_FLAG --print-vars || true)"
    CMAKE_BIN="$(printf '%s\n' "$cmake_vars" | sed -n 's/^CMAKE_BIN=//p')"
    NINJA_BIN="$(printf '%s\n' "$cmake_vars" | sed -n 's/^NINJA_BIN=//p')"
    if [ -n "$CMAKE_BIN" ]; then cmake_ok=1; fi

    CXX_BIN="$(sh "$CXX_SCRIPT" --check $QUIET_FLAG --print-path || true)"
    if [ -n "$CXX_BIN" ]; then cxx_ok=1; fi

    ZIG_BIN="$(sh "$ZIG_SCRIPT" --prefix "$PREFIX" --check $QUIET_FLAG --print-path || true)"
    if [ -n "$ZIG_BIN" ]; then zig_ok=1; fi

    ready=0
    if [ "$git_ok" -eq 1 ] && [ "$cmake_ok" -eq 1 ]; then
        if [ "$cxx_ok" -eq 1 ] || { [ "$zig_ok" -eq 1 ] && [ -n "$NINJA_BIN" ]; }; then
            ready=1
        fi
    fi

    if [ "$ready" -eq 1 ]; then
        log_info "  Build Readiness       : READY"
    else
        log_info "  Build Readiness       : INCOMPLETE (run linux/toolchain.sh to install missing tools)"
    fi

    if [ "$PRINT_VARS" -eq 1 ]; then
        echo "GIT_BIN=$GIT_BIN"
        echo "CMAKE_BIN=$CMAKE_BIN"
        echo "NINJA_BIN=$NINJA_BIN"
        echo "ZIG_BIN=$ZIG_BIN"
        echo "CXX_BIN=$CXX_BIN"
    fi
    [ "$ready" -eq 1 ]
    exit $?
fi

log_info "==> Provisioning NumKit Linux C++20 Toolchain (Mode: $COMPILER, Prefix: $PREFIX)"
mkdir -p "$TOOLCHAIN_DIR"

GIT_BIN="$(sh "$GIT_SCRIPT" $QUIET_FLAG --print-path)"

CXX_BIN=""
if [ "$COMPILER" = "system" ] || [ "$COMPILER" = "all" ]; then
    CXX_BIN="$(sh "$CXX_SCRIPT" $QUIET_FLAG --print-path)"
else
    CXX_BIN="$(sh "$CXX_SCRIPT" --check --quiet --print-path || true)"
fi

USE_ZIG=0
if [ "$COMPILER" = "zig" ] || [ -z "$CXX_BIN" ]; then
    USE_ZIG=1
fi

SKIP_NINJA_FLAG="--skip-ninja"
if [ "$USE_ZIG" -eq 1 ] || [ "$COMPILER" = "all" ]; then
    SKIP_NINJA_FLAG=""
fi

cmake_vars="$(sh "$CMAKE_SCRIPT" --prefix "$PREFIX" $SKIP_NINJA_FLAG $QUIET_FLAG --print-vars)"
CMAKE_BIN="$(printf '%s\n' "$cmake_vars" | sed -n 's/^CMAKE_BIN=//p')"
NINJA_BIN="$(printf '%s\n' "$cmake_vars" | sed -n 's/^NINJA_BIN=//p')"

ZIG_BIN=""
if [ "$COMPILER" != "system" ]; then
    ZIG_BIN="$(sh "$ZIG_SCRIPT" --prefix "$PREFIX" $QUIET_FLAG --print-path)"
else
    ZIG_BIN="$(sh "$ZIG_SCRIPT" --prefix "$PREFIX" --check --quiet --print-path || true)"
fi

ENV_SH="$TOOLCHAIN_DIR/env.sh"
cat > "$ENV_SH" <<EOF
# NumKit Linux toolchain environment
export PATH="$TOOLCHAIN_DIR/cmake/bin:$TOOLCHAIN_DIR/ninja:$TOOLCHAIN_DIR/zig:$PREFIX/bin:\$PATH"
EOF

log_info "==> Toolchain ready! Activate in shell: . \"$ENV_SH\""

if [ "$PRINT_VARS" -eq 1 ]; then
    echo "GIT_BIN=$GIT_BIN"
    echo "CMAKE_BIN=$CMAKE_BIN"
    echo "NINJA_BIN=$NINJA_BIN"
    echo "ZIG_BIN=$ZIG_BIN"
    echo "CXX_BIN=$CXX_BIN"
    echo "USE_ZIG=$USE_ZIG"
    echo "ENV_SH=$ENV_SH"
fi
