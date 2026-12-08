# droidvm-win11-gpu-driver

[English](README.md) | [日本語](README.ja.md) | **Русский**

**Неофициальная** автоматическая сборка драйверов VirtIO-GPU и VirtIO-Media (VPU)
для **Windows 11 ARM64** в виртуальной машине [DroidVM](https://github.com/Droid-VM)
(проверялась на Snapdragon 8 Elite Gen 5 / Adreno 840).

> ⚠️ Это **не** официальный релиз. Драйверы написали **anonymix007** и
> **команда DroidVM**; этот репозиторий собирает их открытый исходный код с
> локальными патчами через GitHub Actions (или WSL) и упаковывает в установщик/zip.
> Ошибки сборки, упаковки и патчей относятся к этому репозиторию, а не к авторам
> драйвера. Не отправляйте авторам баг-репорты по этой сборке.
>
> Распространяется бесплатно, **не для продажи**. Без каких-либо гарантий.

## Состояние (8 декабря 2026)

Проверено на **DroidVM 0.0.6.r568 (dev), Snapdragon 8 Elite Gen 5 / Adreno 840,
Windows 11 25H2 ARM64**.

![Диспетчер задач и Minecraft 26.3 на Qualcomm Adreno 840 (DroidVM) в Windows 11 ARM64](docs/img/task-manager-mcje-adreno840.png)

*Windows 11 ARM64 под DroidVM: Диспетчер задач (Qualcomm Adreno 840) и Minecraft 26.3 на нативном ARM64 Vulkan 1.4 (Turnip) при 117 fps.*

### Работает (проверено на устройстве)
- **Аппаратно ускоренный рабочий стол**: `dwm.exe` рисует через D3D11 → DXVK →
  Vulkan (Turnip) → Adreno 840. Прежние артефакты теней и шрифтов на A8xx исправлены.
- **DirectX 10 / 11**: аппаратное ускорение в D3D11-приложениях и браузерах (Chrome / Edge).
- **Нативный ARM64 Vulkan 1.4 (Turnip)**: работает напрямую через `vulkan_freedreno.dll`
  (проверено в Minecraft 26.3 на ARM64 OpenJDK 25 + RenderPearl Vulkan с дальностью 32 чанка).
- **Аппаратное декодирование видео (`virtio_media.sys`)**: собирается из ветки
  `wip/winvpu` Droid-VM (только декодирование, MFT-кодировщики исключены).
  Поддерживаются MediaCodec и прямой Qualcomm `msm_vidc` (требуется `udmabuf` с `msm_prime=Y`).
  Включено исправление для VP9 alt-ref (hidden-only) кадров; 4K VP9/AV1 воспроизводится
  с минимальными пропусками (для zero-copy рекомендуется переменная среды пользователя
  `VIRTIO_WDDM_OWNED=all`).
- **Динамическая смена разрешения, портретные режимы и поворот экрана**:
  область scanout следует за активным режимом, добавлены портретные разрешения
  (`720x1600`, `1080x2400`, `1216x2688` и др.), поворот 0°/90°/180°/270°, а также
  сообщаются только активные scanout-выходы.
- **Настройки экрана Windows и Screen Rotate**: списки разрешения и ориентации
  работают после отключения `BasicDisplay` (см. примечания ниже).

### Известные ограничения
- **DirectX 12**: создание устройства пока не работает (`vkd3d_create_device failed`).
- **DirectX 9**: отдельного драйвера нет (используется WARP / D3D9On12).
- **OpenGL**: нативный OpenGL ICD отсутствует (Zink не включён).
- **x64 (ARM64EC) / x86 (32-бит)**: UMD пока собираются только под ARM64; по возможности
  используйте нативные ARM64-сборки приложений и сред выполнения (например, ARM64 OpenJDK).
- **Лимит VA-слайсов хоста (32 контекста)**: при одновременном запуске большого числа
  GPU-приложений (например, Teams / WebView2) стандартная `libvirglrenderer.so` может
  упереться в `out of VA slices (32 contexts)`. Для расширения до 128 см.
  `host/patches/0002-drm2kgsl-128-va-slices.patch`.

## Патчи и изменения поверх исходников

Точные коммиты исходников зафиксированы в [`versions.env`](versions.env) (`*_COMMIT`).

- **KMD (`patches/virtio-drivers-windows-rs/`)**:
  - `0001`: чтение адреса и размера GPU-пула из реестра (`Parameters\PoolBase*`).
  - `0002` / `0003`: шаг строк GDI 256 байт и uncached-отображение CPU-видимых аллокаций.
  - `0004`: привязка прямоугольника scanout к применённому видеорежиму (исправляет чёрный экран при смене разрешения).
  - `0005`: добавление портретных режимов (`1216x2688`, `1080x2400`, `1080x1920`, `900x1600`, `720x1600` и повёрнутых режимов EDID).
  - `0006`: объявление поддержки поворота 90°/180°/270° (pre-rotation в DWM).
  - `0007`: объявление только активных scanout вместо всех 16 (убирает неиспользуемые фантомные выходы).
- **D3D11 UMD (`patches/virtio-d3d11/`)**:
  - `0001`–`0005`: исправления Triton / A8xx (min-precision, ROVs, сигнатуры входов, ограничение FL 11_0).
  - `0006`: корректная обработка скрытых (alt-ref) access unit в VP9 без сбоя декодирования.
  - `0007`: сводка таймингов `PERF60` для профилирования конвейера декодирования.
- **Упаковка**:
  - В `package/freedreno_icd.aarch64.json` используется `".\\vulkan_freedreno.dll"`, чтобы
    Windows Vulkan Loader находил DLL в каталоге DriverStore.
  - В пакет включён `virtio_media.sys` (VPU-декодер) вместе с `virtio_wddm_rs.sys`.
  - Статическая линковка `vulkan_freedreno.dll` (без внешних `libz`/`libwinpthread`).
- **Инструменты для хоста**:
  - `.github/workflows/udmabuf.yml`: сборка модуля ядра `udmabuf` от Droid-VM с поддержкой
    `msm_prime` под `android16-6.12` (нужно для `msm_vidc`).
  - `host/`: патчи и скрипты для сборки `libvirglrenderer.so`.

## Необходимые настройки DroidVM

- **Graphics**: Renderer **VirGL**, Graphics API **Native Context**, Host driver **DRM to KGSL**.
- **Display**: включайте **только `gpu-0`** — одновременное включение `SimpleFB` и `gpu-0`
  приводит к зависанию загрузки до ядра Windows.
  - *Аварийный выход*: выключите `gpu-0` и включите `SimpleFB`.
- **Protected VM**: **Pseudo Unprotected**.
- **Реестр GPU-пула**: `HKLM\SYSTEM\CurrentControlSet\Services\VirtioGpu\Parameters`
  должен соответствовать памяти ВМ и размеру пула («Command buffer pool size») по формуле
  `base = 0x80000000 + RAM - pool` (например, для 8 GiB RAM / 512 MiB пула:
  `PoolBaseHigh=2`, `PoolBaseLow=0x60000000`, `PoolSizeMiB=512`).
- **VPU (`msm_vidc`)**: на хосте нужен модуль `udmabuf` с `msm_prime=Y`.
  Не запускайте ВМ с `msm_vidc`, если `msm_prime=N`.
- **Настройки экрана Windows и Screen Rotate (конфликт с `BasicDisplay`)**:
  так как `virtio-gpu` имеет PCI-класс `0380`, `ROOT\BASICDISPLAY` удерживает экран UEFI GOP
  как неактивный `\\.\DISPLAY1`. Из-за этого `QueryDisplayConfig(QDC_ALL_PATHS)` завершается
  с `ERROR_GEN_FAILURE` (поля разрешения и ориентации в «Параметрах» неактивны, а Screen Rotate
  пытается вращать `DISPLAY1`). Установка `Start=4` (Disabled) в
  `HKLM\SYSTEM\CurrentControlSet\Services\BasicDisplay` и перезагрузка решают обе проблемы.
  > ⚠️ Предварительно убедитесь, что работает доступ по SSH/RDP. Если потребуется вернуться
  > на `SimpleFB`, сначала верните `BasicDisplay` `Start=1`.

## Скачивание и установка

См. [Releases](../../releases):

| Файл | Описание |
|---|---|
| `DroidVM-GPU-Setup.exe` | Установщик: импортирует тестовый сертификат, ставит драйверы, предлагает перезагрузку |
| `DroidVM-GPU-Uninstall.exe` | Откат: удаляет драйвер и сертификат |
| `DroidVM-GPU-driver.zip` | Архив для ручной установки через `package\install.ps1` / `pnputil` |
| `SHA256SUMS.txt` | Контрольные суммы |

1. **Сделайте резервную копию диска ВМ (`.qcow2`)** перед установкой.
2. При наличии включите Hugepages в DroidVM и настройте `gpu-0` вкл / `SimpleFB` выкл.
3. В Windows от имени администратора запустите `DroidVM-GPU-Setup.exe` или распакуйте
   `DroidVM-GPU-driver.zip` и запустите `package\install.ps1`
   (для драйверов с тестовой подписью требуется `bcdedit /set testsigning on`).
4. Настройте параметры GPU-пула в реестре под RAM и размер пула ВМ, затем перезагрузите ВМ.

### Откат
- Удалите через **Параметры → Приложения → Установленные приложения → DroidVM GPU driver**,
  либо запустите `DroidVM-GPU-Uninstall.exe` / `package\uninstall.ps1`, либо выполните
  `pnputil /delete-driver oemNN.inf /uninstall /force`.

## Что внутри

| Файл в пакете | Источник |
|---|---|
| `virtio_wddm_rs.sys` — драйвер ядра WDDM (Rust) | [Droid-VM/virtio-drivers-windows-rs](https://github.com/Droid-VM/virtio-drivers-windows-rs/tree/wip/winvpu) (`wip/winvpu`) |
| `virtio_media.sys` — драйвер VPU VirtIO-Media (Rust) | [Droid-VM/virtio-drivers-windows-rs](https://github.com/Droid-VM/virtio-drivers-windows-rs/tree/wip/winvpu) (`wip/winvpu`) |
| `dx11um_virtio.dll` — DirectX 10/11 + D3D11 Video (DXVK) | [Droid-VM/virtio-d3d11](https://github.com/Droid-VM/virtio-d3d11/tree/wip/winvpu) (`wip/winvpu`), [Droid-VM/dxvk](https://github.com/Droid-VM/dxvk/tree/wingpu) |
| `dx12um_virtio.dll` — DirectX 12 | [Droid-VM/virtio-d3d12](https://github.com/Droid-VM/virtio-d3d12/tree/wingpu) + [Droid-VM/vkd3d-proton](https://github.com/Droid-VM/vkd3d-proton/tree/wingpu) |
| `vulkan_freedreno.dll` + `freedreno_icd.aarch64.json` — Vulkan 1.4 (Turnip) | [Droid-VM/mesa](https://github.com/Droid-VM/mesa/tree/wingpu) |
| `droidvm_vulkan.dll` — Khronos Vulkan Loader | [KhronosGroup/Vulkan-Loader](https://github.com/KhronosGroup/Vulkan-Loader) |

Точные коммиты каждой сборки зафиксированы в [`versions.env`](versions.env) и указаны
в описании релиза.

## Сборка

### GitHub Actions (CI)
[`.github/workflows/build.yml`](.github/workflows/build.yml) собирает бинарники под Linux
(`llvm-mingw`, Rust nightly, Meson) и упаковывает/подписывает пакет под Windows
(`Inf2Cat`, `signtool`, Inno Setup). Флаг `kmd_only=true` пересобирает только драйверы ядра
(~2.5 мин), используя UMD из последнего релиза.

### Локальная сборка (WSL + Windows)
Для быстрой итерации по KMD (или полной сборки) из единой копии репозитория в Windows (Ubuntu 24.04+ в WSL; отдельный клон внутри WSL не нужен):

```powershell
# В Windows: копирует исходники во временный каталог WSL, собирает, возвращает артефакты
# в out/, удаляет временный каталог WSL и подписывает dist-local\DroidVM-GPU-driver.zip
powershell -ExecutionPolicy Bypass -File scripts\local-build.ps1 -Target kmd -Pack
```

`-Target` принимает `kmd` (по умолчанию), `arm64`, `arm64ec` или `all`. Кэши WinSDK и Cargo хранятся в `~/.cache/dvm` в WSL (`-CleanCache` / `-CleanSdk` для сброса). `scripts\pack-local.ps1` также можно запускать отдельно по содержимому `out\`.

### Полная локальная сборка на Linux
```bash
scripts/setup-winsdk.sh winsdk
scripts/fetch-sources.sh
ARCH=arm64 scripts/build.sh      # результат в out/arm64
```

## Лицензия

Исходный код драйверов © anonymix007 и команда DroidVM, **GNU AGPL-3.0**
(см. [LICENSE](LICENSE) и репозитории исходников). Скрипты сборки и упаковки в этом
репозитории распространяются на тех же условиях. Сторонние компоненты (DXVK, vkd3d-proton,
Mesa, Vulkan-Loader) распространяются под собственными лицензиями. Продажа этой сборки запрещена.
