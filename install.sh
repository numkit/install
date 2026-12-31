#!/usr/bin/env sh
# install.sh - Official POSIX installer for NumKit (Linux & macOS: binary-first, with source fallback)
set -eu

PREFIX="${NUMKIT_PREFIX:-$HOME/.numkit}"
BUNDLE_URL_ENV="${NUMKIT_BUNDLE_URL:-}"
BUNDLE_URL="${NUMKIT_BUNDLE_URL:-https://github.com/numkit/bundle.git}"
RELEASE_REPO="${NUMKIT_RELEASE_REPO:-numkit/bundle}"
INSTALL_BASE_URL="${NUMKIT_INSTALL_BASE_URL:-https://raw.githubusercontent.com/numkit/install/main}"
VERSION_REF=""
PRERELEASE=0
RUNTIME_ONLY=0
FROM_SOURCE="${NUMKIT_FROM_SOURCE:-0}"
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

By default, downloads and installs the latest prebuilt NumKit release from
GitHub Releases (core runtime, CLI, AOT transpiler, desktop IDE, C++/CMake SDK,
and all 8 official domain toolboxes), verified by SHA-256. Falls back to
building from source if no prebuilt binary exists for your OS/architecture.

Options:
  --prefix <dir>                     Installation prefix (default: $NUMKIT_PREFIX or ~/.numkit)
  --version <ref>                    Specific release tag (e.g. v1.0.0-preview.1), branch, or commit
  --prerelease                       Prefer the latest pre-release binary if newer than stable
  --runtime-only                     Download slim runtime + IDE archive (without C++/CMake SDK)
  --from-source                      Force building from source instead of downloading a prebuilt binary
  --head                             Build latest 'main' branch from source
  --no-toolboxes                     Skip building official domain toolboxes (implies --from-source)
  --toolboxes <list>                 Build only a comma-separated subset of official toolboxes (implies --from-source)
                                     (signal,control,stats,wavelet,audio,comm,image,cas)
  --no-ide                           Skip building NumKit desktop IDE (implies --from-source)
  --no-codegen                       Skip building numkit_codegen AOT transpiler (implies --from-source)
  --no-simd                          Disable Google Highway SIMD acceleration (implies --from-source)
  --compiler <auto|system|zig|all>   Toolchain compiler mode (implies --from-source if not auto)
  --use-zig                          Shorthand for '--compiler zig' (implies --from-source)
  --keep-build                       Retain intermediate CMake build directory after source install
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
        --prerelease)
            PRERELEASE=1
            shift
            ;;
        --runtime-only)
            RUNTIME_ONLY=1
            shift
            ;;
        --from-source)
            FROM_SOURCE=1
            shift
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

OS="$(uname -s)"
case "$OS" in
    Linux)  OS_DIR="linux";  PLAT_OS="linux" ;;
    Darwin) OS_DIR="macos";  PLAT_OS="macos" ;;
    *)
        echo "Error: unsupported POSIX operating system '$OS'." >&2
        exit 1
        ;;
esac

RAW_ARCH="$(uname -m)"
case "$RAW_ARCH" in
    x86_64|amd64)   PLAT_ARCH="x86_64" ;;
    aarch64|arm64)
        if [ "$PLAT_OS" = "macos" ]; then
            PLAT_ARCH="arm64"
        else
            PLAT_ARCH="aarch64"
        fi
        ;;
    *) PLAT_ARCH="$RAW_ARCH" ;;
esac

compute_sha256() {
    target_file="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$target_file" | awk '{print tolower($1)}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$target_file" | awk '{print tolower($1)}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$target_file" | awk '{print tolower($NF)}'
    else
        echo ""
    fi
}

# Extracts matching browser_download_url from a GitHub Releases JSON payload without jq
find_asset_url_in_json() {
    json_payload="$1"
    pattern_suffix="$2"
    printf '%s\n' "$json_payload" \
        | tr ',' '\n' \
        | sed -n 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
        | grep -E "${pattern_suffix}\$" \
        | head -n 1 || true
}

