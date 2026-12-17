#!/usr/bin/env bash
# Isolated WSL build adapted from realryo1's PR #5.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
case "$*" in
  ''|--fetch-only) ;;
  *) echo 'Usage: bash scripts/local-build.sh [--fetch-only]' >&2; exit 2 ;;
esac
work=$(mktemp -d "${TMPDIR:-/tmp}/droidvm.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cp -R "$root"/{versions.env,scripts,patches} "$work/"
cd "$work"
source versions.env
unset CARGO_TARGET_DIR
export SRC="$work/src" OUT="$work/out" WINSDK="$work/winsdk"
export PATH="$HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin"
k=virtio-drivers-windows-rs
git clone -q --depth 1 -b "$VPU_BRANCH" "https://github.com/Droid-VM/$k" "$SRC/$k"
for p in "$work/patches/$k/"*.patch; do
  if git -C "$SRC/$k" apply --reverse --check "$p" 2>/dev/null; then
    echo "Already upstream: ${p##*/}"
    continue
  fi
  git -C "$SRC/$k" apply "$p"
done
printf '%s @ %s\n' "$k" "$(git -C "$SRC/$k" rev-parse HEAD)" | tee "$work/REVISIONS.md"
if [[ ${1:-} == --fetch-only ]]; then exit 0; fi
for cmd in clang cargo cbindgen curl unzip python3; do
  command -v "$cmd" >/dev/null || { echo "Missing $cmd; see docs/WSL.md" >&2; exit 1; }
done
ln -s "$(command -v clang)" "$work/clang-cl"
export PATH="$work:$PATH" RUSTUP_TOOLCHAIN=nightly
bash scripts/setup-winsdk.sh "$WINSDK"
ARCH=arm64 KMD_ONLY=1 bash scripts/build.sh
dest="$root/out/local-kmd"
mkdir -p "$dest"
cp -R "$OUT/arm64/." "$work/REVISIONS.md" "$dest/"
echo "Unsigned files: $dest"
