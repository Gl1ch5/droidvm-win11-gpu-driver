# WSL 2 · ARM64 KMD

[English](#english) · [Русский](#русский)

## English

Adapted from [realryo1’s PR #5](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/pull/5). This developer build produces unsigned drivers, not an installer. It does not install certificates, reuse release binaries or publish anything.

Use WSL 2 with Ubuntu 24.04 or newer and [rustup](https://rustup.rs/) installed inside Ubuntu. Run once in Ubuntu:

```bash
sudo apt update
sudo apt install -y build-essential clang libclang-dev git curl unzip python3 pkg-config libssl-dev
rustup toolchain install nightly --profile minimal -c rust-src
cargo +nightly install cbindgen --locked
```

From the repository root in Windows PowerShell, check the source download and patches first, then build:

```powershell
.\scripts\local-build.ps1 -FetchOnly
.\scripts\local-build.ps1
```

Add `-Distro Ubuntu-24.04` to select a non-default distribution. Alternatively run `bash scripts/local-build.sh` in WSL. Each run uses a temporary Linux directory and needs internet access. Check `out/local-kmd/` for `virtio_wddm_rs.sys`, `virtio_wddm_rs_diag.sys` and `REVISIONS.md`. The full user-mode stack and signing remain in GitHub Actions.

### User-mode targets and local packaging

`-Target` picks what to build. `kmd` is the default above. `d3d11` builds the ARM64 and ARM64EC D3D11 UMDs and the encoder MFTs into `out/arm64/` and `out/arm64ec/`. `arm64`, `arm64ec` and `all` run the full architecture build as in CI, except `clspv.exe`. Targets other than `kmd` also need [llvm-mingw](https://github.com/mstorsjo/llvm-mingw/releases) (the `LLVM_MINGW` version in `versions.env`) unpacked to `~/llvm-mingw`, and the full builds need `meson`, `ninja`, `cmake` and `glslangValidator`. The WinSDK download is cached in `~/.cache/dvm/winsdk`.

`scripts/pack-local.ps1` (or `-Pack`) signs and zips the result with `scripts/package.ps1`. Files you did not build locally come from the `bin-*` artifacts of the newest successful CI run on `main` (needs the GitHub CLI `gh`, signed in). It keeps a test certificate and a version counter (`20.15.100.N`) in `%LOCALAPPDATA%\droidvm-gpu-local`, builds no installer, and writes `dist-local\DroidVM-GPU-driver.zip`; install it with `package\install.ps1`. The ARM64EC part needs Visual Studio 2022 with the ARM64 C++ tools.

```powershell
.\scripts\local-build.ps1 -Target d3d11 -Pack
```

## Русский

На основе [PR #5 от realryo1](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/pull/5). Это сборка для разработчиков: полученные драйверы не подписаны, установщика нет. Скрипт не устанавливает сертификаты и не публикует релиз.

Нужны WSL 2, Ubuntu 24.04 или новее и [rustup](https://rustup.rs/) внутри Ubuntu. Один раз выполните в Ubuntu команды из первого блока выше. Затем из корня репозитория в PowerShell:

```powershell
.\scripts\local-build.ps1 -FetchOnly
.\scripts\local-build.ps1
```

Первая команда проверяет загрузку исходников и применение патчей, вторая запускает сборку. Для выбора дистрибутива добавьте `-Distro Ubuntu-24.04`. Из WSL можно запустить `bash scripts/local-build.sh` напрямую.

Нужен интернет. Скрипт работает во временном каталоге Linux и сохраняет обычный и диагностический драйверы (`virtio_wddm_rs.sys`, `virtio_wddm_rs_diag.sys`) и ревизию исходников (`REVISIONS.md`) в `out/local-kmd/`. Для полного пакета с пользовательскими библиотеками и подписью используйте GitHub Actions.
