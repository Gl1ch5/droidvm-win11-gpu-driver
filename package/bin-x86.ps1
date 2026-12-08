# Package hook for 32-bit x86 (WoW64) DirectX 10/11/12 + Vulkan ICDs.
# Invoked automatically by scripts/package.ps1 when bin-x86 artifact is present.
param(
    [Parameter(Mandatory = $true)][string]$Inf,
    [Parameter(Mandatory = $true)][string]$Bin,
    [Parameter(Mandatory = $true)][string]$Driver
)
$ErrorActionPreference = 'Stop'

$x86Out = Join-Path $Bin 'out\x86'
$x86Map = [ordered]@{
    'dx11um_virtio_x86.dll'    = 'qcdx11um_x86.dll'
    'dx12um_virtio_x86.dll'    = 'qcdx12um_x86.dll'
    'vulkan_freedreno_x86.dll' = 'qcvulkan_icd_x86.dll'
    'droidvm_vulkan_x86.dll'   = 'qcvulkan_loader_x86.dll'
    'glum_virtio_x86.dll'      = 'qcglum_x86.dll'
}
$dlls = @($x86Map.Values)
foreach ($srcName in $x86Map.Keys) {
    $src = Join-Path $x86Out $srcName
    if (-not (Test-Path -LiteralPath $src)) { throw "Missing x86 UMD binary: $src" }
    Copy-Item -LiteralPath $src -Destination (Join-Path $Driver $x86Map[$srcName]) -Force
}

$icdJson = @"
{
    "file_format_version": "1.0.1",
    "ICD": {
        "library_path": ".\\qcvulkan_icd_x86.dll",
        "library_arch": "32",
        "api_version": "1.4.0"
    }
}
"@
[IO.File]::WriteAllText((Join-Path $Driver 'qcvulkan_icd.x86.json'), $icdJson.Replace("`r`n", "`n"), [Text.Encoding]::ASCII)

$allFiles = $dlls + @('qcvulkan_icd.x86.json')
$srcDiskLines = ($allFiles | ForEach-Object { "$_ = 1,," }) -join "`n"
$copyLines    = ($allFiles | ForEach-Object { "$_,,,0" }) -join "`n"
$regLines     = @(
    'HKR,, UserModeDriverNameWow,       %REG_MULTI_SZ%, <>,%13%\qcdx11um_x86.dll,%13%\qcdx11um_x86.dll,%13%\qcdx12um_x86.dll',
    'HKR,, OpenGLDriverNameWow,         %REG_MULTI_SZ%, %13%\qcglum_x86.dll',
    'HKR,, OpenGLFlagsWow,              %REG_DWORD%,    0x00000003',
    'HKR,, OpenGLVersionWow,            %REG_DWORD%,    0x00001000',
    'HKR,, VulkanDriverNameWow,         %REG_SZ%,       %13%\qcvulkan_icd.x86.json'
) -join "`n"

$Inf = $Inf.Replace(';@EXTRA_SOURCEDISKSFILES@', "$srcDiskLines`n;@EXTRA_SOURCEDISKSFILES@")
$Inf = $Inf.Replace(';@EXTRA_USERMODE_FILES@',   "$copyLines`n;@EXTRA_USERMODE_FILES@")
$Inf = $Inf.Replace(';@EXTRA_REG@',              "$regLines`n;@EXTRA_REG@")
return $Inf
