# droidvm-win11-gpu-driver

**English** | [日本語](README.ja.md) | [Русский](README.ru.md)

An **unofficial** automated build of the VirtIO-GPU & VirtIO-Media display/VPU
drivers for **Windows 11 ARM64** running in the [DroidVM](https://github.com/Droid-VM)
virtual machine (tested on Snapdragon 8 Elite Gen 5 / Adreno 829).

> ⚠️ This is **not** an official release. The drivers were written by **anonymix007**
> and the **DroidVM team**; this repository builds their open-source code with
> local patches via GitHub Actions (or WSL) and packages it into an installer/zip.
> Build, packaging, and patch issues belong to this repository, not to the
> upstream authors. Please do not file bug reports about this build with the
> upstream authors.
>
> Free of charge, **not for sale**. No warranty of any kind.

## Status (December 8, 2026)

Tested on **DroidVM 0.0.6.r568 (dev) on Snapdragon 8 Elite Gen 5 / Adreno 829,
Windows 11 25H2 ARM64**.

![Task Manager and Minecraft 26.3 on Qualcomm Adreno 829 (DroidVM) in Windows 11 ARM64](docs/img/task-manager-mcje-adreno829.png)

*Windows 11 ARM64 under DroidVM: Task Manager (Qualcomm Adreno 829) alongside Minecraft 26.3 running on native ARM64 Vulkan 1.4 (Turnip) at 117 fps.*

### Works (verified on device)
- **Hardware-accelerated desktop**: `dwm.exe` renders via D3D11 → DXVK → Vulkan
  (Turnip) → Adreno 829. Earlier A8xx UI shadow/font corruption is fixed.
- **DirectX 10 / 11**: hardware-accelerated D3D11 apps and browsers (Chrome / Edge).
- **Native ARM64 Vulkan 1.4 (Turnip)**: works directly via `vulkan_freedreno.dll`
  (verified with Minecraft 26.3 on ARM64 OpenJDK 25 + RenderPearl Vulkan at 32 chunks).
- **Hardware video decode (`virtio_media.sys`)**: built from Droid-VM's
  `wip/winvpu` branch (decode only; encoder MFTs omitted). Supports MediaCodec
  and direct Qualcomm `msm_vidc` (with `msm_prime=Y` `udmabuf`). Includes VP9
  alt-ref (hidden-only) access unit fix; 4K VP9/AV1 plays with very low drops
  (set user env `VIRTIO_WDDM_OWNED=all` for zero-copy capture).
- **Dynamic resolution, portrait modes & display rotation**: scanout rect
  follows committed modes, portrait presets (e.g. `720x1600`, `1080x2400`,
  `1216x2688`), 0°/90°/180°/270° rotation, and only active scanouts are reported.
- **Windows Settings Display page & Screen Rotate**: resolution and orientation
  dropdowns work when `BasicDisplay` is disabled (see notes below).

### Known limitations
- **DirectX 12**: device creation still fails (`vkd3d_create_device failed`).
- **DirectX 9**: no dedicated driver (falls back to WARP / D3D9On12).
- **OpenGL**: no native OpenGL ICD yet (Zink not bundled).
- **x64 (ARM64EC) / x86 (32-bit)**: UMDs are ARM64-only for now; use ARM64
  native builds of apps/runtimes where possible (e.g. ARM64 OpenJDK).
- **Host VA slice limit (32 contexts)**: opening many GPU-accelerated apps
  (e.g. Teams / WebView2) may hit `out of VA slices (32 contexts)` on stock
  host `libvirglrenderer.so`. See `host/patches/0002-drm2kgsl-128-va-slices.patch`.

## Patches & changes on top of upstream sources

Exact upstream commits are pinned in [`versions.env`](versions.env) (`*_COMMIT`).

- **KMD (`patches/virtio-drivers-windows-rs/`)**:
  - `0001`: read GPU memory pool base/size from the registry (`Parameters\PoolBase*`).
  - `0002` / `0003`: 256-byte GDI surface pitch & uncached CPU-visible allocations.
  - `0004`: scanout rect follows the committed display mode (fixes black screen on mode change).
  - `0005`: add portrait display modes (`1216x2688`, `1080x2400`, `1080x1920`, `900x1600`, `720x1600`, plus rotated EDID modes).
  - `0006`: advertise 90°/180°/270° rotation support (DWM pre-rotation).
  - `0007`: report only active scanouts instead of all 16 (removes unused phantom outputs).
- **D3D11 UMD (`patches/virtio-d3d11/`)**:
  - `0001`–`0005`: Triton / A8xx fixes (min-precision, ROVs, input signatures, FL 11_0 cap).
  - `0006`: handle VP9 hidden-only (alt-ref) access units without failing decode.
  - `0007`: `PERF60` timing summary for decode pipeline profiling.
- **Packaging**:
  - `package/freedreno_icd.aarch64.json` uses `".\\vulkan_freedreno.dll"` so the
    Windows Vulkan Loader resolves the DLL from the DriverStore directory.
  - Ships `virtio_media.sys` (VPU decode) alongside `virtio_wddm_rs.sys`.
  - Static linking of `vulkan_freedreno.dll` (no external `libz`/`libwinpthread`).
- **Host helpers**:
  - `.github/workflows/udmabuf.yml`: builds Droid-VM's `udmabuf` kernel module
    with `msm_prime` support for `android16-6.12` (required for `msm_vidc`).
  - `host/`: patches and scripts for custom `libvirglrenderer.so`.

## Required DroidVM settings

- **Graphics**: Renderer **VirGL**, Graphics API **Native Context**, Host
  driver **DRM to KGSL**.
- **Display**: enable **gpu-0 only** — enabling `SimpleFB` together with `gpu-0`
  hangs boot before the Windows kernel.
  - *Emergency recovery*: turn `gpu-0` **off** and `SimpleFB` **on**.
- **Protected VM**: **Pseudo Unprotected**.
- **GPU pool registry**: `HKLM\SYSTEM\CurrentControlSet\Services\VirtioGpu\Parameters`
  must match VM RAM and "Command buffer pool size" using
  `base = 0x80000000 + RAM - pool` (e.g. 8 GiB RAM / 512 MiB pool →
  `PoolBaseHigh=2`, `PoolBaseLow=0x60000000`, `PoolSizeMiB=512`).
- **VPU (`msm_vidc`)**: requires the `msm_prime=Y` `udmabuf` module on the host.
  Never start the VM with `msm_vidc` while `msm_prime=N`.
- **Windows Settings Display page / Screen Rotate (`BasicDisplay` conflict)**:
  because `virtio-gpu` is PCI class `0380`, Windows leaves `ROOT\BASICDISPLAY`
  holding the UEFI GOP as inactive `\\.\DISPLAY1`, which makes
  `QueryDisplayConfig(QDC_ALL_PATHS)` fail with `ERROR_GEN_FAILURE` (greying out
  Settings' resolution/orientation dropdowns and blocking Screen Rotate).
  Setting `HKLM\SYSTEM\CurrentControlSet\Services\BasicDisplay` `Start` to `4`
  (Disabled) and rebooting fixes both.
  > ⚠️ Make sure SSH/RDP recovery is working first. If you ever need to fall
  > back to `SimpleFB`, restore `BasicDisplay` `Start=1` before switching.

## Download & Installation

See [Releases](../../releases):

| File | Description |
|---|---|
| `DroidVM-GPU-Setup.exe` | Installer: imports the test certificate, installs the drivers, offers a reboot |
| `DroidVM-GPU-Uninstall.exe` | Rollback: removes the driver and certificate |
| `DroidVM-GPU-driver.zip` | Zip package for manual installation with `package\install.ps1` / `pnputil` |
| `SHA256SUMS.txt` | Checksums |

1. **Back up your VM disk (`.qcow2`)** before installing.
2. Enable Hugepages in DroidVM if available and set `gpu-0` on / `SimpleFB` off.
3. Inside Windows (as Administrator), run `DroidVM-GPU-Setup.exe` or extract
   `DroidVM-GPU-driver.zip` and run `package\install.ps1`.
   (Test signing `bcdedit /set testsigning on` is required for test-signed drivers.)
4. Set the GPU pool registry values to match your VM RAM / pool size, then reboot.

### Rollback
- Uninstall via **Settings → Apps → Installed apps → DroidVM GPU driver**, or
  run `DroidVM-GPU-Uninstall.exe` / `package\uninstall.ps1`, or remove with
  `pnputil /delete-driver oemNN.inf /uninstall /force`.

## What's inside

| Package file | Source |
|---|---|
| `virtio_wddm_rs.sys` — WDDM kernel driver (Rust) | [Droid-VM/virtio-drivers-windows-rs](https://github.com/Droid-VM/virtio-drivers-windows-rs/tree/wip/winvpu) (`wip/winvpu`) |
| `virtio_media.sys` — VirtIO-Media VPU driver (Rust) | [Droid-VM/virtio-drivers-windows-rs](https://github.com/Droid-VM/virtio-drivers-windows-rs/tree/wip/winvpu) (`wip/winvpu`) |
| `dx11um_virtio.dll` — DirectX 10/11 + D3D11 Video (DXVK) | [Droid-VM/virtio-d3d11](https://github.com/Droid-VM/virtio-d3d11/tree/wip/winvpu) (`wip/winvpu`), [Droid-VM/dxvk](https://github.com/Droid-VM/dxvk/tree/wingpu) |
| `dx12um_virtio.dll` — DirectX 12 | [Droid-VM/virtio-d3d12](https://github.com/Droid-VM/virtio-d3d12/tree/wingpu) + [Droid-VM/vkd3d-proton](https://github.com/Droid-VM/vkd3d-proton/tree/wingpu) |
| `vulkan_freedreno.dll` + `freedreno_icd.aarch64.json` — Vulkan 1.4 (Turnip) | [Droid-VM/mesa](https://github.com/Droid-VM/mesa/tree/wingpu) |
| `droidvm_vulkan.dll` — Khronos Vulkan Loader | [KhronosGroup/Vulkan-Loader](https://github.com/KhronosGroup/Vulkan-Loader) |

Exact commits for each build are pinned in [`versions.env`](versions.env) and
listed in the release notes.

## Building

### GitHub Actions (CI)
[`.github/workflows/build.yml`](.github/workflows/build.yml) builds all binaries
on Linux (`llvm-mingw`, Rust nightly, Meson) and packages/signs them on Windows
(`Inf2Cat`, `signtool`, Inno Setup). Passing `kmd_only=true` rebuilds only the
kernel drivers (~2.5 min) and reuses UMDs from the latest release.

### Local build (WSL + Windows)
For fast local KMD (or full) iteration from a single Windows working copy (Ubuntu 24.04+ in WSL; no second repo clone in WSL):

```powershell
# On Windows: copies canonical sources to a temp dir in WSL, builds, copies artifacts
# back to out/, deletes the WSL temp dir, and test-signs dist-local\DroidVM-GPU-driver.zip
powershell -ExecutionPolicy Bypass -File scripts\local-build.ps1 -Target kmd -Pack
```

`-Target` accepts `kmd` (default), `arm64`, `arm64ec`, or `all`. WinSDK and Cargo caches live under `~/.cache/dvm` in WSL (`-CleanCache` / `-CleanSdk` to reset). You can also run `scripts/pack-local.ps1` standalone against `out/`.

### Full local build on Linux
```bash
scripts/setup-winsdk.sh winsdk
scripts/fetch-sources.sh
ARCH=arm64 scripts/build.sh      # output in out/arm64
```

## License

Driver source code © anonymix007 and the DroidVM team, **GNU AGPL-3.0**
(see [LICENSE](LICENSE) and the source repositories). The build/packaging
scripts in this repository are distributed under the same terms. Third-party
components (DXVK, vkd3d-proton, Mesa, Vulkan-Loader) are under their own
licenses. Selling this build is prohibited.
