#!/usr/bin/env bash
# Ephemeral local build in WSL (Ubuntu 24.04+) using the Windows repo as the
# single source of truth.
#
# Flow:
#   1. Copy canonical build inputs (versions.env, scripts/, patches/, cross/,
#      package/, host/) from this repo into a fresh temporary dir in WSL (/tmp).
#   2. Fetch upstream sources into that temp dir and apply the canonical patches.
#   3. Run scripts/build.sh using persistent toolchain/SDK caches (~/.cache/dvm).
#   4. Copy built artifacts and logs back into this repo's out/<arch>/.
#   5. Always delete the WSL temporary dir on exit (success, error, or signal).
#
# Usage:
#   scripts/local-build.sh [--target kmd|arm64|arm64ec|all] [--clean-cache] [--clean-sdk]
set -euo pipefail

ORIGIN_ROOT=$(cd "$(dirname "$0")/.." && pwd)
TARGET=kmd
CLEAN_CACHE=0
CLEAN_SDK=0

while [ $# -gt 0 ]; do
  case "$1" in
    --target)      TARGET="${2:?missing value for --target}"; shift 2 ;;
    --target=*)    TARGET="${1#*=}"; shift ;;
    --clean-cache) CLEAN_CACHE=1; shift ;;
    --clean-sdk)   CLEAN_SDK=1; shift ;;
    --fetch)       shift ;; # legacy flag: sources are always fetched fresh into $WORK
    -h|--help)
      sed -n '2,15p' "$0"
      exit 0
      ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

case "$TARGET" in
  kmd|d3d11|arm64|arm64ec|all) ;;
  *) echo "unknown --target=$TARGET (expected: kmd, d3d11, arm64, arm64ec, all)" >&2; exit 1 ;;
esac

# Toolchain and caches (never hold canonical repo files)
export PATH="$HOME/llvm-mingw/bin:$HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin"
export CCACHE_DIR="$HOME/.ccache"
export CCACHE_MAXSIZE="5G"
CACHE_ROOT="${DVM_CACHE_DIR:-$HOME/.cache/dvm}"

# Ensure clang-cl symlink exists if clang is installed
if ! command -v clang-cl >/dev/null 2>&1 && command -v clang >/dev/null 2>&1; then
  mkdir -p "$HOME/.local/bin"
  ln -sf "$(command -v clang)" "$HOME/.local/bin/clang-cl"
  export PATH="$HOME/.local/bin:$PATH"
fi

if [ "$CLEAN_CACHE" -eq 1 ]; then
  echo "[local-build] Cleaning build caches (cargo-target, ccache)..."
  rm -rf "$CACHE_ROOT/cargo-target" "$CACHE_ROOT/cargo-target-diag"
  command -v ccache >/dev/null 2>&1 && ccache -C >/dev/null || true
fi

# Create ephemeral WSL build workspace at a fixed path so Cargo/ccache path
# fingerprints stay stable across runs, and guarantee cleanup on exit.
WORK="${TMPDIR:-/tmp}/dvm-drv-build"
rm -rf "$WORK"
mkdir -p "$WORK"
cleanup() {
  local rc=$?
  rm -rf "$WORK"
  echo "[local-build] Cleaned up WSL temp workspace: $WORK"
  exit "$rc"
}
trap cleanup EXIT INT TERM

echo "[local-build] Source of truth : $ORIGIN_ROOT"
echo "[local-build] WSL temp dir    : $WORK"
echo "[local-build] Target          : $TARGET"

# Copy only canonical build inputs from Windows repo into WSL filesystem
cp "$ORIGIN_ROOT/versions.env" "$WORK/"
for d in scripts patches cross package host; do
  if [ -d "$ORIGIN_ROOT/$d" ]; then
    cp -r "$ORIGIN_ROOT/$d" "$WORK/$d"
  fi
