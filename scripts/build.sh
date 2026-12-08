#!/usr/bin/env bash
# Build one architecture of the DroidVM GPU driver.
#   ARCH=arm64   : kernel driver + native ARM64 user-mode drivers
# Output goes to $OUT/$ARCH (default ./out/arm64).
# Needs: llvm-mingw in PATH, $WINSDK prepared by setup-winsdk.sh,
# rust nightly with rust-src, clang (as clang-cl), meson, ninja, cmake,
# glslangValidator, cbindgen.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/versions.env"
ARCH=${ARCH:-arm64}
SRC=${SRC:-$ROOT/src}
WINSDK=${WINSDK:-$ROOT/winsdk}
OUT=${OUT:-$ROOT/out}/$ARCH
JOBS=${JOBS:-$(nproc)}
mkdir -p "$OUT"

case $ARCH in
  arm64)   PREFIX=aarch64-w64-mingw32; CROSS=aarch64; TAG=arm64 ;;
  arm64ec) PREFIX=arm64ec-w64-mingw32; CROSS=arm64ec; TAG=arm64ec ;;
  x86)     PREFIX=i686-w64-mingw32;    CROSS=i686;    TAG=x86 ;;
  *) echo "unknown ARCH=$ARCH"; exit 1 ;;
esac
CROSSFILE=$ROOT/cross/$CROSS.ini
SDKINC=$WINSDK/sdk/Include/$SDKVER
# resolve via llvm-mingw clang itself (PATH may hold ccache wrappers)
MINGWINC=$($PREFIX-clang -print-resource-dir | sed "s#/lib/clang/.*##")/generic-w64-mingw32/include

step() { echo "::group::$ARCH: $*"; }
endstep() { echo "::endgroup::"; }

ddk_headers() { # dir
  python3 "$ROOT/scripts/collect-ddk-headers.py" "$1" "$MINGWINC" "$SDKINC/um" "$SDKINC/shared" \
    -- d3d10umddi.h d3d12umddi.h d3dumddi.h d3dkmthk.h
}

# ---------------------------------------------------------------- KMD
if [ "$ARCH" = arm64 ]; then
  step "kernel driver (Rust)"
  K=$SRC/virtio-drivers-windows-rs
  cp "$WINSDK/ewdk.env" "$K/ewdk.env"
  # Upstream config only has the x86_64 target: add the same for aarch64.
  if ! grep -q 'aarch64-pc-windows-msvc' "$K/.cargo/config.toml"; then
    python3 - "$K/.cargo/config.toml" <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
m = re.search(r'\[target\.x86_64-pc-windows-msvc\].*?\n\]\n', s, re.S)
s = s.replace('target = "x86_64-pc-windows-msvc"', 'target = "aarch64-pc-windows-msvc"')
s = s.replace(m.group(0), m.group(0) + "\n" + m.group(0).replace("x86_64", "aarch64"))
open(p, "w").write(s)
PY
  fi
  mkdir -p "$OUT/include"
  cbindgen --config "$K/gpu-wddm/cbindgen.toml" "$K/gpu-wddm/src/uapi.rs" > "$OUT/include/virtio_wddm_uapi.h"
  (cd "$K" && cargo build --package virtio-gpu-wddm-rs --target aarch64-pc-windows-msvc)
  cp "$K/target/aarch64-pc-windows-msvc/debug/virtio_gpu_wddm_rs.dll" "$OUT/virtio_wddm_rs.sys"
  cp "$K/target/aarch64-pc-windows-msvc/debug/virtio_gpu_wddm_rs.pdb" "$OUT/" 2>/dev/null || true
  # Diagnostic variant: records bring-up checkpoints under
  # HKLM\SYSTEM\CurrentControlSet\Services\VirtioGpu\Parameters\Bringup
  (cd "$K" && cargo build --package virtio-gpu-wddm-rs --target aarch64-pc-windows-msvc \
     --features bringup-diagnostics --target-dir target-diag)
  cp "$K/target-diag/aarch64-pc-windows-msvc/debug/virtio_gpu_wddm_rs.dll" "$OUT/virtio_wddm_rs_diag.sys"
  endstep
