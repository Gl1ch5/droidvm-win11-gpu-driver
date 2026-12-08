#!/usr/bin/env bash
# Build the host libvirglrenderer.so from the pinned sources (versions.env: HOST_*) plus
# host/patches/*.patch. CI (.github/workflows/host.yml) and a local build run this same script.
# Needs on PATH: the NDK's LLVM bin dir (aarch64-linux-android31-clang, llvm-ar, llvm-strip),
# meson, ninja, python3, git.
# usage: host/build-host.sh WORK OUT
#   WORK  source and build tree; made if missing, and its sources are reset to the pins each run
#   OUT   gets libvirglrenderer.so
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(dirname "$HERE")
. "$ROOT/versions.env"
WORK=$(realpath -m "$1"); OUT=$(realpath -m "$2")
mkdir -p "$WORK"

# fetch DIR URL REV: DIR holds exactly REV (a commit or a tag) and nothing else.
fetch() {
  [ -d "$1/.git" ] || { git init -q "$1" && git -C "$1" remote add origin "$2"; }
  git -C "$1" fetch -q --depth 1 origin "$3"
  git -C "$1" checkout -q --force --detach FETCH_HEAD
  git -C "$1" clean -q -fdx
}
fetch "$WORK/vr" https://github.com/Droid-VM/virglrenderer "$HOST_VIRGL_COMMIT"
fetch "$WORK/libepoxy" https://github.com/anholt/libepoxy "$HOST_EPOXY_TAG"
fetch "$WORK/libdrm" https://gitlab.freedesktop.org/mesa/drm.git "$HOST_LIBDRM_TAG"
for p in "$HERE"/patches/*.patch; do git -C "$WORK/vr" apply "$p"; done

# libepoxy goes in statically, as in DroidVM's own build (its Android.bp: static_libs libepoxy).
( cd "$WORK/libepoxy" &&
  meson setup build --cross-file "$ROOT/cross/android-arm64.ini" --default-library=static \
    -Dglx=no -Dx11=false -Degl=yes -Dtests=false -Ddocs=false --buildtype=release -Db_staticpic=true &&
  ninja -C build )

"$HERE/build-virglrenderer.sh" "$WORK/vr" "$WORK/libepoxy/build" "$WORK/libdrm" "$OUT"
echo "source: Droid-VM/virglrenderer $HOST_VIRGL_COMMIT + $(cd "$HERE/patches" && echo *.patch)"
