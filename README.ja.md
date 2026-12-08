# droidvm-win11-gpu-driver

[English](README.md) | **日本語** | [Русский](README.ru.md)

[DroidVM](https://github.com/Droid-VM) 上で動作する **Windows 11 ARM64** 向けの、
VirtIO-GPU / VirtIO-Media（VPU）ドライバーの**非公式**自動ビルドです
（Snapdragon 8 Elite Gen 5 / Adreno 840 で検証）。

> ⚠️ これは**非公式**ビルドです。ドライバー本体は **anonymix007** および
> **DroidVM チーム**によって開発されています。このリポジトリはそのオープンソースコードに
> 独自のパッチを当て、GitHub Actions（または WSL）でビルド・パッケージ化しているだけです。
> ビルド・パッケージ・パッチ起因の不具合は本リポジトリの問題であり、上流の開発者に
> バグ報告を送らないでください。
>
> 無償配布・**販売禁止**です。一切の保証はありません。

## 現在の状況（2026-12-08 時点）

**DroidVM 0.0.6.r568 (dev) / Snapdragon 8 Elite Gen 5 (Adreno 840) / Windows 11 25H2 ARM64** で検証済みです。

![タスクマネージャーと Minecraft 26.3: Windows 11 ARM64 (DroidVM) 上の Qualcomm Adreno 840](docs/img/task-manager-mcje-adreno840.png)

*DroidVM 上の Windows 11 ARM64：タスクマネージャー（Qualcomm Adreno 840）と、ネイティブ ARM64 Vulkan 1.4（Turnip）で 117 fps 動作中の Minecraft 26.3。*

### 動作確認済み
- **ハードウェアアクセラレーションデスクトップ**：`dwm.exe` が D3D11 → DXVK → Vulkan（Turnip）→ Adreno 840 で描画。以前あった A8xx 系の影・文字崩れは修正済みです。
- **DirectX 10 / 11**：D3D11 アプリやブラウザ（Chrome / Edge）が GPU で動作します。
- **ネイティブ ARM64 Vulkan 1.4（Turnip）**：`vulkan_freedreno.dll` 経由で直接動作します（ARM64 OpenJDK 25 + Minecraft 26.3 の RenderPearl Vulkan で 32 チャンク描画を確認済み）。
- **ハードウェア動画デコード（`virtio_media.sys`）**：Droid-VM の `wip/winvpu` ブランチからビルド（デコード専用、エンコーダー MFT は除外）。MediaCodec および Qualcomm `msm_vidc`（直接方式、ホスト側に `msm_prime=Y` 対応 `udmabuf` が必要）に対応。VP9 の alt-ref フレーム不具合を修正済みで、4K VP9 / AV1 を低ドロップで再生できます（ゼロコピー取得のためユーザー環境変数 `VIRTIO_WDDM_OWNED=all` を推奨）。
- **動的解像度変更・縦長解像度・画面回転**：確定モードへのスキャンアウト矩形追従、縦長プリセット（`720x1600`、`1080x2400`、`1216x2688` 等）、0°/90°/180°/270° 回転、有効な scanout のみの申告に対応しています。
- **Windows 設定アプリのディスプレイ設定・Screen Rotate**：後述の `BasicDisplay` 無効化と組み合わせることで、解像度・画面の向き・Screen Rotate がすべて動作します。

### 既知の制限・未対応
- **DirectX 12**：デバイス作成が失敗します（`vkd3d_create_device failed`）。
- **DirectX 9**：専用ドライバーなし（WARP / D3D9On12 へフォールバック）。
- **OpenGL**：ネイティブ OpenGL ICD 未対応（Zink 未同梱）。
- **x64（ARM64EC） / x86（32-bit）**：UMD は現時点で ARM64 のみです。アプリやランタイムは可能な限り ARM64 ネイティブ版（例：ARM64 版 OpenJDK）を使用してください。
- **ホスト側 VA スライス上限（32 コンテキスト）**：Teams や WebView2 など GPU 使用アプリを多数同時に開くと、標準のホスト側 `libvirglrenderer.so` で `out of VA slices (32 contexts)` に達する場合があります（`host/patches/0002-drm2kgsl-128-va-slices.patch` で 128 へ拡張可能）。

## 上流ソースに対するパッチ・変更点

ビルドに使う上流コミットは [`versions.env`](versions.env)（`*_COMMIT`）に固定しています。

- **KMD（`patches/virtio-drivers-windows-rs/`）**
  - `0001`：GPU メモリプールのベースアドレス・サイズをレジストリ（`Parameters\PoolBase*`）から読み込み。
  - `0002` / `0003`：GDI サーフェスの 256 バイトピッチおよび CPU 可視アロケーションのアンキャッシュマッピング。
  - `0004`：スキャンアウト矩形を確定済みディスプレイモードに追従（解像度変更時の黒画面を修正）。
  - `0005`：縦長解像度を追加（`1216x2688`、`1080x2400`、`1080x1920`、`900x1600`、`720x1600` および EDID モードの縦横入替）。
  - `0006`：90°/180°/270° の画面回転サポートを申告（DWM による事前回転）。
  - `0007`：全 16 個ではなく有効な scanout のみ申告（未使用の幽霊出力を除去）。
- **D3D11 UMD（`patches/virtio-d3d11/`）**
  - `0001`〜`0005`：Triton / A8xx 向け修正（min-precision、ROV、入力シグネチャ、FL 11_0 上限）。
  - `0006`：VP9 の非表示（alt-ref）のみのアクセスユニットでデコード失敗する問題を修正。
  - `0007`：デコードパイプライン計測用の `PERF60` ログ出力。
- **パッケージング**
  - `package/freedreno_icd.aarch64.json` を `".\\vulkan_freedreno.dll"` に修正し、Windows Vulkan Loader が DriverStore 内から DLL を正しくロードできるようにしています。
  - `virtio_wddm_rs.sys` とあわせて `virtio_media.sys`（VPU デコード）を同梱。
  - `vulkan_freedreno.dll` を静的リンク（外部の `libz`/`libwinpthread` 不要）。
- **ホスト側補助**
  - `.github/workflows/udmabuf.yml`：`msm_vidc` に必要な `msm_prime` 対応 `udmabuf` カーネルモジュール（`android16-6.12` 向け）をビルド。
  - `host/`：カスタム `libvirglrenderer.so` 用のパッチとスクリプト。

## 必要な DroidVM 設定・注意点

- **Graphics**：Renderer **VirGL**、Graphics API **Native Context**、Host driver **DRM to KGSL**。
- **Display**：**`gpu-0` のみ有効**にしてください。`SimpleFB` と `gpu-0` を同時に有効にすると、Windows カーネル到達前に起動が止まります。
  - *非常時の復旧*：`gpu-0` を**オフ**、`SimpleFB` を**オン**にします。
- **Protected VM**：**Pseudo Unprotected**。
- **GPU プール用レジストリ**：`HKLM\SYSTEM\CurrentControlSet\Services\VirtioGpu\Parameters` を VM のメモリ量と「Command buffer pool size」に合わせる必要があります。
  - 計算式：`base = 0x80000000 + RAM - pool`
  - 例：RAM 8 GiB / プール 512 MiB の場合 → `PoolBaseHigh=2`、`PoolBaseLow=0x60000000`、`PoolSizeMiB=512`。
- **VPU（`msm_vidc`）**：ホスト側に `msm_prime=Y` の `udmabuf` モジュールが必要です。`msm_prime=N` のまま `msm_vidc` で VM を起動しないでください。
- **Windows 設定アプリのディスプレイ項目・Screen Rotate（`BasicDisplay` との競合）**：
  `virtio-gpu` は PCI クラス `0380` のため、UEFI GOP を握った `ROOT\BASICDISPLAY` が非アクティブな `\\.\DISPLAY1` として残ります。これにより `QueryDisplayConfig(QDC_ALL_PATHS)` が `ERROR_GEN_FAILURE` で失敗し、設定アプリの解像度・画面の向きがグレーアウトするほか、Screen Rotate も `DISPLAY1` を掴んで回らなくなります。
  `HKLM\SYSTEM\CurrentControlSet\Services\BasicDisplay` の `Start` を `4`（無効）にして再起動すると両方解決します。
  > ⚠️ 事前に SSH / RDP 等の復旧経路が動くことを確認してください。非常時に `SimpleFB` へ戻す場合は、先に `BasicDisplay` の `Start` を `1` に戻す必要があります。

## ダウンロードとインストール

[Releases](../../releases) から取得できます：

| ファイル | 内容 |
|---|---|
| `DroidVM-GPU-Setup.exe` | インストーラー（テスト証明書の導入、ドライバーのインストール、再起動案内） |
| `DroidVM-GPU-Uninstall.exe` | アンインストーラー（ドライバーと証明書の削除） |
| `DroidVM-GPU-driver.zip` | `package\install.ps1` / `pnputil` で手動導入するための zip |
| `SHA256SUMS.txt` | チェックサム |

1. 導入前に **VM ディスク（`.qcow2`）をバックアップ**してください。
2. DroidVM 側で Hugepages（利用可能な場合）を有効にし、`gpu-0` オン / `SimpleFB` オフにします。
3. Windows 内で管理者として `DroidVM-GPU-Setup.exe` を実行するか、`DroidVM-GPU-driver.zip` を展開して `package\install.ps1` を実行します（テスト署名ドライバーのため `bcdedit /set testsigning on` が必要です）。
4. VM の RAM とプールサイズに合わせて GPU プール用レジストリを設定し、再起動します。

### アンインストール（ロールバック）
- **設定 → アプリ → インストールされているアプリ → DroidVM GPU driver** からアンインストールするか、`DroidVM-GPU-Uninstall.exe` / `package\uninstall.ps1`、または `pnputil /delete-driver oemNN.inf /uninstall /force` で削除してください。

## 同梱ファイル

| ファイル | ソース |
|---|---|
| `virtio_wddm_rs.sys` — WDDM カーネルドライバー（Rust） | [Droid-VM/virtio-drivers-windows-rs](https://github.com/Droid-VM/virtio-drivers-windows-rs/tree/wip/winvpu)（`wip/winvpu`） |
| `virtio_media.sys` — VirtIO-Media VPU ドライバー（Rust） | [Droid-VM/virtio-drivers-windows-rs](https://github.com/Droid-VM/virtio-drivers-windows-rs/tree/wip/winvpu)（`wip/winvpu`） |
| `dx11um_virtio.dll` — DirectX 10/11 + D3D11 Video（DXVK） | [Droid-VM/virtio-d3d11](https://github.com/Droid-VM/virtio-d3d11/tree/wip/winvpu)（`wip/winvpu`）、[Droid-VM/dxvk](https://github.com/Droid-VM/dxvk/tree/wingpu) |
| `dx12um_virtio.dll` — DirectX 12 | [Droid-VM/virtio-d3d12](https://github.com/Droid-VM/virtio-d3d12/tree/wingpu) + [Droid-VM/vkd3d-proton](https://github.com/Droid-VM/vkd3d-proton/tree/wingpu) |
| `vulkan_freedreno.dll` + `freedreno_icd.aarch64.json` — Vulkan 1.4（Turnip） | [Droid-VM/mesa](https://github.com/Droid-VM/mesa/tree/wingpu) |
| `droidvm_vulkan.dll` — Khronos Vulkan Loader | [KhronosGroup/Vulkan-Loader](https://github.com/KhronosGroup/Vulkan-Loader) |

各ビルドの正確なコミットは [`versions.env`](versions.env) およびリリースノートに記載しています。

## ビルド方法

### GitHub Actions（CI）
[`.github/workflows/build.yml`](.github/workflows/build.yml) が Linux ランナー（`llvm-mingw`、Rust nightly、Meson）でバイナリをビルドし、Windows ランナーでカタログ作成・署名・インストーラー生成（`Inf2Cat`、`signtool`、Inno Setup）を行います。`kmd_only=true` を指定すると KMD のみ再ビルド（約 2.5 分）し、UMD は最新リリースから再利用します。

### ローカルビルド（WSL + Windows）
Windows 側の正本リポジトリ 1 つだけで KMD（またはフル）を素早くビルド・検証できます（WSL 上の Ubuntu 24.04 以上。WSL 内に別クローンは不要）：

```powershell
# Windows 側：正本から WSL の一時ディレクトリへコピーしてビルドし、成果物を out/ に回収後、
# WSL の一時ディレクトリを削除してローカルテスト証明書で署名（dist-local\DroidVM-GPU-driver.zip）
powershell -ExecutionPolicy Bypass -File scripts\local-build.ps1 -Target kmd -Pack
```

`-Target` は `kmd`（既定）・`arm64`・`arm64ec`・`all` を指定できます。WinSDK と Cargo のキャッシュのみ WSL の `~/.cache/dvm` に分離されます（`-CleanCache` / `-CleanSdk` で初期化）。`scripts\pack-local.ps1` は `out\` の成果物から単体実行も可能です。

### Linux でのフルビルド
```bash
scripts/setup-winsdk.sh winsdk
scripts/fetch-sources.sh
ARCH=arm64 scripts/build.sh      # out/arm64 に出力
```

## ライセンス

ドライバーのソースコードは © anonymix007 および DroidVM チームに帰属し、**GNU AGPL-3.0** で提供されています（[LICENSE](LICENSE) および各ソースリポジトリを参照）。本リポジトリのビルド・パッケージ用スクリプトも同じライセンスの下で配布されます。サードパーティコンポーネント（DXVK、vkd3d-proton、Mesa、Vulkan-Loader）はそれぞれのライセンスに従います。本ビルドの販売は禁止されています。