resolve_prebuilt_release() {
    PREBUILT_URL=""
    PREBUILT_SHA_URL=""
    PREBUILT_TAG=""
    PREBUILT_NAME=""

    if ! command -v curl >/dev/null 2>&1; then
        return 1
    fi

    if [ "$RUNTIME_ONLY" -eq 1 ]; then
        pat_primary="/numkit-[^/]+-${PLAT_OS}-${PLAT_ARCH}\\.tar\\.gz"
        pat_fallback="/numkit-[^/]+-${PLAT_OS}-${PLAT_ARCH}-sdk\\.tar\\.gz"
    else
        pat_primary="/numkit-[^/]+-${PLAT_OS}-${PLAT_ARCH}-sdk\\.tar\\.gz"
        pat_fallback="/numkit-[^/]+-${PLAT_OS}-${PLAT_ARCH}\\.tar\\.gz"
    fi

    if [ -n "$VERSION_REF" ]; then
        clean_v="${VERSION_REF#v}"
        clean_v="${clean_v#V}"
        cand_tag="v$clean_v"
        if [ "$RUNTIME_ONLY" -eq 1 ]; then
            cand_list="numkit-${clean_v}-${PLAT_OS}-${PLAT_ARCH}.tar.gz numkit-${clean_v}-${PLAT_OS}-${PLAT_ARCH}-sdk.tar.gz"
        else
            cand_list="numkit-${clean_v}-${PLAT_OS}-${PLAT_ARCH}-sdk.tar.gz numkit-${clean_v}-${PLAT_OS}-${PLAT_ARCH}.tar.gz"
        fi
        for cand_name in $cand_list; do
            cand_url="https://github.com/${RELEASE_REPO}/releases/download/${cand_tag}/${cand_name}"
            if curl -fsSIL --retry 2 -H "User-Agent: numkit-installer" "$cand_url" >/dev/null 2>&1; then
                PREBUILT_URL="$cand_url"
                PREBUILT_SHA_URL="${cand_url}.sha256"
                PREBUILT_TAG="$cand_tag"
                PREBUILT_NAME="$cand_name"
                return 0
            fi
        done
        return 1
    fi

    # 1. Try latest stable release (unless --prerelease was requested)
    if [ "$PRERELEASE" -eq 0 ]; then
        rel_json="$(curl -fsSL -H "User-Agent: numkit-installer" -H "Accept: application/vnd.github+json" \
            "https://api.github.com/repos/${RELEASE_REPO}/releases/latest" 2>/dev/null || true)"
        if [ -n "$rel_json" ]; then
            found_url="$(find_asset_url_in_json "$rel_json" "$pat_primary")"
            if [ -z "$found_url" ]; then
                found_url="$(find_asset_url_in_json "$rel_json" "$pat_fallback")"
            fi
            if [ -n "$found_url" ]; then
                PREBUILT_URL="$found_url"
                PREBUILT_NAME="$(basename "$found_url")"
                PREBUILT_TAG="$(printf '%s' "$found_url" | sed -n 's|.*/releases/download/\([^/]*\)/.*|\1|p')"
                PREBUILT_SHA_URL="$(find_asset_url_in_json "$rel_json" "/${PREBUILT_NAME}\\.sha256")"
                return 0
            fi
        fi
    fi

    # 2. Fall back to latest non-draft release (including pre-releases)
    list_json="$(curl -fsSL -H "User-Agent: numkit-installer" -H "Accept: application/vnd.github+json" \
        "https://api.github.com/repos/${RELEASE_REPO}/releases?per_page=10" 2>/dev/null || true)"
    if [ -n "$list_json" ]; then
        found_url="$(find_asset_url_in_json "$list_json" "$pat_primary")"
        if [ -z "$found_url" ]; then
            found_url="$(find_asset_url_in_json "$list_json" "$pat_fallback")"
        fi
        if [ -n "$found_url" ]; then
            PREBUILT_URL="$found_url"
            PREBUILT_NAME="$(basename "$found_url")"
            PREBUILT_TAG="$(printf '%s' "$found_url" | sed -n 's|.*/releases/download/\([^/]*\)/.*|\1|p')"
            PREBUILT_SHA_URL="$(find_asset_url_in_json "$list_json" "/${PREBUILT_NAME}\\.sha256")"
            return 0
        fi
    fi

    return 1
}

