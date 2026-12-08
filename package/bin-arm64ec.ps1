# Package hook invoked by scripts/package.ps1 (and scripts/pack-local.ps1) when bin-arm64ec is present.
# Installs ARM64X pure forwarder DLLs as dx11um_virtio.dll / dx12um_virtio.dll so that
# UserModeDriverName serves both native ARM64 processes (-> *_arm64.dll) and emulated x64
# processes (-> *_arm64ec.dll).
param(
    [Parameter(Mandatory)][string]$Inf,
    [Parameter(Mandatory)][string]$Bin,
    [Parameter(Mandatory)][string]$Driver
)
$ErrorActionPreference = 'Stop'

$ecDir = if (Test-Path (Join-Path $Bin 'out\arm64ec')) { Join-Path $Bin 'out\arm64ec' } else { $Bin }

# Move native ARM64 UMDs to *_arm64.dll and put the ARM64X pure forwarders in their place.
foreach ($base in 'dx11um_virtio', 'dx12um_virtio') {
    $fwd = Join-Path $ecDir "${base}_arm64x.dll"
    if (-not (Test-Path $fwd)) { throw "missing ARM64X forwarder: $fwd" }
    Move-Item (Join-Path $Driver "$base.dll") (Join-Path $Driver "${base}_arm64.dll") -Force
    Copy-Item $fwd (Join-Path $Driver "$base.dll") -Force
}

$ecDlls = @(
    'dx11um_virtio_arm64ec.dll',
    'dx12um_virtio_arm64ec.dll',
    'vulkan_freedreno_arm64ec.dll',
    'droidvm_vulkan_arm64ec.dll'
)
foreach ($f in $ecDlls) {
    Copy-Item (Join-Path $ecDir $f) $Driver -Force
}

$extraFiles = @(
    'dx11um_virtio_arm64.dll',
    'dx12um_virtio_arm64.dll'
) + $ecDlls

$srcLines = ($extraFiles | ForEach-Object { "$_ = 1,," }) -join "`n"
$umLines  = ($extraFiles | ForEach-Object { "$_,,,0" }) -join "`n"

$Inf = $Inf.Replace(';@EXTRA_SOURCEDISKSFILES@', "$srcLines`n;@EXTRA_SOURCEDISKSFILES@")
$Inf = $Inf.Replace(';@EXTRA_USERMODE_FILES@', "$umLines`n;@EXTRA_USERMODE_FILES@")
return $Inf
