#!/usr/bin/env bash
# Local KMD build in WSL (Ubuntu 24.04 or newer), same steps as the CI KMD_ONLY job.
# One-time: apt install ninja-build cmake clang libclang-dev unzip ccache curl git
#           build-essential python3; rustup + nightly (rust-src); cargo install cbindgen;
#           llvm-mingw $LLVM_MINGW (ucrt, ubuntu x86_64) unpacked in ~/llvm-mingw.
# usage: scripts/local-kmd.sh [--fetch]   (--fetch: re-fetch src/ and re-apply patches)
# Output: out/arm64/virtio_wddm_rs.sys (+ virtio_media.sys); then on Windows:
#         scripts\pack-local.ps1 -> dist-local\DroidVM-GPU-driver.zip
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/llvm-mingw/bin:$HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin"
export CCACHE_DIR=$HOME/.ccache CCACHE_MAXSIZE=5G
[ -f winsdk/ewdk.env ] || scripts/setup-winsdk.sh winsdk
if [ "${1:-}" = --fetch ] || [ ! -d src/virtio-drivers-windows-rs ]; then
  rm -rf src
  KMD_ONLY=1 scripts/fetch-sources.sh
fi
ARCH=arm64 KMD_ONLY=1 scripts/build.sh > build-kmd.log 2>&1 || {
  grep -E '^error|error\[' -A14 build-kmd.log | head -100
  echo "build failed: see build-kmd.log" >&2
  exit 1
}
ls -la out/arm64/*.sys