install_prebuilt_release() {
    echo "==> NumKit Binary Installer"
    echo "    Release:   $PREBUILT_TAG"
    echo "    Package:   $PREBUILT_NAME"
    echo "    Prefix:    $PREFIX"

    work_dir="$(mktemp -d "${TMPDIR:-/tmp}/numkit_install.XXXXXX")"
    trap 'rm -rf "$work_dir"' EXIT INT TERM

    archive_path="$work_dir/$PREBUILT_NAME"
    echo "==> Downloading $PREBUILT_NAME..."
    curl -fsSL --retry 3 -H "User-Agent: numkit-installer" "$PREBUILT_URL" -o "$archive_path"

    if [ -n "$PREBUILT_SHA_URL" ]; then
        sha_path="$work_dir/${PREBUILT_NAME}.sha256"
        echo "==> Verifying SHA-256 checksum..."
        if curl -fsSL --retry 3 -H "User-Agent: numkit-installer" "$PREBUILT_SHA_URL" -o "$sha_path" 2>/dev/null; then
            expected_sha="$(awk '{print tolower($1)}' "$sha_path" | head -n 1)"
            actual_sha="$(compute_sha256 "$archive_path")"
            if [ -n "$expected_sha" ] && [ -n "$actual_sha" ]; then
                if [ "$actual_sha" != "$expected_sha" ]; then
                    echo "Error: SHA-256 mismatch for '$PREBUILT_NAME' (expected $expected_sha, got $actual_sha)." >&2
                    exit 1
                fi
                echo "    SHA-256 OK ($actual_sha)"
            fi
        fi
    fi

    extract_dir="$work_dir/extract"
    mkdir -p "$extract_dir"
    echo "==> Extracting archive..."
    tar -xzf "$archive_path" -C "$extract_dir"

    stage_root=""
    if [ -x "$extract_dir/bin/numkit" ]; then
        stage_root="$extract_dir"
    else
        for cand in "$extract_dir"/*; do
            if [ -d "$cand" ] && [ -x "$cand/bin/numkit" ]; then
                stage_root="$cand"
                break
            fi
        done
    fi
    if [ -z "$stage_root" ]; then
        echo "Error: Downloaded archive '$PREBUILT_NAME' does not contain bin/numkit." >&2
        exit 1
    fi

    for sub in bin lib include modules; do
        if [ -d "$stage_root/$sub" ]; then
            rm -rf "$PREFIX/$sub"
            mv "$stage_root/$sub" "$PREFIX/$sub"
        fi
    done
    for top_f in VERSION LICENSE numkit numkit-ide; do
        if [ -f "$stage_root/$top_f" ]; then
            cp "$stage_root/$top_f" "$PREFIX/$top_f"
        fi
    done
    printf '%s' "$PREBUILT_TAG" > "$PREFIX/VERSION"

    rm -rf "$work_dir"
    trap - EXIT INT TERM

    if [ ! -x "$BIN_DIR/numkit" ]; then
        echo "Error: Installation verification failed ('$BIN_DIR/numkit' missing)." >&2
        exit 1
    fi
    VER_OUT="$("$BIN_DIR/numkit" --version | head -n 1)"
    if [ "$WITH_CODEGEN" -eq 1 ] && [ "$RUNTIME_ONLY" -eq 0 ]; then
        test -f "$INC_DIR/numkit/codegen/rt_keel.hpp"
        test -f "$INC_DIR/keel/core.h"
        if [ -x "$BIN_DIR/numkit_codegen" ]; then
            "$BIN_DIR/numkit_codegen" --help >/dev/null
        elif [ -x "$BIN_DIR/numkit-codegen" ]; then
            "$BIN_DIR/numkit-codegen" --help >/dev/null
        else
            "$BIN_DIR/numkit" codegen --help >/dev/null
        fi
    fi

    tb_list=""
    if [ -d "$MOD_DIR" ]; then
        for d in "$MOD_DIR"/*; do
            [ -d "$d" ] || continue
            tb_list="${tb_list:+$tb_list }$(basename "$d")"
        done
    fi
    [ -n "$tb_list" ] || tb_list="(none)"

    echo ""
    echo "==> NumKit installed successfully ($VER_OUT, $PREBUILT_TAG)"
    echo "    CLI:       $BIN_DIR/numkit"
    if [ -x "$BIN_DIR/numkit_codegen" ]; then
        echo "    Codegen:   $BIN_DIR/numkit_codegen"
    elif [ -x "$BIN_DIR/numkit-codegen" ]; then
        echo "    Codegen:   $BIN_DIR/numkit-codegen"
    else
        echo "    Codegen:   $BIN_DIR/numkit build / codegen"
    fi
    if [ -x "$BIN_DIR/numkit_ide" ]; then
        echo "    IDE:       $BIN_DIR/numkit_ide"
    fi
    echo "    Toolboxes: $tb_list"
    if [ -f "$LIB_DIR/cmake/numkitSdk/numkitSdkConfig.cmake" ]; then
        echo "    SDK CMake: $LIB_DIR/cmake/numkitSdk/numkitSdkConfig.cmake"
    fi
    echo ""
    echo "    Add to your PATH:"
    echo "      export PATH=\"$BIN_DIR:\$PATH\""
}

WANTS_SOURCE=0
if [ "$FROM_SOURCE" -eq 1 ] || [ "$FORCE_HEAD" -eq 1 ] \
    || [ "$WITH_SIMD" = "OFF" ] || [ "$WITH_CODEGEN" -eq 0 ] || [ "$WITH_IDE" -eq 0 ] \
    || [ "$NO_TOOLBOXES" -eq 1 ] || [ -n "$TOOLBOXES" ] \
    || [ "$USE_ZIG" -eq 1 ] || [ "$COMPILER_MODE" != "auto" ] \
    || [ "$KEEP_BUILD" -eq 1 ] || [ -n "$BUNDLE_URL_ENV" ]; then
    WANTS_SOURCE=1
fi

if [ "$WANTS_SOURCE" -eq 0 ]; then
    if resolve_prebuilt_release; then
        install_prebuilt_release
        exit 0
    fi
    echo "==> No matching prebuilt release found for ${PLAT_OS}-${PLAT_ARCH}; falling back to building from source..."
fi

# --- Source build fallback / explicit --from-source path ---
mkdir -p "$SRC_DIR" "$BIN_DIR" "$LIB_DIR" "$INC_DIR" "$MOD_DIR" "$TOOLCHAIN_DIR"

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
VER_OUT="$("$BIN_DIR/numkit" --version | head -n 1)"
if [ "$WITH_CODEGEN" -eq 1 ]; then
    test -f "$INC_DIR/numkit/codegen/rt_keel.hpp"
    test -f "$INC_DIR/keel/core.h"
    if [ -x "$BIN_DIR/numkit_codegen" ]; then
        "$BIN_DIR/numkit_codegen" --help >/dev/null
    else
        "$BIN_DIR/numkit" codegen --help >/dev/null
    fi
fi

echo ""
echo "==> NumKit installed successfully ($VER_OUT)"
echo "    CLI:       $BIN_DIR/numkit"
if [ "$WITH_CODEGEN" -eq 1 ]; then
    if [ -x "$BIN_DIR/numkit_codegen" ]; then
        echo "    Codegen:   $BIN_DIR/numkit_codegen"
    else
        echo "    Codegen:   $BIN_DIR/numkit build / codegen"
    fi
fi
if [ "$WITH_IDE" -eq 1 ]; then
    echo "    IDE:       $BIN_DIR/numkit_ide"
fi
echo "    Toolboxes: $TB_DISPLAY"
echo "    SDK CMake: $LIB_DIR/cmake/numkitSdk/numkitSdkConfig.cmake"
echo ""
echo "    Add to your PATH:"
echo "      export PATH=\"$BIN_DIR:\$PATH\""
