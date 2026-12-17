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

## Русский

На основе [PR #5 от realryo1](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/pull/5). Это сборка для разработчиков: полученные драйверы не подписаны, установщика нет. Скрипт не устанавливает сертификаты и не публикует релиз.

Нужны WSL 2, Ubuntu 24.04 или новее и [rustup](https://rustup.rs/) внутри Ubuntu. Один раз выполните в Ubuntu команды из первого блока выше. Затем из корня репозитория в PowerShell:

```powershell
.\scripts\local-build.ps1 -FetchOnly
.\scripts\local-build.ps1
```

Первая команда проверяет загрузку исходников и применение патчей, вторая запускает сборку. Для выбора дистрибутива добавьте `-Distro Ubuntu-24.04`. Из WSL можно запустить `bash scripts/local-build.sh` напрямую.

Нужен интернет. Скрипт работает во временном каталоге Linux и сохраняет обычный и диагностический драйверы (`virtio_wddm_rs.sys`, `virtio_wddm_rs_diag.sys`) и ревизию исходников (`REVISIONS.md`) в `out/local-kmd/`. Для полного пакета с пользовательскими библиотеками и подписью используйте GitHub Actions.
