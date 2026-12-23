#!/usr/bin/env bash
# Isolated WSL build adapted from realryo1's PR #5.
#
# Usage: bash scripts/local-build.sh [--fetch-only] [--target kmd|d3d11|arm64|arm64ec|all]
#   kmd      ARM64 kernel drivers only (default)              -> out/local-kmd/
#   d3d11    ARM64 + ARM64EC D3D11 UMDs and encoder MFTs      -> out/arm64/, out/arm64ec/
#   arm64    full ARM64 build, as in CI (clspv.exe excluded)  -> out/arm64/
#   arm64ec  full ARM64EC build                               -> out/arm64ec/
#   all      arm64 + arm64ec
# Every run works in a fresh temporary directory that is removed on exit. Only the
# WinSDK download is cached (~/.cache/dvm/winsdk). scripts/pack-local.ps1 packs the
# results into a signed driver zip.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
fetch_only=0 target=kmd
while [ $# -gt 0 ]; do
  case "$1" in
    --fetch-only) fetch_only=1; shift ;;
    --target) target=${2:-}; if [ $# -ge 2 ]; then shift 2; else shift; fi ;;
    --target=*) target=${1#*=}; shift ;;
    *) echo 'Usage: bash scripts/local-build.sh [--fetch-only] [--target kmd|d3d11|arm64|arm64ec|all]' >&2; exit 2 ;;
  esac
done
case "$target" in
  kmd|d3d11|arm64|arm64ec|all) ;;
  *) echo "Unknown target: $target" >&2; exit 2 ;;
esac
work=$(mktemp -d "${TMPDIR:-/tmp}/droidvm.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cp -R "$root"/{versions.env,scripts,patches,cross} "$work/"
find "$work" -name '__pycache__' -type d -prune -exec rm -rf {} +
sed -i 's/\r$//' "$work/versions.env" "$work"/scripts/*.sh "$work"/cross/*.ini
cd "$work"
source versions.env
unset CARGO_TARGET_DIR
export SRC="$work/src" OUT="$work/out"
export PATH="$HOME/llvm-mingw/bin:$HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin"

if [ "$target" = kmd ]; then
  k=virtio-drivers-windows-rs
  git clone -q --depth 1 -b "$VPU_BRANCH" "https://github.com/Droid-VM/$k" "$SRC/$k"
  for p in "$work/patches/$k/"*.patch; do
    if git -C "$SRC/$k" apply --reverse --check "$p" 2>/dev/null; then
      echo "Already upstream: ${p##*/}"
      continue
    fi
    git -C "$SRC/$k" apply "$p"
  done
  printf '%s @ %s\n' "$k" "$(git -C "$SRC/$k" rev-parse HEAD)" | tee "$SRC/REVISIONS.md"
else
  bash scripts/fetch-sources.sh
fi
if [ $fetch_only = 1 ]; then exit 0; fi

need="clang cargo cbindgen curl unzip python3"
[ "$target" = kmd ] || need="$need aarch64-w64-mingw32-clang arm64ec-w64-mingw32-clang lld-link"
case "$target" in arm64|arm64ec|all) need="$need meson ninja cmake glslangValidator" ;; esac
for cmd in $need; do
  command -v "$cmd" >/dev/null || { echo "Missing $cmd; see docs/WSL.md" >&2; exit 1; }
done
ln -s "$(command -v clang)" "$work/clang-cl"
export PATH="$work:$PATH" RUSTUP_TOOLCHAIN=nightly
WINSDK="${DVM_CACHE_DIR:-$HOME/.cache/dvm}/winsdk/$NUGET_VER"
[ -f "$WINSDK/ewdk.env" ] || bash scripts/setup-winsdk.sh "$WINSDK"
export WINSDK

build() { # arch [ENV=1]
  local arch=$1; shift
  echo "== ARCH=$arch $*"
  env ARCH="$arch" "$@" bash scripts/build.sh
}
copy_out() { # arch dest
  rm -rf "$2"; mkdir -p "$2"
  cp -R "$OUT/$1/." "$SRC/REVISIONS.md" "$2/"
  rm -rf "$2/include" "$2/wddm-inc"
  echo "Unsigned files: $2"
}
case "$target" in
  kmd)     build arm64 KMD_ONLY=1; copy_out arm64 "$root/out/local-kmd" ;;
  d3d11)   for a in arm64 arm64ec; do build $a D3D11_ONLY=1; copy_out $a "$root/out/$a"; done ;;
  arm64|arm64ec) build "$target"; copy_out "$target" "$root/out/$target" ;;
  all)     for a in arm64 arm64ec; do build $a; copy_out $a "$root/out/$a"; done ;;
esac
