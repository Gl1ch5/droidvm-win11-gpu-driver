# Single-command local build from the Windows canonical repo.
# Copies canonical sources into a temporary WSL dir, builds there, copies outputs
# back to .\out\<arch>, deletes the WSL temp dir, and optionally signs & packs a zip.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\local-build.ps1 [-Target kmd|arm64|arm64ec|all] [-Pack] [-CleanCache] [-CleanSdk]
param(
    [ValidateSet('kmd', 'd3d11', 'arm64', 'arm64ec', 'all')]
    [string]$Target = 'kmd',
    [string]$Distro = 'Ubuntu-26.04',
    [switch]$Pack,
    [switch]$CleanCache,
    [switch]$CleanSdk,
    [string]$Out = 'dist-local',
    [string]$Repo = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent

# Convert Windows canonical path to WSL path (forward slashes avoid backslash stripping)
$winPath = ((Resolve-Path $root).Path) -replace '\\', '/'
$wslRoot = (wsl -d $Distro -- wslpath -a -u "$winPath")
if ($LASTEXITCODE -ne 0 -or -not $wslRoot) {
    throw "Failed to resolve WSL path for $winPath in distro $Distro"
}
$wslRoot = ($wslRoot -join "`n").Trim()

$argsList = @('--target', $Target)
if ($CleanCache) { $argsList += '--clean-cache' }
if ($CleanSdk)   { $argsList += '--clean-sdk' }
$argStr = $argsList -join ' '

Write-Host "==> WSL ($Distro) ephemeral build: target=$Target" -ForegroundColor Cyan
wsl -d $Distro -- bash -lc "bash '$wslRoot/scripts/local-build.sh' $argStr"
if ($LASTEXITCODE -ne 0) {
    throw "WSL build failed with exit code $LASTEXITCODE"
}

if ($Pack) {
    Write-Host "==> Packaging & test-signing on Windows..." -ForegroundColor Cyan
    $packArgs = @{ Out = $Out }
    if ($Repo) { $packArgs.Repo = $Repo }
    & (Join-Path $PSScriptRoot 'pack-local.ps1') @packArgs
}