fi
UAPI=$(dirname "$OUT")/arm64/include/virtio_wddm_uapi.h

# ---------------------------------------------------------------- D3D11
step "dx11um_virtio.dll (DXVK)"
D11=$SRC/virtio-d3d11
ddk_headers "$D11/include/winddk" >/dev/null
# UMDs use their own uapi header (include/virtio_wddm_uapi.h). The KMD parses
# the newer ReuseBlob/Primary allocation extensions by private-data size
# (+12/+32 bytes, adapter.rs), so the two headers are intentionally not synced.
LTO=-flto; [ "$ARCH" != arm64 ] && LTO=
make -C "$D11" -j"$JOBS" PREFIX=$PREFIX BUILD_DIR=build-$TAG LTO=$LTO
cp "$D11/build-$TAG/dist/dx11um_virtio.dll" "$OUT/"
endstep

# ---------------------------------------------------------------- D3D12
step "vkd3d-proton (UMD static libs)"
VK=$SRC/vkd3d-proton; VKB=$VK/build.umd-$TAG
[ -f "$VKB/build.ninja" ] || meson setup "$VKB" "$VK" --cross-file "$CROSSFILE" \
  --buildtype release -Denable_umd=true -Denable_tests=false -Denable_extras=false -Denable_trace=false
ninja -C "$VKB" -j "$JOBS" \
  libs/vkd3d/libvkd3d-proton.a libs/vkd3d-shader/libvkd3d-shader.a \
  libs/vkd3d-common/libvkd3d_common.a subprojects/dxil-spirv/libdxil-spirv.a \
  subprojects/dxil-spirv/libdxbc_spv_module.a \
  subprojects/dxil-spirv/subprojects/dxbc-spirv/libdxbc_spv.a
endstep
step "dx12um_virtio.dll"
D12=$SRC/virtio-d3d12
ddk_headers "$D12/include/winddk" >/dev/null
make -C "$D12" -j"$JOBS" PREFIX=$PREFIX BUILD_DIR=build-$TAG VKD3D_SRC="$VK" VKD3D_BUILD="$VKB" D3D11_DIR="$D11"
cp "$D12/build-$TAG/dist/dx12um_virtio.dll" "$OUT/"
endstep

