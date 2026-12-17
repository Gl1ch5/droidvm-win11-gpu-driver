# DroidVM GPU · Windows 11 ARM64

[English](README.md#english) · **Русский**

## Русский

Неофициальный драйвер VirtIO-GPU для **Windows 11 ARM64 в DroidVM**. Авторы исходного драйвера — **anonymix007 и команда DroidVM**.

**[Скачать сборку 104](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/releases/tag/build-104)** · [Оригинальный релиз](https://github.com/KhanhNguyen9872/droidvm-win11-gpu-driver/releases/tag/build-104) · [Журнал тестов](docs/STATUS.md)

> Сборку KhanhNguyen9872 публикуем без изменений и пересборки. В установщике указаны «Qualcomm Adreno 750 GPU Driver» и «Qualcomm Incorporated», но это **не официальный релиз Qualcomm**. Сначала сделайте копию диска ВМ. Установщик добавляет тестовый сертификат в доверенные и включает TESTSIGNING.

### Статус на 17 декабря 2026 года

- **Adreno 829: аппаратное ускорение рабочего стола работает отлично. На проверенном устройстве артефактов нет.** Диспетчер задач Windows показывает нагрузку и расход видеопамяти. В коротком тесте FurMark на Mesa OpenGL 4.6 скорость составила около 7 кадров/с. Номер сборки на скриншотах не виден.
- **В предыдущих тестах** работали ускорение рабочего стола, Direct3D 10/11, отрисовка в браузере и сенсорный ввод при 1920×1080. Осталось перепроверить создание устройства D3D12.
- **Сборка 104** (`20.15.1.104`) содержит исправления для синего экрана `0x3B` при смене режима вывода в WDDM 2.4 и для положения и формы курсора при повороте экрана. В комплекте есть компоненты Freedreno OpenGL, Turnip Vulkan и clvk OpenCL. Именно эту сборку на устройстве ещё не проверяли.

### Скриншоты

<a href="docs/img/adreno829-youtube.jpg"><img src="docs/img/adreno829-youtube.jpg" width="100%" alt="YouTube в Windows 11"></a>

<a href="docs/img/adreno829-desktop.jpg"><img src="docs/img/adreno829-desktop.jpg" width="100%" alt="Рабочий стол Windows 11"></a>

<a href="docs/img/adreno829-task-manager.jpg"><img src="docs/img/adreno829-task-manager.jpg" width="100%" alt="Диспетчер задач · нагрузка на GPU"></a>

<a href="docs/img/adreno829-gpu.jpg"><img src="docs/img/adreno829-gpu.jpg" width="100%" alt="Температура GPU"></a>

<a href="docs/img/adreno829-furmark.jpg"><img src="docs/img/adreno829-furmark.jpg" width="100%" alt="FurMark · OpenGL 4.6"></a>

### Благодарности разработчикам

- [Nguyễn Văn Khánh (@KhanhNguyen9872)](https://github.com/KhanhNguyen9872) — сборка 104, [OpenGL и OpenCL](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/pull/14), [исправление сбоя WDDM](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/pull/15) и [поворота курсора](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/pull/17).
- [@realryo1](https://github.com/realryo1) — [исправление пути Vulkan ICD](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/pull/2) и предложения по [повороту экрана](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/pull/3), [декодированию видео](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/pull/4) и [DirectX 11 для x64](https://github.com/Gl1ch5/droidvm-win11-gpu-driver/pull/6).

### Что сделано поверх исходников авторов (для DroidVM dev)
- `vulkan_freedreno.dll` слинкован статически (иначе не грузился: libz/libwinpthread);
- драйвер ядра берёт адрес пула памяти GPU из реестра: crosvm в DroidVM dev
  не сообщает его (фича `DROIDVM_BOOT_POOL`), пул задан в INF под ВМ на **3 ГБ**;
- Turnip узнаёт Adreno 829 по ID `0x44030a00`, который отдаёт хост;
- своя `libvirglrenderer.so` для хоста (релизы `host-N`) — исправлена ошибка
  привязки памяти (EINVAL);
- программа **DroidVM GPU** (ниже) и автосбор логов.

## Обязательные настройки DroidVM
- Graphics: Renderer **VirGL**, Graphics API **Native Context**, Host driver **DRM to KGSL**,
  Virtio-GPU → **Enable display device** включено, разрешение **1920x1080**;
- Protected VM: **Pseudo Unprotected**; память ВМ лучше **5 ГБ и больше** (3 ГБ — мало,
  Windows не хватает памяти). Пул GPU лежит в конце памяти ВМ, поэтому при смене памяти
  или «Command buffer pool size» сначала задайте те же значения в программе
  («Система» → «Настроить»), иначе будет чёрный экран;
- аварийный выход: выключить Enable display device — Windows загрузится без драйвера.

## Программа DroidVM GPU
`DroidVM-GPU.exe` (релиз `app-latest`): состояние драйвера и GPU, нагрузка,
отправка логов, переключатели исправлений Turnip, установка новых сборок
драйвера. Сама обновляется (проверка каждую минуту) и сообщает о новой сборке
драйвера; драйвер ставится только по кнопке.

## Скачать

Раздел [Releases](../../releases):

| Файл | Что это |
|---|---|
| `DroidVM-GPU-Setup.exe` | установщик: ставит тестовый сертификат и драйвер, предлагает перезагрузку |
| `DroidVM-GPU-Uninstall.exe` | откат: удаляет драйвер, сертификат, выключает TESTSIGNING (если его включил установщик) |
| `DroidVM-GPU-driver.zip` | тот же пакет для ручной установки через `pnputil` |
| `DroidVM-GPU-Logs.cmd` | необязательный скрипт; отправляет логи и может передавать дампы на grzxk.ru |
| `SHA256SUMS.txt` | контрольные суммы |

## Установка

1. **Сделайте клон (копию) диска ВМ.** Драйвер ядра экспериментальный; если
   Windows не загрузится, проще всего вернуться к копии.
2. В DroidVM перед запуском Windows включите резерв Hugepage (~3 ГБ).
3. Внутри Windows запустите `DroidVM-GPU-Setup.exe` от администратора.
   Он:
   - создаёт точку восстановления (если включена защита системы);
   - импортирует сертификат `DroidVM GPU Test (unofficial build)` в
     «Доверенные корневые центры» и «Доверенные издатели» (компьютер);
   - включает режим тестовой подписи `bcdedit /set testsigning on`
     (без него тестово подписанный драйвер ядра не загрузится; при включённом
     Secure Boot это невозможно);
   - ставит драйвер через `pnputil /add-driver ... /install`;
   - предлагает перезагрузку.
4. После перезагрузки проверьте версию в диспетчере устройств: `20.15.1.104`.
5. Режим графики DroidVM — **Native Context** (см. настройки выше). Режим
   **Vulkan** (Venus) в этой сборке не поддерживается.

Журналы: `C:\ProgramData\DroidVM-GPU\install.log`, `uninstall.log`.

## Откат

Любой из способов, затем перезагрузка:

- «Параметры → Приложения → Установленные приложения → Qualcomm Adreno 750 GPU Driver → Удалить»;
- `DroidVM-GPU-Uninstall.exe`;
- вручную (PowerShell от администратора):
  ```powershell
  pnputil /enum-drivers   # найдите oemNN.inf с virtio_wddm_rs.inf
  pnputil /delete-driver oemNN.inf /uninstall /force
  bcdedit /set testsigning off
  ```
- если Windows не грузится — восстановите клон диска ВМ (или безопасный режим
  → удалить драйвер).

После удаления Windows вернётся к «Базовому видеоадаптеру (Майкрософт)».

## Что внутри

| Файл в пакете | Исходник |
|---|---|
| `virtio_wddm_rs.sys` — драйвер ядра WDDM (Rust) | [Droid-VM/virtio-drivers-windows-rs](https://github.com/Droid-VM/virtio-drivers-windows-rs/tree/wingpu) |
| `dx11um_virtio.dll` — DirectX 10/11 (DXVK внутри) | [Droid-VM/virtio-d3d11](https://github.com/Droid-VM/virtio-d3d11/tree/wingpu), [Droid-VM/dxvk](https://github.com/Droid-VM/dxvk/tree/wingpu) |
| `dx12um_virtio.dll` — DirectX 12 | [Droid-VM/virtio-d3d12](https://github.com/Droid-VM/virtio-d3d12/tree/wingpu) + [Droid-VM/vkd3d-proton](https://github.com/Droid-VM/vkd3d-proton/tree/wingpu) |
| `vulkan_freedreno.dll` — Vulkan (Turnip) | [Droid-VM/mesa](https://github.com/Droid-VM/mesa/tree/wingpu) |
| `droidvm_vulkan.dll` — загрузчик Vulkan | [KhronosGroup/Vulkan-Loader](https://github.com/KhronosGroup/Vulkan-Loader) |

Точные коммиты каждой сборки указаны в описании релиза.

### Отличия от авторской сборки

Авторский скрипт сборки не опубликован, поэтому:

- заголовки и библиотеки WDK берутся из NuGet (`Microsoft.Windows.WDK.ARM64`,
  `Microsoft.Windows.SDK.CPP`, версия в `versions.env`) вместо EWDK; для
  clang генерируется регистронезависимый `-vfsoverlay`;
- в `.cargo/config.toml` драйвера добавляется цель `aarch64-pc-windows-msvc`
  (копия настроек x86_64);
- INF в исходниках только для x64 — здесь свой ARM64 INF (`package/virtio_wddm_rs.inx`);
- сабмодуль dxil-spirv в vkd3d-proton указывает на неопубликованный коммит:
  используется ближайший публичный + патч `patches/dxil-spirv`;
- **Venus (`vulkan_virtio.dll`) не включён**: в публичной ветке mesa у Venus
  нет Windows-бэкенда (vtest исключён, WDDM-рендерера нет), он не линкуется;
- драйвер подписан **тестовым** сертификатом, созданным при сборке
  (или из секрета `SIGN_PFX_BASE64`/`SIGN_PFX_PASSWORD`).

## Сборка

[Локальная сборка драйвера ядра ARM64 через WSL 2](docs/WSL.md#русский) · на основе PR #5 от @realryo1.

Всё делает [`.github/workflows/build.yml`](.github/workflows/build.yml):
Linux (llvm-mingw, Rust nightly, meson) собирает бинарники, Windows-раннер
делает каталог (Inf2Cat), подписывает (signtool) и собирает установщик
(Inno Setup). Локально на Linux:

```bash
scripts/setup-winsdk.sh winsdk
scripts/fetch-sources.sh
ARCH=arm64 scripts/build.sh      # результат в out/arm64
```

## Лицензия

Исходный код драйвера — © anonymix007 и команда DroidVM, **GNU AGPL-3.0**
(см. [LICENSE](LICENSE) и README исходных репозиториев). Скрипты этого
репозитория распространяются на тех же условиях. Сторонние компоненты (DXVK,
vkd3d-proton, Mesa, Vulkan-Loader) — под своими лицензиями. Продажа сборки
запрещена.