done
find "$WORK" -name '__pycache__' -type d -exec rm -rf {} + 2>/dev/null || true
chmod +x "$WORK"/scripts/*.sh 2>/dev/null || true
# Strip CR in case any file has CRLF on Windows
sed -i 's/\r$//' "$WORK/versions.env" "$WORK"/scripts/*.sh "$WORK"/cross/*.ini 2>/dev/null || true

cd "$WORK"
# shellcheck disable=SC1091
. "$WORK/versions.env"

WINSDK="$CACHE_ROOT/winsdk/${NUGET_VER}"
if [ "$CLEAN_SDK" -eq 1 ]; then
  echo "[local-build] Cleaning WinSDK cache: $WINSDK"
  rm -rf "$WINSDK"
fi
mkdir -p "$CACHE_ROOT/winsdk"
if [ ! -f "$WINSDK/ewdk.env" ]; then
  echo "[local-build] Preparing WinSDK cache in $WINSDK..."
  "$WORK/scripts/setup-winsdk.sh" "$WINSDK"
fi
export WINSDK
export CARGO_TARGET_DIR="$CACHE_ROOT/cargo-target"

LOG="$ORIGIN_ROOT/build-${TARGET}.log"
echo "[local-build] Fetching upstream sources & applying canonical patches..."
if [ "$TARGET" = kmd ]; then
  KMD_ONLY=1 "$WORK/scripts/fetch-sources.sh"
elif [ "$TARGET" = d3d11 ]; then
  D3D11_ONLY=1 "$WORK/scripts/fetch-sources.sh"
else
  "$WORK/scripts/fetch-sources.sh"
fi

run_arch() {
  local arch="$1"
  local kmd_only="$2"
  echo "[local-build] Building ARCH=$arch (KMD_ONLY=${kmd_only:-0})..."
  if ! ARCH="$arch" KMD_ONLY="$kmd_only" "$WORK/scripts/build.sh" > "$LOG" 2>&1; then
    grep -E '^error|error\[' -A14 "$LOG" | head -100 || true
    tail -30 "$LOG" || true
    echo "[local-build] Build failed! Full log: $LOG" >&2
    exit 1
  fi
  mkdir -p "$ORIGIN_ROOT/out"
  rm -rf "$ORIGIN_ROOT/out/$arch"
  cp -r "$WORK/out/$arch" "$ORIGIN_ROOT/out/$arch"
  echo "[local-build] Artifacts copied to $ORIGIN_ROOT/out/$arch"
  ls -la "$ORIGIN_ROOT/out/$arch"
}

case "$TARGET" in
  kmd)
    run_arch arm64 1
    ;;
  d3d11)
    echo "[local-build] Building ARCH=arm64 (D3D11_ONLY=1)..."
    if ! ARCH=arm64 D3D11_ONLY=1 "$WORK/scripts/build.sh" > "$LOG" 2>&1; then
      grep -E '^error|error\[' -A14 "$LOG" | head -100 || true
      tail -30 "$LOG" || true
      echo "[local-build] Build failed! Full log: $LOG" >&2
      exit 1
    fi
    mkdir -p "$ORIGIN_ROOT/out/arm64"
    cp "$WORK/out/arm64/dx11um_virtio.dll" "$ORIGIN_ROOT/out/arm64/dx11um_virtio.dll"
    echo "[local-build] dx11um_virtio.dll copied to $ORIGIN_ROOT/out/arm64/"
    ls -la "$ORIGIN_ROOT/out/arm64/dx11um_virtio.dll"
    ;;
  arm64)
    run_arch arm64 ""
    ;;
  arm64ec)
    run_arch arm64ec ""
    ;;
  all)
    run_arch arm64 ""
    run_arch arm64ec ""
    ;;
esac

cp "$WORK/src/REVISIONS.md" "$ORIGIN_ROOT/out/REVISIONS.md" 2>/dev/null || true
echo "[local-build] Done. Log: $LOG"