# ---------------------------------------------------------------- Mesa (Turnip)
step "vulkan_freedreno.dll (Turnip)"
M=$SRC/mesa; MB=$M/build-$TAG
WDDM_INC=$OUT/wddm-inc; mkdir -p "$WDDM_INC"
cp "$D11/include/virtio_wddm_uapi.h" "$D11"/include/winddk/*.h "$WDDM_INC/"
[ -f "$MB/build.ninja" ] || meson setup "$MB" "$M" --cross-file "$CROSSFILE" --buildtype release \
  -Dvulkan-drivers=freedreno -Dfreedreno-kmds=virtio -Dgallium-drivers= -Dplatforms=windows \
  -Dllvm=disabled -Dopengl=false -Dgles1=disabled -Dgles2=disabled -Degl=disabled -Dglx=disabled \
  -Dzstd=disabled -Dexpat=disabled -Dvalgrind=disabled -Dbuild-tests=false -Dmicrosoft-clc=disabled \
  -Dc_args="-I$WDDM_INC" -Dcpp_args="-I$WDDM_INC" \
  -Ddefault_library=static "-Dc_link_args=['-static','-lwinpthread']" "-Dcpp_link_args=['-static','-lwinpthread']"
ninja -C "$MB" -j "$JOBS" src/freedreno/vulkan/libvulkan_freedreno.dll
if [ "$ARCH" = arm64ec ]; then
  # On llvm-mingw ARM64EC, __attribute__((weak)) in generated *_entrypoints.* emits
  # .weak.<sym>.default = 0 which overrides ARM64EC's anti-dependency alias to #<sym>,
  # zeroing out implemented Vulkan entrypoints (including A6XX/A7XX/A8XX templates).
  # Strip weak attributes, recompile the 4 entrypoint objects, and provide = 0 stubs
  # only for genuinely unimplemented optional entrypoints.
  python3 - "$MB" <<'PY'
import glob, json, os, re, shlex, subprocess, sys
mb = sys.argv[1]
os.chdir(mb)
ep_srcs = [
    "src/freedreno/vulkan/tu_entrypoints.cc",
    "src/vulkan/runtime/vk_common_entrypoints.c",
    "src/vulkan/runtime/vk_cmd_enqueue_entrypoints.c",
    "src/vulkan/wsi/wsi_common_entrypoints.c",
]
for p in ep_srcs:
    if os.path.exists(p):
        s = open(p).read()
        s = s.replace("#define VK_ENTRY_USE_WEAK 1", "#undef VK_ENTRY_USE_WEAK")
        s = re.sub(r'__attribute__\s*\(\(\s*weak\s*\)\)', '', s)
        open(p, "w").write(s)

cc_db = json.load(open("compile_commands.json"))
targets = tuple(os.path.basename(p) + ".obj" for p in ep_srcs)
for e in cc_db:
    if any(e["output"].endswith(t) for t in targets):
        subprocess.check_call(e["command"], shell=True)

subprocess.call(["ninja", "src/vulkan/runtime/libvulkan_runtime.a",
                 "src/vulkan/runtime/libvulkan_lite_runtime.a",
                 "src/vulkan/wsi/libvulkan_wsi.a"])

cmds = subprocess.check_output(
    ["ninja", "-t", "commands", "src/freedreno/vulkan/libvulkan_freedreno.dll"], text=True
).splitlines()
link_cmd = cmds[-1]
tokens = shlex.split(link_cmd)
inputs = [t for t in tokens if (t.endswith(".obj") or t.endswith(".a")) and not t.startswith("-")]
ep_objs = [t for t in glob.glob("src/freedreno/vulkan/*.dll.p/*entrypoints*.obj") +
           glob.glob("src/vulkan/runtime/*.a.p/*entrypoints*.obj") +
           glob.glob("src/vulkan/wsi/*.a.p/*entrypoints*.obj")]

defined = set()
out = subprocess.check_output(["llvm-nm", "--defined-only"] + inputs, text=True, stderr=subprocess.DEVNULL)
for line in out.splitlines():
    parts = line.split()
    if len(parts) >= 3:
        sym = parts[-1]
        defined.add(sym)
        if sym.startswith("#"):
            defined.add(sym[1:])

missing = set()
for ep in ep_objs:
    out = subprocess.check_output(["llvm-nm", "--undefined-only", ep], text=True)
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            sym = parts[-1]
            base = sym[1:] if sym.startswith("#") else sym
            if sym not in defined and base not in defined:
                if ("tu_" in base) or base.startswith(("vk_common_", "vk_cmd_enqueue_", "wsi_")):
                    missing.add(sym)

with open("src/freedreno/vulkan/tu_arm64ec_stubs.s", "w") as f:
    for sym in sorted(missing):
        f.write(f'.globl "{sym}"\n"{sym}" = 0\n')
subprocess.check_call(["arm64ec-w64-mingw32-clang", "-c",
                       "src/freedreno/vulkan/tu_arm64ec_stubs.s",
                       "-o", "src/freedreno/vulkan/tu_arm64ec_stubs.obj"])
anchor = "src/freedreno/vulkan/libvulkan_freedreno.dll.p/meson-generated_.._tu_entrypoints.cc.obj"
idx = link_cmd.find(anchor)
assert idx != -1
subprocess.check_call(link_cmd[:idx] + "src/freedreno/vulkan/tu_arm64ec_stubs.obj " + link_cmd[idx:], shell=True)
PY
fi
cp "$MB/src/freedreno/vulkan/libvulkan_freedreno.dll" "$OUT/vulkan_freedreno.dll"
$PREFIX-strip --strip-debug --strip-unneeded "$OUT/vulkan_freedreno.dll"
endstep

# ---------------------------------------------------------------- Vulkan loader
step "droidvm_vulkan.dll (Khronos Vulkan-Loader)"
VH=$SRC/vulkan-headers-install
[ -d "$VH" ] || { cmake -S "$SRC/Vulkan-Headers" -B "$SRC/build-vh" -G Ninja -DCMAKE_INSTALL_PREFIX="$VH" >/dev/null; cmake --install "$SRC/build-vh" >/dev/null; }
case $ARCH in arm64|arm64ec) PROC=ARM64 ;; x86) PROC=x86 ;; esac
LB=$SRC/build-vulkan-loader-$TAG
cmake -S "$SRC/Vulkan-Loader" -B "$LB" -G Ninja \
  -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=$PROC \
  -DCMAKE_C_COMPILER=$PREFIX-clang -DCMAKE_CXX_COMPILER=$PREFIX-clang++ \
  -DCMAKE_RC_COMPILER=$PREFIX-windres -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_TESTS=OFF -DBUILD_WERROR=OFF -DUSE_MASM=OFF -DUSE_GAS=OFF \
  -DVULKAN_HEADERS_INSTALL_DIR="$VH"
cmake --build "$LB" -j "$JOBS"
cp "$LB/loader/vulkan-1.dll" "$OUT/droidvm_vulkan.dll"
endstep

# ---------------------------------------------------------------- naming
if [ "$ARCH" != arm64 ]; then
  # The UMD looks for <name>_x86.dll / <name>_arm64ec.dll next to the native ones.
  for f in dx11um_virtio dx12um_virtio vulkan_freedreno droidvm_vulkan; do
    mv "$OUT/$f.dll" "$OUT/${f}_$TAG.dll"
  done
fi
if [ "$ARCH" = arm64ec ]; then
  step "ARM64X pure forwarder DLLs (dx11um_virtio, dx12um_virtio)"
  SYSROOT=$(aarch64-w64-mingw32-clang -print-resource-dir | sed 's#/lib/clang/.*##')
  FWDTMP=$(mktemp -d)
  echo '' > "$FWDTMP/empty.c"
  aarch64-w64-mingw32-clang -c "$FWDTMP/empty.c" -o "$FWDTMP/empty_arm64.obj"
  arm64ec-w64-mingw32-clang -c "$FWDTMP/empty.c" -o "$FWDTMP/empty_arm64ec.obj"
  for pair in "dx11um_virtio:OpenAdapter10_2" "dx12um_virtio:OpenAdapter12"; do
    name=${pair%%:*}; sym=${pair#*:}
    printf 'EXPORTS\n    %s = %s_arm64.%s\n'   "$sym" "$name" "$sym" > "$FWDTMP/native.def"
    printf 'EXPORTS\n    %s = %s_arm64ec.%s\n' "$sym" "$name" "$sym" > "$FWDTMP/ec.def"
    lld-link /machine:arm64x /dll /noentry \
      /def:"$FWDTMP/ec.def" /defarm64native:"$FWDTMP/native.def" \
      "$FWDTMP/empty_arm64.obj" "$FWDTMP/empty_arm64ec.obj" \
      "$SYSROOT/aarch64-w64-mingw32/lib/libmingwex.a" \
      /out:"$OUT/${name}_arm64x.dll"
    rm -f "$OUT/${name}_arm64x.lib" "$OUT/${name}_arm64x.exp"
  done
  rm -rf "$FWDTMP"
  endstep
fi
rm -rf "$OUT/wddm-inc"
# Every shipped DLL may only import Windows system DLLs: the driver store has no
# room for mingw runtimes (a missing libz-1.dll silently broke Turnip in build-5).
for f in "$OUT"/*.dll; do
  bad=$(llvm-objdump -p "$f" | sed -n 's/^ *DLL Name: //p' | grep -viE '^(api-ms-win-.*|ext-ms-win-.*|kernel32|kernelbase|user32|gdi32|advapi32|version|cfgmgr32|ole32|oleaut32|shell32|shlwapi|ws2_32|dxgi|d3d11|d3d12|dxcore|gdi32full|ntdll|bcrypt|setupapi|winmm|dbghelp|msvcrt|ucrtbase)\.dll$' || true)
  [ -z "$bad" ] || { echo "ERROR: $f imports non-system DLLs: $bad"; exit 1; }
done
ls -la "$OUT"
